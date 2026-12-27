import Foundation

enum MediaGroup: String, CaseIterable {
  case photos = "Photos"
  case movies = "Videos"
  case proxies = "Proxies"
  case audio = "Audio"
  case metadata = "Metadata"
  case other = "Other files"

  var icon: String {
    switch self {
    case .photos: "photo"
    case .movies: "film"
    case .proxies: "rectangle.on.rectangle"
    case .audio: "waveform"
    case .metadata: "doc.text"
    case .other: "doc"
    }
  }
}

extension Media {
  var stem: String { (name as NSString).deletingPathExtension }
  var group: MediaGroup {
    if videoTypes.contains(kind) {
      return (kind == "MP4" && stem.uppercased().hasSuffix("_PROXY")) || kind == "LRV"
        ? .proxies : .movies
    }
    if ["WAV", "MP3"].contains(kind) { return .audio }
    if ["XML", "XMP", "THM"].contains(kind) { return .metadata }
    return mediaTypes.contains(kind) ? .photos : .other
  }
  var format: String {
    switch kind {
    case "HIF", "HEIF", "HEIC": "HEIF"
    case "JPG", "JPEG": "JPEG"
    case "CR3": "RAW · CR3"
    case "CRM": "RAW · CRM"
    case "MP4" where group == .proxies: "Proxy · MP4"
    default: kind
    }
  }
  var formatHelp: String {
    switch kind {
    case "CR3": "Canon RAW or C-RAW photo"
    case "CRM": "Canon RAW movie, Standard or Light"
    case "MP4" where group == .proxies: "Proxy movie. Select the main recording separately."
    case "MP4": "MP4 movie, including Canon XF-AVC S and XF-HEVC S"
    case "HIF": "HEIF photo"
    case "XML": "XML sidecar, including Canon news metadata"
    default: group.rawValue
    }
  }
}

extension Array where Element == Media {
  func catalog(preserveFolders: Bool) -> [Media] {
    if preserveFolders { return self }
    // Keep adjacent Canon movie metadata without sweeping up unrelated XML in a source folder.
    let movies = Set(
      filter { $0.group == .movies || $0.group == .proxies }.map {
        ($0.path.dropLast() + [$0.stem]).joined(separator: "/").lowercased()
      })
    return filter { item in
      if mediaTypes.contains(item.kind) || item.isGoProPreview { return true }
      guard item.kind == "XML" else { return false }
      return movies.contains(
        (item.path.dropLast() + [item.stem]).joined(separator: "/").lowercased())
    }
  }
}

struct Review {
  let rows: [Media]
  let eligible: [Media]
  let bulk: [Media]
  let remembered: [Media]
  let selected: [Media]
  let fresh: [Media]
  let probable: [Media]
  init(
    _ items: [Media], filter: Status?, group: MediaGroup?, search: String, selection: Set<UUID>,
    brand: CameraBrand? = nil
  ) {
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    rows = items.filter { item in
      (brand == nil || item.brand == brand) && (filter == nil || item.status == filter)
        && (group == nil || item.group == group)
        && (query.isEmpty || item.name.localizedCaseInsensitiveContains(query)
          || item.format.localizedCaseInsensitiveContains(query))
    }
    eligible = rows.filter { ![Status.conflict, .unchecked].contains($0.status) }
    bulk = eligible.filter { $0.priorCheck == nil }
    remembered = eligible.filter { $0.priorCheck != nil }
    selected = eligible.filter { selection.contains($0.id) }
    fresh = eligible.filter { $0.status == .fresh }
    probable = eligible.filter { $0.status == .probable }
  }
}

// These counts always cover the entire source, independent of search or sidebar filters.
struct DestinationSummary {
  let total: Int
  let verified: Int
  let missing: Int
  let unverified: Int
  let issues: Int
  var complete: Bool { total > 0 && verified == total }
  init(_ items: [Media]) {
    total = items.count
    verified = items.filter { $0.status == .duplicate || $0.status == .imported }.count
    missing = items.filter { $0.status == .fresh }.count
    unverified = items.filter { $0.status == .probable }.count
    issues = items.filter { $0.status == .failed || $0.status == .conflict }.count
  }
}
