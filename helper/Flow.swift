// What follows a click in the settings window: saving, entering and removing the key, copying the settings between Macs,
// and starting the menu-bar item. Only the user's clicks change anything here.
import AppKit

func ago(_ iso: String) -> String {
  guard let d = ISO8601DateFormatter().date(from: iso) else { return "at a time not known" }
  let m = Int(Date().timeIntervalSince(d) / 60), h = m / 60, day = h / 24
  return day >= 1 ? "\(day) day(s) ago" : h >= 1 ? "\(h) hour(s) ago" : "\(max(1, m)) minute(s) ago"
}

@MainActor enum Flow {
  static func open() async -> String {
    if macLocked() { return "The settings window was not opened: this Mac is locked, and a window cannot be answered. The user opens it at the Mac, once it is unlocked. Nothing was changed." }
    guard let lock = FileLock.now(Windows.lockName) else { return "The settings window was not opened: another window of the connector is open on this Mac. Ask the user to look for it and answer it first." }
    defer { lock.release() }
    return await run()
  }
  private static func text(_ e: Error) -> String { (e as? Say)?.text ?? "it could not be done" }
  private static func keyLine() -> String {
    do { return try Store.keyStored() ? "A key is stored in this Mac's Keychain (since \(ago(Store.keyStoredAt()))). Only the signed connector can read it, on this Mac only, once the Mac has been unlocked since it started. It is never shown, here or anywhere." : "NO KEY IS STORED on this Mac: nothing can be sent to Google. Click \"Enter key...\"." } catch { return text(error) }
  }

  // True while the settings window, or what follows from it, is at work: it then outlives the connector that opened it.
  static var atWork = false
  private static func run() async -> String {
    atWork = true; signal(SIGTERM, SIG_IGN); defer { atWork = false; signal(SIGTERM, SIG_DFL) }
    Store.move()
    var seen = await SettingsFile.look()
    // Not known what is saved: no window, so that no default is shown, and none saved, over the real settings.
    let closed = { (p: String) in "The settings window was not opened: \(p) Nothing was changed." }
    if seen.unread { return closed(seen.problem) }
    if seen.state == "changed" {
      let r = await Windows.decide(seconds: 120)
      if r.done.isEmpty { return r.problem.isEmpty ? "The settings window was not opened: the user has not yet decided about the settings changed outside the connector." : "Nothing was changed: \(r.problem). Open the settings again and decide once more." }
      seen = await SettingsFile.look()
      if seen.unread { return closed(seen.problem) }
    }
    if seen.settings == nil { do { _ = try Store.get(.settings) } catch { return closed(text(error)) } }
    var saved = seen.settings ?? SettingsFile.lastSaved() ?? Settings()
    var values = saved.values, message = "", done: [String] = []
    if seen.state == "unconfirmed" { message = "Check every page, then click Save: \(seen.problem)." } else if seen.state != "ok" { message = "The settings file could not be used (\(seen.problem)). These are the last settings saved, or the defaults: nothing is kept until you click Save." }
    // What a Save is compared with to see whether it loosens a protection: only what is known to have been in force.
    var base = seen.state == "ok" ? seen.settings : SettingsFile.lastSaved()
    // The mode the window shows as the one in force; a Save changes the mode only when the user picked another one.
    var shownMode = saved.mode
    if message.isEmpty { message = missingNote(saved) }
    for _ in 0..<30 {
      let a = await Windows.settings(values, message: message, key: keyLine(), shownMode: shownMode)
      message = ""; values = a.values; shownMode = a.shownMode
      switch a.action {
      case "key":
        message = await enterKey(model: values.advisorModel.isEmpty ? saved.advisorModel : values.advisorModel.trimmingCharacters(in: .whitespaces))
        done.append(message); continue
      case "unkey":
        let c = await Windows.choose("Remove the Google key from this Mac?", [], "The key is deleted from this Mac's Keychain. Nothing can be sent to Google until a key is entered again. The key itself stays valid at Google: delete it there too if it should no longer work anywhere.", ["Keep the key", "Remove the key"], locked: true)
        if c == "Remove the key" {
          do { try Store.remove(.key); log("KEY", "removed", "by the user's click in the settings window"); message = "The key was removed from this Mac." } catch { message = "The key was not removed: \(text(error))" }
          done.append(message)
        }
        continue
      case "copy": (values, message) = await copy(values, saved); continue
      case "menubar": message = MenuBar.start(); done.append(message); continue
      case "save": break
      default: log("SETTINGS", "window", "closed without saving"); return done.isEmpty ? "The settings window was closed without changes." : done.joined(separator: "\n")
      }
      var (s, problems) = values.settings()
      let unseen = values.unseenNote()
      if !problems.isEmpty { message = "Not saved: \(problems.joined(separator: " "))\(unseen.isEmpty ? "" : " \(unseen)")"; continue }
      guard await Windows.mayLoosen(SettingsFile.loosened(s, from: base)) else { message = "Not saved: \(Windows.notConfirmed)."; continue }
      guard let lock = await FileLock.wait("settings-save.lock", seconds: 5) else { message = "Not saved: the settings are being saved elsewhere just now. Click Save again."; continue }
      // The mode in force now, read under the same lock as a switch by the menu bar or a tool: kept, unless the user picked
      // another mode in this window. So a Save never puts back the mode the window opened with, and never raises it.
      // Only settings that are in order say which mode is in force; else it is the one this window shows.
      let there = await SettingsFile.look()
      if there.unread { lock.release(); message = "Not saved: \(there.problem)"; continue }
      let inForce = there.state == "ok" ? there.settings?.mode ?? shownMode : shownMode
      let picked = values.mode != shownMode
      if !picked { s.mode = inForce }
      do { try SettingsFile.save(s) } catch { lock.release(); message = "Not saved: \(text(error))"; continue }
      lock.release()
      var before = saved; before.mode = inForce
      let rows = SettingsFile.changes(s, from: before)
      let t = rows.isEmpty ? "NOTHING WAS CHANGED: everything is as it was before." : "Changed: \(rows.map { "\($0.0): \($0.1)" }.joined(separator: " / "))."
      log("SETTINGS", "saved", "by the user's click. \(t)")
      if s.mode != inForce { SettingsFile.modeChanged(from: inForce, to: s.mode, by: "the user's choice in the settings window") }
      let kept = !picked && inForce != shownMode ? " The mode stays \(modeShort(inForce)), as it was switched elsewhere while the window was open." : ""
      let missing = missingNote(s), news = !missing.isEmpty && missing != missingNote(saved)
      saved = s; base = s
      done.append("Settings saved. \(t)\(kept)\(unseen.isEmpty ? "" : " \(unseen)")\(missing.isEmpty ? "" : " \(missing)")")
      // A closed folder not found on this Mac, new in this Save: the window stays open to say so, as the user may have
      // opened it from the menu bar, where no reply is read. The settings are saved already.
      guard news else { return done.joined(separator: "\n") }
      message = "Your settings ARE SAVED. \(missing) Correct it and Save again, or click Cancel to leave it so."
      values = s.values; shownMode = s.mode
    }
    return done.isEmpty ? "The settings window was closed." : done.joined(separator: "\n")
  }

  // A warning, not a refusal: closed folders that are not found on this Mac. They are kept, as they may exist on another
  // Mac, but a slip of spelling would leave the real folder open.
  static func missingNote(_ s: Settings) -> String {
    let gone = missingClosedFolders(s)
    return gone.isEmpty ? "" : "WARNING: \(gone.count == 1 ? "this closed folder is" : "these closed folders are") not found on this Mac: \(gone.map { "\"\(shown($0, 100))\"" }.joined(separator: "; ")). \(gone.count == 1 ? "It is" : "They are") kept, as \(gone.count == 1 ? "it" : "they") may exist on another Mac; check the spelling."
  }

  // The key: asked for in its own window, checked with Google by one free request, kept in the Keychain. Never in a reply.
  private static func enterKey(model: String) async -> String {
    guard let k = await Windows.askKey() else { return "No key was entered." }
    let bad = Store.keyProblem(k)
    guard bad.isEmpty else { log("KEY", "not stored", "not the form of a Google key: \(bad)"); return "Not stored: what was entered is not the form of a Google key: \(bad)" }
    let why = await Gate.tryKey(k, model: model)
    if !why.isEmpty {
      let offline = why.contains("could not be reached") || why.contains("did not answer") || why.contains("broke off")
      if !offline { log("KEY", "not stored", "Google did not accept it"); return "Not stored: \(why)" }
      let c = await Windows.choose("Google could not be reached to check the key.", [], "\(why)\n\nStore it unchecked? It is checked by the first case.", ["Do not store it", "Store it unchecked"], locked: true)
      guard c == "Store it unchecked" else { return "Not stored: Google could not be reached to check it." }
    }
    do { try Store.setKey(k) } catch { return "Not stored: \(text(error))" }
    log("KEY", "stored", why.isEmpty ? "by the user's click; Google accepted it" : "by the user's click; not checked (Google out of reach)")
    return why.isEmpty ? "The key is stored in this Mac's Keychain. Google accepted it." : "The key is stored in this Mac's Keychain, unchecked."
  }

  private static func copy(_ v: WindowValues, _ saved: Settings) async -> (WindowValues, String) {
    let c = await Windows.choose("Copy settings between Macs", [], "The file holds the settings but never the key or the mode: each Mac enters its own key and is switched on by itself.", ["Back", "Import from a file", "Export to a file"], locked: true)
    if c == "Export to a file" {
      let (s, problems) = v.settings()
      if !problems.isEmpty { return (v, "Not exported: \(problems.joined(separator: " "))") }
      guard let f = await Windows.pickToWrite("advisor-settings.json") else { return (v, "") }
      do { try writeFile(f, exportText(s)); log("SETTINGS", "exported", f); return (v, "Exported to \(f).") } catch { return (v, "Not exported: \(text(error))") }
    }
    if c == "Import from a file", let f = await Windows.pickToRead() {
      do { let n = try importValues(readFile(f) ?? Data(), mode: v.mode); log("SETTINGS", "imported into the window", f); return (n, "Imported from \((f as NSString).lastPathComponent). Check every page, then click Save to keep them (or Cancel).") } catch { return (v, text(error)) }
    }
    return (v, "")
  }
}
