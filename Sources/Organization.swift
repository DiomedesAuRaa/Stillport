import Foundation

enum CameraBrand: String, CaseIterable {
  case canon = "Canon"
  case goPro = "GoPro"
  case other = "Other / Unknown"

  static func identify(vendor: Int, name: String?) -> Self {
    if vendor == 0x04a9 || name?.localizedCaseInsensitiveContains("Canon") == true { return .canon }
    if vendor == 0x2672 || name?.localizedCaseInsensitiveContains("GoPro") == true { return .goPro }
    return .other
  }

  static func identify(path: [String]) -> Self {
    let parts = path.map { $0.uppercased() }
    if parts.contains(where: { $0.contains("GOPRO") }) { return .goPro }
    let file = parts.last ?? ""
    let ext = (file as NSString).pathExtension
    if ["LRV", "GPR", "360"].contains(ext)
      || (["JPG", "MP4", "THM"].contains(ext)
        && file.range(of: #"^(GOPR\d{4}|G[HXLSP]\d{6})\."#, options: .regularExpression) != nil)
    {
      return .goPro
    }
    if ["CR2", "CR3", "CRM"].contains(ext)
      || parts.contains(where: { $0.contains("CANON") || $0.contains("EOS") })
    {
      return .canon
    }
    return .other
  }
}

struct CaptureMonth: Hashable, Comparable {
  let year: Int
  let month: Int

  init(_ date: Date, timeZone: TimeZone = .current) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    year = calendar.component(.year, from: date)
    month = calendar.component(.month, from: date)
  }

  static var monthNames: [String] { Calendar(identifier: .gregorian).standaloneMonthSymbols }

  var title: String { "\(Self.monthNames[month - 1]) \(year)" }
  static func < (lhs: Self, rhs: Self) -> Bool { (lhs.year, lhs.month) < (rhs.year, rhs.month) }
}

enum MonthNaming: String, CaseIterable {
  case automatic = "Match existing folders"
  case name = "October"
  case numberedName = "10 October"
  case number = "10"
  case yearMonth = "2026-10"

  func candidates(for month: CaptureMonth) -> [String] {
    let english = DateFormatter()
    english.locale = Locale(identifier: "en_US_POSIX")
    let local = CaptureMonth.monthNames[month.month - 1]
    let name = english.standaloneMonthSymbols[month.month - 1]
    let short = english.shortStandaloneMonthSymbols[month.month - 1]
    let number = String(format: "%02d", month.month)
    switch self {
    case .name: return [local, name]
    case .numberedName: return ["\(number) \(local)", "\(number) \(name)"]
    case .number: return [number]
    case .yearMonth: return ["\(month.year)-\(number)"]
    case .automatic:
      return [
        local, name, short, "\(number) \(local)", "\(number) \(name)",
        "\(number) - \(name)", "\(number)-\(name)", "\(month.year)-\(number)", number,
        String(month.month),
      ]
    }
  }
}

struct ArchiveLayout {
  let root: URL
  var yearFolders = true
  var naming = MonthNaming.automatic

  func yearFolder(for month: CaptureMonth) -> URL {
    let leaf = root.lastPathComponent
    if !yearFolders { return root }
    if leaf.range(of: #"^[0-9]{4}$"#, options: .regularExpression) != nil {
      return
        (leaf == String(month.year)
        ? root
        : root.deletingLastPathComponent()
          .appendingPathComponent(String(month.year), isDirectory: true))
    }
    return root.appendingPathComponent(String(month.year), isDirectory: true)
  }

  func suggestions(for month: CaptureMonth) -> [URL] {
    let year = yearFolder(for: month)
    let names = naming.candidates(for: month)
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: year, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles])) ?? []
    return folders.filter { url in
      guard let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      else { return false }
      return info.isDirectory == true && info.isSymbolicLink != true
        && names.contains {
          $0.localizedCaseInsensitiveCompare(url.lastPathComponent) == .orderedSame
        }
    }.sorted {
      $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
    }
  }
}

extension Media {
  var captureMonth: CaptureMonth? { date.map { CaptureMonth($0) } }
  var isGoProPreview: Bool { kind == "LRV" || (kind == "THM" && brand == .goPro) }
}
