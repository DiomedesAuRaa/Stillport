import Foundation

extension TransferTests {
  func testFormats() async throws {
    let source = root.appendingPathComponent("source")
    let output = root.appendingPathComponent("output")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    let filenames = [
      "IMG_0001.JPG", "IMG_0001.CR3", "IMG_0002.HIF", "IMG_0002.cr3", "MAIN.CRM", "MAIN_Proxy.MP4",
      "STANDARD.mp4", "STANDARD.XML", "movies.MXF", "clip.MOV", "photo.heif",
    ]
    for name in filenames + ["unrelated.XML"] {
      try Data(name.utf8).write(to: source.appendingPathComponent(name))
    }
    let items = try cardFiles(source)
    let normal = items.catalog(preserveFolders: false)
    assertEqual(Set(normal.map(\.name)), Set(filenames))
    assertEqual(items.catalog(preserveFolders: true).count, 12)
    assertEqual(normal.filter { $0.group == .photos }.count, 5)
    assertEqual(normal.filter { $0.group == .proxies }.map(\.name), ["MAIN_Proxy.MP4"])
    assertEqual(normal.filter { $0.group == .movies }.count, 4)
    assertEqual(normal.filter { $0.group == .metadata }.map(\.name), ["STANDARD.XML"])
    for item in normal {
      let target = try item.target(output, tree: false)
      let result = try await engine.run(item, to: target)
      assertEqual(result.0, .imported)
      assertEqual(try Data(contentsOf: target), Data(item.name.utf8))
    }
  }

  func testScope() {
    let items = [
      ("photo.CR3", Status.fresh), ("still.HIF", .probable), ("movie.CRM", .fresh),
      ("movie_Proxy.MP4", .fresh), ("clip.mp4", .conflict),
    ].map {
      Media(path: [$0.0], size: 10, date: nil, read: media().read, status: $0.1)
    }
    let selected = Set(items.map(\.id))
    let videos = Review(items, filter: nil, group: .movies, search: "", selection: selected)
    assertEqual(videos.rows.count, 2)
    assertEqual(videos.selected.map(\.name), ["movie.CRM"])
    assertEqual(videos.eligible.map(\.name), ["movie.CRM"])
    assertEqual(videos.fresh.map(\.name), ["movie.CRM"])
    let photos = Review(items, filter: nil, group: .photos, search: "HEIF", selection: selected)
    assertEqual(photos.probable.map(\.name), ["still.HIF"])
    check(photos.fresh.isEmpty)
    let raw = Review(items, filter: .fresh, group: nil, search: "raw", selection: [])
    assertEqual(raw.fresh.map(\.name), ["photo.CR3", "movie.CRM"])
  }
}

extension TransferTests {
  func testDestinationSummary() {
    var files = [media(), media(), media(), media()]
    files[0].status = .duplicate
    files[1].status = .imported
    files[2].status = .fresh
    files[3].status = .probable
    let filtered = Review(files, filter: .duplicate, group: nil, search: "", selection: [])
    assertEqual(filtered.rows.count, 1)
    let summary = DestinationSummary(files)
    check(!summary.complete)
    assertEqual(summary.verified, 2)
    assertEqual(summary.missing, 1)
    assertEqual(summary.unverified, 1)
    files[2].status = .imported
    files[3].status = .duplicate
    check(DestinationSummary(files).complete)
    check(!DestinationSummary([]).complete)
  }
}
