import Foundation
import ImageCaptureCore

final class Browser: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
  let browser = ICDeviceBrowser()
  var connected: (ICCameraDevice) -> Void = { _ in }
  var change: (ICCameraDevice, Bool) -> Void = { _, _ in }
  var message: (String) -> Void = { _ in }
  func start() {
    browser.delegate = self
    browser.start()
  }
  func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
    guard let camera = device as? ICCameraDevice, camera.usbVendorID != 0 else { return }
    // Avoid opening remote or network cameras. USB vendor ID is absent for those devices.
    camera.delegate = self
    connected(camera)
    message("Connecting to \(camera.name ?? "camera")…")
    camera.requestOpenSession()
  }
  func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
    if let camera = device as? ICCameraDevice { change(camera, false) }
  }
  func didRemove(_ device: ICDevice) {}
  func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
    if let error { message(error.localizedDescription) }
  }
  func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}
  func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
    change(device, true)
  }
  func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
  func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
  func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
  func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
  func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
  func cameraDevice(
    _ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem,
    error: Error?
  ) {}
  func cameraDevice(
    _ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?,
    for item: ICCameraItem, error: Error?
  ) {}
  func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
  func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

extension Data {
  func word(_ offset: Int) -> UInt32 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
  }
  func short(_ offset: Int) -> UInt16 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) }
  }
}
// A disconnected device can fail to call back. Complete each request only once,
// including when the system delivers a late response after the deadline.
private final class Reply: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Data, Error>?
  init(_ value: CheckedContinuation<Data, Error>) { continuation = value }
  func finish(_ result: Result<Data, Error>) {
    lock.lock()
    let current = continuation
    continuation = nil
    lock.unlock()
    current?.resume(with: result)
  }
}
func timedRead(_ start: (@escaping (Result<Data, Error>) -> Void) -> Void) async throws
  -> Data
{
  try Task.checkCancellation()
  return try await withCheckedThrowingContinuation { c in
    let reply = Reply(c)
    DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [reply] in
      reply.finish(.failure(Problem("Camera timed out. Reconnect and rescan.")))
    }
    start { reply.finish($0) }
  }
}

struct PTP {
  let camera: ICCameraDevice
  func get(_ op: UInt32, _ args: UInt32...) async throws -> Data {
    guard [0x1001, 0x1004, 0x1007, 0x1008, 0x100a, 0x101b].contains(op) else {
      throw Problem("Unsupported command")
    }
    let words: [UInt32] = [UInt32(12 + args.count * 4), op << 16 | 1, 0] + args
    let packet = words.withUnsafeBytes { Data($0) }
    return try await timedRead { finish in
      camera.requestSendPTPCommand(packet, outData: nil) { data, response, error in
        if let error {
          finish(.failure(error))
        } else if response.count < 12 || response.short(6) != 0x2001 {
          finish(.failure(Problem("PTP \(String(op,radix:16)) failed • \(response as NSData)")))
        } else {
          finish(.success(data))
        }
      }
    }
  }
}

extension PTP {
  func ids(_ data: Data) throws -> [UInt32] {
    guard data.count >= 4, Int(data.word(0)) * 4 + 4 == data.count else {
      throw Problem("Malformed PTP list")
    }
    return stride(from: 4, to: data.count, by: 4).map { data.word($0) }
  }
  func record(_ handle: UInt32) async throws -> Data {
    for delay in [100, 300] {
      do { return try await get(0x1008, handle) } catch {
        try await Task.sleep(for: .milliseconds(delay))
      }
    }
    return try await get(0x1008, handle)
  }
  // PTP handles can change on reconnect. Use the camera identity, storage,
  // object dates and path instead. A missing identity disables reuse.
  func cameraIdentity(_ date: Date?, modified: String = "", store: UInt32? = nil) -> String? {
    let serial = camera.serialNumberString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let uid = serial.isEmpty ? (camera.uuidString ?? "") : serial
    guard !uid.isEmpty, let date else { return nil }
    return
      "camera|\(camera.usbVendorID)|\(camera.usbProductID)|\(uid)|\(store ?? 0)|\(date.timeIntervalSince1970)|\(modified)"
  }
  var brand: CameraBrand {
    CameraBrand.identify(vendor: Int(camera.usbVendorID), name: camera.name)
  }
  func catalog() async throws -> [Media] {
    let stores = try ids(await get(0x1004))
    var queue = stores.map { ($0, UInt32.max, stores.count > 1 ? ["Card-\($0 >> 16)"] : []) }
    var seen = Set<UInt32>()
    var result = [Media]()
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd'T'HHmmss"
    while !queue.isEmpty {
      let (store, parent, parts) = queue.removeFirst()
      if store & 0xffff == 0 { continue }
      let handles = try ids(await get(0x1007, store, 0, parent))
      for h in handles {
        try Task.checkCancellation()
        guard seen.insert(h).inserted, parts.count < 64 else {
          throw Problem("Unexpected camera hierarchy")
        }
        let info: Data
        info = try await record(h)
        guard info.count > 52 else { throw Problem("Short PTP record") }
        var pos = 52
        func string() throws -> String {
          guard pos < info.count else { return "" }
          let n = Int(info[pos]) * 2
          pos += 1
          guard pos + n <= info.count else { throw Problem("Invalid PTP text") }
          defer { pos += n }
          return n == 0
            ? "" : String(data: info[pos..<(pos + n - 2)], encoding: .utf16LittleEndian) ?? ""
        }
        let path = parts + [try string()]
        if info.short(4) == 0x3001 {
          queue.append((store, h, path))
          continue
        }
        let date = formatter.date(from: String(try string().prefix(15)))
        let modified = try string()
        let identity = cameraIdentity(date, modified: modified, store: store)
        let size = Int64(info.word(8))
        result.append(
          Media(
            path: path, size: size, date: date,
            read: { offset, length in
              if offset == 0 {
                let current = try await record(h)
                guard current == info else {
                  throw Problem("Camera object changed. Refresh source.")
                }
              }
              guard size < UInt32.max, let start = UInt32(exactly: offset) else {
                throw Problem("Requires 64-bit reader")
              }
              return try await get(0x101b, h, start, UInt32(length))
            }, preview: { try? await get(0x100a, h) }, sourceIdentity: { identity },
            modified: formatter.date(from: String(modified.prefix(15))), brand: brand))
      }
    }
    return result
  }
}

extension PTP {
  func systemFiles() -> [Media] {
    (camera.mediaFiles ?? []).compactMap { item in
      guard let file = item as? ICCameraFile, let name = file.name else { return nil }
      var path = [name]
      var parent = file.parentFolder
      while let folder = parent {
        if let part = folder.name, !part.isEmpty { path.insert(part, at: 0) }
        parent = folder.parentFolder
      }
      let identity = cameraIdentity(
        file.creationDate ?? file.modificationDate,
        modified: String(file.modificationDate?.timeIntervalSince1970 ?? 0))
      let read: Reader = { offset, length in
        try await timedRead { finish in
          file.requestReadData(atOffset: offset, length: Int64(length)) { data, error in
            if let data, error == nil {
              finish(.success(data))
            } else {
              finish(.failure(error ?? Problem("No camera data")))
            }
          }
        }
      }
      var item = Media(
        path: path, size: file.fileSize == UInt32.max ? 0 : file.fileSize,
        date: file.creationDate, read: read,
        preview: {
          await withCheckedContinuation { c in
            file.requestThumbnailData(options: nil) { data, _ in c.resume(returning: data) }
          }
        }, sourceIdentity: { identity }, modified: file.modificationDate, brand: brand)
      item.removeSource = SourceRemoval.camera(camera, file: file, read: read)
      return item
    }
  }
}

extension PTP {
  func load() async throws -> ([Media], String) {
    let system = systemFiles()
    do {
      var raw = try await catalog()
      let sourceCounts = Dictionary(grouping: raw, by: \.name)
      let index = Dictionary(grouping: system, by: \.name)
      for i in raw.indices {
        let item = raw[i]
        let matches = index[item.name] ?? []
        if matches.count == 1, let other = matches.first, sourceCounts[item.name]?.count == 1 {
          if item.size >= UInt32.max || other.size > item.size || other.size == 0 {
            guard other.size > UInt32.max else { throw Problem("Inconsistent file sizes") }
            raw[i] = Media(
              path: item.path, size: other.size, date: item.date ?? other.date, read: other.read,
              preview: other.preview, sourceIdentity: item.sourceIdentity,
              modified: item.modified ?? other.modified, brand: item.brand)
          } else {
            raw[i].preview = {
              if let data = await item.preview(), !data.isEmpty { return data }
              return await other.preview()
            }
            if item.date == nil {
              raw[i] = Media(
                path: item.path, size: item.size, date: other.date, read: item.read,
                preview: item.preview, sourceIdentity: other.sourceIdentity,
                modified: item.modified ?? other.modified, brand: item.brand)
            }
          }
          if raw[i].size == other.size && Array(item.path.suffix(other.path.count)) == other.path {
            raw[i].removeSource = other.removeSource
          }
        }
      }
      let totals = sourceCounts
      guard index.allSatisfy({ (totals[$0.key]?.count ?? 0) >= $0.value.count }) else {
        throw Problem("Camera lists differ")
      }
      return (raw, "PTP • 4 MiB reads")
    } catch {
      try Task.checkCancellation()
      guard !system.isEmpty else { throw error }
      return (
        system,
        "System reader • PTP scan failed (\(error.localizedDescription)). Some paths may be unavailable."
      )
    }
  }
}
