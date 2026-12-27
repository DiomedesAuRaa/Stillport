import Foundation

@main struct Check {
  @MainActor static func main() async throws {
    let root = URL(fileURLWithPath: ".work/validation", isDirectory: true).standardizedFileURL
    let library = Library()
    library.load(nil, root)
    while library.busy { try await Task.sleep(for: .milliseconds(50)) }
    print(library.items.count, library.message)
    precondition(library.items.count == 3)
    let dest = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dest) }
    library.folder = dest
    library.tree = true
    library.reset()
    while library.busy { try await Task.sleep(for: .milliseconds(50)) }
    precondition(library.items.allSatisfy { $0.status == .fresh })
    for file in library.items {
      let target = try file.target(dest, tree: true)
      let result = try await Transfer().run(file, to: target)
      print(file.kind, result)
      precondition(result.0 == .imported)
    }
    library.reset()
    while library.busy { try await Task.sleep(for: .milliseconds(50)) }
    precondition(library.items.allSatisfy { $0.status == .probable })
    library.tree = false
    library.reset()
    while library.busy { try await Task.sleep(for: .milliseconds(50)) }
    precondition(library.items.allSatisfy { $0.status == .fresh })
    print("PASS folder-specific scan")
  }
}
