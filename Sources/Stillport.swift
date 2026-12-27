import ImageCaptureCore
import SwiftUI

// Use the property wrapper directly on Command Line Tools without SwiftUIMacros.
typealias LocalState<Value> = SwiftUI.State<Value>

@main struct Stillport: App {
  @StateObject var library = Library()
  var body: some Scene {
    Window("Stillport", id: "import") {
      Dashboard().environmentObject(library)
        .frame(minWidth: 940, minHeight: 610)
        .onAppear {
          library.start()
          NSApp.activate(ignoringOtherApps: true)
        }
        .onReceive(
          NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
        ) { _ in library.mounts() }
        .onReceive(
          NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
        ) { _ in library.mounts() }
    }.defaultSize(width: 1180, height: 800)
  }
}

extension Status {
  var color: Color {
    switch self {
    case .fresh: .blue
    case .probable: .orange
    case .imported, .duplicate: .green
    case .failed, .conflict: .red
    case .unchecked: .secondary
    }
  }
  var title: String {
    switch self {
    case .fresh: "Missing here"
    case .duplicate: "Verified duplicate"
    case .probable: "Needs verification"
    case .imported: "Imported"
    default: rawValue
    }
  }
  var icon: String {
    switch self {
    case .fresh: "arrow.down.circle.fill"
    case .duplicate, .imported: "checkmark.seal.fill"
    case .probable: "questionmark.circle.fill"
    case .conflict: "exclamationmark.triangle.fill"
    case .failed: "xmark.octagon.fill"
    case .unchecked: "circle.dashed"
    }
  }
}

struct PreviewTile: View {
  let item: Media
  let large: Bool
  @LocalState private var photo: NSImage?
  @EnvironmentObject var library: Library
  var body: some View {
    ZStack {
      Color.secondary.opacity(0.09)
      if let photo {
        Image(nsImage: photo).resizable().scaledToFit()
      } else {
        Image(systemName: item.group.icon).foregroundStyle(
          .secondary)
      }
    }.frame(width: large ? nil : 68, height: large ? 150 : 48)
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .task(id: library.busy) {
        guard photo == nil, !library.busy, !Task.isCancelled else { return }
        try? await Task.sleep(for: .milliseconds(100))
        if !Task.isCancelled, let data = await item.preview() { photo = NSImage(data: data) }
      }
  }
}

struct Dashboard: View {
  @EnvironmentObject var lib: Library
  @AppStorage("grid") var grid = false
  @LocalState var search = ""
  @LocalState private var brand: CameraBrand?
  @LocalState private var showFolderGuide = false
  @LocalState private var openFolderSettings = false
  @LocalState private var importedOnly = false
  @LocalState private var showRemoval = false
  @LocalState var group: MediaGroup?
  @LocalState var anchor: UUID?
  var hasSource: Bool { lib.card != nil || lib.camera != nil || !lib.items.isEmpty }
  var checked: Bool { lib.folder != nil && lib.items.contains { $0.status != .unchecked } }

  var body: some View {
    let review = Review(
      importedOnly ? lib.items.filter { !$0.knownCopies.isEmpty } : lib.items, filter: lib.filter,
      group: group, search: search, selection: lib.selected,
      brand: brand)
    HStack(spacing: 0) {
      if hasSource || !lib.cameras.isEmpty || !lib.volumes.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          ScrollView { sidebar }
          Divider()
          Button {
            lib.record("Opened history")
            NSWorkspace.shared.open(History.url)
          } label: {
            Label("History & Errors", systemImage: "clock.arrow.circlepath")
          }.buttonStyle(.plain).padding(16)
        }.frame(width: 216).background(.regularMaterial)
        Divider()
      }
      VStack(spacing: 0) {
        if lib.pendingLaunch != nil || lib.launchNotice != nil {
          HStack(spacing: 10) {
            Image(systemName: lib.pendingLaunch == nil ? "checkmark.circle.fill" : "camera")
              .foregroundStyle(Color.accentColor)
            Text(
              lib.launchNotice
                ?? "Keep Stillport open and connect \(lib.pendingLaunch ?? "your camera") once to finish automatic opening."
            )
            Spacer()
            if lib.pendingLaunch != nil {
              Button("Cancel Setup") { lib.cancelLaunchRequest() }
            } else {
              Button("Dismiss") { lib.launchNotice = nil }
            }
          }.padding(14).background(Color.accentColor.opacity(0.08))
          Divider()
        }
        if hasSource || lib.folder != nil {
          destination
          if checked { folderSummary }
          Divider()
        }
        if !lib.items.isEmpty {
          toolbar(review)
          Divider()
          content(review)
        } else {
          welcome
        }
        if lib.busy || (lib.folder != nil && !lib.items.isEmpty) || !lib.selected.isEmpty
          || !lib.logError.isEmpty || lib.message.contains("source files removed")
        {
          Divider()
          footer(review)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
    .sheet(isPresented: $showFolderGuide) {
      FolderGuide(configure: openFolderSettings).environmentObject(lib)
    }
    .sheet(isPresented: $showRemoval) { removalReview(review) }
    .onChange(of: importedOnly) { clearSelection() }
    .onChange(of: brand) { clearSelection() }
    .onChange(of: lib.monthScope) { clearFilters() }
    .onChange(of: lib.source) { clearFilters() }
    .onChange(of: lib.folder) { old, _ in if old != nil { clearFilters() } }
    .onChange(of: lib.tree) { clearFilters() }
    .onChange(of: search) { clearSelection() }
    .onChange(of: group) { clearSelection() }
    .onChange(of: lib.filter) { clearSelection() }
  }
  func clearSelection() {
    lib.selected = []
    anchor = nil
  }
  func clearFilters() {
    brand = nil
    importedOnly = false
    clearSidebarFilters()
  }
  func clearSidebarFilters() {
    search = ""
    group = nil
    lib.filter = nil
    clearSelection()
  }

  var sidebar: some View {
    let cameraItems = lib.items.filter { brand == nil || $0.brand == brand }
    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("Source").font(.headline).foregroundStyle(.secondary)
        Spacer()
        if hasSource {
          Button {
            lib.load(lib.camera, lib.card)
          } label: {
            Image(systemName: "arrow.clockwise")
          }.buttonStyle(.plain).disabled(lib.busy).help("Refresh source")
        }
      }
      Menu {
        ForEach(lib.cameras, id: \.self) { c in Button(c.name ?? "Camera") { lib.load(c, nil) } }
        ForEach(lib.volumes, id: \.self) { v in Button(v.lastPathComponent) { lib.load(nil, v) } }
        Divider()
        Button("Choose Card or Folder…") { lib.choose(false) }
        if hasSource { Button("Refresh Source") { lib.load(lib.camera, lib.card) } }
      } label: {
        Text(hasSource ? lib.source : "Choose source")
          .lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle)
      }.frame(maxWidth: .infinity).disabled(lib.busy).help(lib.card?.path ?? lib.engine)
      if lib.engine.contains("failed") {
        Text("Using the system reader. Some folders may be unavailable.").font(.caption)
          .foregroundStyle(.orange).help(lib.engine)
      }
      if !lib.items.isEmpty {
        Divider().padding(.vertical, 10)
        Text(checked ? "In this destination" : "Source files").font(.headline).foregroundStyle(
          .secondary)
        let counts = Dictionary(grouping: cameraItems, by: \.status)
        sideRow(
          "All files", icon: "square.stack", count: cameraItems.count, tint: .primary,
          on: !importedOnly && lib.filter == nil && group == nil && search.isEmpty
        ) {
          importedOnly = false
          clearSidebarFilters()
        }
        sideRow(
          "Imported Anywhere", icon: "externaldrive.badge.checkmark",
          count: cameraItems.filter { !$0.knownCopies.isEmpty }.count,
          tint: .green, on: importedOnly
        ) {
          clearSidebarFilters()
          importedOnly = true
        }
        if checked {
          ForEach([Status.fresh, .probable, .duplicate, .imported, .conflict, .failed], id: \.self)
          { state in
            let title =
              state == .duplicate
              ? "Verified duplicates" : state == .conflict ? "Conflicts" : state.title
            sideRow(
              title, icon: state.icon, count: counts[state]?.count ?? 0, tint: state.color,
              on: lib.filter == state
            ) {
              clearSidebarFilters()
              lib.filter = state
            }
          }
        }
        Divider().padding(.vertical, 8)
        Text("File types").font(.headline).foregroundStyle(.secondary)
        let groups = Dictionary(grouping: cameraItems, by: \.group)
        ForEach(MediaGroup.allCases, id: \.self) { kind in
          if let matches = groups[kind] {
            sideRow(
              kind.rawValue, icon: kind.icon, count: matches.count, tint: .secondary,
              on: group == kind
            ) {
              clearSidebarFilters()
              group = kind
            }
          }
        }
        if !lib.tree && lib.otherFileCount > 0 {
          Button("Include \(lib.otherFileCount) other files and preserve folders") {
            lib.setTree(true)
          }
          .buttonStyle(.link).font(.callout).help(
            "Preserve folder structure and include all sidecars and other files"
          ).disabled(lib.busy)
        }
      }
    }.padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  func sideRow(
    _ label: String, icon: String, count: Int, tint: Color, on: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 7) {
        Image(systemName: icon).frame(width: 17).foregroundStyle(tint)
        Text(label).font(.system(size: 12.5, weight: on ? .semibold : .regular)).lineLimit(1)
          .minimumScaleFactor(0.85)
        Spacer(minLength: 2)
        Text(String(count)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
      }.padding(.horizontal, 7).frame(height: 29)
        .background(
          on ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(lib.busy)
  }
  var folderSummary: some View {
    let summary = DestinationSummary(lib.items)
    return HStack(spacing: 16) {
      Label(
        summary.complete
          ? "All \(summary.total) files verified here"
          : "\(summary.verified) of \(summary.total) verified here",
        systemImage: "checkmark.seal.fill"
      )
      .foregroundStyle(summary.verified > 0 ? Color.green : Color.secondary)
      if summary.missing > 0 {
        Label("\(summary.missing) missing", systemImage: Status.fresh.icon).foregroundStyle(.blue)
      }
      if summary.unverified > 0 {
        Label("\(summary.unverified) present, unverified", systemImage: Status.probable.icon)
          .foregroundStyle(.orange)
      }
      if summary.issues > 0 {
        Label("\(summary.issues) need attention", systemImage: Status.conflict.icon)
          .foregroundStyle(.red)
      }
    }.font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
      .padding(.horizontal, 20).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
  }
  var destination: some View {
    HStack(spacing: 12) {
      Image(systemName: "folder.fill").font(.system(size: 30)).foregroundStyle(Color.accentColor)
      destinationDetails
      destinationButtons
      destinationMenu
    }.disabled(lib.busy).padding(.horizontal, 20).padding(.vertical, 15)
  }

  var destinationDetails: some View {
    let base = lib.restored ? "Last destination for this camera" : "Import to"
    let scope = lib.monthScope.map { " · " + $0.title + " only" } ?? ""
    let layout = lib.tree ? " · Preserve folders" : ""
    let caption = base + scope + layout
    let fallback =
      lib.unavailableDestination == nil ? "Choose a destination" : "Last destination unavailable"
    let name = lib.folder?.lastPathComponent ?? fallback
    return VStack(alignment: .leading, spacing: 3) {
      Text(caption).foregroundStyle(.secondary)
        .font(.caption.weight(.medium))
      Text(name)
        .font(.title2.bold()).lineLimit(1).truncationMode(.middle)
      if let missing = lib.unavailableDestination {
        Text(missing).font(.callout).foregroundStyle(.orange).lineLimit(1).truncationMode(.middle)
          .help(missing)
      }
      if let folder = lib.folder {
        Text(folder.path).lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(
          .secondary
        ).help(folder.path).textSelection(.enabled)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder var destinationButtons: some View {
    Button("Month or Trip…") {
      openFolderSettings = false
      showFolderGuide = true
    }
    if lib.folder == nil {
      if lib.unavailableDestination != nil { Button("Retry") { lib.retryDestination() } }
      Button("Choose Folder…") { lib.choose(true) }.buttonStyle(.borderedProminent)
    } else {
      Button("Change…") { lib.choose(true) }.help("Choose a different destination")
      Button {
        lib.reset()
      } label: {
        Image(systemName: "arrow.clockwise")
      }.help("Rescan this destination")
    }
  }

  var destinationMenu: some View {
    Menu {
      if let folder = lib.folder {
        Button("Show Destination in Finder") { NSWorkspace.shared.open(folder) }
      }
      if !lib.recent.isEmpty {
        Menu("Recent Destinations") {
          ForEach(lib.recent, id: \.self) { path in
            Button(path) { lib.setFolder(URL(fileURLWithPath: path).resolvingSymlinksInPath()) }
          }
        }
      }
      Divider()
      Toggle(
        "Show GoPro preview files",
        isOn: Binding(
          get: { lib.includeGoProPreviews }, set: { lib.setIncludeGoProPreviews($0) }))
      Toggle(
        "Preserve folders and include sidecars",
        isOn: Binding(get: { lib.tree }, set: { lib.setTree($0) }))
    } label: {
      Image(systemName: "ellipsis.circle")
    }.menuStyle(.borderlessButton).fixedSize().help("Destination options")
  }

  var welcome: some View {
    VStack(spacing: 14) {
      if lib.busy {
        ProgressView()
      } else {
        Image(systemName: hasSource ? "photo.on.rectangle.angled" : "camera")
          .font(.system(size: 44, weight: .light)).foregroundStyle(Color.accentColor)
        Text(hasSource ? "No media found" : "Connect a camera").font(.title.bold())
        Text(
          hasSource
            ? lib.message
            : "Connect via USB or insert a memory card. You can also import from a folder."
        )
        .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 335)
        if !hasSource
          && lib.message != "Connect via USB and allow removable-volume access if prompted"
        {
          Text(lib.message).font(.callout).foregroundStyle(.secondary)
        }
        Button("Choose Card or Folder…") { lib.choose(false) }.controlSize(.large).buttonStyle(
          .borderedProminent
        ).tint(.blue)
        if hasSource && lib.hiddenPreviewCount > 0 {
          Button("Show GoPro Previews") { lib.setIncludeGoProPreviews(true) }
        }
        Button("Set Up Import Folders…") {
          openFolderSettings = true
          showFolderGuide = true
        }
        if !hasSource && lib.volumes.isEmpty && lib.cameras.isEmpty {
          Button("History & Errors") {
            lib.record("Opened history")
            NSWorkspace.shared.open(History.url)
          }.buttonStyle(.link).font(.callout)
        }
      }
    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  func toolbar(_ review: Review) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("Search name or format", text: $search).textFieldStyle(.plain)
          if !search.isEmpty {
            Button {
              search = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }.buttonStyle(.plain)
          }
        }.padding(6).background(
          Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7)
        )
        .frame(maxWidth: 230)
        Button("Select Visible") { lib.selected = Set(review.rows.map(\.id)) }.disabled(
          review.rows.isEmpty
        ).keyboardShortcut("a")
        Spacer()
        Menu {
          Picker("Sort by", selection: $lib.order) {
            ForEach(Order.allCases, id: \.self) { Text($0.rawValue) }
          }
          Divider()
          Button(lib.ascending ? "Sort Descending" : "Sort Ascending") { lib.ascending.toggle() }
        } label: {
          Label(lib.order.rawValue, systemImage: lib.ascending ? "arrow.up" : "arrow.down")
        }.fixedSize()
        Picker("View", selection: $grid) {
          Image(systemName: "list.bullet").tag(false).accessibilityLabel("List")
          Image(systemName: "square.grid.2x2").tag(true).accessibilityLabel("Grid")
        }.labelsHidden().pickerStyle(.segmented).frame(width: 76)
      }
      HStack {
        Picker("Camera type", selection: $brand) {
          Text("All Cameras").tag(nil as CameraBrand?)
          ForEach(CameraBrand.allCases, id: \.self) { type in
            Text(type.rawValue).tag(Optional(type))
              .disabled(!lib.items.contains { $0.brand == type })
          }
        }.pickerStyle(.segmented).fixedSize()
        Spacer()
        if lib.hiddenPreviewCount > 0 {
          Button("\(lib.hiddenPreviewCount) GoPro previews hidden") {
            lib.setIncludeGoProPreviews(true)
          }
          .buttonStyle(.link).help("Show low-resolution LRV and thumbnail THM files")
        } else if lib.includeGoProPreviews && lib.all.contains(where: \.isGoProPreview) {
          Button("Hide GoPro previews") { lib.setIncludeGoProPreviews(false) }.buttonStyle(.link)
        }
      }
    }.padding(.horizontal, 20).padding(.vertical, 10).disabled(lib.busy)
  }
  @ViewBuilder func content(_ review: Review) -> some View {
    let rows = review.rows.sorted { left, right in
      let (a, b) = lib.ascending ? (left, right) : (right, left)
      switch lib.order {
      case .date where left.date != right.date:
        guard let first = a.date, let second = b.date else { return left.date != nil }
        return first < second
      case .modified where left.modified != right.modified:
        guard let first = a.modified, let second = b.modified else { return left.modified != nil }
        return first < second
      case .size where a.size != b.size: return a.size < b.size
      case .kind where a.group != b.group: return a.group.rawValue < b.group.rawValue
      case .kind where a.kind != b.kind: return a.kind < b.kind
      default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
      }
    }
    if rows.isEmpty {
      VStack(spacing: 12) {
        Text("No matching files").font(.title3.bold())
        Button("Show All Files") { clearFilters() }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView {
        LazyVGrid(
          columns: [grid ? GridItem(.adaptive(minimum: 210), spacing: 14) : GridItem(.flexible())],
          spacing: grid ? 14 : 0
        ) {
          ForEach(rows) { item in
            cell(item).onTapGesture {
              guard !lib.busy else { return }
              if NSEvent.modifierFlags.contains(.shift), let anchor,
                let a = rows.firstIndex(where: { $0.id == anchor }),
                let b = rows.firstIndex(where: { $0.id == item.id })
              {
                lib.selected.formUnion(rows[min(a, b)...max(a, b)].map(\.id))
              } else {
                if !lib.selected.insert(item.id).inserted { lib.selected.remove(item.id) }
                anchor = item.id
              }
            }
          }
        }.padding(.horizontal, 14).padding(.vertical, 8)
      }
    }
  }
  func cell(_ item: Media) -> some View {
    let selected = lib.selected.contains(item.id)
    let shownDate = lib.order == .modified ? item.modified : item.date
    let relative = lib.tree ? item.path.joined(separator: "/") : item.name
    let full = lib.folder?.appendingPathComponent(relative).path
    let layout =
      grid
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
      : AnyLayout(HStackLayout(spacing: 12))
    return layout {
      ZStack(alignment: .topLeading) {
        PreviewTile(item: item, large: grid).id(item.id)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.body.bold()).foregroundStyle(selected ? Color.accentColor : .gray)
          .background(.white, in: Circle()).padding(4)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        HStack(spacing: 6) {
          Text(item.format).fontWeight(.semibold).help(item.formatHelp)
          Text(bytes(item.size)).monospacedDigit()
          if grid {
            Spacer(minLength: 0)
            Text(shownDate?.formatted(date: .abbreviated, time: .omitted) ?? "")
          }
        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
        if !grid && [.failed, .conflict].contains(item.status) {
          Text(item.detail.isEmpty ? "A different file uses this name." : item.detail)
            .font(.caption).foregroundStyle(.red).lineLimit(2)
        } else if let copy = item.knownCopies.first, item.status != .imported,
          item.status != .duplicate
        {
          Label(
            "Verified in " + copy.url.deletingLastPathComponent().lastPathComponent,
            systemImage: "externaldrive.badge.checkmark"
          )
          .font(.caption).foregroundStyle(.green).lineLimit(1)
          .help(copy.url.path)
        } else if lib.tree && item.path.count > 1 {
          Text(item.path.dropLast().joined(separator: "/")).font(.caption).foregroundStyle(
            .secondary
          ).lineLimit(1).truncationMode(.middle)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      if !grid {
        Text(shownDate?.formatted(date: .abbreviated, time: .shortened) ?? "Date unknown")
          .font(.callout).foregroundStyle(.secondary).frame(width: 162, alignment: .leading)
      }
      if item.status != .unchecked {
        Label(
          item.priorCheck == nil ? item.status.title : "Verified earlier",
          systemImage: item.priorCheck == nil ? item.status.icon : "clock.badge.checkmark"
        ).font(.callout.weight(.medium))
          .foregroundStyle(item.status.color).lineLimit(1).minimumScaleFactor(0.9)
          .padding(.horizontal, 9).padding(.vertical, 5)
          .background(item.status.color.opacity(0.09), in: Capsule()).frame(
            width: grid ? nil : 167, alignment: .leading)
      }
    }.padding(9)
      .background(
        selected ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(grid ? 0.06 : 0),
        in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay(alignment: .bottom) { if !grid && !selected { Divider().padding(.leading, 89) } }
      .contentShape(Rectangle())
      .help(
        [
          item.path.joined(separator: "/"), item.formatHelp, full.map { "→ " + $0 } ?? "",
          item.detail,
        ].filter { !$0.isEmpty }.joined(separator: "\n")
      )
      .contextMenu {
        Text(item.formatHelp)
        ForEach(item.knownCopies, id: \.url) { copy in
          Button("Show Copy in " + copy.url.deletingLastPathComponent().lastPathComponent) {
            NSWorkspace.shared.activateFileViewerSelecting([copy.url])
          }
        }
        if let full {
          Text(full)
          Button("Copy Destination Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(full, forType: .string)
          }
          if item.priorCheck != nil {
            Button("Verify Again") { lib.run([item], verifyOnly: true) }.disabled(lib.busy)
          }
          if [.duplicate, .probable, .imported].contains(item.status) {
            Button("Reveal in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)])
            }
          }
        }
      }
  }

  func removalReview(_ review: Review) -> some View {
    let selection = review.rows.filter { lib.selected.contains($0.id) }
    let candidates = selection.filter { $0.removeSource != nil && !$0.knownCopies.isEmpty }
    return VStack(alignment: .leading, spacing: 14) {
      Text("Review Source Removal").font(.title2.bold())
      Text(
        lib.camera != nil
          ? "This permanently deletes the listed originals from the camera after a fresh checksum comparison."
          : "This moves the listed originals to Trash after a fresh checksum comparison.")
      if candidates.count < selection.count {
        Text(
          "\(selection.count - candidates.count) selected files will be kept. They have no reachable verified copy or their source does not support removal."
        )
        .foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(candidates) { item in
            VStack(alignment: .leading) {
              Text(item.name).fontWeight(.medium)
              Text(item.knownCopies.first?.url.path ?? "").font(.caption)
                .foregroundStyle(.secondary).textSelection(.enabled)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 160)
      HStack {
        Spacer()
        Button("Cancel") { showRemoval = false }.keyboardShortcut(.cancelAction)
        Button(
          lib.camera != nil
            ? "Delete \(candidates.count) from Camera" : "Move \(candidates.count) to Trash",
          role: .destructive
        ) {
          showRemoval = false
          lib.removeVerified(Set(candidates.map(\.id)))
        }.disabled(candidates.isEmpty || lib.busy)
      }
    }.padding(22).frame(width: 570)
  }

  func footer(_ r: Review) -> some View {
    let hasSelection = !lib.selected.isEmpty
    let batch = hasSelection ? r.selected : r.fresh
    let checking =
      !batch.isEmpty
      && batch.allSatisfy { [Status.probable, .duplicate, .imported].contains($0.status) }
    let primary =
      hasSelection ? (checking ? "Verify Selected" : "Import Selected") : "Import New Files"
    return VStack(alignment: .leading, spacing: 9) {
      if lib.busy {
        HStack {
          Text(lib.message).lineLimit(2).truncationMode(.middle)
          Spacer()
          Button("Stop") { lib.job?.cancel() }
        }
        if lib.fraction > 0 {
          ProgressView(value: lib.fraction)
        } else {
          ProgressView().progressViewStyle(.linear)
        }
      } else {
        if !lib.logError.isEmpty { Text(lib.logError).foregroundStyle(.red) }
        if (checked || lib.message.contains("source files removed"))
          && lib.message != "Folder checked"
        {
          Text(lib.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
        HStack {
          if hasSelection {
            VStack(alignment: .leading) {
              Text("\(lib.selected.count) selected").fontWeight(.medium)
              if lib.selected.count > r.selected.count && checked {
                Text("\(lib.selected.count-r.selected.count) blocked").font(.caption)
                  .foregroundStyle(.red)
              }
            }
            Button("Clear") { clearSelection() }.buttonStyle(.link)
          } else if !checked {
            Text(lib.message).foregroundStyle(.secondary).lineLimit(2)
          } else {
            VStack(alignment: .leading, spacing: 2) {
              Text("Showing \(r.rows.count) of \(lib.items.count) files").fontWeight(.medium)
              Text(
                lib.tree
                  ? "Preserving source folders"
                  : "Saving directly in \(lib.folder?.lastPathComponent ?? "folder")"
              )
              .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
          }
          Spacer()
          if hasSelection
            && r.rows.contains(where: {
              lib.selected.contains($0.id) && $0.removeSource != nil && !$0.knownCopies.isEmpty
            })
          {
            Button("Review Source Removal…") { showRemoval = true }
          }
          if checked {
            if !hasSelection && !r.probable.isEmpty {
              Button("Verify Matches (\(r.probable.count))") {
                lib.run(r.probable, verifyOnly: true)
              }
              .help("Compare file contents without copying anything")
            }
            if !batch.isEmpty {
              Text(bytes(batch.reduce(0) { $0 + $1.size })).foregroundStyle(.secondary).font(
                .callout)
              Button("\(primary) (\(batch.count))") { lib.run(batch, verifyOnly: checking) }
                .controlSize(.large).buttonStyle(.borderedProminent)
            } else if hasSelection {
              Text("Resolve conflicts before importing").foregroundStyle(.secondary)
            }
            Menu {
              if !r.remembered.isEmpty {
                Button("Recheck Saved Matches (\(r.remembered.count))") {
                  lib.run(r.remembered, verifyOnly: true)
                }
                Divider()
              }
              Button("Import Selected (\(r.selected.count))") { lib.run(r.selected) }.disabled(
                r.selected.isEmpty)
              Button("Import New Files (\(r.fresh.count))") { lib.run(r.fresh) }.disabled(
                r.fresh.isEmpty)
              Divider()
              Button(
                r.rows.count == lib.items.count
                  ? "Import All (\(r.bulk.count))" : "Import All Visible (\(r.bulk.count))"
              ) { lib.run(r.bulk) }.disabled(r.bulk.isEmpty)
            } label: {
              Image(systemName: "ellipsis.circle")
            }.menuStyle(.borderlessButton).fixedSize().help(
              "Other import options for visible files")
          }
        }
      }
    }.padding(.horizontal, 20).padding(.vertical, 13).frame(
      maxWidth: .infinity, alignment: .leading)
  }
}
