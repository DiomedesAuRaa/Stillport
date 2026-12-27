import Foundation

extension TransferTests {
  func testKnownCopiesAndRemoval() async throws {
    let memory = try VerificationStore(url: root.appendingPathComponent("history.sqlite"))
    var item = media()
    item.sourceIdentity = { "test camera source" }
    let second = root.appendingPathComponent("Second/test.MOV")
    let transfer = Transfer(memory: memory)
    _ = try await transfer.run(item, to: out)
    _ = try await transfer.run(item, to: second)
    assertEqual(Set(try memory.copies(of: item).map { $0.url.path }), Set([out.path, second.path]))

    let copy = try memory.copies(of: item).first { $0.url.path == second.path }!
    var removals = 0
    let action = SourceRemoval(read: item.read, validate: {}, remove: { removals += 1 })
    try await action.perform(for: item, matching: copy)
    assertEqual(removals, 1)

    // A different source of the same size must never trigger the destructive closure.
    let edited = SourceRemoval(
      read: { _, count in Data(count: count) }, validate: {}, remove: { removals += 1 })
    do {
      try await edited.perform(for: item, matching: copy)
      fatalError("Accepted changed source")
    } catch {}
    try Data(count: Int(item.size)).write(to: second)
    check(try !memory.copies(of: item).contains { $0.url.path == second.path })
    do {
      try await action.perform(for: item, matching: copy)
      fatalError("Accepted changed copy")
    } catch {}
    try fm.removeItem(at: second)
    do {
      try await action.perform(for: item, matching: copy)
      fatalError("Accepted missing copy")
    } catch {}
    assertEqual(removals, 1)
  }
}
