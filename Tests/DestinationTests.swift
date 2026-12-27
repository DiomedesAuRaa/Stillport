import Foundation

extension TransferTests {
  @MainActor func testCameraDestinations() async throws {
    let suite = "StillportTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let db = root.appendingPathComponent("checks.sqlite")
    let first = root.appendingPathComponent("First", isDirectory: true)
    let second = root.appendingPathComponent("Second", isDirectory: true)
    let nested = second.appendingPathComponent("DCIM")
    try fm.createDirectory(at: first, withIntermediateDirectories: true)
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    let a = CameraKey(vendor: 1193, product: 13091, serial: "A-1", uuid: "port1")!
    let again = CameraKey(vendor: 1193, product: 13091, serial: "a-1", uuid: "port2")!
    let b = CameraKey(vendor: 1193, product: 13091, serial: "B-2", uuid: "port1")!
    assertEqual(a, again)
    check(a != b)
    check(CameraKey(vendor: 1193, product: 13091, serial: " ", uuid: nil) == nil)
    check(CameraKey(vendor: 1193, product: 13091, serial: nil, uuid: "camera-uuid") != nil)
    let file = Media(
      path: ["DCIM", "test.MOV"], size: 73, date: nil,
      read: { _, _ in fatalError("scan requested media bytes") }, sourceIdentity: { "camera-A" })
    let flat = first.appendingPathComponent(file.name)
    try Data(count: 73).write(to: flat)
    try Data(count: 42).write(to: nested.appendingPathComponent(file.name))
    let store = try VerificationStore(url: db)
    try store.save(VerificationKey(file, target: flat)!, digest: try digest(flat, size: 73))
    @MainActor func waitForScan(_ app: Library) async throws {
      for _ in 0..<500 {
        if !app.busy { return }
        try await Task.sleep(for: .milliseconds(10))
      }
      fatalError("Scan did not finish")
    }
    let app = Library(preferences: prefs, verificationURL: db)
    app.all = [file]
    app.activateCamera(a)
    check(app.folder == nil)
    app.setFolder(first)
    try await waitForScan(app)
    assertEqual(app.items.first?.status, .duplicate)
    app.activateCamera(b)
    check(app.folder == nil)
    app.setFolder(second)
    try await waitForScan(app)
    app.setTree(true)
    try await waitForScan(app)
    assertEqual(app.items.first?.status, .conflict)
    app.disconnect()
    let reopened = Library(preferences: UserDefaults(suiteName: suite)!, verificationURL: db)
    reopened.all = [file]
    reopened.activateCamera(again)
    try await waitForScan(reopened)
    assertEqual(reopened.folder?.path, first.path)
    check(!reopened.tree && reopened.restored)
    assertEqual(reopened.items.first?.status, .duplicate)
    let offline = root.appendingPathComponent("unmounted")
    try fm.moveItem(at: second, to: offline)
    reopened.activateCamera(b)
    try await waitForScan(reopened)
    check(reopened.folder == nil && reopened.unavailableDestination == second.path)
    assertEqual(reopened.items.first?.status, .unchecked)
    check(!fm.fileExists(atPath: second.path))
    try fm.moveItem(at: offline, to: second)
    reopened.retryDestination()
    try await waitForScan(reopened)
    check(reopened.tree && reopened.restored)
    assertEqual(reopened.folder?.path, second.path)
    assertEqual(reopened.items.first?.status, .conflict)
    reopened.setFolder(first)
    try await waitForScan(reopened)
    reopened.activateCamera(b)
    try await waitForScan(reopened)
    assertEqual(reopened.folder?.path, first.path)
    assertEqual(reopened.items.first?.status, .fresh)
    reopened.activateCamera(nil)
    check(reopened.folder == nil && !reopened.tree)
    assertEqual(try fm.contentsOfDirectory(atPath: first.path), [file.name])
    assertEqual(try fm.contentsOfDirectory(atPath: nested.path), [file.name])
    reopened.activateCamera(a)
    reopened.disconnect()
    try await Task.sleep(for: .milliseconds(30))
    check(reopened.folder == nil && reopened.items.isEmpty)
  }
}
