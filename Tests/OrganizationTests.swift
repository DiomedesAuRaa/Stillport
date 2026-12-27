import Foundation

extension TransferTests {
  @MainActor func testOrganizedImports() async throws {
    let source = root.appendingPathComponent("Source", isDirectory: true)
    let year = root.appendingPathComponent("2026", isDirectory: true)
    let october = year.appendingPathComponent("october", isDirectory: true)
    let november = year.appendingPathComponent("11 - November", isDirectory: true)
    for directory in [source, october, november] {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let calendar = Calendar(identifier: .gregorian)
    let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 12))!
    let second = calendar.date(byAdding: .month, value: 1, to: date)!
    let octoberMonth = CaptureMonth(date)
    let novemberMonth = CaptureMonth(second)
    let archive = ArchiveLayout(root: root)
    assertEqual(
      archive.suggestions(for: octoberMonth).map(\.lastPathComponent), [october.lastPathComponent])
    assertEqual(
      ArchiveLayout(root: year).suggestions(for: novemberMonth).map(\.lastPathComponent),
      [november.lastPathComponent])
    check(ArchiveLayout(root: root, yearFolders: false).suggestions(for: octoberMonth).isEmpty)
    for (name, created) in [("still.CR3", date), ("GOPR1234.JPG", second), ("GL010265.LRV", date)] {
      let file = source.appendingPathComponent(name)
      try Data(count: 73).write(to: file)
      try fm.setAttributes([.creationDate: created], ofItemAtPath: file.path)
    }
    let catalog = try cardFiles(source)
    assertEqual(catalog.first { $0.name == "still.CR3" }?.brand, .canon)
    assertEqual(catalog.first { $0.name == "GOPR1234.JPG" }?.brand, .goPro)
    let suite = "StillportTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let lib = Library(
      preferences: defaults, verificationURL: root.appendingPathComponent("test.sqlite"))
    lib.card = source
    lib.all = catalog
    assertEqual(lib.hiddenPreviewCount, 1)
    check(lib.setFolder(october, month: octoberMonth))
    while lib.busy { try await Task.sleep(for: .milliseconds(10)) }
    assertEqual(lib.items.map(\.name), ["still.CR3"])
    check(!lib.setFolder(source, month: octoberMonth))
    assertEqual(lib.folder?.path, october.path)
    lib.load(nil, source)
    while lib.busy { try await Task.sleep(for: .milliseconds(10)) }
    assertEqual(lib.monthScope, octoberMonth)
    assertEqual(lib.items.map(\.name), ["still.CR3"])
    lib.setIncludeGoProPreviews(true)
    while lib.busy { try await Task.sleep(for: .milliseconds(10)) }
    assertEqual(Set(lib.items.map(\.name)), Set(["GL010265.LRV", "still.CR3"]))
    check(lib.setFolder(november))
    while lib.busy { try await Task.sleep(for: .milliseconds(10)) }
    check(lib.monthScope == nil)
    let review = Review(
      lib.items, filter: .fresh, group: .photos, search: "", selection: [], brand: .goPro)
    assertEqual(review.fresh.map(\.name), ["GOPR1234.JPG"])
    check(try fm.contentsOfDirectory(atPath: october.path).isEmpty)
  }
}
