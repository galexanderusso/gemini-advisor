// The signed helper of the connector. One program with two roles:
//   --serve       started by the connector's server: one JSON line in, one JSON line out, over its pipes. It opens no
//                 port for others and answers only the two clients of the connector (Seal.swift).
//   --menu-bar    the menu-bar item (Menu.swift), started by the user; also when opened with nothing more.
// Only the copy signed with the owner's Developer ID does either. An unsigned copy works only in the self-test mode.
// What the server may ask:
//   about      its version and what macOS says of its seal and of the program that started it
//   state      the settings in force, the mode, whether a key is stored (never the key), the spend of the month
//   count      the exact size of a round, by Google's free counter
//   send       one round to Google, in the background (Gate.swift)
//   get        the state of a round and, when it has ended, the reply and its cost (counted once)
//   cancel     stop a round at Google
//   delete     forget a collected round at Google
//   set_mode   Off, On or Power (the one setting a tool may change)
//   settings   opens the settings window
// In the self-test mode (Base.swift) the same, for the stand-in of Google of one run; with --menubar-pictures it draws
// the six pictures of the menu bar (three states, dark and light) into the run folder, with --menu-lines it writes the
// menu's lines there, with --menu-click it does what a click on one of the switch's three lines does, and with
// --menu-watch it writes down each change of the settings the menu bar would see, and when.
import AppKit

// A copy without the owner's signature, as every test build is, does nothing outside the self-test mode of a self-check
// run: no menu-bar item, no window, no Keychain, nothing read or written in the real home. It ends at once, with code 3.
if selfTest == nil && !sealedByOwner() { exit(3) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
signal(SIGPIPE, SIG_IGN)
umask(0o077)

let output = NSLock()
func reply(_ id: J, _ r: [(String, J)]) {
  let d = Data((J.obj([("id", id)] + r).text + "\n").utf8)
  output.lock(); defer { output.unlock() }
  d.withUnsafeBytes { b in var at = 0; while at < d.count { let n = write(1, b.baseAddress! + at, d.count - at); if n <= 0 { if n < 0, errno == EINTR { continue }; return }; at += n } }
}

@MainActor func answer(_ q: J) async throws -> [(String, J)] {
  let what = q["do"]?.string ?? ""
  if what == "about" { return [("version", .str(helperVersion)), ("self_test", .bool(selfTest != nil)), ("signed", .bool(sealedByOwner())), ("parent", .bool(parentAccepted())), ("client", .str(clientName())), ("seal", .str(ownSeal))] }
  guard selfTest != nil || parentAccepted() else { throw Say("The connector's helper answers only the Claude app and Claude Code. It was started by another program, so it does nothing.", kind: "parent") }
  mkdir(dataFolder, 0o700)
  switch what {
  case "state": return await Gate.state(offer: q["offer"]?.isTrue == true)
  case "count": return try await Gate.count(q)
  case "send": return try await Gate.send(q)
  case "get": return try await Gate.get(q)
  case "cancel": return try await Gate.cancel(q)
  case "delete": return try await Gate.delete(q)
  case "sent_lookup": return Sent.lookup(caseId: q["case_id"]?.string ?? "", round: Int(q["round"]?.number ?? 0))
  case "set_mode":
    let who = shown(q["by"]?.string ?? "", 40)
    let r = try await SettingsFile.setMode(q["mode"]?.string ?? "", by: "Claude (\(who.isEmpty ? (clientName().isEmpty ? "a tool" : clientName()) : who))")
    return [("changed", .bool(r.changed)), ("text", .str(r.text))]
  case "settings": log("SETTINGS", "window", "opened at Claude's request"); return [("text", .str(await Flow.open()))]
  default: throw Say("The helper does not know that request.", kind: "refused")
  }
}

@MainActor enum Work {
  static var active = 0, ending = false
  static func take(_ line: Data) {
    guard !ending else { return }
    active += 1
    Task {
      let q = J.parse(line) ?? .null; let id = q["id"] ?? .null
      do { reply(id, [("ok", .bool(true))] + (try await answer(q))) }
      catch { let e = error as? Say ?? Say("The helper could not do this."); reply(id, [("ok", .bool(false)), ("kind", .str(e.kind)), ("text", .str(e.text)), ("status", .num(String(e.status))), ("detail", .str(e.detail))]) }
      active -= 1
      if ending, active == 0, !Flow.atWork { exit(0) }
    }
  }
  // The connector has stopped: an open question ends without an answer, a round already on its way to Google is waited
  // for. Only the settings window stays: it is the user's, with what was typed into it.
  static func end() {
    ending = true
    Windows.closing()
    if active == 0, !Flow.atWork { exit(0) }
    stop()
  }
  private static func stop() { DispatchQueue.main.asyncAfter(deadline: .now() + testNumber("ADVISOR_END_MS", 200_000) / 1000) { if Flow.atWork { stop() } else { exit(0) } } }
}

func serve() {
  setpgid(0, 0) // a group of its own: when Claude stops the connector, an open settings window is not taken down with it
  MainActor.assumeIsolated { giveEditMenu() }
  Thread.detachNewThread {
    var held = Data(); var buf = [UInt8](repeating: 0, count: 1 << 20)
    while true {
      let n = read(0, &buf, buf.count)
      if n < 0, errno == EINTR { continue }
      if n <= 0 { break }
      held.append(contentsOf: buf[0..<n])
      while let i = held.firstIndex(of: 10) { let l = Data(held[held.startIndex..<i]); held = Data(held[(i + 1)...]); DispatchQueue.main.async { MainActor.assumeIsolated { Work.take(l) } } }
      if held.count > 200 * 1024 * 1024 { break } // one request is at most about 140 MB (100 MB of files as base64)
    }
    DispatchQueue.main.async { MainActor.assumeIsolated { Work.end() } }
  }
}

let args = CommandLine.arguments
if let t = selfTest, args.count > 4 {
  // The self-test's looks at the menu bar, without a menu bar.
  MainActor.assumeIsolated {
    switch args[4] {
    case "--menubar-pictures":
      for dark in [true, false] { for m in modes {
        if let d = Icon.png(mode: m, dark: dark, pixelsHigh: 74) { try? writeFile("\(t.standIns)/menubar-\(dark ? "dark" : "light")-\(m).png", d) }
      } }
      exit(0)
    case "--menu-lines":
      // The lines as the menu shows them, the three lines of the switch with a tick at the one in force.
      let l = MenuText.look()
      let all = l.lines + MenuText.modeItems.map { "\($0.0 == l.mode ? "[x]" : "[ ]") \($0.1)" }
      try? writeFile(t.standIns + "/menu-lines.txt", Data((all.joined(separator: "\n") + "\n").utf8)); exit(0)
    case "--menu-click":
      Task { @MainActor in
        // A click on one of the three lines: the mode named by the self-check.
        let to = testSetting("ADVISOR_MENU_MODE")
        let r: String
        do { r = try await SettingsFile.setMode(to, by: "a click in the menu bar").text } catch { r = "not changed: \((error as? Say)?.text ?? "")" }
        try? writeFile(t.standIns + "/menu-click.txt", Data((r + "\n").utf8)); exit(0)
      }
    case "--menu-watch":
      // The real menu, without a place in the menu bar: after a click on the line the self-check names, each time the menu is
      // filled anew its mode, the time and all its lines are written down, for as many seconds as the self-check asks.
      let out = t.standIns + "/menu-watch.txt"
      var seen = ""
      let bar = MenuBar()
      bar.trial(notify: testSetting("ADVISOR_WATCH_NO_NOTIFY") != "1", click: testSetting("ADVISOR_MENU_MODE")) { mode, lines in
        seen += "seen \(mode) \(Int(nowMs())) \(lines.joined(separator: " ; "))\n"
        try? writeFile(out, Data(seen.utf8))
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + max(1, testNumber("ADVISOR_WATCH_SECONDS", 6))) { _ = bar; exit(0) }
    case "--parent-args":
      // The reading of the parent's arguments, as the Claude Code check uses it.
      let a = argumentsOf(getppid())
      try? writeFile(t.standIns + "/parent-args.txt", Data("own server: \(runsOwnServer(getppid()))\narguments: \(a.count)\n".utf8)); exit(0)
    default: exit(2)
    }
  }
  app.run()
} else if selfTest != nil || args.contains("--serve") || args.contains("--self-test") {
  serve()
  app.run()
} else {
  let bar = MainActor.assumeIsolated { MenuBar() }
  MainActor.assumeIsolated { bar.run() }
  app.run()
}
