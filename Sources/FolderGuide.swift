import SwiftUI

struct FolderGuide: View {
  @EnvironmentObject var lib: Library
  @Environment(\.dismiss) var dismiss
  @LocalState var configure = false
  @LocalState private var error: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Choose where to import").font(.title2.bold())
        Spacer()
        Button(configure ? "Back" : "Folder Settings") { configure.toggle() }
      }
      if configure {
        settings
      } else {
        months
        Divider()
        HStack {
          Button("Choose Trip Folder…") {
            let previous = lib.message
            if lib.chooseTripFolder() {
              dismiss()
            } else if lib.message != previous {
              error = lib.message
            }
          }
          Text("Choose one folder for all dates in this trip.").foregroundStyle(.secondary)
        }
      }
      if let error { Text(error).foregroundStyle(.red).font(.callout) }
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(22).frame(width: 570)
  }

  var months: some View {
    let counts = Dictionary(grouping: lib.organizationCatalog.compactMap(\.captureMonth)) { $0 }
    let undated = lib.organizationCatalog.count - counts.values.reduce(0) { $0 + $1.count }
    return VStack(alignment: .leading, spacing: 8) {
      Text("By month").font(.headline)
      Text(lib.archiveLayout.root.path).font(.caption).foregroundStyle(.secondary)
        .lineLimit(1).truncationMode(.middle)
      if counts.isEmpty {
        Text("Connect a camera or open a folder with dated files to see suggestions.")
          .foregroundStyle(.secondary)
      } else {
        Text("Choose a month to import only its files. Repeat for any other month.")
          .font(.caption).foregroundStyle(.secondary)
        ScrollView {
          VStack(spacing: 12) {
            ForEach(counts.keys.sorted(by: >), id: \.self) { month in
              monthRow(month, count: counts[month]?.count ?? 0)
            }
          }.padding(.vertical, 4)
        }.frame(maxHeight: 230)
      }
      if undated > 0 {
        Text("\(undated) without a capture or creation date. Choose a folder for those files.")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  func monthRow(_ month: CaptureMonth, count: Int) -> some View {
    let matches = lib.archiveLayout.suggestions(for: month)
    let year = lib.archiveLayout.yearFolder(for: month)
    return VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(month.title).font(.headline)
        Text("\(count) files").foregroundStyle(.secondary)
        Spacer()
        if matches.count == 1, let suggestion = matches.first {
          Button("Use \(suggestion.lastPathComponent)") {
            use(suggestion, for: month)
          }
        } else {
          Button("Choose Folder…") {
            let start = fm.fileExists(atPath: year.path) ? year : lib.archiveLayout.root
            guard
              let url = lib.pickDirectory(
                prompt: "Use Folder for \(month.title)", startingAt: start, allowCreate: true)
            else { return }
            use(url, for: month)
          }
        }
      }
      if let match = matches.first, matches.count == 1 {
        Text(match.path).lineLimit(1).truncationMode(.middle)
          .help(match.path).font(.caption).foregroundStyle(.secondary)
      } else {
        Text(
          matches.isEmpty
            ? "No matching folder in \(year.path)"
            : "Several folders match. Choose the one you use."
        )
        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func use(_ folder: URL, for month: CaptureMonth) {
    if lib.setFolder(folder, month: month) { dismiss() } else { error = lib.message }
  }

  var settings: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading) {
          Text("Dated media root").font(.headline)
          Text(lib.archiveLayout.root.path).foregroundStyle(.secondary).lineLimit(1).truncationMode(
            .middle)
        }
        Spacer()
        Button("Choose Root…") {
          lib.archiveRoot =
            lib.pickDirectory(prompt: "Use Archive Root", startingAt: lib.archiveLayout.root)?.path
            ?? lib.archiveRoot
        }
      }
      Toggle("Use a year folder above each month", isOn: $lib.yearFolders)
      Picker("Month folder names", selection: $lib.monthNaming) {
        ForEach(MonthNaming.allCases, id: \.self) { Text($0.rawValue) }
      }
      Divider()
      HStack {
        VStack(alignment: .leading) {
          Text("Trips folder").font(.headline)
          Text(lib.tripRoot ?? "Start from the dated media root").foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
        }
        Spacer()
        Button("Choose Trips Root…") {
          let current = lib.tripRoot.map { URL(fileURLWithPath: $0) } ?? lib.archiveLayout.root
          lib.tripRoot =
            lib.pickDirectory(prompt: "Use Trips Root", startingAt: current)?.path ?? lib.tripRoot
        }
        if lib.tripRoot != nil { Button("Clear") { lib.tripRoot = nil } }
      }
    }
  }
}
