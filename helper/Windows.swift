// The windows of the connector on this Mac. They belong to this signed program, so no script beside it can put another
// text in them. The button of the Return and Escape keys does nothing; so does no answer. A button that does something
// works only once the window has been open for a second, so that a click meant for something else does not land on it.
// In the self-test mode no window opens: the text goes to windows.txt in the run folder and the answer comes from
// answers.txt there, one line for each window (a button's name; empty for no answer). For a question that also asks for
// Touch ID: "yes" (or "yes, password") for given, "yes, cancelled", "yes, failed", "yes, silent", "yes, none".
import AppKit
import LocalAuthentication

enum Outcome: Equatable {
  case yes, no, unanswered, cancelled, failed, late, unable
  func why(_ button: String) -> String {
    let b = "\"\(button)\""
    switch self {
    case .yes: return ""
    case .no: return "the user did not click \(b) on the Mac"
    case .unanswered: return "the user did not click \(b) on the Mac in time"
    case .cancelled: return "the user clicked \(b), but Touch ID or the Mac's password was then cancelled"
    case .failed: return "the user clicked \(b), but Touch ID or the Mac's password was not accepted"
    case .late: return "the user clicked \(b), but Touch ID or the Mac's password was not given within \(Int(touchSeconds)) seconds"
    case .unable: return "the user clicked \(b), but this Mac can ask for neither Touch ID nor a password"
    }
  }
}

// ---- One window -------------------------------------------------------------------------------------------------------------------
@MainActor final class Ask: NSObject {
  let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
  private let status = NSTextField(wrappingLabelWithString: ""), names: [String]
  private var buttons: [NSButton] = []
  private var settle: ((Int?) -> Void)?
  var secret: NSSecureTextField?

  init(head: String, rows: [(String, String)], text: String, buttons names: [String], secretField: Bool = false) {
    self.names = names
    super.init()
    w.title = displayName
    let h = NSTextField(wrappingLabelWithString: head); h.font = .boldSystemFont(ofSize: 14); h.preferredMaxLayoutWidth = 480
    var views: [NSView] = [h]
    if !rows.isEmpty {
      let grid = NSGridView(views: rows.map { r in
        let a = NSTextField(labelWithString: r.0); a.textColor = .secondaryLabelColor; a.alignment = .right
        let b = NSTextField(wrappingLabelWithString: r.1); b.isSelectable = false; b.preferredMaxLayoutWidth = 340
        return [a, b]
      })
      grid.column(at: 0).xPlacement = .trailing; grid.rowSpacing = 5; grid.columnSpacing = 10
      if grid.fittingSize.height > 380 {
        let s = NSScrollView(); s.hasVerticalScroller = true; s.autohidesScrollers = false; s.scrollerStyle = .legacy; s.borderType = .lineBorder; s.drawsBackground = false
        let f = Flipped(); f.addSubview(grid); grid.translatesAutoresizingMaskIntoConstraints = false; f.translatesAutoresizingMaskIntoConstraints = false
        s.documentView = f
        NSLayoutConstraint.activate([grid.topAnchor.constraint(equalTo: f.topAnchor, constant: 8), grid.leadingAnchor.constraint(equalTo: f.leadingAnchor, constant: 8), grid.trailingAnchor.constraint(equalTo: f.trailingAnchor, constant: -8), grid.bottomAnchor.constraint(equalTo: f.bottomAnchor, constant: -8),
          s.heightAnchor.constraint(equalToConstant: 380), s.widthAnchor.constraint(equalToConstant: 490)])
        views.append(s)
        views.append(NSTextField(labelWithString: "\(rows.count) rows: scroll to see them all."))
      } else { views.append(grid) }
    }
    if !text.isEmpty { let t = NSTextField(wrappingLabelWithString: text); t.isSelectable = false; t.preferredMaxLayoutWidth = 480; views.append(t) }
    if secretField {
      let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 480, height: 24)); f.placeholderString = "Paste the key here"
      f.widthAnchor.constraint(equalToConstant: 480).isActive = true
      views.append(f); secret = f
    }
    status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor; status.isSelectable = false; status.preferredMaxLayoutWidth = 480
    views.append(status)
    buttons = names.enumerated().map { i, n in let b = NSButton(title: n, target: self, action: #selector(clicked(_:))); b.tag = i; return b }
    buttons[0].keyEquivalent = "\r"
    let bar = NSStackView(views: buttons.reversed()); bar.spacing = 10
    views.append(bar)
    let all = NSStackView(views: views); all.orientation = .vertical; all.alignment = .leading; all.spacing = 14
    all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    all.widthAnchor.constraint(greaterThanOrEqualToConstant: 530).isActive = true
    w.contentView = all; w.setContentSize(all.fittingSize)
  }
  func say(_ s: String) { status.stringValue = s; if let c = w.contentView { c.layoutSubtreeIfNeeded(); w.setContentSize(c.fittingSize) } }
  @objc private func clicked(_ b: NSButton) { settle?(b.tag) }

  func show() {
    buttons.dropFirst().forEach { $0.isEnabled = false }
    w.level = .modalPanel; w.hidesOnDeactivate = false; w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    w.center(); NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
    if let s = secret { w.makeFirstResponder(s) } else { w.makeFirstResponder(nil) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in buttons.dropFirst().forEach { $0.isEnabled = true } }
  }
  // The button clicked, or nil when the time ran out.
  func answer(seconds: Double) async -> Int? {
    let r: Int? = await withCheckedContinuation { c in
      var over = false
      let end = { (i: Int?) in if !over { over = true; c.resume(returning: i) } }
      settle = end
      Windows.closing = { end(nil) }
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { end(nil) }
    }
    settle = nil
    return r
  }
  // Touch ID or this Mac's password, with the window and its details still open. The first button still ends it.
  func confirm(_ reason: String) async -> Outcome {
    buttons.dropFirst().forEach { $0.isEnabled = false }
    say("Waiting for Touch ID or this Mac's password (\(Int(touchSeconds)) seconds). \"\(names[0])\" ends it.")
    let ctx = LAContext()
    return await Windows.settled(stop: { ctx.invalidate() }, click: { self.settle = $0 }) { done in
      ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, e in
        let code = ok ? nil : (e as? LAError)?.code ?? .authenticationFailed
        DispatchQueue.main.async { done(code) }
      }
    }
  }
  func close() { settle = nil; secret?.stringValue = ""; w.orderOut(nil) }
}
private final class Flipped: NSView { override var isFlipped: Bool { true } }

let touchSeconds = testNumber("ADVISOR_TOUCH_MS", 45_000) / 1000, windowSeconds = 120.0

@MainActor enum Windows {
  static var closing: () -> Void = {} // ends the window that is open when the connector stops
  static let lockName = "window-helper.lock"

  static func settled(stop: @escaping () -> Void, click: (@escaping (Int?) -> Void) -> Void, _ evaluate: (@escaping (LAError.Code?) -> Void) -> Void) async -> Outcome {
    await withCheckedContinuation { c in
      var over = false
      let end = { (o: Outcome) in if !over { over = true; stop(); c.resume(returning: o) } }
      click { _ in end(.no) }
      closing = { end(.unanswered) }
      DispatchQueue.main.asyncAfter(deadline: .now() + touchSeconds) { end(.late) }
      evaluate { code in
        switch code {
        case nil: end(.yes)
        case .userCancel?, .appCancel?, .systemCancel?, .userFallback?: end(.cancelled)
        case .passcodeNotSet?, .notInteractive?: end(.unable)
        default: end(.failed)
        }
      }
    }
  }

  // ---- Stand-ins --------------------------------------------------------------------------------------------------------------------
  static func standIn(_ kind: String, _ text: String) -> String {
    let dir = selfTest!.standIns; mkdir(dir, 0o700)
    let fd = open(dir + "/windows.txt", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
    if fd >= 0 { _ = "[\(kind)]\n\(text)\n=====\n".withCString { write(fd, $0, strlen($0)) }; close(fd) }
    var lines = String(decoding: readFile(dir + "/answers.txt") ?? Data(), as: UTF8.self).components(separatedBy: "\n")
    let a = lines.removeFirst()
    try? writeFile(dir + "/answers.txt", Data(lines.joined(separator: "\n").utf8))
    return a.trimmingCharacters(in: .whitespaces)
  }
  private static func words(_ head: String, _ rows: [(String, String)], _ text: String, _ buttons: [String]) -> String {
    ([displayName, head] + rows.map { "\($0.0): \($0.1)" } + [text, buttons.map { "[\($0)]" }.joined(separator: " ")]).filter { !$0.isEmpty }.joined(separator: "\n")
  }

  // ---- Settings that loosen a protection: a click, then Touch ID or the Mac's password. The caller holds the windows' lock. --------
  static func mayLoosen(_ rows: [(String, String)]) async -> Bool {
    if rows.isEmpty { return true }
    let head = "These settings loosen a protection. Keep them?", doIt = "Keep them", reason = "keep settings that loosen a protection"
    let text = "\"\(doIt)\" then asks for Touch ID or this Mac's password. Nothing is kept unless you click \"\(doIt)\" and confirm."
    var o: Outcome
    if selfTest != nil {
      let a = standIn("loosen", words(head, rows, text, ["Do nothing", doIt]))
      if !a.hasPrefix("yes") { o = .no } else {
        o = await settled(stop: {}, click: { _ in }) { done in
          switch a {
          case "yes", "yes, password": done(nil)
          case "yes, cancelled": done(.userCancel)
          case "yes, failed": done(.authenticationFailed)
          case "yes, none": done(.passcodeNotSet)
          default: break
          }
        }
      }
    } else {
      let w = Ask(head: head, rows: rows, text: text, buttons: ["Do nothing", doIt])
      defer { w.close() }
      w.say("Left unanswered for 2 minutes, it keeps nothing."); w.show()
      if let i = await w.answer(seconds: windowSeconds), i == 1 { o = await w.confirm(reason) } else { o = .no }
    }
    log("SETTINGS", o == .yes ? "loosened" : "not loosened", o == .yes ? "confirmed with Touch ID or the Mac's password: \(rows.map(\.0).joined(separator: "; "))" : o.why(doIt))
    return o == .yes
  }
  static let notConfirmed = "these settings loosen a protection, and that was not confirmed with Touch ID or this Mac's password"

  // ---- A choice of up to three buttons: the first does nothing, and is the answer when there is none -----------------------------------
  static func choose(_ head: String, _ rows: [(String, String)], _ text: String, _ buttons: [String], seconds: Double = windowSeconds, locked: Bool = false) async -> String {
    var lock: FileLock?
    if !locked { lock = await FileLock.wait(lockName, seconds: selfTest == nil ? 10 : 2); if lock == nil { return buttons[0] } }
    defer { lock?.release() }
    if selfTest != nil { let a = standIn("choice", words(head, rows, text, buttons)); return buttons.contains(a) ? a : buttons[0] }
    let a = Ask(head: head, rows: rows, text: text, buttons: buttons)
    defer { a.close() }
    if buttons.count > 1 { a.say("Left unanswered for \(Int(seconds / 60)) minutes, it counts as \"\(buttons[0])\".") }
    a.show()
    let i = await a.answer(seconds: seconds) ?? 0
    return lock?.intact != false ? buttons[i] : buttons[0]
  }

  // ---- The key: typed (or pasted) only here --------------------------------------------------------------------------------------------------
  // The key never passes through the connector or Claude. The field hides it; it is checked with Google by one free request
  // before it is kept, and cleared from the window as soon as it is.
  static func askKey() async -> String? {
    let head = "Enter the Google key for \(displayName) on this Mac"
    let text = "Paste the API key of your Google AI Studio project (paid tier). It is kept in this Mac's Keychain only: never in a file, a chat, the log or the archive, and never shown again. It is checked with Google by one free request before it is kept.\n\nAt Google: switch request logging off on the Logs page of Google AI Studio (new projects have it on), and never share a dataset with Google. The connector cannot see that setting."
    if selfTest != nil {
      // A made-up answer in quotes is read as JSON text, so that a self-check can type a line break into the key.
      var a = standIn("key", words(head, [], text, ["Cancel", "Store the key"]))
      if a.hasPrefix("\""), let j = (try? JSONSerialization.jsonObject(with: Data(a.utf8), options: .fragmentsAllowed)) as? String { a = j }
      a = a.trimmingCharacters(in: .whitespacesAndNewlines)
      return a.isEmpty ? nil : a
    }
    let w = Ask(head: head, rows: [], text: text, buttons: ["Cancel", "Store the key"], secretField: true)
    defer { w.close() }
    w.show()
    guard let i = await w.answer(seconds: 300), i == 1 else { return nil }
    let k = (w.secret?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return k.isEmpty ? nil : k
  }

  // ---- Settings changed outside the connector ----------------------------------------------------------------------------------------------
  private static var offering = false
  static func offerDecision() {
    if offering || macLocked() { return } // nobody can answer it; it is offered again at the next look
    offering = true
    Task {
      defer { offering = false }
      guard let lock = FileLock.now(lockName) else { return }
      defer { lock.release() }
      guard await SettingsFile.look().state == "changed" else { return }
      _ = await decide(seconds: 600)
    }
  }
  // Asks, and does what is chosen. Returns what was decided: "", "accepted", "undone", or a problem in words.
  static func decide(seconds: Double) async -> (done: String, problem: String) {
    // Read once: what is shown here is what Accept keeps, whatever becomes of the file meanwhile.
    var new: Settings?, unusable = "the settings file is missing"
    if let d = readFile(SettingsFile.file) { do { new = try Settings.read(d) } catch { unusable = (error as? Say)?.text ?? "not readable" } }
    let rows = new.map { n -> [(String, String)] in let r = SettingsFile.changes(n, from: SettingsFile.lastSaved()); return r.isEmpty ? [("Differences", "none in the settings, only in how the file is written")] : r } ?? [("The file as it is now", "cannot be used: \(shown(unusable, 400))")]
    let a = await choose("Settings were changed outside the connector.", rows, "The settings file of \(displayName) on this Mac is not the one saved in the settings window. Until you decide, the connector sends nothing to Google.\n\n\"Undo\" goes back to the settings last saved in the window. \"Accept\" puts every change listed above in force: choose it only if you made them yourself. What loosens a protection then also needs Touch ID or this Mac's password.", ["Decide later", "Undo", "Accept"], seconds: seconds, locked: true)
    if a == "Accept" {
      guard let new else { log("SETTINGS", "not accepted", "the file cannot be used: \(unusable)"); _ = await choose("The changed settings cannot be used.", [], "\(shown(unusable, 400))\n\nUse Undo, or open the settings window.", ["OK"], locked: true); return ("", unusable) }
      guard await mayLoosen(SettingsFile.loosened(new, from: SettingsFile.lastSaved())) else { return ("", "the changed settings were not accepted: \(notConfirmed)") }
      do { try SettingsFile.save(new); log("SETTINGS", "accepted", "by the user's click: \(rows.map { "\($0.0): \($0.1)" }.joined(separator: " / "))"); return ("accepted", "") } catch { return ("", (error as? Say)?.text ?? "not saved") }
    }
    if a == "Undo" {
      guard let last = SettingsFile.lastSaved() else { log("SETTINGS", "undo failed", "no intact copy of the last saved settings"); _ = await choose("There is no intact copy of the settings last saved.", [], "Open the settings window to set them again.", ["OK"], locked: true); return ("", "there is no intact copy of the settings last saved") }
      do { try SettingsFile.save(last); log("SETTINGS", "undone", "went back to the settings last saved, by the user's click"); return ("undone", "") } catch { return ("", (error as? Say)?.text ?? "not saved") }
    }
    log("SETTINGS", "changed outside", "the user has not decided yet")
    return ("", "")
  }

  // ---- The settings window, and a file to copy the settings with ------------------------------------------------------------------------------
  static func settings(_ v: WindowValues, message: String, key: String, shownMode: String) async -> (action: String, values: WindowValues, shownMode: String) {
    if selfTest != nil {
      let a = J.parse(standIn("settings", J.obj([("message", .str(message)), ("key", .str(key)), ("mode", .str(v.mode)), ("cap", .str(v.cap)), ("closed_folders", .strings(v.closedFolders))]).text))
      // A made-up click in the menu bar while the window is open (for the self-check of a Save that must keep it).
      if let m = a?["meanwhile_mode"]?.string { _ = try? await SettingsFile.setMode(m, by: "a click in the menu bar") }
      return (a?["action"]?.string ?? "cancel", a?["values"].map { WindowValues($0) } ?? v, shownMode)
    }
    let w = SettingsWindow(v, message: message, key: key, shownMode: shownMode)
    return await w.run()
  }
  static func pickToWrite(_ name: String) async -> String? {
    if selfTest != nil { let a = standIn("pick-write", name); return a.isEmpty ? nil : a }
    let p = NSSavePanel(); p.message = "Export the settings to"; p.nameFieldStringValue = name; p.level = .modalPanel; NSApp.activate(ignoringOtherApps: true)
    return await p.begin() == .OK ? p.url?.path : nil
  }
  static func pickToRead() async -> String? {
    if selfTest != nil { let a = standIn("pick-read", "settings"); return a.isEmpty ? nil : a }
    let p = NSOpenPanel(); p.message = "Import settings from"; p.allowedContentTypes = [.json]; p.level = .modalPanel; NSApp.activate(ignoringOtherApps: true)
    return await p.begin() == .OK ? p.url?.path : nil
  }
}

// Cut, copy and paste in the settings window: a program without a menu has none.
@MainActor func giveEditMenu() {
  let m = NSMenu(), e = NSMenu(title: "Edit"), i = NSMenuItem()
  for (t, s, k) in [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] { e.addItem(withTitle: t, action: s, keyEquivalent: k) }
  i.submenu = e; m.addItem(NSMenuItem()); m.addItem(i); NSApp.mainMenu = m
}
