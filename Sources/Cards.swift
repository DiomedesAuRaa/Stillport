import AVFoundation
import AppKit
import ImageIO
import QuickLookThumbnailing

let videoTypes: Set<String> = [
  "MP4", "MOV", "MXF", "MTS", "M2TS", "AVI", "CRM", "R3D", "MKV", "MPG", "MPEG", "MOD", "TOD",
  "LRV", "360", "M4V", "M2T", "VOB", "BRAW",
]
let mediaTypes = videoTypes.union([
  "JPG", "JPEG", "HEIC", "HEIF", "HIF", "CR2", "CR3", "CRW", "RAW", "DNG", "NEF", "NRW", "ARW",
  "ORF", "RW2", "RAF", "SRW", "PEF", "TIF", "TIFF", "PNG", "WAV", "MP3", "AVIF", "WEBP", "MPO",
  "BMP", "GIF", "GPR",
])

func cardFiles(_ base: URL) throws -> [Media] {
  let keys: Set<URLResourceKey> = [
    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey,
    .contentModificationDateKey,
  ]
  var failure: Error?
  guard
    let entries = fm.enumerator(
      at: base, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
      errorHandler: { _, error in
        failure = error
        return false
      })
  else { throw Problem("Cannot open card") }
  let dateParser = DateFormatter()
  dateParser.locale = Locale(identifier: "en_US_POSIX")
  dateParser.dateFormat = "yyyy:MM:dd HH:mm:ss"
  let volume = try? base.resourceValues(forKeys: [
    .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
  ])
  let removable =
    volume?.volumeIsLocal == true && volume?.volumeIsInternal == false
    && (volume?.volumeIsRemovable == true || volume?.volumeIsEjectable == true)
  var files = [Media]()
  for case let url as URL in entries {
    try Task.checkCancellation()
    let info = try url.resourceValues(forKeys: keys)
    guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize else {
      continue
    }
    let path = Array(url.pathComponents.dropFirst(base.pathComponents.count))
    var brand = CameraBrand.identify(path: [base.lastPathComponent] + path)
    var captured: Date?
    let ext = url.pathExtension.uppercased()
    if mediaTypes.contains(ext), !videoTypes.contains(ext), !["WAV", "MP3"].contains(ext),
      let image = CGImageSourceCreateWithURL(url as CFURL, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any]
    {
      let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
      let identified = CameraBrand.identify(
        vendor: 0, name: tiff?[kCGImagePropertyTIFFMake] as? String)
      if identified != .other { brand = identified }
      let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
      captured = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(
        dateParser.date(from:))
    }
    var item = Media(
      path: path, size: Int64(size), date: captured ?? info.creationDate,
      read: { offset, length in
        let current = try URL(fileURLWithPath: url.path).resourceValues(forKeys: keys)
        guard current.fileSize == size,
          current.contentModificationDate == info.contentModificationDate,
          current.isSymbolicLink == false
        else { throw Problem("Card file changed") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(offset))
        return try file.read(upToCount: length) ?? Data()
      },
      preview: {
        let request = QLThumbnailGenerator.Request(
          fileAt: url, size: CGSize(width: 260, height: 180), scale: 1,
          representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
          .nsImage.tiffRepresentation
      },
      sourceIdentity: {
        guard let stamp = FileStamp(url, size: Int64(size)) else { return nil }
        return "file|" + url.standardizedFileURL.path + "|" + stamp.identifier(url)
      }, modified: info.contentModificationDate, brand: brand)
    if removable { item.removeSource = SourceRemoval.card(url, size: item.size, read: item.read) }
    files.append(item)
  }
  if let failure { throw failure }
  return files
}

// Use embedded recording dates where AVFoundation can read them. Camera formats
// without supported metadata keep their filesystem creation date.
func withVideoCaptureDates(_ items: [Media], under root: URL) async -> [Media] {
  var result = items
  let videos = items.indices.filter { items[$0].group == .movies || items[$0].group == .proxies }
  for start in stride(from: 0, to: videos.count, by: 6) {
    if Task.isCancelled { break }
    let end = min(start + 6, videos.count)
    await withTaskGroup(of: (Int, Date?).self) { group in
      for i in videos[start..<end] {
        let url = items[i].path.reduce(root) { $0.appendingPathComponent($1) }
        group.addTask {
          let asset = AVURLAsset(url: url)
          guard let metadata = try? await asset.load(.creationDate) else { return (i, nil) }
          return (i, try? await metadata.load(.dateValue))
        }
      }
      for await (i, date) in group {
        if let date, date.timeIntervalSince1970 > 0 { result[i].date = date }
      }
    }
  }
  return result
}
