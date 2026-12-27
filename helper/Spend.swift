// The spend of this Mac in the month, shared by every copy of the connector and by both clients: one file per month in
// the data folder, changed only under a lock of the system's own. Each round is counted once, by Google's ID for it,
// whoever collects it and however often. The cost is worked out from the token counts Google gives and the price table
// of the settings, in US dollars, and converted to the cap's currency with the fixed rate of the settings.
// Also the wait Google asks for after "too many requests", shared the same way.
import Foundation

struct Usage { var input = 0.0, cached = 0.0, output = 0.0, thought = 0.0, total = 0.0
  init(_ u: J?) {
    input = u?["total_input_tokens"]?.number ?? 0; cached = u?["total_cached_tokens"]?.number ?? 0
    output = u?["total_output_tokens"]?.number ?? 0; thought = u?["total_thought_tokens"]?.number ?? 0; total = u?["total_tokens"]?.number ?? 0
  }
  var json: J { .obj([("input", .num(whole0(input))), ("cached", .num(whole0(cached))), ("output", .num(whole0(output))), ("thought", .num(whole0(thought))), ("total", .num(whole0(total)))]) }
  // Input not served from the cache at the input price, cached input at the cached price, the reply and the thinking at
  // the output price (Google bills thinking as output).
  func usd(_ p: Price) -> Double { (max(0, input - cached) * p.input + cached * p.cached + (output + thought) * p.output) / 1_000_000 }
}
private func whole0(_ d: Double) -> String { String(Int(d.rounded())) }

enum Spend {
  static func month(_ d: Date = Date()) -> String {
    let m = testSetting("ADVISOR_MONTH") // a made-up month, for the test of the month's change
    if matches(m, "[0-9]{4}-[0-9]{2}") { return m }
    return clock("yyyy-MM", d)
  }
  private static func file(_ m: String) -> String { dataFile("spend/\(m).json") }
  static func read(_ m: String = month()) -> J { J.parse(readFile(file(m)) ?? Data()) ?? .obj([("month", .str(m)), ("rounds", .obj([]))]) }
  private static func fileTotal(_ m: String) -> Double { read(m)["rounds"]?.fields.reduce(0) { $0 + ($1.1["usd"]?.number ?? 0) } ?? 0 }
  // The month's spend: the file, and never less than the running total the helper keeps in its Keychain place, so that
  // a spend file taken away or edited does not give the cap back. A running total that cannot be read is not nought: it
  // is thrown, and then nothing is sent and nothing counted until it can be read.
  static func kept(_ m: String) throws -> Double { guard let k = try Store.get(.spend), k["month"]?.string == m else { return 0 }; return k["usd"]?.number ?? 0 }
  static func total(_ m: String = month()) throws -> Double { max(fileTotal(m), try kept(m)) }
  // The calendar month before, as "yyyy-MM".
  static func before(_ m: String) -> String {
    let p = m.split(separator: "-").compactMap { Int($0) }
    guard p.count == 2 else { return m }
    return p[1] == 1 ? String(format: "%04d-12", p[0] - 1) : String(format: "%04d-%02d", p[0], p[1] - 1)
  }
  // Whether a round has been counted already, this month or the month before.
  static func counted(_ id: String) -> Bool { [month(), before(month())].contains { read($0)["rounds"]?[id] != nil } }

  // Counts a round once. Returns what it cost, and whether it was counted now (false: it had been already).
  static func count(id: String, usd: Double, caseId: String, round: Int, model: String) async throws -> (usd: Double, now: Bool) {
    mkdir(dataFile("spend"), 0o700)
    guard let lock = await FileLock.wait("spend.lock", seconds: 20) else { throw Say("The spend count is held by another copy of the connector just now; the reply is kept and counted at the next look.") }
    defer { lock.release() }
    // A round belongs to the month in which it was collected first.
    for m in [month(), before(month())] { if let had = read(m)["rounds"]?[id] { return (had["usd"]?.number ?? 0, false) } }
    let m = month(); let j = read(m)
    let rounds = j["rounds"]?.fields ?? []
    let row = J.obj([("usd", .num(String(format: "%.6f", usd))), ("case", .str(caseId)), ("round", .num(String(round))), ("model", .str(model)), ("at", .str(isoNow()))])
    let was = try total(m) // before anything is written: not readable, the round is counted at the next look
    try writeFile(file(m), J.obj([("month", .str(m)), ("rounds", .obj(rounds + [(id, row)]))]).pretty().data(using: .utf8)!)
    do { try Store.set(.spend, .obj([("month", .str(m)), ("usd", .num(String(format: "%.6f", was + usd)))])) } catch { log("SPEND", "keychain", "the running total could not be kept: \((error as? Say)?.text ?? "error")") }
    return (usd, true)
  }

  // The spend against the cap, for the status, the menu bar and the gate.
  // This Mac's own count and the figures of the user's other Macs (Others.swift) together.
  @MainActor static func state(_ s: Settings) throws -> J {
    let own = try total(), others = Others.usd(month()), usd = own + others; let local = usd * s.rate
    let share = s.cap > 0 ? local / s.cap : 1
    let warn = s.cap > 0 && share >= 0.8, reached = s.cap <= 0 || share >= 1
    let text = s.cap > 0 ? "\(money(local)) \(s.currency) of \(money(s.cap)) \(s.currency) this month (\(Int((share * 100).rounded(.down)))%)\(others > 0 ? ", of which this Mac \(money(own * s.rate)) \(s.currency) and other Macs \(money(others * s.rate)) \(s.currency)" : "")\(s.currency == "USD" ? "" : "; \(money(usd)) USD at \(s.rate) \(s.currency) per USD")" : "\(money(usd)) USD this month; NO MONTHLY CAP IS SET, so nothing is sent until one is set in the settings window"
    return .obj([("usd", .num(String(format: "%.6f", usd))), ("local", .num(String(format: "%.6f", local))), ("currency", .str(s.currency)), ("rate", .num(String(s.rate))), ("cap", .num(String(s.cap))),
                 ("share", .num(String(format: "%.4f", share))), ("warn", .bool(warn)), ("reached", .bool(reached)), ("text", .str(text)), ("month", .str(month())), ("own_local", .num(String(format: "%.6f", own * s.rate)))] + Others.state(month(), s))
  }
  // The cost of one round in words: "0.12 USD (0.09 GBP)".
  static func words(_ usd: Double, _ s: Settings) -> String { s.currency == "USD" ? "\(money(usd)) USD" : "\(money(usd)) USD, \(money(usd * s.rate)) \(s.currency)" }

  // ---- The wait after "too many requests" ------------------------------------------------------------------------------------
  static func waitUntil() -> Double { J.parse(readFile(dataFile("wait.json")) ?? Data())?["until_ms"]?.number ?? 0 }
  static func setWait(seconds: Double, why: String) {
    let until = nowMs() + seconds * 1000
    if until > waitUntil() { try? writeFile(dataFile("wait.json"), J.obj([("until_ms", .num(String(Int(until)))), ("why", .str(why)), ("set", .str(isoNow()))]).data) }
  }
}

// The rounds this helper has sent: case, round, model and, once Google gave it, the ID. Written under the spend lock
// before the round goes and as soon as Google answers, so that a round whose answer never reached the connector (it
// stopped in the middle) is found again, and so that its cost is priced by the model it was really sent with.
@MainActor enum Sent {
  private static var path: String { dataFile("spend/sent.json") }
  private static func rows() -> [(String, J)] { J.parse(readFile(path) ?? Data())?["rounds"]?.fields ?? [] }
  private static func change(_ f: (inout [(String, J)]) -> Void) async throws {
    mkdir(dataFile("spend"), 0o700)
    guard let lock = await FileLock.wait("spend.lock", seconds: 20) else { throw Say("The record of rounds sent is held by another copy of the connector just now, so nothing was sent.", kind: "wait", detail: "local") }
    defer { lock.release() }
    var r = rows(); f(&r)
    try writeFile(path, J.obj([("rounds", .obj(Array(r.suffix(1000))))]).data)
  }
  static func attempt(caseId: String, round: Int, model: String) async throws {
    try await change { r in r.append(("\(caseId)#\(round)#\(Int(nowMs()))", .obj([("case", .str(caseId)), ("round", .num(String(round))), ("model", .str(model)), ("at", .str(isoNow()))]))) }
  }
  static func got(caseId: String, round: Int, id: String, model: String) async throws {
    try await change { r in
      if let i = r.lastIndex(where: { $0.1["case"]?.string == caseId && $0.1["round"]?.number == Double(round) && $0.1["id"] == nil }) {
        r[i].1 = .obj(r[i].1.fields + [("id", .str(id))])
      } else { r.append(("\(caseId)#\(round)#\(Int(nowMs()))", .obj([("case", .str(caseId)), ("round", .num(String(round))), ("model", .str(model)), ("at", .str(isoNow())), ("id", .str(id))]))) }
    }
  }
  static func model(_ id: String) -> String? { rows().last { $0.1["id"]?.string == id }?.1["model"]?.string }
  // For a round left "sending": Google's ID if it gave one, and whether it was sent at all.
  static func lookup(caseId: String, round: Int) -> [(String, J)] {
    let mine = rows().filter { $0.1["case"]?.string == caseId && $0.1["round"]?.number == Double(round) }
    return [("tried", .bool(!mine.isEmpty)), ("interaction_id", mine.last { $0.1["id"] != nil }?.1["id"] ?? .null)]
  }
}
