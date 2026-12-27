import Foundation
import ImageCaptureCore

// Reads and changes the exact source object captured by the catalog.
struct SourceRemoval {
  let read: Reader
  let validate: () throws -> Void
  let remove: () async throws -> Void

  func perform(for item: Media, matching copy: KnownCopy) async throws {
    try validate()
    guard let initial = FileStamp(copy.url, size: item.size) else {
      throw Problem("Verified copy is missing or has changed.")
    }
    let source = Media(path: item.path, size: item.size, date: item.date, read: read)
    // Reuse the bounded, exact-length hashing loop for this particular source.
    let sourceHash = try await Transfer().stream(source, into: nil)
    guard sourceHash == copy.check.digest,
      try digest(copy.url, size: item.size) == sourceHash,
      FileStamp(copy.url, size: item.size) == initial
    else { throw Problem("Source and saved copy no longer match.") }
    try Task.checkCancellation()
    try validate()
    try await remove()
  }

  static func card(_ url: URL, size: Int64, read: @escaping Reader) -> Self? {
    guard let initial = FileStamp(url, size: size) else { return nil }
    return SourceRemoval(
      read: read,
      validate: {
        guard FileStamp(url, size: size) == initial else {
          throw Problem("Source file has changed.")
        }
      },
      remove: {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
      })
  }

  static func camera(_ camera: ICCameraDevice, file: ICCameraFile, read: @escaping Reader) -> Self?
  {
    guard camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue)
    else { return nil }
    let name = file.name
    let size = file.fileSize
    let date = file.creationDate
    let modified = file.modificationDate
    return SourceRemoval(
      read: read,
      validate: {
        guard camera.hasOpenSession, !file.isLocked,
          camera.mediaFiles?.contains(where: { $0 === file }) == true,
          file.name == name, file.fileSize == size, file.creationDate == date,
          file.modificationDate == modified
        else { throw Problem("Camera file is locked, disconnected, or has changed.") }
      },
      remove: {
        _ = try await timedRead { finish in
          _ = camera.requestDeleteFiles(
            [file], deleteFailed: { _ in },
            completion: { result, error in
              if let error {
                finish(.failure(error))
              } else if result[.successful]?.count == 1 {
                finish(.success(Data()))
              } else {
                finish(.failure(Problem("Camera did not confirm deletion.")))
              }
            })
        }
      })
  }
}
