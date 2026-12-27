import CryptoKit
import Foundation

struct CameraKey: Hashable {
  let preference: String

  init?(vendor: Int, product: Int, serial: String?, uuid: String?) {
    let identifiers = [serial, uuid].compactMap {
      $0?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
    guard
      let id = identifiers.first(where: { !$0.isEmpty && $0.contains { $0 != "0" && $0 != "-" } })
    else { return nil }
    let identifier = Data("\(vendor)|\(product)|\(id)".utf8)
    preference = "cameraDestination." + Data(SHA256.hash(data: identifier)).base64EncodedString()
  }
}

struct SavedDestination: Codable {
  let path: String
  let volume: String?
  let tree: Bool

  init?(folder: URL, tree: Bool) {
    guard
      let info = try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [
        .isDirectoryKey, .volumeUUIDStringKey, .isReadableKey,
      ]),
      info.isDirectory == true, info.isReadable != false
    else { return nil }
    path = folder.standardizedFileURL.path
    volume = info.volumeUUIDString
    self.tree = tree
  }

  // Never recreate an absent mount or silently follow a replacement symlink.
  func resolve() -> URL? {
    let candidate = URL(fileURLWithPath: path, isDirectory: true)
    guard candidate.resolvingSymlinksInPath().standardizedFileURL.path == path,
      let current = SavedDestination(folder: candidate, tree: tree),
      volume == nil || current.volume == volume
    else { return nil }
    return candidate
  }

  func save(for key: CameraKey, in defaults: UserDefaults) {
    if let data = try? PropertyListEncoder().encode(self) {
      defaults.set(data, forKey: key.preference)
    }
  }

  static func read(for key: CameraKey, in defaults: UserDefaults) -> Self? {
    guard let data = defaults.data(forKey: key.preference) else { return nil }
    return try? PropertyListDecoder().decode(Self.self, from: data)
  }
}
