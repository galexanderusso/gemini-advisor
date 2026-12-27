// One cap for all the Macs of the user. Each Mac writes its own total of the month to a small file of its own in the
// archive folder of the settings, which a sync service (Tresorit, for example) carries to the other Macs; the cap counts
// this Mac's own count and the figures of the others. The file holds the month, the total in US dollars and when it was
// written, and nothing else. A figure of another Mac can only add to this Mac's own count, never lower it.
// The figures last read are kept in the data folder: for a file that cannot be read just now, and for the menu bar, which
// reads only that copy and never the archive folder. This is the one file in the archive folder that is written again;
// the cases there never are.
import Foundation

@MainActor enum Others {
  private struct Row { var month = "", usd = 0.0, at = "", unread = "" } // unread: since when its file could not be read
  private enum File { case good(String, Double, String), bad }
  private struct Found { var why = ""; var rows: [(String, File)] = [] }
  // The name of this Mac in the archive folder: a mark made from its hardware's ID, which names nobody.
  static let mark: String = {
    if let t = selfTest { return String(sha256(Data(t.run.utf8)).prefix(8)) }
    var id = [UInt8](repeating: 0, count: 16), wait = timespec(tv_sec: 2, tv_nsec: 0)
    guard gethostuuid(&id, &wait) == 0 else { return "" }
    return String(sha256(Data("advisor".utf8) + Data(id)).prefix(8))
  }()

  // ---- The figures last read ------------------------------------------------------------------------------------------------
  private static var path: String { dataFile("spend/others.json") }
  private static func record() -> J { J.parse(readFile(path) ?? Data()) ?? .obj([]) }
  private static func rows(_ j: J) -> [String: Row] {
    Dictionary(uniqueKeysWithValues: (j["macs"]?.fields ?? []).map { ($0.0, Row(month: $0.1["month"]?.string ?? "", usd: max(0, $0.1["usd"]?.number ?? 0), at: $0.1["at"]?.string ?? "", unread: $0.1["unread"]?.string ?? "")) })
  }
  static func usd(_ m: String) -> Double { rows(record()).filter { $0.key != mark && $0.value.month == m }.reduce(0) { $0 + $1.value.usd } }
  // For the status: each other Mac, and why the figures are not shared just now, if they are not.
  static func state(_ m: String, _ s: Settings) -> [(String, J)] {
    let j = record()
    let l = rows(j).filter { $0.key != mark }.sorted { $0.key < $1.key }.map { k, r in
      J.obj([("mark", .str(k)), ("month", .str(r.month)), ("counts", .bool(r.month == m)), ("local", .num(String(format: "%.6f", r.usd * s.rate))), ("at", .str(r.at)), ("unread", .str(r.unread))])
    }
    return [("mark", .str(mark)), ("others", .arr(l)), ("not_shared", .str(j["why"]?.string ?? ""))]
  }

  // ---- Writing the own file and reading the others ----------------------------------------------------------------------------
  private static var last = 0.0, lastFolder = "", busy = false
  // Looks at most every five seconds, unless `now` or the settings name another folder than at the last look. The archive folder can be slow to answer (a sync service, a disk that
  // sleeps): it is looked at beside the work, for three seconds at most, and then the figures last read stand.
  static func look(_ s: Settings, now: Bool = false) async {
    guard !busy, now || s.archiveFolder != lastFolder || nowMs() - last > testNumber("ADVISOR_OTHERS_MS", 5000) else { return }
    // A total that cannot be read is not shared: this Mac's file keeps the figure it holds.
    let m = Spend.month(), me = mark
    guard let usd = try? Spend.total(m) else { return }
    last = nowMs(); lastFolder = s.archiveFolder
    guard !me.isEmpty else { return keep(Found(why: "this Mac's hardware ID could not be read"), m) }
    guard !s.archiveFolder.isEmpty else { return keep(Found(why: "no archive folder is set in the settings"), m) }
    let place = placePath(s.archiveFolder)
    busy = true
    let found: Found? = await withCheckedContinuation { c in
      let once = Once(c)
      DispatchQueue.global(qos: .userInitiated).async {
        let f = work(place, me, m, usd); once.give(f)
        Task { @MainActor in busy = false }
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.give(nil) }
    }
    keep(found ?? Found(why: "the archive folder did not answer within 3 seconds"), m)
  }
  private final class Once: @unchecked Sendable {
    private var c: CheckedContinuation<Found?, Never>?; private let turn = NSLock()
    init(_ c: CheckedContinuation<Found?, Never>) { self.c = c }
    func give(_ f: Found?) { turn.lock(); let x = c; c = nil; turn.unlock(); x?.resume(returning: f) }
  }
  private nonisolated static func folder(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR }
  private nonisolated static func work(_ place: String, _ me: String, _ month: String, _ usd: Double) -> Found {
    var isDir: ObjCBool = false
    guard !place.isEmpty, FileManager.default.fileExists(atPath: place, isDirectory: &isDir), isDir.boolValue else { return Found(why: "the archive folder of the settings is not on this Mac") }
    let dir = place + "/advisor-spend"
    mkdir(dir, 0o700)
    guard folder(dir) else { return Found(why: "the folder advisor-spend in the archive folder could not be made") }
    var out = Found()
    // The own file: written when its figure is not this Mac's, and once a day, so that its age tells the other Mac that
    // the two still reach each other.
    let own = "\(dir)/spend-\(me).json"; var fits = false
    if case .good(let m, let u, let at)? = read(own) { fits = m == month && abs(u - usd) < 0.000001 && (ISO8601DateFormatter().date(from: at).map { abs($0.timeIntervalSinceNow) < 86_400 } ?? false) }
    if !fits {
      do { try writeFile(own, J.obj([("month", .str(month)), ("usd", .num(String(format: "%.6f", usd))), ("at", .str(isoNow()))]).data) } catch { out.why = "this Mac's own figure could not be written to the archive folder" }
    }
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { out.why = "the folder advisor-spend in the archive folder could not be read"; return out }
    // Only names the connector writes itself: a copy a sync service makes of a conflict has another name.
    for n in names.sorted().filter({ matches($0, "spend-[0-9a-f]{8}\\.json") && $0 != "spend-\(me).json" }).prefix(20) {
      out.rows.append((String(n.dropFirst(6).prefix(8)), read("\(dir)/\(n)") ?? .bad))
    }
    return out
  }
  // nil: there is no such file.
  private nonisolated static func read(_ p: String) -> File? {
    let fd = open(p, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return errno == ENOENT ? nil : .bad }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= 4096 else { return .bad }
    var b = [UInt8](repeating: 0, count: 4096); let n = Darwin.read(fd, &b, b.count)
    guard n > 0, let j = J.parse(Data(b[0..<n])), let m = j["month"]?.string, matches(m, "[0-9]{4}-[0-9]{2}"), let u = j["usd"]?.number, u.isFinite, u >= 0, u <= 1_000_000,
          let at = j["at"]?.string, ISO8601DateFormatter().date(from: at) != nil else { return .bad }
    return .good(m, u, at)
  }
  // What was found, put with what was known: a file that cannot be read, or is no longer there, keeps the figure last
  // read from it until the month ends.
  private static func keep(_ f: Found, _ month: String) {
    let was = record(); var r = rows(was)
    for (k, x) in f.rows {
      switch x {
      case .good(let m, let u, let at): r[k] = Row(month: m, usd: u, at: at)
      case .bad: if r[k] == nil { r[k] = Row() }; if r[k]!.unread.isEmpty { r[k]!.unread = isoNow() }
      }
    }
    for k in r.keys where !f.rows.contains(where: { $0.0 == k }) {
      if r[k]!.month != month { r[k] = nil } else if r[k]!.unread.isEmpty { r[k]!.unread = isoNow() }
    }
    let j = J.obj([("why", .str(f.why)), ("macs", .obj(r.sorted { $0.key < $1.key }.map { k, x in (k, .obj([("month", .str(x.month)), ("usd", .num(String(format: "%.6f", x.usd))), ("at", .str(x.at)), ("unread", .str(x.unread))])) }))])
    guard j.text != was.text else { return }
    if f.why != (was["why"]?.string ?? ""), !f.why.isEmpty { log("CAP", "shared", "the figures of other Macs are not read just now: \(f.why)") }
    mkdir(dataFile("spend"), 0o700)
    try? writeFile(path, j.data)
  }
}
