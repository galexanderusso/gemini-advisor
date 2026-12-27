// Who is asking, and whether this program is the signed one.
// The program that started the helper must be one of the two clients of this connector, signed by Anthropic:
//   the Claude app: its own helper program runs the connector's server and so starts this helper;
//   Claude Code: it starts the server with Node.js (signed by the Node.js Foundation), and Node.js starts this helper.
// For Claude Code the Node.js must also be running this connector's own server file (beside this helper's bundle).
// That is a second ring, not the wall: every connector of a client runs inside that same program, so the check says
// "Claude started me", never "this connector started me". What holds against other code in there is that the key never
// leaves the helper, that no request is built from anything but checked parts, and that settings change only in the
// helper's own windows.
import Foundation
import Security

let claudeTeam = "Q6L2SF6YDW"
let claudeHelper = "com.anthropic.claudefordesktop.helper"
let claudeCode = "com.anthropic.claude-code"
let nodeTeam = "HX7739G8FX"
let ownTeam = "T6H9K46C52"

private func signed(_ pid: pid_t, _ requirement: String) -> Bool {
  var c: SecCode?; var r: SecRequirement?
  guard pid > 1, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &c) == errSecSuccess, let c,
        SecRequirementCreateWithString(requirement as CFString, [], &r) == errSecSuccess, let r else { return false }
  return SecCodeCheckValidity(c, [], r) == errSecSuccess
}
private func parentOf(_ pid: pid_t) -> pid_t {
  var info = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride; var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
  guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
  return info.kp_eproc.e_ppid
}
// The arguments a program was started with (the system's own record of them), to see which script a Node.js runs.
func argumentsOf(_ pid: pid_t) -> [String] {
  var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]; var size = 0
  guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
  var b = [UInt8](repeating: 0, count: size)
  guard sysctl(&mib, 3, &b, &size, nil, 0) == 0, size > 4 else { return [] }
  let argc = Int(b[0]) | Int(b[1]) << 8 | Int(b[2]) << 16 | Int(b[3]) << 24
  var at = 4
  while at < size && b[at] != 0 { at += 1 } // the program's path
  while at < size && b[at] == 0 { at += 1 } // its padding
  var out: [String] = []
  while out.count < argc && at < size {
    let start = at; while at < size && b[at] != 0 { at += 1 }
    out.append(String(decoding: b[start..<at], as: UTF8.self)); at += 1
  }
  return out
}
// Whether one of those arguments is this connector's own server, the file beside this helper's bundle.
func runsOwnServer(_ pid: pid_t) -> Bool {
  let own = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("server/index.js").resolvingSymlinksInPath().path
  return argumentsOf(pid).dropFirst().contains { a in a.hasPrefix("/") && URL(fileURLWithPath: a).resolvingSymlinksInPath().path == own }
}
private let anthropic = "anchor apple generic and certificate leaf[subject.OU] = \"\(claudeTeam)\""

// Which client started the helper, or nil for any other program. Looked at once: the parent does not change.
let client: String? = {
  let p = getppid()
  if signed(p, "\(anthropic) and identifier \"\(claudeHelper)\"") { return "Claude app" }
  if signed(p, "anchor apple generic and certificate leaf[subject.OU] = \"\(nodeTeam)\" and identifier \"node\"") {
    let g = parentOf(p)
    // The grandparent is looked at after the parent, and the parent must still be the same program then: a Node.js
    // that stopped meanwhile could leave its number to another program.
    // And that Node.js must run this connector's own server: a command that Claude Code runs for another purpose with
    // Node.js is not taken. (The Claude app runs its connectors inside its own helper, whose arguments name no script,
    // so there the check stays "Claude started me".)
    if signed(g, "\(anthropic) and identifier \"\(claudeCode)\""), runsOwnServer(p), getppid() == p, parentOf(p) == g { return "Claude Code" }
  }
  return nil
}()
func parentAccepted() -> Bool { client != nil }

// The client's name as the connector shows and logs it. In the self-test mode it is the stand-in's, never the real
// parent's: the self-check plays both clients itself, whichever program it runs in (the Claude app, Claude Code, Node.js).
// That mode reaches nothing real, so the name there is a matter of the test only. Outside it, the real client.
func clientName() -> String {
  if selfTest != nil { let t = testSetting("ADVISOR_CLIENT"); return t.isEmpty ? "self-check" : t }
  return client ?? ""
}

// This copy's own identity: the hash of its code directory, as macOS computes it for the program running. A test build
// and the signed copy of the same version differ in it, and so do two signings. The self-check record names it, so that a
// pass by one copy never counts for another (Gate.checkedHere).
let ownSeal: String = {
  var c: SecCode?; var s: SecStaticCode?; var info: CFDictionary?
  guard SecCodeCopySelf([], &c) == errSecSuccess, let c, SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let s,
        SecCodeCopySigningInformation(s, [], &info) == errSecSuccess, let d = info as? [String: Any],
        let h = d[kSecCodeInfoUnique as String] as? Data, !h.isEmpty else { return "" }
  return h.map { String(format: "%02x", $0) }.joined()
}()

// Whether this copy carries the owner's signature, intact. Without it macOS gives it no Keychain items.
func sealedByOwner() -> Bool {
  var c: SecCode?; var r: SecRequirement?
  guard SecCodeCopySelf([], &c) == errSecSuccess, let c,
        SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(ownTeam)\"" as CFString, [], &r) == errSecSuccess, let r else { return false }
  return SecCodeCheckValidity(c, [], r) == errSecSuccess
}
