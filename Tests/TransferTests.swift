import Foundation

final class TransferTests {
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var out: URL { root.appendingPathComponent("test.MOV") }
  let engine = Transfer(retryDelay: 1)
  func media(_ read: @escaping Reader = { _, n in Data(repeating: 7, count: n) }) -> Media {
    Media(path: ["test.MOV"], size: 73, date: nil, read: read)
  }
  func setUpWithError() throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
  }
  func tearDownWithError() throws { try fm.removeItem(at: root) }
  func testDuplicates() async throws {
    let f = media()
    assertEqual(try classify(f, out), .fresh)
    let copy = try await engine.run(f, to: out)
    assertEqual(copy.0, .imported)
    assertEqual(try classify(f, out), .probable)
    let again = try await engine.run(f, to: out)
    assertEqual(again.0, .duplicate)
    assertEqual(copy.1, again.1)
    for n in [73, 72] {
      let other = Data(repeating: 8, count: n)
      try other.write(to: out)
      let conflict = try await engine.run(f, to: out)
      assertEqual(conflict.0, .conflict)
      assertEqual(try Data(contentsOf: out), other)
    }
  }
  func testTruncation() async throws {
    var attempts = 0
    do {
      _ = try await engine.run(
        media { _, _ in
          attempts += 1
          return Data()
        }, to: out)
      fatalError("Expected failure")
    } catch { assertEqual(attempts, 3) }
    check(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
  }
  func testRetry() async throws {
    var first = true
    let copy = try await engine.run(
      media { _, n in
        if first {
          first = false
          throw Problem("disconnected")
        }
        return Data(count: n)
      }, to: out)
    assertEqual(copy.0, .imported)
    assertEqual(try Data(contentsOf: out), Data(count: 73))
  }
  func testRace() async throws {
    let result = try await engine.run(
      media { _, n in
        try Data([1]).write(to: self.out)
        return Data(count: n)
      }, to: out)
    assertEqual(result.0, .conflict)
    assertEqual(try Data(contentsOf: out), Data([1]))
  }
  func testCorruption() async throws {
    let t = Transfer(progress: { _, step in
      if step == "Verifying",
        let file = try? fm.contentsOfDirectory(at: self.root, includingPropertiesForKeys: nil).first
      {
        try? Data(count: 73).write(to: file)
      }
    })
    do {
      _ = try await t.run(media(), to: out)
      fatalError("Expected failure")
    } catch { check(error.localizedDescription.contains("SHA-256")) }
    check(!fm.fileExists(atPath: out.path))
  }
  func testTraversal() throws {
    let f = Media(path: ["..", "a"], size: 1, date: nil, read: media().read)
    expectError(try f.target(root, tree: true))
    try fm.createSymbolicLink(at: out, withDestinationURL: root)
    expectError(try media().target(root, tree: true))
  }
}

extension TransferTests {
  func testInterruption() async throws {
    let file = Media(
      path: ["clip.mov"], size: Int64(block + 1), date: nil,
      read: { offset, n in
        if offset > 0 { throw Problem("Cable disconnected") }
        return Data(count: n)
      })
    do {
      _ = try await engine.run(file, to: out)
      fatalError("Published incomplete file")
    } catch { assertEqual(error.localizedDescription, "Cable disconnected") }
    check(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    let reconnected = Media(
      path: file.path, size: file.size, date: nil, read: { _, n in Data(count: n) })
    let result = try await engine.run(reconnected, to: out)
    assertEqual(result.0, .imported)
  }
}
