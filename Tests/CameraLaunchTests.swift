import Foundation

extension TransferTests {
  func testCameraLaunch() {
    let suite = "StillportTests." + UUID().uuidString
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    let model = CameraLaunch(defaults: preferences)
    let id = UUID().uuidString
    let app = "/Applications/Stillport.app"
    var path = "/System/Applications/Image Capture.app"
    var writes = 0
    func connect(_ uuid: String?, product: Int = 13091, accept: Bool = true) -> CameraLaunch.Outcome
    {
      model.apply(
        vendor: 1193, product: product, uuid: uuid, path: app, get: { path },
        set: { value in
          writes += 1
          if accept { path = value }
        })
    }
    assertEqual(connect(id), .untouched)
    preferences.set(
      ["uuid": id, "vendor": "1193", "product": "13091"], forKey: CameraLaunch.preference)
    assertEqual(connect(UUID().uuidString), .untouched)
    assertEqual(connect(nil), .untouched)
    assertEqual(connect(id, product: 1), .untouched)
    assertEqual(writes, 0)
    assertEqual(connect(id, accept: false), .pending)
    check(model.request != nil)
    assertEqual(connect(id.lowercased()), .configured)
    assertEqual(path, app)
    check(model.request == nil)
    path = "/Applications/Another.app"
    assertEqual(connect(id), .untouched)
    assertEqual(writes, 2)
  }
}
