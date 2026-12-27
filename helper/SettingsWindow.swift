// The settings window: the only place where the settings are changed (the mode also in the menu bar and by a tool), and
// only by the user's click on Save. The key is entered from here, in a window of its own, and never shown.
import AppKit

@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
  let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 740, height: 590), styleMask: [.titled], backing: .buffered, defer: false)
  let tabs = NSTabView(frame: NSRect(x: 20, y: 60, width: 700, height: 450))
  private let start: WindowValues
  // The mode in force as this window last showed it. A Save changes the mode only when the user picked another one here
  // (Flow.swift); a change made elsewhere meanwhile (the menu bar, a tool) is shown here within a second.
  private(set) var shownMode: String
  private var modeTimer: Timer?
  private var done: CheckedContinuation<String, Never>?
  private var mode = NSPopUpButton(), advisor = NSTextField(), codeModel = NSTextField(), advisorOn = NSPopUpButton(), advisorPower = NSPopUpButton(), codeOn = NSPopUpButton(), codePower = NSPopUpButton()
  private var cap = NSTextField(), currency = NSComboBox(), rate = NSTextField(), rounds = NSTextField(), minutes = NSTextField(), archive = NSTextField(), head = NSTextField()
  private var prices = NSTextView(), closed = NSTextView()

  init(_ v: WindowValues, message: String, key: String, shownMode: String) {
    start = v; self.shownMode = shownMode
    super.init()
    w.title = "\(displayName) settings"; w.delegate = self
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: 590)); w.contentView = root
    head = label(root, message.isEmpty ? "Nothing is kept until you click Save. Raising the cap, lowering a price or taking out a closed folder then also needs Touch ID or this Mac's password." : message, 20, 516, 700, 62, bold: !message.isEmpty)
    root.addSubview(tabs)
    let top = 410.0
    let p1 = page("Gemini")
    label(p1, "Mode", 20, top - 30, 200, bold: true)
    mode = popup(p1, ["Off", "On", "Power"], modeShort(v.mode), 20, top - 60, 160)
    label(p1, "Off: nothing is sent to Google. On: Claude may consult Gemini, at the standard depth. Power: the same at the full depth (slower, dearer). Also switched in the menu bar, or by asking Claude.", 200, top - 68, 470, 44)
    label(p1, "Google key on this Mac", 20, top - 100, 400, bold: true)
    label(p1, key, 20, top - 140, 640, 34)
    for (t, x, wide) in [("Enter key...", 14.0, 140.0), ("Remove key...", 160, 140)] {
      let b = NSButton(title: t, target: self, action: #selector(clicked(_:))); b.frame = NSRect(x: x, y: top - 178, width: wide, height: 32); b.bezelStyle = .rounded; p1.addSubview(b)
    }
    label(p1, "Models (IDs as Google writes them)", 20, top - 214, 400, bold: true)
    label(p1, "Advisor model", 20, top - 240, 120); advisor = field(p1, v.advisorModel, 140, top - 242, 220)
    label(p1, "Code model", 20, top - 270, 120); codeModel = field(p1, v.codeModel, 140, top - 272, 220)
    label(p1, "Thinking levels: the switch alone chooses between On and Power", 20, top - 310, 500, bold: true)
    label(p1, "Advisor, On", 20, top - 338, 130); advisorOn = popup(p1, thinkingLevels, v.advisorOn, 150, top - 342, 120)
    label(p1, "Advisor, Power", 290, top - 338, 100); advisorPower = popup(p1, thinkingLevels, v.advisorPower, 390, top - 342, 120)
    label(p1, "Code, On", 20, top - 370, 130); codeOn = popup(p1, thinkingLevels, v.codeOn, 150, top - 374, 120)
    label(p1, "Code, Power", 290, top - 370, 100); codePower = popup(p1, thinkingLevels, v.codePower, 390, top - 374, 120)
    label(p1, "A level the model does not take is refused by Google with its reason.", 20, top - 402, 640, 18)

    let p2 = page("Money")
    label(p2, "Price table, USD per million tokens", 20, top - 26, 500, bold: true)
    label(p2, "One line per model:   model | input | output | cached input | cache write | context in tokens.  Check them against Google's price page at install.", 20, top - 60, 640, 32)
    prices = area(p2, v.prices, 20, top - 170, 640, 104)
    label(p2, "Monthly cap", 20, top - 204, 400, bold: true)
    label(p2, "Amount", 20, top - 232, 70); cap = field(p2, v.cap, 90, top - 234, 120)
    label(p2, "Currency", 226, top - 232, 66, bold: true); currency = combo(p2, ["GBP", "EUR", "USD", "CHF", "CAD", "AUD", "JPY", "SEK", "NOK", "DKK"], v.currency, 292, top - 236, 80)
    label(p2, "Units per 1 USD", 380, top - 232, 110); rate = field(p2, v.rate, 490, top - 234, 90)
    label(p2, "At 80 per cent the status and the menu bar warn; at 100 per cent no new case or challenge round is sent until the 1st of next month. Empty: no cap is set, and nothing is sent. The cap counts all your Macs whose settings name the same archive folder; the cap set at Google covers the whole account. The rate is fixed here: no exchange rate is fetched.", 20, top - 300, 640, 58)

    let p3 = page("Cases")
    label(p3, "Challenge rounds per case", 20, top - 30, 220, bold: true); rounds = field(p3, v.challengeRounds, 250, top - 32, 60)
    label(p3, "Case time limit, minutes", 20, top - 62, 220, bold: true); minutes = field(p3, v.caseMinutes, 250, top - 64, 60)
    label(p3, "A round in Power gets twice this time.", 324, top - 62, 336)
    label(p3, "Archive folder", 20, top - 100, 400, bold: true)
    label(p3, "Where the full text sent and Gemini's raw reply of every case are kept, as  Tresorit/...,  Box Drive/...  or  ~/... . Nothing there is ever deleted by the connector. Your Macs also share the month's spend there. Empty or missing: the connector's own folder, and nothing is shared.", 20, top - 148, 640, 46)
    archive = field(p3, v.archiveFolder, 20, top - 176, 520)
    label(p3, "Closed folders (one per line)", 20, top - 210, 400, bold: true)
    label(p3, "No document is read from these, as  Tresorit/...,  Box Drive/...  or  ~/... . Password stores, key files and the connector's own folders are always refused.", 20, top - 244, 640, 32)
    closed = area(p3, v.closedFolders, 20, top - 380, 640, 132)

    // Cancel is the button of the Return and Escape keys: both keep everything as it was.
    for (t, x, wide) in [("Cancel", 620.0, 100.0), ("Save", 512, 100), ("Copy settings...", 20, 140), ("Show in menu bar", 166, 150)] {
      let b = NSButton(title: t, target: self, action: #selector(clicked(_:))); b.frame = NSRect(x: x, y: 16, width: wide, height: 32); b.bezelStyle = .rounded
      if t == "Cancel" { b.keyEquivalent = "\r" }
      if t == "Save" { b.isEnabled = false; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { b.isEnabled = true } }
      root.addSubview(b)
    }
    label(root, "Quitting Claude may wait until this window is closed.", 322, 16, 180, 32)
  }
  @discardableResult private func label(_ v: NSView, _ t: String, _ x: Double, _ y: Double, _ wide: Double, _ high: Double = 18, bold: Bool = false) -> NSTextField {
    let f = NSTextField(wrappingLabelWithString: t); f.frame = NSRect(x: x, y: y, width: wide, height: high); f.isSelectable = false
    f.font = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 11); v.addSubview(f); return f
  }
  private func field(_ v: NSView, _ t: String, _ x: Double, _ y: Double, _ wide: Double) -> NSTextField {
    let f = NSTextField(string: t); f.frame = NSRect(x: x, y: y, width: wide, height: 22); f.font = .systemFont(ofSize: 12); f.usesSingleLineMode = true; v.addSubview(f); return f
  }
  // The currency: a list of common codes to pick from, and any other three-letter code may be typed.
  private func combo(_ v: NSView, _ items: [String], _ t: String, _ x: Double, _ y: Double, _ wide: Double) -> NSComboBox {
    let c = NSComboBox(frame: NSRect(x: x, y: y, width: wide, height: 26)); c.addItems(withObjectValues: items); c.completes = true
    c.numberOfVisibleItems = items.count; c.stringValue = t; c.font = .boldSystemFont(ofSize: 12); v.addSubview(c); return c
  }
  // The one-line fields are edited without smart quotes, smart dashes or text replacement, so that a hyphen typed
  // stays a hyphen (the boxes of several lines are set so in area()).
  private lazy var plainEditor: NSTextView = {
    let t = NSTextView(); t.isFieldEditor = true; t.isRichText = false
    t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false
    t.isAutomaticSpellingCorrectionEnabled = false; t.isContinuousSpellCheckingEnabled = false; t.isAutomaticLinkDetectionEnabled = false
    return t
  }()
  func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { client is NSTextField ? plainEditor : nil }
  private func popup(_ v: NSView, _ items: [String], _ chosen: String, _ x: Double, _ y: Double, _ wide: Double) -> NSPopUpButton {
    let p = NSPopUpButton(frame: NSRect(x: x, y: y, width: wide, height: 26), pullsDown: false)
    for t in items { p.menu?.addItem(NSMenuItem(title: t, action: nil, keyEquivalent: "")) }
    p.selectItem(withTitle: chosen); v.addSubview(p); return p
  }
  private func area(_ v: NSView, _ lines: [String], _ x: Double, _ y: Double, _ wide: Double, _ high: Double) -> NSTextView {
    let s = NSTextView.scrollableTextView(); s.frame = NSRect(x: x, y: y, width: wide, height: high); s.borderType = .bezelBorder
    let t = s.documentView as! NSTextView; t.isRichText = false; t.font = .userFixedPitchFont(ofSize: 11); t.allowsUndo = true
    t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false
    t.isAutomaticSpellingCorrectionEnabled = false; t.isContinuousSpellCheckingEnabled = false; t.isAutomaticLinkDetectionEnabled = false
    t.string = lines.joined(separator: "\n"); v.addSubview(s); return t
  }
  private func page(_ title: String) -> NSView {
    let i = NSTabViewItem(identifier: title); i.label = title; let v = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 410)); i.view = v; tabs.addTabViewItem(i); return v
  }
  var values: WindowValues {
    let l = { (t: NSTextView) in t.string.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    return WindowValues(mode: (mode.titleOfSelectedItem ?? "Off").lowercased(), advisorModel: advisor.stringValue, codeModel: codeModel.stringValue,
      advisorOn: advisorOn.titleOfSelectedItem ?? "", advisorPower: advisorPower.titleOfSelectedItem ?? "", codeOn: codeOn.titleOfSelectedItem ?? "", codePower: codePower.titleOfSelectedItem ?? "",
      prices: l(prices), cap: cap.stringValue, currency: currency.stringValue, rate: rate.stringValue, challengeRounds: rounds.stringValue, caseMinutes: minutes.stringValue, archiveFolder: archive.stringValue, closedFolders: l(closed))
  }
  @objc private func clicked(_ b: NSButton) { end(["Save": "save", "Enter key...": "key", "Remove key...": "unkey", "Copy settings...": "copy", "Show in menu bar": "menubar"][b.title] ?? "cancel") }
  // Claude restarts the connector when an answer takes it too long. The window, with what was typed into it, stays until the
  // user clicks: this program ends only after that (main.swift).
  func stay() {
    head.stringValue = "Claude has stopped waiting for this window, but it still works: nothing you typed is lost. Click Save to keep your changes, or Cancel."; head.font = .boldSystemFont(ofSize: 12)
    log("SETTINGS", "window", "kept open: the connector that opened it was stopped")
  }
  private func end(_ a: String) { done?.resume(returning: a); done = nil }
  // Once a second: the mode in force. Changed elsewhere, it is shown here, unless the user has picked a mode in this window.
  private func watchMode() {
    let seen = SettingsFile.once()
    guard seen.state == "ok", let now = seen.settings?.mode, now != shownMode else { return }
    let picked = (mode.titleOfSelectedItem ?? "").lowercased() != shownMode
    shownMode = now
    if !picked { mode.selectItem(withTitle: modeShort(now)) }
    head.stringValue = picked ? "The mode was switched to \(modeShort(now)) elsewhere while this window was open. Your choice here (\(mode.titleOfSelectedItem ?? "")) is kept only if you click Save." : "The mode was switched to \(modeShort(now)) elsewhere while this window was open; this window shows it now. Save keeps it."
    head.font = .boldSystemFont(ofSize: 12)
  }
  func run() async -> (action: String, values: WindowValues, shownMode: String) {
    w.level = .floating; w.hidesOnDeactivate = false; w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]; w.center()
    NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); w.orderFrontRegardless(); w.makeFirstResponder(nil)
    modeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.watchMode() } }
    defer { w.orderOut(nil); modeTimer?.invalidate() }
    let a: String = await withCheckedContinuation { c in
      done = c
      Windows.closing = { if self.done != nil { self.stay() } }
      DispatchQueue.main.asyncAfter(deadline: .now() + 15 * 60) { self.end("cancel") }
    }
    return (a, a == "cancel" ? start : values, shownMode)
  }
}
