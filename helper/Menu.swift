// The menu-bar item, built the way the Rust Data Search watcher was. It is this same signed program, started by the user
// (from the settings window, or by macOS at login once the user has clicked "Open at login"). It shows the mode and
// switches it by a click (Off, On and Power, the one in force ticked), the month's spend against the cap, the cases now running, the last result, and lines to open
// the settings window and the case archive. It reads the connector's files; the only thing it changes is the mode (and
// what the settings window changes, by the user's clicks there). "Open at login" is set only by the user's click.
import AppKit
import ServiceManagement
import notify

// What the menu shows. `mode` is the mode in force, read afresh each time: "off" also when the settings are not in order.
struct MenuLook: Equatable { var mode = "off", lines: [String] = [], warn = false }

// Calls `changed` within about a second of any change of the settings file: at once when a program of this connector
// saves it (a Darwin notification, SettingsFile.posted), and by a look at the file's stamp every second otherwise.
// Nothing remembered stands in for the file: whoever is called reads it again.
@MainActor final class SettingsWatch {
  private var token: Int32 = 0, stamp = "", timer: Timer?
  init(notify: Bool = true, _ changed: @escaping @MainActor () -> Void) {
    stamp = Self.stamp()
    if notify { notify_register_dispatch(SettingsFile.changedName, &token, DispatchQueue.main) { _ in MainActor.assumeIsolated { changed() } } }
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { guard let self else { return }; let now = Self.stamp(); if now != self.stamp { self.stamp = now; changed() } }
    }
    t.tolerance = 0.2; RunLoop.main.add(t, forMode: .common); timer = t
  }
  static func stamp() -> String {
    var st = stat()
    guard stat(SettingsFile.file, &st) == 0 else { return "none" }
    return "\(st.st_ino)-\(st.st_size)-\(st.st_mtimespec.tv_sec)-\(st.st_mtimespec.tv_nsec)"
  }
}

// What the menu shows, read from the connector's files. Also used by the self-check, which has no menu bar.
@MainActor enum MenuText {
  static func look() -> MenuLook {
    Store.move()
    let seen = SettingsFile.once()
    let s = seen.settings ?? Settings()
    var l: [String] = []
    // Not known: no line of the switch has a tick then, and the picture is the one of Off, as nothing is sent.
    let mode = seen.state == "ok" ? s.mode : ""
    let not = { (kind: String?) in kind == "locked" ? "cannot be read until this Mac is unlocked" : "cannot be read just now" }
    var warn = false
    if seen.unread {
      l.append("\(displayName): the switch \(not(seen.state)), and nothing is sent")
      l.append(seen.problem)
    } else {
      if seen.state == "ok" { l.append("\(displayName): \(modeMeaning(mode))") } else {
        // Saved settings that are not in force: no switch, no cap and no nought of the defaults is shown for them.
        warn = true
        l.append("\(displayName): STOPPED, and nothing is sent")
        l.append("Why: \(seen.problem)")
        l.append(seen.state == "changed" ? "Open the settings: a window asks whether to accept or undo the change" : "Open the settings, check every page and click Save")
      }
      if seen.state == "ok" { do {
        let sp = try Spend.state(s)
        l.append("This month: \(sp["text"]?.string ?? "")")
        warn = sp["warn"]?.isTrue == true || s.cap <= 0
        if sp["reached"]?.isTrue == true, s.cap > 0 { l.append("CAP REACHED: no new case is sent until the 1st") } else if sp["warn"]?.isTrue == true { l.append("WARNING: 80 per cent of the cap is used") }
      } catch { l.append("This month: the spend \(not((error as? Say)?.kind)), and nothing is sent until then") } }
      do { if try !Store.keyStored() { l.append("No Google key is stored on this Mac") } } catch { l.append("The Google key \(not((error as? Say)?.kind)); it need not be typed again") }
    }
    let (running, waiting, last) = cases()
    l.append(running.isEmpty ? "No case running" : "Running: \(running.count): \(running.prefix(3).joined(separator: "; "))")
    if waiting > 0 { l.append("Waiting their turn: \(waiting)") }
    l.append("Last result: \(last)")
    return MenuLook(mode: mode, lines: l, warn: warn)
  }
  // The cases of the connector's folder: those running, how many wait, and the last that ended.
  static func cases() -> ([String], Int, String) {
    let root = dataFile("cases")
    let active = ((try? FileManager.default.contentsOfDirectory(atPath: root + "/active")) ?? []).filter { matches($0, "c[0-9]{8}-[0-9]{6}-[0-9a-f]{6}") }
    var running: [String] = [], waiting = 0
    for id in active.sorted() {
      guard let c = J.parse(readFile("\(root)/\(id)/case.json") ?? Data()) else { continue }
      for r in c["rounds"]?.list ?? [] {
        let st = r["state"]?.string ?? ""
        if st == "running" || st == "sending" { running.append(shown(c["label"]?.string ?? id, 40)) } else if st == "queued" || st == "preparing" { waiting += 1 }
      }
    }
    let all = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { matches($0, "c[0-9]{8}-[0-9]{6}-[0-9a-f]{6}") }.sorted(by: >)
    for id in all.prefix(30) {
      guard let c = J.parse(readFile("\(root)/\(id)/case.json") ?? Data()), let r = c["rounds"]?.list.last(where: { ["done", "failed", "cancelled"].contains($0["state"]?.string ?? "") }),
            (c["rounds"]?.list ?? []).contains(where: { $0["interaction_id"]?.string != nil }) else { continue } // a case refused before it was sent is no result
      let st = r["state"]?.string ?? ""
      let usd = (c["rounds"]?.list ?? []).reduce(0.0) { $0 + ($1["usd"]?.number ?? 0) }
      return (running, waiting, "\(shown(c["label"]?.string ?? id, 40)): \(st)\(st == "failed" ? ": \(shown(r["error"]?.string ?? "", 90))" : "") (\(money(usd)) USD)")
    }
    return (running, waiting, "none yet")
  }
  // The three lines of the switch, each with the mode it asks for.
  static let modeItems = [("off", "Off: nothing is sent"), ("on", "On: standard depth"), ("power", "Power: full depth")]
  // The archive folder as a place on this Mac, or the connector's own.
  // Nil while the settings cannot be read or are not in force: another folder is not opened in its place.
  static func archiveFolder() -> String? {
    let own = dataFile("archive"), seen = SettingsFile.once()
    if seen.state != "ok" { return nil }
    guard let a = seen.settings?.archiveFolder, !a.isEmpty else { return own }
    return folderHere(a) ?? own
  }
}

@MainActor final class MenuBar: NSObject, NSMenuDelegate {
  private var item: NSStatusItem?
  private var last: MenuLook?, lastDark: Bool?
  private var loginFailure: String?
  // What the last click came to, when it needs saying. It goes as soon as the mode is another one: rc.4 kept "is now AUTO"
  // in the menu after the mode had been changed elsewhere. A change of mode that worked says nothing: the tick shows it.
  private var said = "", saidMode = ""
  // Only in the self-test mode: the menu without a menu-bar item, handed over each time it is filled.
  private var filled: ((String, [String]) -> Void)?
  private var watch: NSKeyValueObservation?, settingsWatch: SettingsWatch?
  private var held: FileLock?
  private let menu = NSMenu()

  // Started from the settings window: this same program, as the menu-bar item. Only by the user's click there.
  static func start() -> String {
    if let t = selfTest { try? writeFile(t.standIns + "/menubar-started.txt", Data("started\n".utf8)); return "The menu-bar item was started." }
    if let l = FileLock.now("menu-bar.lock") { l.release() } else { return "The menu-bar item is already running." }
    let c = NSWorkspace.OpenConfiguration(); c.arguments = ["--menu-bar"]; c.createsNewApplicationInstance = true; c.activates = false
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, e in if let e { log("MENUBAR", "not started", e.localizedDescription) } }
    log("MENUBAR", "started", "by the user's click in the settings window")
    return "The menu-bar item was started. To have it at every login, click \"Open at login\" in its menu."
  }

  func run() {
    guard let l = FileLock.now("menu-bar.lock") else { exit(0) } // one menu-bar item per Mac
    held = l
    giveEditMenu()
    menu.delegate = self
    refresh()
    // Within about a second of a change of the settings, wherever it was made; and every five seconds for the spend and
    // the cases. The timer runs in the run loop's common modes, so it is not held up while a menu is open.
    settingsWatch = SettingsWatch { [weak self] in self?.refresh() }
    let t = Timer(timeInterval: 5, repeats: true) { _ in MainActor.assumeIsolated { self.refresh() } }
    t.tolerance = 1; RunLoop.main.add(t, forMode: .common)
    watch = NSApp.observe(\.effectiveAppearance) { _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self.refresh() } } }
  }
  private var dark: Bool { (item?.button?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

  // Reads the mode in force and the rest afresh; the picture and the menu follow. Never a value remembered from before.
  private func refresh() {
    let look = MenuText.look()
    if look.mode != saidMode { said = "" }
    if let filled { if look != last { fill(look); last = look; filled(look.mode, menu.items.map { "\($0.state == .on ? "[x] " : "")\($0.title)" }) }; return }
    if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item?.menu = menu }
    guard let item, let button = item.button else { return }
    if look != last || dark != lastDark || button.image == nil {
      button.image = Icon.make(mode: look.mode.isEmpty ? "off" : look.mode, dark: dark)
      button.toolTip = look.lines.first
      fill(look)
      last = look; lastDark = dark
    }
  }
  // The items, put into the one menu in place: what opens is what was read at that moment.
  private func fill(_ look: MenuLook) {
    menu.removeAllItems()
    for (i, line) in look.lines.enumerated() {
      let e = NSMenuItem(title: line, action: nil, keyEquivalent: ""); e.isEnabled = false
      if i == 0 { e.attributedTitle = NSAttributedString(string: line, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]) }
      menu.addItem(e)
    }
    menu.addItem(.separator())
    for (m, t) in MenuText.modeItems {
      let i = add(menu, t, #selector(modeClicked(_:))); i.representedObject = m; i.state = look.mode == m ? .on : .off
    }
    if !said.isEmpty { let n = NSMenuItem(title: said, action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
    menu.addItem(.separator())
    add(menu, "Open settings...", #selector(settingsClicked))
    add(menu, "Open the case archive", #selector(archiveClicked))
    menu.addItem(.separator())
    if filled != nil { return }
    let login = add(menu, "Open at login", #selector(loginClicked))
    let status = SMAppService.mainApp.status
    login.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
    let note = loginFailure ?? (status == .requiresApproval ? "macOS waits for your approval: System Settings, General, Login Items" : "")
    if !note.isEmpty { let n = NSMenuItem(title: note, action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
    let about = NSMenuItem(title: "\(displayName) \(helperVersion)", action: nil, keyEquivalent: ""); about.isEnabled = false; menu.addItem(about)
    add(menu, "Quit the menu-bar item", #selector(NSApplication.terminate(_:)), target: NSApp)
  }
  @discardableResult private func add(_ m: NSMenu, _ t: String, _ a: Selector, target: AnyObject? = nil) -> NSMenuItem {
    let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = target ?? self; m.addItem(i); return i
  }
  // Just before the menu opens: read again, and the same menu filled anew.
  func menuNeedsUpdate(_ menu: NSMenu) { last = nil; refresh() }

  // The user's click on one of the three modes: that mode, whatever was shown before. A click on the mode shown as in
  // force still asks for it, so a picture that was behind is put right.
  @objc private func modeClicked(_ i: NSMenuItem) {
    guard let to = i.representedObject as? String, modes.contains(to) else { return }
    Task { @MainActor in
      do { _ = try await SettingsFile.setMode(to, by: "a click in the menu bar"); say("") } catch { say((error as? Say)?.text ?? "The mode was not changed.") }
    }
  }
  private func say(_ t: String) { said = shown(t, 90); saidMode = MenuText.look().mode; last = nil; refresh() }
  // For the self-check: this very menu, without a place in the menu bar, following the settings; first a click on one line.
  func trial(notify: Bool, click: String, _ out: @escaping (String, [String]) -> Void) {
    filled = out; refresh()
    settingsWatch = SettingsWatch(notify: notify) { [weak self] in self?.refresh() }
    if let i = menu.items.first(where: { $0.representedObject as? String == click }) { modeClicked(i) }
  }
  @objc private func settingsClicked() { Task { @MainActor in say(await Flow.open()) } }
  @objc private func archiveClicked() {
    guard let p = MenuText.archiveFolder() else { let seen = SettingsFile.once(); say(seen.unread ? seen.problem : "The case archive was not opened: \(seen.problem). Open the settings first."); return }
    mkdir(p, 0o700)
    NSWorkspace.shared.open(URL(fileURLWithPath: p, isDirectory: true))
  }
  // The user's click on "Open at login": on when it was off, off when it was on or waiting for approval. The one place
  // where this program asks macOS to open a program at login, and that program is this one.
  @objc private func loginClicked() {
    let service = SMAppService.mainApp; loginFailure = nil
    if service.status == .enabled || service.status == .requiresApproval {
      do { try service.unregister(); log("MENUBAR", "open at login", "turned off by the user's click") } catch { loginFailure = "Not turned off: \(error.localizedDescription)" }
    } else {
      do { try service.register(); log("MENUBAR", "open at login", "turned on by the user's click") } catch { if service.status != .requiresApproval { loginFailure = "Not turned on: \(error.localizedDescription)" } }
    }
    last = nil; refresh()
  }
}
