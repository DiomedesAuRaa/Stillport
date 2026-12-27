import ImageCaptureCore
import SwiftUI

func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
enum Order: String, CaseIterable {
  case name = "Filename"
  case date = "Date taken / created"
  case modified = "Date modified"
  case size = "Size"
  case kind = "Type"
}

enum History {
  static let url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Stillport/History.log")
  static func write(_ line: String) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let fd = open(url.path, O_APPEND | O_CREAT | O_WRONLY | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Problem("Cannot open history") }
    let f = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? f.close() }
    let clean = line.components(separatedBy: .newlines).joined(separator: " ")
    try f.write(contentsOf: Data("\(Date().ISO8601Format())  \(clean)\n".utf8))
  }
}

@MainActor final class Library: ObservableObject {
  let browser = Browser()
  private let memory: VerificationStore?
  private let preferences: UserDefaults
  private var cameraKey: CameraKey?
  @Published var launchNotice: String?
  @Published private(set) var pendingLaunch: String?

  func cancelLaunchRequest() {
    preferences.removeObject(forKey: CameraLaunch.preference)
    pendingLaunch = nil
    launchNotice = nil
  }

  private func applyLaunchRequest(_ device: ICCameraDevice) {
    guard pendingLaunch != nil else { return }
    switch CameraLaunch(defaults: preferences).apply(to: device) {
    case .untouched: break
    case .pending:
      launchNotice = "macOS has not confirmed automatic opening yet. Keep the camera connected."
    case .configured:
      pendingLaunch = nil
      launchNotice = "Stillport is set to open when you connect \(device.name ?? "this camera")."
      NSApp.activate(ignoringOtherApps: true)
    }
  }
  @Published private(set) var unavailableDestination: String?
  @Published private(set) var restored = false
  init(
    preferences: UserDefaults = .standard,
    verificationURL: URL = History.url.deletingLastPathComponent().appendingPathComponent(
      "Verified.sqlite")
  ) {
    self.preferences = preferences
    archiveRoot = preferences.string(forKey: "archiveRoot")
    tripRoot = preferences.string(forKey: "tripRoot")
    yearFolders = preferences.object(forKey: "archiveYearFolders") as? Bool ?? true
    monthNaming =
      MonthNaming(rawValue: preferences.string(forKey: "archiveMonthNaming") ?? "") ?? .automatic
    includeGoProPreviews = preferences.bool(forKey: "includeGoProPreviews")
    if let request = CameraLaunch(defaults: preferences).request {
      pendingLaunch = request["name"] ?? "your camera"
    }
    recent = preferences.stringArray(forKey: "destinations") ?? []
    do { memory = try VerificationStore(url: verificationURL) } catch {
      memory = nil
      logError = "Verification history unavailable. Existing files will need comparison."
    }
  }
  @Published var cameras = [ICCameraDevice]()
  @Published var volumes = [URL]()
  @Published var source = "Connect a camera or choose a card"
  @Published var engine = ""
  @Published var folder: URL?
  @Published var items = [Media]()
  @Published var selected = Set<UUID>()
  @Published var message = "Connect via USB and allow removable-volume access if prompted"
  @Published var filter: Status?
  @Published var busy = false
  @Published var fraction = 0.0
  @Published var tree = false
  @Published private(set) var monthScope: CaptureMonth?
  @Published private(set) var includeGoProPreviews = false
  @Published var archiveRoot: String? {
    didSet { preferences.set(archiveRoot, forKey: "archiveRoot") }
  }
  @Published var tripRoot: String? { didSet { preferences.set(tripRoot, forKey: "tripRoot") } }
  @Published var yearFolders = true {
    didSet { preferences.set(yearFolders, forKey: "archiveYearFolders") }
  }
  @Published var monthNaming = MonthNaming.automatic {
    didSet { preferences.set(monthNaming.rawValue, forKey: "archiveMonthNaming") }
  }
  @Published var order = Order.name
  @Published var ascending = true
  @Published var recent = [String]()
  @Published var logError = ""
  var all = [Media]()
  var card: URL?
  var camera: ICCameraDevice?
  var job: Task<Void, Never>?
  var generation = UUID()
  var started = false

  func start() {
    guard !started else { return }
    started = true
    mounts()
    browser.message = { [weak self] text in
      Task { @MainActor in if self?.busy == false { self?.message = text } }
    }
    browser.connected = { [weak self] device in
      Task { @MainActor in self?.applyLaunchRequest(device) }
    }
    browser.change = { [weak self] device, ready in
      Task { @MainActor in
        guard let self else { return }
        self.cameras.removeAll { $0 === device }
        if ready {
          self.applyLaunchRequest(device)
          self.cameras.append(device)
          if self.camera == nil && self.card == nil && !self.busy { self.load(device, nil) }
        } else if self.camera === device {
          self.disconnect()
        }
      }
    }
    browser.start()
  }
  func disconnect() {
    generation = UUID()
    job?.cancel()
    busy = false
    if camera != nil || cameraKey != nil { clearCameraDestination() }
    monthScope = nil
    camera = nil
    card = nil
    items = []
    all = []
    selected = []
    engine = ""
    source = "Source disconnected"
    message = "Reconnect to scan again. Verified copies stay in place."
  }
  func mounts() {
    volumes =
      (fm.mountedVolumeURLs(
        includingResourceValuesForKeys: [
          .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey,
        ], options: .skipHiddenVolumes) ?? []).filter {
        let v = try? $0.resourceValues(forKeys: [
          .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey,
        ])
        return v?.volumeIsLocal == true
          && (v?.volumeIsRemovable == true || v?.volumeIsInternal == false)
      }
    if let card, !fm.fileExists(atPath: card.path) { disconnect() }
    if let folder, !fm.fileExists(atPath: folder.path) {
      generation = UUID()
      busy = false
      job?.cancel()
      self.folder = nil
      restored = false
      unavailableDestination =
        monthScope == nil
        ? cameraKey.flatMap {
          SavedDestination.read(for: $0, in: preferences)?.path
        } : nil
      monthScope = nil
      reset()
      message = "Destination disconnected. Choose a mounted folder."
    }
    if unavailableDestination != nil && !busy && cameraKey != nil { retryDestination() }
    if camera == nil && card == nil && !busy,
      let volume = volumes.first(where: {
        volume in
        ["DCIM", "XFVC", "CRM"].contains { folderName in
          fm.fileExists(atPath: volume.appendingPathComponent(folderName).path)
        }
      })
    {
      load(nil, volume)
    }
  }
  func begin(_ text: String) -> UUID {
    job?.cancel()
    generation = UUID()
    busy = true
    fraction = 0
    message = text
    return generation
  }
  func finish(_ token: UUID, _ text: String) {
    guard generation == token else { return }
    busy = false
    message = text
  }
  func record(_ line: String) {
    do { try History.write(line) } catch {
      logError = "History unavailable • \(error.localizedDescription)"
    }
  }
  func load(_ device: ICCameraDevice?, _ url: URL?) {
    guard device != nil || url != nil else { return }
    let refresh = device.map { camera === $0 } ?? (url != nil && url == card)
    if !refresh && (camera != nil || device != nil || cameraKey != nil || monthScope != nil) {
      clearCameraDestination()
    }
    if !refresh { monthScope = nil }
    camera = device
    card = url
    source = device?.name ?? url?.lastPathComponent ?? "Camera"
    all = []
    items = []
    engine = ""
    selected = []
    filter = nil
    let token = begin("Reading \(source)…")
    job = Task {
      do {
        let result: ([Media], String)
        if let device {
          result = try await PTP(camera: device).load()
        } else if let url {
          let catalog = try await Task.detached { try cardFiles(url) }.value
          result = (await withVideoCaptureDates(catalog, under: url), "Card reader")
        } else {
          return
        }
        try Task.checkCancellation()
        guard token == generation else { return }
        all = result.0
        engine = result.1
        finish(token, "Choose a destination folder")
        if let device, !refresh || folder == nil {
          let key = CameraKey(
            vendor: Int(device.usbVendorID), product: Int(device.usbProductID),
            serial: device.serialNumberString, uuid: device.uuidString)
          activateCamera(key)
        } else {
          reset()
        }
      } catch {
        record("Catalog • \(error)")
        finish(token, "Couldn’t read source • \(error.localizedDescription)")
      }
    }
  }
  private func clearCameraDestination() {
    cameraKey = nil
    monthScope = nil
    folder = nil
    restored = false
    unavailableDestination = nil
    tree = false
  }

  // Called after the new camera catalog is complete, before showing review results.
  func activateCamera(_ key: CameraKey?) {
    clearCameraDestination()
    cameraKey = key
    retryDestination()
  }

  func retryDestination() {
    guard !busy else { return }
    guard let key = cameraKey, let saved = SavedDestination.read(for: key, in: preferences) else {
      reset()
      return
    }
    let token = begin("Checking last destination…")
    job = Task {
      let url = await Task.detached { saved.resolve() }.value
      guard generation == token else { return }
      if Task.isCancelled {
        finish(token, "Stopped")
        reset()
        return
      }
      folder = url
      tree = saved.tree
      unavailableDestination = url == nil ? saved.path : nil
      restored = url != nil
      finish(token, "")
      reset()
    }
  }

  func setTree(_ value: Bool) {
    guard !busy else { return }
    tree = value
    if monthScope == nil, let cameraKey, let folder {
      SavedDestination(folder: folder, tree: value)?.save(for: cameraKey, in: preferences)
    }
    reset()
  }

  var archiveLayout: ArchiveLayout {
    let root =
      archiveRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
      ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    return ArchiveLayout(root: root, yearFolders: yearFolders, naming: monthNaming)
  }

  var importableCatalog: [Media] {
    all.catalog(preserveFolders: tree).filter { includeGoProPreviews || !$0.isGoProPreview }
  }

  var otherFileCount: Int {
    let visible = all.filter { includeGoProPreviews || !$0.isGoProPreview }
    return max(0, visible.count - importableCatalog.count)
  }

  var organizationCatalog: [Media] {
    importableCatalog.filter { ![MediaGroup.metadata, .other].contains($0.group) }
  }

  var hiddenPreviewCount: Int { includeGoProPreviews ? 0 : all.filter(\.isGoProPreview).count }

  func setIncludeGoProPreviews(_ enabled: Bool) {
    includeGoProPreviews = enabled
    preferences.set(enabled, forKey: "includeGoProPreviews")
    reset()
  }

  func pickDirectory(prompt: String, startingAt: URL? = nil, allowCreate: Bool = false) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = allowCreate
    panel.prompt = prompt
    panel.directoryURL = startingAt
    guard panel.runModal() == .OK else { return nil }
    return panel.url?.resolvingSymlinksInPath()
  }

  func chooseTripFolder() -> Bool {
    let start = tripRoot.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? archiveLayout.root
    guard let url = pickDirectory(prompt: "Use Trip Folder", startingAt: start, allowCreate: true)
    else { return false }
    return setFolder(url)
  }

  func choose(_ destination: Bool) {
    guard
      let url = pickDirectory(
        prompt: destination ? "Use Destination" : "Read Folder", allowCreate: destination)
    else { return }
    if destination { setFolder(url) } else { load(nil, url) }
  }
  @discardableResult
  func setFolder(_ url: URL, month: CaptureMonth? = nil) -> Bool {
    guard allowsDestination(url) else {
      message = "Choose a destination separate from the source."
      return false
    }
    let firstChoice = folder == nil && month == nil
    guard let destination = SavedDestination(folder: url, tree: tree) else {
      message = "Destination unavailable. Mount the drive or select another folder."
      return false
    }
    monthScope = month
    folder = url
    restored = false
    unavailableDestination = nil
    recent = [url.path] + recent.filter { $0 != url.path }.prefix(7)
    preferences.set(recent, forKey: "destinations")
    if month == nil, let cameraKey { destination.save(for: cameraKey, in: preferences) }
    reset(keepSelection: firstChoice)
    return true
  }

  private func allowsDestination(_ folder: URL) -> Bool {
    guard let card else { return true }
    let source = card.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() + "/"
    let target = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() + "/"
    return !source.hasPrefix(target) && !target.hasPrefix(source)
  }

  func reset(keepSelection: Bool = false) {
    if !keepSelection { selected = [] }
    filter = nil
    items = importableCatalog.filter { monthScope == nil || $0.captureMonth == monthScope }
    if items.isEmpty {
      message =
        all.isEmpty
        ? "No files found. Try another card or folder."
        : hiddenPreviewCount == all.count
          ? "GoPro preview files are hidden."
          : monthScope != nil
            ? "No files for this month. Choose another month or a trip folder."
            : "Enable Preserve folders in destination options to see other files."
      return
    }
    let folder = self.folder
    if let folder, !allowsDestination(folder) {
      message = "Choose a destination separate from the source."
      return
    }
    let finishedMessage =
      folder != nil
      ? "Folder checked"
      : unavailableDestination != nil
        ? "Mount the drive or choose another folder."
        : "Choose a destination folder"
    let token = begin(folder.map { "Checking \($0.path)…" } ?? "Looking up verified copies…")
    let snapshot = items
    let memory = self.memory
    let preserve = tree
    job = Task {
      do {
        let scanned = try await Task.detached {
          if let folder, try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true {
            throw Problem("Destination unavailable")
          }
          var results = snapshot
          var paths = [String: [Int]]()
          for i in results.indices {
            if let memory {
              results[i].knownCopies = (try? memory.copies(of: results[i])) ?? []
            }
            guard let folder else { continue }
            do {
              let target = try results[i].target(folder, tree: preserve)
              results[i].status = try classify(results[i], target)
              if results[i].status == .probable, let memory,
                let key = VerificationKey(results[i], target: target),
                let saved = try? memory.lookup(key)
              {
                results[i].status = .duplicate
                results[i].priorCheck = saved
                if !results[i].knownCopies.contains(where: { $0.url.path == target.path }) {
                  results[i].knownCopies.append(KnownCopy(url: target, check: saved))
                  try? memory.locate(results[i], at: target)
                }
                results[i].detail =
                  "Verified " + saved.date.formatted() + " • SHA-256 " + saved.digest
              }
              paths[target.path.lowercased(), default: []].append(i)
            } catch {
              results[i].status = .failed
              results[i].detail = error.localizedDescription
            }
          }
          for indices in paths.values where indices.count > 1 {
            for i in indices {
              results[i].priorCheck = nil
              results[i].status = .conflict
              results[i].detail =
                "Multiple sources share this path. Preserve folders or choose separate destinations."
            }
          }
          return results
        }.value
        try Task.checkCancellation()
        guard generation == token else { return }
        items = scanned
        finish(token, finishedMessage)
      } catch { finish(token, error.localizedDescription) }
    }
  }
  func removeVerified(_ requested: Set<UUID>) {
    guard !busy else { return }
    let candidates = items.filter {
      requested.contains($0.id) && selected.contains($0.id) && $0.removeSource != nil
        && !$0.knownCopies.isEmpty
    }
    guard !candidates.isEmpty else { return }
    let token = begin("Checking copies before removing originals…")
    job = Task {
      var removed = Set<UUID>()
      var problem: String?
      for item in candidates {
        guard generation == token, !Task.isCancelled else { break }
        guard let operation = item.removeSource, let copy = item.knownCopies.first else { continue }
        message = "Checking both copies of \(item.name)…"
        do {
          try await operation.perform(for: item, matching: copy)
          removed.insert(item.id)
          record("Removed source original • \(item.name) • verified copy at \(copy.url.path)")
        } catch {
          problem = "\(item.name): \(error.localizedDescription)"
          record("Source removal stopped • \(problem ?? "")")
          break
        }
      }
      guard generation == token else { return }
      all.removeAll { removed.contains($0.id) }
      items.removeAll { removed.contains($0.id) }
      selected.subtract(removed)
      finish(
        token,
        "\(removed.count) source files removed." + (problem.map { " Stopped at " + $0 } ?? ""))
    }
  }

  func run(_ batch: [Media], verifyOnly: Bool = false) {
    guard let folder, !busy, !batch.isEmpty else { return }
    let token = begin("Preparing \(batch.count) files")
    let total = batch.reduce(0.0) { $0 + Double($1.size) }
    let preserve = tree
    selected = []
    filter = nil
    job = Task {
      var done = 0.0
      var copied = 0
      var same = 0
      var issues = 0
      let start = ProcessInfo.processInfo.systemUptime
      for (index, item) in batch.enumerated() {
        guard generation == token, !Task.isCancelled else { break }
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { continue }
        let before = done
        let label = "\(index+1)/\(batch.count) • \(item.name)"
        message = label
        let entry = "\(item.path.joined(separator:"/")) → \(folder.path)"
        let transfer = Transfer(
          progress: { n, stage in
            Task { @MainActor in
              guard self.generation == token, self.busy else { return }
              let current = before + Double(n)
              self.fraction = current / max(total, 1)
              let rate = current / max(0.01, ProcessInfo.processInfo.systemUptime - start)
              let seconds = Int(max(0, total - current) / max(rate, 1))
              self.message =
                "\(stage) \(label) • \(bytes(Int64(rate)))/s • ~\(seconds/60)m \(seconds%60)s"
            }
          },
          log: { text in
            Task { @MainActor in
              self.record("\(entry) • \(text)")
              if text.hasPrefix("Verification history") { self.logError = text }
            }
          }, memory: memory)
        do {
          let target = try item.target(folder, tree: preserve)
          guard fm.fileExists(atPath: folder.path) else { throw Problem("Destination unavailable") }
          record("Started • \(entry) • \(target.path) • \(item.size) bytes")
          let result = try await transfer.run(item, to: target, verifyOnly: verifyOnly)
          record("\(result.0.rawValue) • \(target.path) • \(result.1)")
          guard generation == token else { return }
          items[i].priorCheck = nil
          items[i].knownCopies = (try? memory?.copies(of: item)) ?? []
          if result.0 == .duplicate || result.0 == .imported,
            !items[i].knownCopies.contains(where: { $0.url.path == target.path })
          {
            items[i].knownCopies.append(
              KnownCopy(url: target, check: PriorCheck(date: Date(), digest: result.1)))
          }
          items[i].status = result.0
          items[i].detail = result.1
          if result.0 == .imported {
            copied += 1
          } else if result.0 == .duplicate {
            same += 1
          } else {
            issues += 1
          }
        } catch {
          record("Failed • \(entry) • \(error)")
          guard generation == token else { return }
          items[i].priorCheck = nil
          items[i].status = .failed
          items[i].detail = error.localizedDescription
          issues += 1
        }
        done += Double(item.size)
      }
      finish(
        token,
        Task.isCancelled
          ? "Stopped • Rescan to restart unfinished files"
          : issues == 0
            ? "Folder checked"
            : "\(copied) imported and verified • \(same) verified duplicates • \(issues) need attention"
      )
    }
  }
}
