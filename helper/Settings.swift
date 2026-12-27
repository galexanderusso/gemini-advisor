// The settings of this Mac. They are in settings.json in the connector's data folder, where the user can read them. They
// change only here: by a click in a window of this program, or (the mode alone) by the menu bar or a tool. The SHA-256
// of the file in force is kept in the Keychain (Store.swift), so a file changed any other way, or an older one put back,
// no longer matches, and nothing is sent until the user decides.
import Foundation
import notify

// One row of the price table: USD per million tokens, and the model's context in tokens (question and reply together).
struct Price: Equatable { var model: String, input: Double, output: Double, cached: Double, cacheWrite: Double, context: Int
  var line: String { "\(model) | \(n(input)) | \(n(output)) | \(n(cached)) | \(n(cacheWrite)) | \(context)" }
  private func n(_ v: Double) -> String { String(format: "%.4f", v).replacingOccurrences(of: "0+$", with: "", options: .regularExpression).replacingOccurrences(of: "\\.$", with: ".00", options: .regularExpression) }
}
let thinkingLevels = ["minimal", "low", "medium", "high", "xhigh"]
// The switch (Revision 5): Off sends nothing; On works at the standard depth, Power at the full depth. The switch alone
// sets the depth: no tool has a depth input. Older settings that hold "auto" are read as On.
let modes = ["off", "on", "power"]
func modeWord(_ m: String) -> String { m == "power" ? "POWER" : m == "on" ? "ON" : "OFF" }
func modeMeaning(_ m: String) -> String { m == "power" ? "POWER (full depth)" : m == "on" ? "ON (standard depth)" : "OFF (nothing is sent to Google)" }
func modeShort(_ m: String) -> String { m == "power" ? "Power" : m == "on" ? "On" : "Off" }

struct Settings: Equatable {
  var mode = "off"
  // No model is chosen until the user chooses one in the settings window: the choice is the user's, not the program's.
  // The thinking levels start at Google's own defaults for its current models; the price table holds Google's public prices.
  var advisorModel = "", codeModel = ""
  // One thinking level per role for On and one for Power.
  var advisorOn = "medium", advisorPower = "high", codeOn = "high", codePower = "xhigh"
  // As published by Google in December 2026; the user checks them at install (the window says so).
  var prices: [Price] = [Price(model: "gemini-4-carbon", input: 4, output: 20, cached: 0.2, cacheWrite: 5, context: 1_048_576),
                         Price(model: "gemini-4-neon", input: 3, output: 15, cached: 0.15, cacheWrite: 3.75, context: 1_048_576)]
  var cap = 0.0, currency = "USD", rate = 1.0 // rate: units of the cap's currency for one US dollar
  var challengeRounds = 2, caseMinutes = 15
  var archiveFolder = "", closedFolders: [String] = []

  var capUSD: Double { rate > 0 ? cap / rate : 0 }
  func price(_ model: String) -> Price? { prices.first { $0.model == model } }
  func model(role: String) -> String { role == "code" ? codeModel : advisorModel }
  // The level a round of this role gets in this mode; nil in Off.
  func level(role: String, mode m: String) -> String? {
    switch m { case "on": return role == "code" ? codeOn : advisorOn; case "power": return role == "code" ? codePower : advisorPower; default: return nil }
  }

  // As kept in the file, and as handed to the connector (no secret is in it).
  var json: J {
    .obj([
      ("about", .str("Settings of this connector on this Mac. Change them only in the connector's settings window (the mode also in the menu bar or by asking Claude): a file changed any other way is noticed, and the connector then sends nothing until you accept or undo the change in a window on this Mac.")),
      ("mode", .str(mode)), ("advisor_model", .str(advisorModel)), ("code_model", .str(codeModel)),
      ("levels", .obj([("advisor_on", .str(advisorOn)), ("advisor_power", .str(advisorPower)), ("code_on", .str(codeOn)), ("code_power", .str(codePower))])),
      ("prices", .arr(prices.map { p in .obj([("model", .str(p.model)), ("input", .num(String(p.input))), ("output", .num(String(p.output))), ("cached", .num(String(p.cached))), ("cache_write", .num(String(p.cacheWrite))), ("context", .num(String(p.context)))]) })),
      ("cap", .num(String(cap))), ("currency", .str(currency)), ("rate", .num(String(rate))),
      ("challenge_rounds", .num(String(challengeRounds))), ("case_minutes", .num(String(caseMinutes))),
      ("archive_folder", .str(archiveFolder)), ("closed_folders", .strings(closedFolders)),
    ])
  }
  var values: WindowValues {
    WindowValues(mode: mode, advisorModel: advisorModel, codeModel: codeModel, advisorOn: advisorOn, advisorPower: advisorPower, codeOn: codeOn, codePower: codePower, prices: prices.map(\.line),
      cap: cap == 0 ? "" : money(cap).replacingOccurrences(of: ",", with: ""), currency: currency, rate: String(rate), challengeRounds: String(challengeRounds), caseMinutes: String(caseMinutes), archiveFolder: archiveFolder, closedFolders: closedFolders)
  }
  // Reads the file's JSON as the lines of the window, so that every value goes through the same checks.
  static func read(_ d: Data) throws -> Settings {
    guard let j = J.parse(d) else { throw Say("the settings file is not valid JSON") }
    guard case .obj = j else { throw Say("the settings file holds no settings") }
    let r = WindowValues(j).settings()
    guard r.problems.isEmpty else { throw Say(r.problems.joined(separator: " ")) }
    return r.settings
  }
}

// The settings as the window shows them: lines of text.
struct WindowValues {
  var mode = "off", advisorModel = "", codeModel = "", advisorOn = "", advisorPower = "", codeOn = "", codePower = "", prices: [String] = []
  var cap = "", currency = "", rate = "", challengeRounds = "", caseMinutes = "", archiveFolder = "", closedFolders: [String] = []

  init(mode: String, advisorModel: String, codeModel: String, advisorOn: String, advisorPower: String, codeOn: String, codePower: String, prices: [String], cap: String, currency: String, rate: String, challengeRounds: String, caseMinutes: String, archiveFolder: String, closedFolders: [String]) {
    self.mode = mode; self.advisorModel = advisorModel; self.codeModel = codeModel; self.advisorOn = advisorOn; self.advisorPower = advisorPower; self.codeOn = codeOn; self.codePower = codePower; self.prices = prices
    self.cap = cap; self.currency = currency; self.rate = rate; self.challengeRounds = challengeRounds; self.caseMinutes = caseMinutes; self.archiveFolder = archiveFolder; self.closedFolders = closedFolders
  }
  // From the file, or from the made-up answers of a self-test. Settings of rc.4 and before are read in the same step:
  // "auto" is On, and the levels standard, full and code are advisor On, advisor Power and code On (code Power then
  // takes its default). Nothing is written back until the next Save, so the fingerprint of the file still matches.
  init(_ j: J) {
    let l = { (k: String) in (j[k]?.list ?? []).compactMap(\.string) }
    let pr = (j["prices"]?.list ?? []).map { p -> String in
      if let s = p.string { return s }
      return ["model", "input", "output", "cached", "cache_write", "context"].map { p[$0]?.words ?? "" }.joined(separator: " | ")
    }
    let lv = j["levels"], mode = j["mode"]?.string ?? "off"
    self.init(mode: mode == "auto" ? "on" : mode, advisorModel: j["advisor_model"]?.string ?? "", codeModel: j["code_model"]?.string ?? "",
      advisorOn: lv?["advisor_on"]?.string ?? lv?["standard"]?.string ?? "", advisorPower: lv?["advisor_power"]?.string ?? lv?["full"]?.string ?? "",
      codeOn: lv?["code_on"]?.string ?? lv?["code"]?.string ?? "", codePower: lv?["code_power"]?.string ?? (lv?["code"] != nil ? Settings().codePower : ""),
      prices: pr, cap: j["cap"]?.words ?? "", currency: j["currency"]?.string ?? "", rate: j["rate"]?.words ?? "", challengeRounds: j["challenge_rounds"]?.words ?? "", caseMinutes: j["case_minutes"]?.words ?? "",
      archiveFolder: j["archive_folder"]?.string ?? "", closedFolders: l("closed_folders"))
  }

  // Every field without the characters that pasting can bring along unseen (Base.swift); `fields` names the fields where
  // some were found, for the window's message.
  func cleaned() -> (values: WindowValues, fields: [String]) {
    var v = self; var f: [String] = []
    func one(_ x: inout String, _ name: String) { let p = plainText(x); if p.found { x = p.text; if !f.contains(name) { f.append(name) } } }
    one(&v.advisorModel, "Advisor model"); one(&v.codeModel, "Code model")
    for i in v.prices.indices { one(&v.prices[i], "Price table") }
    one(&v.cap, "Monthly cap"); one(&v.currency, "Currency"); one(&v.rate, "Units per 1 USD")
    one(&v.challengeRounds, "Challenge rounds"); one(&v.caseMinutes, "Case time limit"); one(&v.archiveFolder, "Archive folder")
    for i in v.closedFolders.indices { one(&v.closedFolders[i], "Closed folders") }
    return (v, f)
  }
  // What a message says when such characters were taken out.
  func unseenNote() -> String {
    let f = cleaned().fields
    return f.isEmpty ? "" : "Invisible characters or non-breaking spaces (as pasting sometimes adds) were taken out of: \(f.joined(separator: ", "))."
  }

  func settings() -> (settings: Settings, problems: [String]) { cleaned().values.checked() }
  private func checked() -> (settings: Settings, problems: [String]) {
    var s = Settings(); var problems: [String] = []
    let trim = { (x: String) in x.trimmingCharacters(in: .whitespacesAndNewlines) }
    let once = { (a: [String]) in a.map(trim).filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } }
    let number = { (x: String) -> Double? in let t = trim(x).replacingOccurrences(of: ",", with: ""); guard matches(t, "[0-9]{1,9}(\\.[0-9]{1,6})?") else { return nil }; return Double(t) }
    guard modes.contains(mode) else { return (s, ["The mode must be Off, On or Power."]) }
    s.mode = mode
    s.advisorModel = trim(advisorModel); s.codeModel = trim(codeModel)
    for (what, m) in [("advisor", s.advisorModel), ("code", s.codeModel)] where !matches(m, "[a-z0-9][a-z0-9.-]{1,79}") { problems.append("The \(what) model must be a model ID as Google writes it (the model ID of a line of the price table).") }
    s.advisorOn = trim(advisorOn).lowercased(); s.advisorPower = trim(advisorPower).lowercased(); s.codeOn = trim(codeOn).lowercased(); s.codePower = trim(codePower).lowercased()
    for (what, l) in [("advisor in On", s.advisorOn), ("advisor in Power", s.advisorPower), ("code in On", s.codeOn), ("code in Power", s.codePower)] where !thinkingLevels.contains(l) { problems.append("The thinking level for \(what) must be one of \(thinkingLevels.joined(separator: ", ")).") }
    s.prices = []
    for line in prices.map(trim).filter({ !$0.isEmpty }) {
      let p = line.split(separator: "|", omittingEmptySubsequences: false).map { trim(String($0)) }
      guard p.count == 6, matches(p[0], "[a-z0-9][a-z0-9.-]{1,79}"), let a = number(p[1]), let b = number(p[2]), let c = number(p[3]), let d = number(p[4]), let e = Int(p[5]), e >= 1000, e <= 100_000_000 else {
        problems.append("Price line not understood: \"\(shown(line, 100))\". Write it as   model | input | output | cached input | cache write | context   (USD per million tokens; the context in tokens)."); continue
      }
      if s.prices.contains(where: { $0.model == p[0] }) { problems.append("The model \(p[0]) has two price lines."); continue }
      if a == 0 || b == 0 { problems.append("The price line of \(p[0]) has a price of 0: the cost would not be counted."); continue }
      s.prices.append(Price(model: p[0], input: a, output: b, cached: c, cacheWrite: d, context: e))
    }
    for m in [s.advisorModel, s.codeModel] where !m.isEmpty && s.price(m) == nil { problems.append("The price table has no line for \(m), so its cost could not be counted.") }
    // Empty or 0: no cap is set (the file keeps that as 0).
    if trim(cap).isEmpty || number(cap) == 0 { s.cap = 0 } else if let c = number(cap), c > 0, c <= 1_000_000 { s.cap = c } else { problems.append("The monthly cap must be an amount (or empty or 0 while none is set: then nothing is sent).") }
    s.currency = trim(currency).uppercased()
    if !matches(s.currency, "[A-Z]{3}") { problems.append("The currency must be a three-letter code (for example GBP, EUR, USD).") }
    if let r = number(rate), r > 0 { s.rate = r } else { problems.append("The exchange rate must be the number of units of the cap's currency for one US dollar (for example 0.79 for GBP), above 0.") }
    if s.currency == "USD", s.rate != 1 { problems.append("The currency is USD while the rate is \(trim(rate)): change the currency to the one of the cap (for example GBP or EUR), or set the rate to 1.") }
    if let n = Int(trim(challengeRounds)), n >= 0, n <= 10 { s.challengeRounds = n } else { problems.append("Challenge rounds per case must be a whole number from 0 to 10.") }
    if let n = Int(trim(caseMinutes)), n >= 1, n <= 120 { s.caseMinutes = n } else { problems.append("The case time limit must be a whole number of minutes from 1 to 120.") }
    s.archiveFolder = trim(archiveFolder)
    if !s.archiveFolder.isEmpty, !matches(s.archiveFolder, "(Box Drive/|Tresorit/|iCloud Drive/|~/|/).+") { problems.append("The archive folder must begin with Tresorit/, Box Drive/, iCloud Drive/ or ~/.") }
    s.closedFolders = once(closedFolders)
    for f in s.closedFolders where !matches(f, "(Box Drive/|Tresorit/|iCloud Drive/|~/|/).+") { problems.append("Closed folder not understood: \"\(shown(f, 100))\". Begin it with Tresorit/, Box Drive/, iCloud Drive/ or ~/.") }
    return (s, problems)
  }
}

// ---- The file and its fingerprint -----------------------------------------------------------------------------------------------
enum SettingsFile {
  static let file = dataFile("settings.json"), last = dataFile("settings.last-saved.json")
  //   ok           the file is the one in force (or nothing was ever saved here: the defaults, switched off, no cap)
  //   changed      the file is not the one in force
  //   unconfirmed  there is a file, but no record of a Save in this program: its record gone from the Keychain
  //   unreadable   the file is in force, but cannot be understood
  //   locked       the record cannot be read until the Mac is unlocked: nothing is known of the settings, nothing is lost
  //   keychain     the Keychain refused for another reason
  struct Seen { var state: String; var settings: Settings?; var problem = ""
    var unread: Bool { state == "locked" || state == "keychain" }
  }

  static func look() async -> Seen {
    // Another copy may be between its steps of saving: what does not match is looked at again before it counts.
    var s = once()
    for _ in 0..<3 where s.state == "changed" { await pause(0.12); s = once() }
    return s
  }
  static func once() -> Seen {
    let rec: J?
    do { rec = try Store.get(.settings) } catch { let e = error as? Say; return Seen(state: e?.kind == "locked" ? "locked" : "keychain", settings: nil, problem: e?.text ?? "The Keychain could not be read.") }
    let raw = readFile(file)
    guard let sha = rec?["sha256"]?.string else {
      if raw == nil, !exists(file) { return Seen(state: "ok", settings: Settings()) }
      return Seen(state: "unconfirmed", settings: raw.flatMap { try? Settings.read($0) }, problem: "the settings on this Mac have no record of a Save in the connector's settings window (the record in the Keychain is missing)")
    }
    guard let raw else { return Seen(state: "changed", settings: nil, problem: "the settings file is missing") }
    if sha256(raw) != sha { return Seen(state: "changed", settings: nil, problem: "the settings file is not the one in force") }
    do { return Seen(state: "ok", settings: try Settings.read(raw)) } catch { return Seen(state: "unreadable", settings: nil, problem: (error as? Say)?.text ?? "the settings file could not be read") }
  }
  // In this order: the copy, the record in the Keychain, the file. If the record cannot be written, the settings in force
  // stay in force: their file has not been touched and still matches the record. The copy is then put back as it was, so
  // that it matches too. Should the Keychain close between the two, so that it is not known which record it holds, the
  // copy is left: the file matches the old record, the copy the new one, and one of the two is always intact.
  static func save(_ s: Settings) throws {
    let d = Data((s.json.pretty() + "\n").utf8), sha = sha256(d), before = readFile(last)
    mkdir(dataFolder, 0o700)
    try writeFile(last, d)
    do { try Store.set(.settings, .obj([("sha256", .str(sha)), ("saved_at", .str(isoNow()))])) } catch let refused {
      let now: J?
      do { now = try Store.get(.settings) } catch { throw refused }
      if now?["sha256"]?.string != sha {
        if let before { try? writeFile(last, before) } else { remove(last) }
        throw refused
      }
    }
    try writeFile(file, d)
    posted()
  }
  // The copy of the settings in force, if it is intact.
  static func lastSaved() -> Settings? {
    guard let sha = (try? Store.get(.settings))??["sha256"]?.string, let d = readFile(last), sha256(d) == sha else { return nil }
    return try? Settings.read(d)
  }

  // ---- The mode: the one setting changed without the settings window --------------------------------------------------------
  // By a click in the menu bar or by a tool. The file is saved anew with its fingerprint, so this never looks like a change
  // made outside. Only when the settings in force are intact: a changed file is the user's to decide on first.
  static func setMode(_ mode: String, by who: String) async throws -> (changed: Bool, text: String) {
    guard modes.contains(mode) else { throw Say("The mode must be off, on or power.") }
    guard let lock = await FileLock.wait("settings-save.lock", seconds: 5) else { throw Say("The settings are being saved by another window just now. Try again in a moment.") }
    defer { lock.release() }
    let seen = await look()
    if seen.unread { throw Say("The mode was not changed: \(seen.problem)\(seen.state == "locked" ? " Ask for it again then." : "")", kind: "locked") }
    guard seen.state == "ok", var s = seen.settings else { throw Say("The mode was not changed: \(seen.problem.isEmpty ? "the settings are not in order" : seen.problem). Open the settings window first.", kind: "settings") }
    if s.mode == mode { posted(); return (false, "\(displayName) was already \(modeMeaning(mode)) on this Mac. Nothing was changed.") }
    let was = s.mode
    s.mode = mode
    try save(s)
    modeChanged(from: was, to: mode, by: who)
    return (true, "\(displayName) is now \(modeMeaning(mode)) on this Mac (switched by \(who)).\(mode == "off" ? " Nothing is sent to Google until it is switched on again." : " A round already started keeps the level it was started with; the next round takes this one.")")
  }
  // Every change of mode, wherever it was made: one line in the log and one notification.
  static func modeChanged(from was: String, to mode: String, by who: String) {
    log("MODE", modeWord(mode), "switched from \(modeWord(was)) to \(modeWord(mode)) by \(who)")
    Notify.post("\(displayName) is \(mode == "power" ? "at Power (full depth)" : mode == "on" ? "On (standard depth)" : "off")", "Switched to \(modeShort(mode)) by \(who).")
  }

  // Tells the menu-bar item that the settings have changed, so that it follows within a moment (a Darwin notification:
  // a name and nothing else, seen only by programs of this user). Not in the self-test mode, where nothing reaches the
  // real menu bar; there the name of the run is used instead.
  static func posted() { notify_post(changedName) }
  static var changedName: String { selfTest.map { "com.galexanderusso.advisor-helper.test.\(sha256(Data($0.standIns.utf8)).prefix(16)).settings" } ?? "com.galexanderusso.advisor-helper.settings" }

  // What in new settings loosens a protection: the cap raised (as US dollars), a price lowered or taken out, a closed folder
  // taken out. Asked with Touch ID or the Mac's password, not with a click alone: a program that may click for the user could
  // take a protection away. `before` is what was in force; nil when that is not known, and then it is always asked.
  static func loosened(_ n: Settings, from before: Settings?) -> [(String, String)] {
    let list = { (l: [String]) in l.isEmpty ? "none" : l.map { shown($0, 100) }.joined(separator: "; ") }
    guard let o = before else { return [("Compared with", "nothing: the settings in force before are not known"), ("Monthly cap that will be in force", capText(n)), ("Closed folders that will be kept", list(n.closedFolders))] }
    var r: [(String, String)] = []
    if n.capUSD > o.capUSD + 0.000001 { r.append(("Monthly cap RAISED", "\(capText(n)) (before: \(capText(o)))")) }
    for p in o.prices {
      guard let q = n.price(p.model) else { r.append(("Price line TAKEN OUT", p.model)); continue }
      if q.input < p.input || q.output < p.output || q.cached < p.cached || q.cacheWrite < p.cacheWrite { r.append(("Prices LOWERED", "\(q.line) (before: \(p.line))")) }
    }
    let folders = o.closedFolders.filter { !n.closedFolders.contains($0) }
    if !folders.isEmpty { r.append(("Closed folders TAKEN OUT", list(folders))) }
    return r
  }
  static func capText(_ s: Settings) -> String { s.cap == 0 ? "none set (nothing is sent)" : "\(money(s.cap)) \(s.currency)\(s.currency == "USD" ? "" : " (\(money(s.capUSD)) USD at \(s.rate) \(s.currency) per USD)")" }

  // What a changed file would change, in words for the window.
  static func changes(_ n: Settings, from before: Settings?) -> [(String, String)] {
    let o = before ?? Settings(); var r: [(String, String)] = []
    if before == nil { r.append(("Compared with", "the defaults (there is no intact copy of the settings last saved)")) }
    let one = { (what: String, now: String, was: String) in if now != was { r.append((what, "\(now.isEmpty ? "none" : shown(now)) (before: \(was.isEmpty ? "none" : shown(was)))")) } }
    one("Mode", n.mode, o.mode); one("Advisor model", n.advisorModel, o.advisorModel); one("Code model", n.codeModel, o.codeModel)
    one("Thinking level, advisor On", n.advisorOn, o.advisorOn); one("Thinking level, advisor Power", n.advisorPower, o.advisorPower)
    one("Thinking level, code On", n.codeOn, o.codeOn); one("Thinking level, code Power", n.codePower, o.codePower)
    one("Monthly cap", capText(n), capText(o)); one("Challenge rounds per case", String(n.challengeRounds), String(o.challengeRounds)); one("Case time limit (minutes)", String(n.caseMinutes), String(o.caseMinutes))
    one("Archive folder", n.archiveFolder, o.archiveFolder)
    for (what, now, was) in [("Price lines", n.prices.map(\.line), o.prices.map(\.line)), ("Closed folders", n.closedFolders, o.closedFolders)] where now != was {
      let gone = was.filter { !now.contains($0) }, new = now.filter { !was.contains($0) }
      if !gone.isEmpty { r.append(("\(what) TAKEN OUT", gone.map { shown($0, 100) }.joined(separator: "; "))) }
      if !new.isEmpty { r.append(("\(what) added", new.map { shown($0, 100) }.joined(separator: "; "))) }
      if gone.isEmpty, new.isEmpty { r.append((what, "in another order")) }
    }
    return r
  }
}

// The settings as written to a file for another Mac: everything but the mode. The key is never in them.
func exportText(_ s: Settings) -> Data {
  Data((J.obj([("kind", .str("advisor settings")), ("exported", .str(isoNow())), ("settings", .obj(s.json.fields.filter { $0.0 != "about" && $0.0 != "mode" }))]).pretty() + "\n").utf8)
}
func importValues(_ d: Data, mode: String) throws -> WindowValues {
  guard let j = J.parse(d), j["kind"]?.string == "advisor settings", case .obj(let o)? = j["settings"] else { throw Say("That file is not a settings file of this connector. Nothing was imported.") }
  return try Settings.read(J.obj(o.filter { $0.0 != "mode" } + [("mode", .str(mode))]).data).values
}
