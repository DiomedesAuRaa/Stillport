import Foundation

func assertEqual<T: Equatable>(_ a: T, _ b: T, file: StaticString = #file, line: UInt = #line) {
  precondition(a == b, "\(a) != \(b)", file: file, line: line)
}
func check(_ value: Bool, file: StaticString = #file, line: UInt = #line) {
  precondition(value, file: file, line: line)
}
func expectError<T>(_ body: @autoclosure () throws -> T) {
  do {
    _ = try body()
    fatalError("Expected error")
  } catch {}
}

extension TransferTests {
  func testLarge() async throws {
    let length = Int64(UInt32.max) + 517
    let chunk = Data(repeating: 42, count: block)
    var last: Int64 = -1
    let item = Media(
      path: ["huge.MXF"], size: length, date: Date(timeIntervalSince1970: 1_600_000_000),
      read: { offset, n in
        last = offset
        return n == block ? chunk : Data(repeating: 5, count: n)
      })
    let result = try await engine.run(item, to: out)
    assertEqual(result.0, .imported)
    assertEqual(last, 4_294_967_296)
    let card = try cardFiles(root)
    assertEqual(card.count, 1)
    assertEqual(card[0].size, length)
    assertEqual(try await card[0].read(last, 516), Data(repeating: 5, count: 516))
    assertEqual(try digest(out, size: length), result.1)
  }
  func testFolderSwitch() async throws {
    let file = media()
    let second = root.appendingPathComponent("Other")
    _ = try await engine.run(file, to: out)
    let target = try file.target(second, tree: false)
    assertEqual(try classify(file, target), .fresh)
    let result = try await engine.run(file, to: target, verifyOnly: true)
    assertEqual(result.0, .fresh)
    check(!fm.fileExists(atPath: target.path))
    assertEqual(try classify(file, out), .probable)
  }
}
@main struct Runner {
  static func main() async throws {
    let t = TransferTests()
    var tests: [(String, () async throws -> Void)] = [
      ("duplicates", t.testDuplicates), ("short reads", t.testTruncation), ("retry", t.testRetry),
      ("destination race", t.testRace), ("integrity", t.testCorruption),
      ("unsafe paths", t.testTraversal),
      ("folder switch", t.testFolderSwitch),
      ("known copies and verified removal gate", t.testKnownCopiesAndRemoval),
      ("month folders, camera filters and GoPro previews", t.testOrganizedImports),
      ("one-time device launch setting", t.testCameraLaunch),
      ("per-camera destination, reconnect and offline retry", t.testCameraDestinations),
      ("saved checks and failed rechecks", t.testRemembered),
      ("same-size source and destination edits", t.testEdits), ("history eviction", t.testBound),
      ("whole-folder verification totals", t.testDestinationSummary),
      ("Canon formats and sidecars", t.testFormats), ("visible import scope", t.testScope),
      ("interrupted transfer and restart", t.testInterruption),
    ]
    if CommandLine.arguments.contains("--large") {
      tests.append(("4 GiB + 516 bytes", t.testLarge))
    }
    for (name, run) in tests {
      try t.setUpWithError()
      defer { try? t.tearDownWithError() }
      try await run()
      print("PASS", name)
    }
  }
}
