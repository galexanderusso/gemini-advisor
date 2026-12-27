// The gate. Every request to Google comes through here, and the body is put together here, from checked parts only:
// the model and thinking level of the settings, the standing instruction, the input (text, PDF and pictures, and the
// earlier replies of the same case), and the reply structure. No other field can be sent: never `tools`, never a
// grounding or search field, never an address. Before anything is sent: the settings must be in force, the mode On or Power, a
// key stored, the self-check passed on this Mac for this version, the monthly cap not reached and no wait asked by Google.
// Collecting, cancelling and deleting a round already sent are allowed in either mode: they send nothing new.
import Foundation

@MainActor enum Gate {
  // ---- What the connector is told about the settings -----------------------------------------------------------------------
  static func state(offer: Bool) async -> [(String, J)] {
    Store.move()
    let seen = await SettingsFile.look()
    if seen.state == "changed", offer { Windows.offerDecision() }
    // Not known is never told as "none": what the Keychain would not give is named in `unread`, and the mode is then empty.
    // `closed` says why: "locked" until the Mac is unlocked, "keychain" for any other refusal.
    var stored = false, unread: [String] = [], problem = seen.problem, why = seen.unread ? seen.state : ""
    let closed = { (what: String, e: Error) in
      unread.append(what)
      if why.isEmpty { why = (e as? Say)?.kind == "locked" ? "locked" : "keychain"; problem = (e as? Say)?.text ?? "The Keychain could not be read." }
    }
    do { stored = try Store.keyStored() } catch { closed("key", error) }
    let s = seen.settings
    if seen.unread { unread.append("settings") }
    if seen.state == "ok", let s { await Others.look(s) }
    let wait = Spend.waitUntil()
    var spend: J = .null
    if let s { do { spend = try Spend.state(s) } catch { closed("spend", error) } }
    return [("state", .str(seen.state)), ("problem", .str(problem)), ("unread", .strings(unread)), ("closed", .str(why)), ("mode", .str(seen.unread ? "" : s?.mode ?? "off")), ("key_stored", .bool(stored)), ("key_stored_at", .str(stored ? Store.keyStoredAt() : "")),
            ("settings", s?.json ?? .null), ("spend", spend), ("wait_until_ms", .num(String(Int(wait)))), ("client", .str(clientName())),
            ("archive_note", .str("")), ("kept", Store.classes()), ("mac_locked", .bool(macLocked()))]
  }

  private static func inForce() async throws -> Settings {
    let seen = await SettingsFile.look()
    if seen.unread { throw Say("Nothing was sent: \(seen.problem)", kind: "locked") }
    guard seen.state == "ok", let s = seen.settings else { throw Say("Nothing was sent: the settings are not in order (\(seen.problem)).", kind: "settings") }
    return s
  }
  // What must hold before anything of a case leaves this Mac, for the token counter as for a round: the mode On or Power, the
  // self-check passed here, the cap not reached, no wait asked by Google.
  private static func mayAsk(_ s: Settings) throws {
    guard s.mode == "on" || s.mode == "power" else { throw Say("\(displayName) is switched OFF on this Mac, so nothing was sent to Google.", kind: "off") }
    guard checkedHere() else { throw Say("The connector has not passed its self-check on this Mac for version \(helperVersion), so nothing was sent to Google.", kind: "selfcheck") }
    let sp: J
    do { sp = try Spend.state(s) } catch { throw Say("Nothing was sent: \((error as? Say)?.text ?? "the spend of the month could not be read.")", kind: "locked") }
    if sp["reached"]?.isTrue == true { throw Say(s.cap <= 0 ? "No monthly cap is set on this Mac, so nothing is sent. The user sets one in the settings window." : "The monthly cap is reached (\(sp["text"]?.string ?? "")), so no new case or challenge round is sent until the 1st of next month.", kind: "cap") }
    let wait = Spend.waitUntil() - nowMs()
    if wait > 0 { throw Say("Google asked the connector to wait; \(Int(wait / 1000) + 1) s are left. The round waits its turn.", kind: "wait", detail: "local") }
  }
  private static func theKey() throws -> String {
    guard let k = try Store.key(), Store.validKey(k) else { throw Say("No Google key is stored on this Mac, so nothing was sent. The user enters it in the connector's settings window, never in a chat.", kind: "nokey") }
    return k
  }
  // The self-check record, as the connector writes it (core/setup.js). The gate reads it itself. The pass must be this
  // copy's own: the record names the helper it was passed with, and a pass by a test build or by another signing of the
  // same version does not count.
  static func checkedHere() -> Bool {
    if testSetting("ADVISOR_GATE") == "off" { return true }
    guard !ownSeal.isEmpty, let j = J.parse(readFile(dataFile("self-check.json")) ?? Data()) else { return false }
    var b = [CChar](repeating: 0, count: 256); gethostname(&b, 255)
    return j["passed"]?.isTrue == true && j["version"]?.string == helperVersion && j["host"]?.string == String(cString: b) && j["helper"]?.string == ownSeal
  }

  // ---- The parts of a request --------------------------------------------------------------------------------------------
  private static let b64 = "[A-Za-z0-9+/]*={0,2}"
  private static func content(_ c: J, user: Bool) throws -> J {
    guard case .obj(let o) = c, let t = o.first(where: { $0.0 == "type" })?.1.string else { throw Say("A part of the request is not understood.", kind: "refused") }
    let keys = Set(o.map(\.0))
    switch t {
    case "text":
      guard let s = c["text"]?.string else { throw Say("A text part of the request holds no text.", kind: "refused") }
      // Only the text, whatever else came with a reply.
      if user { guard keys == ["type", "text"] else { throw Say("A text part of the request carries a field it may not carry.", kind: "refused") } }
      return .obj([("type", .str("text")), ("text", .str(s))])
    case "document", "image":
      guard user, keys == ["type", "data", "mime_type"], let d = c["data"]?.string, let m = c["mime_type"]?.string, !d.isEmpty, d.count % 4 == 0, d.count <= 70 * 1024 * 1024 else { throw Say("A file part of the request is not understood, or is over 50 MB.", kind: "refused") }
      guard t == "document" ? documentKinds.contains(m) : ["image/png", "image/jpeg", "image/webp", "image/gif", "image/heic", "image/heif", "image/avif"].contains(m) else { throw Say("A file of a kind the connector does not send (\(shown(m, 40))).", kind: "refused") }
      return .obj([("type", .str(t)), ("data", .str(d)), ("mime_type", .str(m))])
    default: throw Say("A part of the request is of a kind the connector never sends (\(shown(t, 40))).", kind: "refused")
    }
  }
  // The input: the steps of the case, as the connector made them. A user step holds text and files; a reply step of
  // Gemini's holds its text; a thought step its signature and summary, unchanged, as Google asks for a conversation sent
  // again. Nothing else.
  static func input(_ j: J?) throws -> J {
    let steps = j?.list ?? []
    guard !steps.isEmpty, steps.count <= 64, steps.first?["type"]?.string == "user_input" else { throw Say("The case's input is not understood.", kind: "refused") }
    var total = 0
    let out: [J] = try steps.map { st in
      guard case .obj(let o) = st, let t = st["type"]?.string else { throw Say("A step of the case is not understood.", kind: "refused") }
      let keys = Set(o.map(\.0))
      switch t {
      case "user_input", "model_output":
        guard keys.isSubset(of: ["type", "content"]), let c = st["content"]?.list, !c.isEmpty, c.count <= 400 else { throw Say("A step of the case is not understood.", kind: "refused") }
        // Of a reply of Gemini's only its text goes back.
        let parts = try (t == "user_input" ? c : c.filter { $0["type"]?.string == "text" }).map { try content($0, user: t == "user_input") }
        guard !parts.isEmpty else { throw Say("An earlier reply of the case holds no text.", kind: "refused") }
        total += parts.reduce(0) { $0 + ($1["text"]?.string?.utf8.count ?? $1["data"]?.string?.count ?? 0) }
        return .obj([("type", .str(t)), ("content", .arr(parts))])
      case "thought":
        guard keys.isSubset(of: ["type", "signature", "summary"]) else { throw Say("A thought step of an earlier reply carries a field it may not carry.", kind: "refused") }
        var f: [(String, J)] = [("type", .str("thought"))]
        if let s = st["signature"]?.string { guard s.count <= 4 * 1024 * 1024 else { throw Say("A thought step of an earlier reply is too large.", kind: "refused") }; f.append(("signature", .str(s))) }
        if let sm = st["summary"] { f.append(("summary", .arr(try sm.list.map { try content($0, user: false) }))) }
        return .obj(f)
      default: throw Say("A step of a kind the connector never sends (\(shown(t, 40))).", kind: "refused")
      }
    }
    guard total <= 140 * 1024 * 1024 else { throw Say("The case is over 100 MB as it would travel; Google takes at most 100 MB in one request. Nothing was sent.", kind: "size") }
    return .arr(out)
  }
  // The model is the one of the role in the settings; the thinking level is the settings' level of the role for the switch
  // as it stood when the round was started (Revision 5: a round opened or added in Power goes at Power, also if it waits
  // its turn). The request names that state, on or power, never a level, and nothing goes while the switch is Off (mayAsk).
  // The connector is told which level went. A model that is no longer the role's model is refused.
  private static func modelAndLevel(_ q: J, _ s: Settings) throws -> (model: String, level: String, mode: String) {
    guard q["level"] == nil else { throw Say("A request may not name its thinking level: the switch alone sets it. Nothing was sent.", kind: "refused") }
    let role = q["role"]?.string ?? ""
    guard role == "advisor" || role == "code" else { throw Say("The role of the round is not understood. Nothing was sent.", kind: "refused") }
    let m = s.model(role: role), asked = q["model"]?.string ?? ""
    guard !m.isEmpty, asked == m else { throw Say("The model of this case (\(shown(asked, 60))) is no longer the \(role) model of the settings of this Mac (\(m.isEmpty ? "none set" : m)). Nothing was sent. Open a new case.", kind: "refused") }
    guard s.mode != "off" else { throw Say("\(displayName) is switched OFF on this Mac, so nothing was sent to Google.", kind: "off") }
    let started = q["mode"]?.string ?? ""
    guard started == "on" || started == "power", let l = s.level(role: role, mode: started) else { throw Say("The state of the switch when the round was started (on or power) did not come. Nothing was sent.", kind: "refused") }
    return (m, l, started)
  }
  private static func instruction(_ q: J) throws -> String {
    guard let s = q["system"]?.string, !s.isEmpty, s.count <= 20_000 else { throw Say("The standing instruction did not come whole.", kind: "refused") }
    return s
  }
  private static func schema(_ q: J) throws -> J {
    guard let sc = q["schema"], case .obj = sc, sc.text.utf8.count <= 16_384 else { throw Say("The reply structure did not come whole.", kind: "refused") }
    return sc
  }
  // The kinds of file a document part may be: PDF, and the Office and OpenDocument files Google lists for its models.
  static let documentKinds: Set<String> = ["application/pdf",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "application/vnd.openxmlformats-officedocument.wordprocessingml.template",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "application/msword", "application/vnd.ms-excel", "application/vnd.ms-powerpoint",
    "application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.spreadsheet", "application/vnd.oasis.opendocument.presentation"]
  // The body of a round: these fields and no others. Cache writes are switched off on every round (Google bills them from
  // 12 January 2027 and reports no figure for them), so the cost worked out from Google's figures is the cost billed.
  // It is fixed here: not a setting, not an input of any tool. If Google refuses it, nothing is sent without it.
  static func body(model: String, level: String, system: String, input: J, schema: J) -> J {
    .obj([("model", .str(model)), ("input", input), ("system_instruction", .str(system)),
          ("generation_config", .obj([("thinking_level", .str(level))])),
          ("response_format", .obj([("type", .str("text")), ("mime_type", .str("application/json")), ("schema", schema)])),
          ("cache_control", .obj([("mode", .str("off"))])),
          ("background", .bool(true)), ("store", .bool(true))])
  }
  // The body as it is archived: every file replaced by its size and SHA-256 (the files themselves are copied beside it).
  static func archived(_ b: J) -> J {
    switch b {
    case .arr(let a): return .arr(a.map(archived))
    case .obj(let o):
      if let d = b["data"]?.string { return .obj(o.map { $0.0 == "data" ? ("data", .str("[file of \(d.count / 4 * 3) bytes, sha256 \(sha256(Data(base64Encoded: d) ?? Data()))]")) : ($0.0, archived($0.1)) }) }
      return .obj(o.map { ($0.0, archived($0.1)) })
    default: return b
    }
  }

  // ---- Google's refusals, in words -----------------------------------------------------------------------------------------
  static func refusal(_ a: Answer, model: String) -> Say {
    let j = J.parse(a.body), e = j?["error"]
    let code = e?["status"]?.string ?? e?["code"]?.words ?? ""
    let msg = shown(e?["message"]?.string ?? String(decoding: a.body.prefix(300), as: UTF8.self), 400)
    let both = "\(code) \(msg)"
    switch a.status {
    case 400:
      if msg.contains("cache_control") { return Say("Google refused the setting that switches cache writes off (\(code)): \(msg) The connector does not send a round without it, so nothing was sent. Nothing was charged.", kind: "google", status: 400, detail: code) }
      return Say("Google refused the request as not valid (\(code)): \(msg)", kind: "google", status: 400, detail: code)
    case 401: return Say("Google did not accept the key stored on this Mac (\(code)). The user checks it, or enters a new one, in the settings window. \(msg)", kind: "google", status: 401, detail: code)
    case 402: return Say("Google asks for payment before it answers (\(code)): billing on the Google account is not in order. \(msg)", kind: "google", status: 402, detail: code)
    case 403:
      if both.uppercased().contains("FREE_TIER") || both.lowercased().contains("billing") { return Say("Google refused: the key's project is not on the paid tier (\(code)). The connector uses paid keys only, so that requests are not used to improve Google's products. \(msg)", kind: "google", status: 403, detail: code) }
      return Say("Google refused permission (\(code)): \(msg)", kind: "google", status: 403, detail: code)
    case 404: return Say("Google does not know \(shown(model, 60)), or that round (\(code)): \(msg)", kind: "google", status: 404, detail: code)
    case 413: return Say("Google refused the request as too large (\(code)): \(msg)", kind: "size", status: 413, detail: code)
    case 429:
      let after = Double(a.headers["retry-after"] ?? "").flatMap { $0 > 0 && $0 < 3600 ? $0 : nil }
      Spend.setWait(seconds: after ?? 60, why: "\(code) \(msg)")
      return Say("Google asked the connector to wait (\(code)\(after.map { "; Retry-After \(Int($0)) s" } ?? "; no time given, so 60 s")): \(msg)", kind: "wait", status: 429, detail: code)
    default:
      return Say("Google answered with an error (HTTP \(a.status)\(code.isEmpty ? "" : ", \(code)")): \(msg)", kind: "google", status: a.status, detail: code)
    }
  }

  // ---- The requests ----------------------------------------------------------------------------------------------------------
  static func count(_ q: J) async throws -> [(String, J)] {
    let s = try await inForce(); let key = try theKey()
    await Others.look(s)
    try mayAsk(s) // the counter receives the whole case: the same gate as a round
    let model = q["model"]?.string ?? ""
    guard model == s.model(role: q["role"]?.string ?? "") else { throw Say("That model is not the one of its role in the settings of this Mac.", kind: "refused") }
    let inp = try input(q["input"]), sys = try instruction(q)
    // Google's counter takes the older shape: contents with parts.
    let contents: [J] = inp.list.compactMap { st in
      let t = st["type"]?.string ?? ""
      guard t == "user_input" || t == "model_output" else { return nil }
      let parts: [J] = st["content"]!.list.map { c in
        if let x = c["text"]?.string { return .obj([("text", .str(x))]) }
        return .obj([("inline_data", .obj([("mime_type", c["mime_type"] ?? .null), ("data", c["data"] ?? .null)]))])
      }
      return .obj([("role", .str(t == "user_input" ? "user" : "model")), ("parts", .arr(parts))])
    }
    let b = J.obj([("generateContentRequest", .obj([("model", .str("models/\(model)")), ("contents", .arr(contents)), ("systemInstruction", .obj([("parts", .arr([.obj([("text", .str(sys))])]))]))]))])
    do {
      let a = try await google("POST", "/v1beta/models/\(model):countTokens", key: key, body: b.data, seconds: 90, what: "count")
      guard a.status == 200, let n = J.parse(a.body)?["totalTokens"]?.number else { let r = refusal(a, model: model); if [401, 402, 403, 429].contains(a.status) { throw r }; return [("tokens", .null), ("why", .str(r.text))] }
      return [("tokens", .num(String(Int(n))))]
    } catch let e as Say where e.kind == "doubt" || e.kind == "unreached" { return [("tokens", .null), ("why", .str(e.text))] }
  }

  static func send(_ q: J) async throws -> [(String, J)] {
    let s = try await inForce()
    await Others.look(s, now: true)
    try mayAsk(s)
    let key = try theKey()
    let (model, level, mode) = try modelAndLevel(q, s)
    let body = Gate.body(model: model, level: level, system: try instruction(q), input: try input(q["input"]), schema: try schema(q))
    let data = body.data
    let caseId = shown(q["case_id"]?.string ?? "?", 40), round = q["round"]?.words ?? "?"
    // Recorded before it goes, and again with Google's ID as soon as it has one: a round whose answer the connector never
    // received is found again by its case and round, collected, counted and deleted.
    try await Sent.attempt(caseId: q["case_id"]?.string ?? "", round: Int(q["round"]?.number ?? 0), model: model)
    var attempts = 0
    while true {
      attempts += 1
      do {
        let a = try await google("POST", "/v1beta/interactions", key: key, body: data, seconds: 180, what: "send \(caseId) round \(round)")
        guard a.status == 200 || a.status == 201 else { throw refusal(a, model: model) }
        guard let id = J.parse(a.body)?["id"]?.string, matches(id, "[A-Za-z0-9_.-]{1,200}") else { throw noAnswer("Google answered without the ID of the round, so it cannot be collected. It is not sent again; it may still be charged.") }
        try? await Sent.got(caseId: q["case_id"]?.string ?? "", round: Int(q["round"]?.number ?? 0), id: id, model: model)
        log("SENT", caseId, "round \(round): Google's ID \(id), \(model) at \(level) (\(modeShort(mode)))")
        return [("interaction_id", .str(id)), ("attempts", .num(String(attempts))), ("model", .str(model)), ("level", .str(level)), ("mode", .str(mode)), ("sent", archived(body)), ("status", .str(J.parse(a.body)?["status"]?.string ?? ""))]
      } catch let e as Say where e.kind == "unreached" && attempts == 1 && !e.text.contains("certificate") {
        // The connection failed before anything was sent: sent again once, after a moment.
        log("RESEND", caseId, "round \(round): \(e.text); sent again once")
        await pause(testNumber("ADVISOR_RESEND_MS", 3000) / 1000)
      }
    }
  }

  private static func id(_ q: J) throws -> String {
    guard let id = q["interaction"]?.string, matches(id, "[A-Za-z0-9_.-]{1,200}") else { throw Say("That is not an ID of a round at Google.", kind: "refused") }
    return id
  }
  // A round's state. When it has ended, its cost is counted (once, whoever asks) and the reply handed over.
  static let finalStates = ["completed", "failed", "cancelled", "incomplete", "requires_continuation", "requires_action"]
  static func get(_ q: J) async throws -> [(String, J)] {
    try await look(key: try theKey(), id: try id(q), caseId: q["case_id"]?.string ?? "", round: Int(q["round"]?.number ?? 0), asked: q["model"]?.string ?? "")
  }
  private static func look(key: String, id: String, caseId: String, round: Int, asked: String) async throws -> [(String, J)] {
    let a = try await google("GET", "/v1beta/interactions/\(id)", key: key, seconds: 40, what: "look \(shown(caseId.isEmpty ? "?" : caseId, 40))")
    guard a.status == 200, let j = J.parse(a.body) else { throw refusal(a, model: asked) }
    let st = j["status"]?.string ?? ""
    var out: [(String, J)] = [("status", .str(st))]
    guard finalStates.contains(st) else { return out }
    let u = Usage(j["usage"])
    // Never priced or counted by the defaults because the Keychain is closed: Google keeps the round, and it is looked at
    // again.
    let seen = await SettingsFile.look()
    if seen.unread { throw Say(seen.problem, kind: "locked") }
    var known = seen.settings ?? SettingsFile.lastSaved()
    if known == nil { _ = try Store.get(.settings); known = SettingsFile.lastSaved() }
    let s = known ?? Settings()
    // Priced by the model this helper sent the round with, not by what it is told now.
    let model = Sent.model(id) ?? asked
    var p = s.price(model), note = ""
    if p == nil { p = s.prices.max { $0.output < $1.output }; note = " (no price line for \(model); counted at the highest price in the table)" }
    let usd = p.map { u.usd($0) } ?? 0
    let c = try await Spend.count(id: id, usd: usd, caseId: caseId, round: round, model: model)
    out += [("usage", u.json), ("raw", j), ("errors", j["errors"] ?? .arr([])),
            ("charge", .obj([("usd", .num(String(format: "%.6f", c.usd))), ("text", .str(Spend.words(c.usd, s) + note)), ("counted_now", .bool(c.now))]))]
    if c.now {
      if seen.state == "ok" { await Others.look(s, now: true) }
      if let sp = try? Spend.state(s), sp["warn"]?.isTrue == true { Warn.once(s, sp) }
    }
    return out
  }
  static func cancel(_ q: J) async throws -> [(String, J)] {
    let key = try theKey(), id = try id(q)
    let a = try await google("POST", "/v1beta/interactions/\(id)/cancel", key: key, body: Data("{}".utf8), seconds: 30, what: "cancel")
    guard a.status == 200 else { throw refusal(a, model: "") }
    return [("status", .str(J.parse(a.body)?["status"]?.string ?? ""))]
  }
  // Deleted only once its cost is counted: a round never collected is looked at first, and a round still running is
  // not deleted.
  static func delete(_ q: J) async throws -> [(String, J)] {
    let key = try theKey(), id = try id(q)
    if !Spend.counted(id) {
      let r = try await look(key: key, id: id, caseId: q["case_id"]?.string ?? "", round: Int(q["round"]?.number ?? 0), asked: q["model"]?.string ?? "")
      guard finalStates.contains(r.first { $0.0 == "status" }?.1.string ?? "") else { throw Say("That round is still running at Google, so it was not deleted.", kind: "refused") }
    }
    let a = try await google("DELETE", "/v1beta/interactions/\(id)", key: key, seconds: 30, what: "delete")
    guard a.status == 200 || a.status == 204 else { throw refusal(a, model: "") }
    return []
  }
  // Whether a key works: one free request, for the advisor model if one is chosen, else for Google's list of models.
  static func tryKey(_ key: String, model: String) async -> String {
    do {
      let a = try await google("GET", model.isEmpty ? "/v1beta/models?pageSize=1" : "/v1beta/models/\(model)", key: key, seconds: 30, what: "try the key")
      if a.status == 200 { return "" }
      // Google answers a key it does not know with 400 (API_KEY_INVALID) or 401. A key made a moment ago can take about a
      // minute to work (Google's page "Using Gemini API keys").
      let r = refusal(a, model: model), raw = String(decoding: a.body.prefix(4096), as: UTF8.self)
      let said = shown(J.parse(a.body)?["error"]?["message"]?.string ?? "", 300)
      if a.status == 401 || (a.status == 400 && (raw.contains("API_KEY_INVALID") || raw.lowercased().contains("api key not valid"))) {
        return "Google did not accept the key (HTTP \(a.status)\(r.detail.isEmpty ? "" : ", \(r.detail)")). A key made a moment ago can take about a minute to work: wait a minute and enter it again. If it still fails, copy it again with Copy key in Google AI Studio.\(said.isEmpty ? "" : " Google said: \(said)")"
      }
      return r.text
    } catch { return (error as? Say)?.text ?? "Google could not be reached." }
  }
}

// The warning at 80 per cent of the cap: once a month, as a notification.
@MainActor enum Warn {
  static func once(_ s: Settings, _ sp: J) {
    let f = dataFile("spend/warned-\(Spend.month()).txt")
    let level = sp["reached"]?.isTrue == true ? "100" : "80"
    if (String(decoding: readFile(f) ?? Data(), as: UTF8.self)).contains(level) { return }
    try? writeFile(f, Data(((String(decoding: readFile(f) ?? Data(), as: UTF8.self)) + level + "\n").utf8))
    log("CAP", "\(level)%", sp["text"]?.string ?? "")
    Notify.post(level == "100" ? "\(displayName): the monthly cap is reached" : "\(displayName): 80% of the monthly cap", sp["text"]?.string ?? "")
  }
}
