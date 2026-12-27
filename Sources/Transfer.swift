import CryptoKit
import Foundation

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

enum Status: String, CaseIterable {
  case unchecked = "Unscanned"
  case fresh = "New"
  case probable = "Probable"
  case duplicate = "Verified duplicate"
  case conflict = "Conflict"
  case failed = "Failed"
  case imported = "Imported"
}

typealias Reader = (Int64, Int) async throws -> Data
struct Media: Identifiable {
  let id = UUID()
  let path: [String]
  let size: Int64
  var date: Date?
  let read: Reader
  var preview: () async -> Data? = { nil }
  var sourceIdentity: () -> String? = { nil }
  var priorCheck: PriorCheck?
  var knownCopies = [KnownCopy]()
  var removeSource: SourceRemoval?
  var modified: Date?
  var brand = CameraBrand.other
  var status = Status.unchecked
  var detail = ""
  var name: String { path.last ?? "" }
  var kind: String { (name as NSString).pathExtension.uppercased() }
  func target(_ base: URL, tree: Bool) throws -> URL {
    guard size > 0, !path.isEmpty else { throw Problem("Missing name or invalid size") }
    var url = base
    for part in tree ? path : [name] {
      guard !["", ".", ".."].contains(part), !part.contains("/"), !part.contains("\0") else {
        throw Problem("Unsafe path component")
      }
      url.appendPathComponent(part)
      if let info = try attributes(url), info[.type] as? FileAttributeType == .typeSymbolicLink {
        throw Problem("Refusing symbolic link at \(url.path)")
      }
    }
    return url
  }
}

let fm = FileManager.default
func attributes(_ url: URL) throws -> [FileAttributeKey: Any]? {
  do { return try fm.attributesOfItem(atPath: url.path) } catch CocoaError.fileReadNoSuchFile {
    return nil
  } catch CocoaError.fileNoSuchFile { return nil }
}

func classify(_ item: Media, _ url: URL) throws -> Status {
  guard let info = try attributes(url) else { return .fresh }
  guard info[.type] as? FileAttributeType == .typeRegular,
    (info[.size] as? NSNumber)?.int64Value == item.size
  else { return .conflict }
  return .probable
}

let block = 4 * 1024 * 1024
func digest(_ url: URL, size: Int64) throws -> String {
  let handle = try FileHandle(forReadingFrom: url)
  defer { try? handle.close() }
  var hash = SHA256()
  var count: Int64 = 0
  while let data = try handle.read(upToCount: block), !data.isEmpty {
    try Task.checkCancellation()
    hash.update(data: data)
    count += Int64(data.count)
    guard count <= size else { throw Problem("Unexpected extra bytes") }
  }
  guard count == size else { throw Problem("Incomplete file, \(count) of \(size) bytes") }
  return hex(hash)
}
func hex(_ hash: SHA256) -> String {
  hash.finalize().map { String(format: "%02x", $0) }.joined()
}

struct Transfer {
  var progress: (Int64, String) -> Void = { _, _ in }
  var log: (String) -> Void = { _ in }
  var memory: VerificationStore?
  var retryDelay: UInt64 = 500_000_000

  func stream(_ item: Media, into output: FileHandle?) async throws -> String {
    var hash = SHA256()
    var offset: Int64 = 0
    while offset < item.size {
      let length = Int(min(Int64(block), item.size - offset))
      for attempt in 0...2 {
        try Task.checkCancellation()
        let data: Data
        do {
          data = try await item.read(offset, length)
          guard data.count == length else {
            throw Problem("Expected \(length) bytes at \(offset), received \(data.count)")
          }
        } catch {
          log("Read at \(offset), attempt \(attempt + 1) • \(error)")
          guard attempt < 2 else { throw error }
          try await Task.sleep(nanoseconds: retryDelay * UInt64(attempt + 1))
          continue
        }
        try output?.write(contentsOf: data)
        hash.update(data: data)
        offset += Int64(length)
        progress(offset, output == nil ? "Comparing" : "Copying")
        break
      }
    }
    return hex(hash)
  }

  func run(_ item: Media, to url: URL, verifyOnly: Bool = false) async throws -> (Status, String) {
    guard item.size > 0 else { throw Problem("Invalid source size") }
    let original = memory == nil ? nil : item.sourceIdentity()
    func remember(_ hash: String, previous: VerificationKey? = nil) {
      guard let memory, let original, original == item.sourceIdentity(),
        let key = VerificationKey(item, target: url),
        previous == nil || previous == key
      else { return }
      do {
        try memory.save(key, digest: hash)
        try memory.locate(item, at: url)
      } catch {
        log("Verification history • \(error.localizedDescription)")
      }
    }
    switch try classify(item, url) {
    case .probable:
      let prior = VerificationKey(item, target: url)
      if let prior {
        do { try memory?.forget(prior) } catch {
          log("Verification history • \(error.localizedDescription)")
        }
      }
      let source = try await stream(item, into: nil)
      progress(item.size, "Verifying")
      let match = try digest(url, size: item.size) == source
      if match, let prior {
        guard VerificationKey(item, target: url) == prior else {
          throw Problem("File changed during verification")
        }
        remember(source, previous: prior)
      }
      return match ? (.duplicate, source) : (.conflict, "Different SHA-256")
    case .fresh: if verifyOnly { return (.fresh, "No longer present") }
    default: return (.conflict, "Destination exists with different size or type")
    }
    let folder = url.deletingLastPathComponent()
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    guard
      folder.resolvingSymlinksInPath().standardizedFileURL.path == folder.standardizedFileURL.path
    else {
      throw Problem("Destination path changed")
    }
    let temp = folder.appendingPathComponent(".stillport-\(UUID()).partial")
    let fd = open(temp.path, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var published = false
    defer {
      try? handle.close()
      if !published { try? fm.removeItem(at: temp) }
    }
    let hash = try await stream(item, into: handle)
    try handle.synchronize()
    try handle.close()
    progress(item.size, "Verifying")
    guard try digest(temp, size: item.size) == hash else { throw Problem("SHA-256 mismatch") }
    if let date = item.date {
      do {
        try fm.setAttributes(
          [.creationDate: date, .modificationDate: date], ofItemAtPath: temp.path)
      } catch {
        log("Timestamp warning • \(error)")
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: temp.path)
      }
    }
    try Task.checkCancellation()
    let staged = FileStamp(temp, size: item.size)
    // Same directory, exclusive commit even if another app created the destination.
    guard renamex_np(temp.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
      let code = errno
      if code == EEXIST { return (.conflict, "Destination appeared while copying") }
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    published = true
    if let staged, let final = FileStamp(url, size: item.size), staged.device == final.device,
      staged.inode == final.inode
    {
      remember(hash)
    }
    return (.imported, hash)
  }
}
