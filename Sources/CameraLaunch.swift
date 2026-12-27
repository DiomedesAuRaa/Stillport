import Foundation
import ImageCaptureCore

// Keep one pending, explicitly requested change. A different camera, even one
// of the same model, must never inherit it.
struct CameraLaunch {
  static let preference = "pendingCameraLaunch"
  let defaults: UserDefaults

  var request: [String: String]? {
    guard let fields = defaults.dictionary(forKey: Self.preference) as? [String: String],
      let uuid = fields["uuid"], UUID(uuidString: uuid) != nil,
      let vendor = Int(fields["vendor"] ?? ""), vendor > 0,
      let product = Int(fields["product"] ?? ""), product > 0
    else { return nil }
    return fields
  }

  enum Outcome: Equatable { case untouched, pending, configured }

  func apply(
    vendor: Int, product: Int, uuid: String?, path: String,
    get: () -> String?, set: (String) -> Void
  ) -> Outcome {
    guard let request, let uuid, let id = UUID(uuidString: uuid),
      let expected = request["uuid"], UUID(uuidString: expected) == id,
      request["vendor"] == String(vendor), request["product"] == String(product)
    else { return .untouched }
    guard path.hasPrefix("/"), path.hasSuffix(".app") else { return .pending }
    if get() != path { set(path) }
    guard get() == path else { return .pending }
    defaults.removeObject(forKey: Self.preference)
    return .configured
  }

  func apply(to device: ICCameraDevice) -> Outcome {
    guard Bundle.main.bundleIdentifier == "local.stillport.importer" else { return .untouched }
    return apply(
      vendor: Int(device.usbVendorID), product: Int(device.usbProductID),
      uuid: device.uuidString, path: Bundle.main.bundlePath,
      get: { device.autolaunchApplicationPath },
      set: { device.autolaunchApplicationPath = $0 })
  }
}
