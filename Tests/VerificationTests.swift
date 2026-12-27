import Foundation

extension TransferTests {
  func testRemembered() async throws {
    let db = root.appendingPathComponent("Verified.sqlite")
    var item = media()
    item.sourceIdentity = { "camera-A|card-1|20261201" }
    let copy = try await Transfer(memory: try VerificationStore(url: db)).run(item, to: out)
    let reopened = try VerificationStore(url: db)
    let key = VerificationKey(item, target: out)!
    assertEqual(try reopened.lookup(key)?.digest, copy.1)
    var changed = item
    changed.sourceIdentity = { "camera-B|card-1|20261201" }
    check(try reopened.lookup(VerificationKey(changed, target: out)!) == nil)
    check(VerificationKey(media(), target: out) == nil)
    let folder = root.appendingPathComponent("elsewhere")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let second = folder.appendingPathComponent(item.name)
    try fm.linkItem(at: out, to: second)
    check(try reopened.lookup(VerificationKey(item, target: second)!) == nil)
    let match = try await Transfer(memory: reopened).run(item, to: second, verifyOnly: true)
    assertEqual(match.0, .duplicate)
    let current = VerificationKey(item, target: second)!
    assertEqual(try reopened.lookup(current)?.digest, copy.1)
    var failed = Media(path: item.path, size: item.size, date: nil, read: { _, _ in Data() })
    failed.sourceIdentity = item.sourceIdentity
    do {
      _ = try await Transfer(memory: reopened, retryDelay: 1).run(
        failed, to: second, verifyOnly: true)
      fatalError("Expected failure")
    } catch {}
    check(try reopened.lookup(current) == nil)
  }
  func testEdits() async throws {
    let folder = root.appendingPathComponent("source")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let original = folder.appendingPathComponent("test.MOV")
    try Data(count: 73).write(to: original)
    let file = try cardFiles(folder)[0]
    let store = try VerificationStore(url: root.appendingPathComponent("test.sqlite"))
    _ = try await Transfer(memory: store).run(file, to: out)
    let saved = VerificationKey(file, target: out)!
    check(try store.lookup(saved) != nil)
    let modified = try attributes(out)?[.modificationDate] as! Date
    try Data(repeating: 1, count: 73).write(to: out, options: .atomic)
    try fm.setAttributes([.modificationDate: modified], ofItemAtPath: out.path)
    let edited = VerificationKey(file, target: out)!
    check(try store.lookup(edited) == nil)
    try Data(repeating: 2, count: 73).write(to: original, options: .atomic)
    check(VerificationKey(file, target: out) != edited)
    try fm.removeItem(at: out)
    check(VerificationKey(file, target: out) == nil)
  }
  func testBound() async throws {
    let db = root.appendingPathComponent("test.sqlite")
    let store = try VerificationStore(url: db, limit: 2)
    try Data(count: 73).write(to: out)
    var item = media()
    let keys = (0...2).map { n -> VerificationKey in
      item.sourceIdentity = { "camera-\(n)" }
      return VerificationKey(item, target: out)!
    }
    for key in keys {
      try store.save(key, digest: String(repeating: "ab", count: 32))
      try await Task.sleep(for: .milliseconds(3))
    }
    check(try store.lookup(keys[0]) == nil)
    check(try store.lookup(keys[1]) != nil)
    check(try store.lookup(keys[2]) != nil)
    let size = try attributes(db)?[.size] as! NSNumber
    check(size.intValue <= 4_194_304)
  }
}
