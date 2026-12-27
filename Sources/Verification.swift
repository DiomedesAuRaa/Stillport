import CryptoKit
import Foundation
import SQLite3

// Metadata is a change detector, never a substitute for the first full comparison.
struct FileStamp: Equatable {
  let device: dev_t
  let inode: ino_t
  let times: [Int]
  init?(_ url: URL, size: Int64) {
    var s = stat()
    guard lstat(url.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG,
      s.st_size == size, s.st_ino != 0, s.st_mtimespec.tv_sec != 0
    else { return nil }
    device = s.st_dev
    inode = s.st_ino
    times = [s.st_birthtimespec, s.st_mtimespec, s.st_ctimespec].flatMap {
      [$0.tv_sec, $0.tv_nsec]
    }
  }
  func identifier(_ url: URL) -> String {
    let volume = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    return "\(volume ?? String(device))|\(inode)|\(times)"
  }
}

struct VerificationKey: Equatable {
  let bytes: Data
  init?(_ item: Media, target: URL) {
    guard let source = item.sourceIdentity(), !source.isEmpty,
      let stamp = FileStamp(target, size: item.size)
    else { return nil }
    let fields = [
      "v1", source, item.path.joined(separator: "/"), String(item.size),
      target.standardizedFileURL.path, stamp.identifier(target),
    ]
    bytes = Data(SHA256.hash(data: Data(fields.joined(separator: "\0").utf8)))
  }
}

struct PriorCheck {
  let date: Date
  let digest: String
}

// A single, serialized SQLite connection shared by background scans and transfers.
// Only fixed-size hashes and timestamps are persisted. No raw paths, media or device IDs.
final class VerificationStore: @unchecked Sendable {
  private var db: OpaquePointer?
  private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  init(url: URL, limit: Int = 18000) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
    guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else {
      throw Problem("Cannot open verification history")
    }
    let maximum = max(1, min(limit, 18000))
    let trim = max(1, maximum / 20)
    try exec(
      """
      PRAGMA journal_mode=DELETE;
      PRAGMA cache_size=-256;
      PRAGMA page_size=4096;
      PRAGMA max_page_count=1024;
      CREATE TABLE IF NOT EXISTS checks (
        id BLOB PRIMARY KEY, digest BLOB NOT NULL, verified REAL NOT NULL
      ) WITHOUT ROWID;
      CREATE TRIGGER IF NOT EXISTS retire AFTER INSERT ON checks
      WHEN (SELECT count(*) FROM checks) > \(maximum)
      BEGIN
        DELETE FROM checks WHERE id IN
          (SELECT id FROM checks ORDER BY verified LIMIT \(trim));
      END;
      """)
  }
  deinit { sqlite3_close_v2(db) }
  private func exec(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
      throw Problem("Verification database unavailable")
    }
  }
  private func statement(_ sql: String, key: VerificationKey) throws -> OpaquePointer {
    var s: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else {
      throw Problem("Cannot prepare verification lookup")
    }
    let rc = key.bytes.withUnsafeBytes {
      sqlite3_bind_blob(s, 1, $0.baseAddress, Int32($0.count), Self.transient)
    }
    guard rc == SQLITE_OK else {
      sqlite3_finalize(s)
      throw Problem("Cannot bind verification key")
    }
    return s
  }
  func lookup(_ key: VerificationKey) throws -> PriorCheck? {
    let s = try statement("SELECT digest,verified FROM checks WHERE id=?", key: key)
    defer { sqlite3_finalize(s) }
    let result = sqlite3_step(s)
    if result == SQLITE_DONE { return nil }
    guard result == SQLITE_ROW, sqlite3_column_bytes(s, 0) == 32,
      let data = sqlite3_column_blob(s, 0)
    else { throw Problem("Cannot read verification history") }
    let hash = Data(bytes: data, count: 32).map { String(format: "%02x", $0) }.joined()
    return PriorCheck(date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), digest: hash)
  }
  func save(_ key: VerificationKey, digest: String) throws {
    let hex = Array(digest.utf8)
    guard hex.count == 64 else { throw Problem("Invalid verification digest") }
    let hash = stride(from: 0, to: 64, by: 2).compactMap {
      UInt8(String(decoding: hex[$0...$0 + 1], as: UTF8.self), radix: 16)
    }
    let s = try statement("INSERT OR REPLACE INTO checks VALUES(?,?,?)", key: key)
    defer { sqlite3_finalize(s) }
    let rc = hash.withUnsafeBytes {
      sqlite3_bind_blob(s, 2, $0.baseAddress, Int32($0.count), Self.transient)
    }
    guard hash.count == 32, rc == SQLITE_OK,
      sqlite3_bind_double(s, 3, Date().timeIntervalSince1970) == SQLITE_OK,
      sqlite3_step(s) == SQLITE_DONE
    else { throw Problem("Could not save verification") }
  }
  func forget(_ key: VerificationKey) throws {
    let s = try statement("DELETE FROM checks WHERE id=?", key: key)
    defer { sqlite3_finalize(s) }
    guard sqlite3_step(s) == SQLITE_DONE else {
      throw Problem("Cannot invalidate saved verification")
    }
  }
}
