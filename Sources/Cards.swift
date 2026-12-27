import AppKit
import QuickLookThumbnailing

let videoTypes: Set<String> = [
  "MP4", "MOV", "MXF", "MTS", "M2TS", "AVI", "CRM", "R3D", "MKV", "MPG", "MPEG", "MOD", "TOD",
  "LRV", "M4V", "M2T", "VOB", "BRAW",
]
let mediaTypes = videoTypes.union([
  "JPG", "JPEG", "HEIC", "HEIF", "HIF", "CR2", "CR3", "CRW", "RAW", "DNG", "NEF", "NRW", "ARW",
  "ORF", "RW2", "RAF", "SRW", "PEF", "TIF", "TIFF", "PNG", "WAV", "MP3", "AVIF", "WEBP", "MPO",
  "BMP", "GIF",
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
  var files = [Media]()
  for case let url as URL in entries {
    try Task.checkCancellation()
    let info = try url.resourceValues(forKeys: keys)
    guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize else {
      continue
    }
    let path = Array(url.pathComponents.dropFirst(base.pathComponents.count))
    files.append(
      Media(
        path: path, size: Int64(size), date: info.creationDate ?? info.contentModificationDate,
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
        }))
  }
  if let failure { throw failure }
  return files
}
