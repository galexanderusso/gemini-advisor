// What the helper keeps in this Mac's Keychain, and hands to nobody: the key to Google, the fingerprint of the settings
// in force and the running total of the spend. The modern ("data protection") Keychain, in this program's own access
// group: not synchronised to iCloud, readable only by a program with this signature, only on this Mac, and only once the
// Mac has been unlocked since it started. From then on it is readable with the screen locked too, so that a case goes on
// while the user is away from the Mac. Up to 1.0.0-rc.11 the items were readable only while the Mac was unlocked: `move`
// gives those the new class.
// The key is read here, put into the one header of a request to Google (Net.swift), and goes nowhere else: not to the
// connector, a window, the log, the archive or a file.
// In the self-test mode a file of the run folder stands in for the Keychain, with a made-up key, and nothing here is reached.
import Foundation
import LocalAuthentication
import Security

enum Kept: String, CaseIterable { case key, settings, spend
  var name: String { switch self { case .key: return "the Google key"; case .settings: return "the record of the settings"; case .spend: return "the running total of the spend" } }
}

enum Store {
  // The class of every item kept here.
  private static let opened = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
  static let lockedText = "This Mac's Keychain cannot be read until this Mac is unlocked. Nothing is lost, and nothing needs to be typed again."

  // The stand-in of the self-test mode: the values in one file, and one small file per item that has the new class. A
  // file keychain-locked.txt closes it: with "screen" in it as a locked screen does (only an item kept there in the
  // earlier class is closed), with "refused" as a Keychain that refuses for another reason, else as before the first
  // unlock (nothing is readable).
  private static var standIn: String { selfTest!.standIns + "/keychain.json" }
  private static func standInClass(_ k: Kept) -> String { selfTest!.standIns + "/keychain-class-\(k.rawValue).txt" }
  private static func standInClosed(_ k: Kept) throws -> Bool {
    guard let d = readFile(selfTest!.standIns + "/keychain-locked.txt") else { return false }
    if String(decoding: d, as: UTF8.self).hasPrefix("refused") { throw Say("This Mac's Keychain refused (made up).", kind: "keychain") }
    return !String(decoding: d, as: UTF8.self).hasPrefix("screen") || (!exists(standInClass(k)) && J.parse(readFile(standIn) ?? Data())?[k.rawValue] != nil)
  }
  private static func base(_ k: Kept) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "advisor-helper", kSecAttrAccount as String: k.rawValue,
     kSecAttrAccessGroup as String: "\(ownTeam).\(keychainGroupItem)", kSecUseDataProtectionKeychain as String: true, kSecAttrSynchronizable as String: false]
  }
  private static func refusal(_ s: OSStatus) -> Say {
    if s == errSecMissingEntitlement { return Say("This copy of the connector is not signed, so macOS gives it no place in the Keychain. Only its self-check works; install the signed build.", kind: "keychain") }
    if s == errSecInteractionNotAllowed { return Say(lockedText, kind: "locked") }
    return Say("This Mac's Keychain refused (\(s)).", kind: "keychain")
  }
  static func get(_ k: Kept) throws -> J? { try item(k).flatMap { J.parse($0.data) } }
  // An item as it is kept, and whether it has the class above.
  private static func item(_ k: Kept) throws -> (data: Data, open: Bool)? {
    if selfTest != nil {
      let v = J.parse(readFile(standIn) ?? Data())?[k.rawValue]
      if try standInClosed(k) { throw Say(lockedText, kind: "locked") }
      return v.map { ($0.data, exists(standInClass(k))) }
    }
    var q = base(k); q[kSecReturnData as String] = true; q[kSecReturnAttributes as String] = true
    let ctx = LAContext(); ctx.interactionNotAllowed = true
    q[kSecUseAuthenticationContext as String] = ctx
    var r: CFTypeRef?
    let s = SecItemCopyMatching(q as CFDictionary, &r)
    if s == errSecItemNotFound { return nil }
    guard s == errSecSuccess, let o = r as? [String: Any], let d = o[kSecValueData as String] as? Data else { throw refusal(s) }
    return (d, (o[kSecAttrAccessible as String] as? String) == (opened as String))
  }
  // Replaced in one step, then read back.
  static func set(_ k: Kept, _ v: J) throws {
    if let t = selfTest {
      if exists(t.standIns + "/keychain-fail.txt") { throw Say("This Mac's Keychain refused (made up).", kind: "keychain") }
      var o = (J.parse(readFile(standIn) ?? Data()) ?? .obj([])).fields.filter { $0.0 != k.rawValue }
      if try standInClosed(k) { throw Say(lockedText, kind: "locked") }
      o.append((k.rawValue, v)); mkdir(t.standIns, 0o700); try writeFile(standInClass(k), Data("after the first unlock\n".utf8)); try writeFile(standIn, J.obj(o).data); return
    }
    var s = SecItemUpdate(base(k) as CFDictionary, [kSecValueData as String: v.data, kSecAttrAccessible as String: opened] as CFDictionary)
    if s == errSecItemNotFound {
      var q = base(k); q[kSecValueData as String] = v.data; q[kSecAttrAccessible as String] = opened
      s = SecItemAdd(q as CFDictionary, nil)
    }
    guard s == errSecSuccess else { throw refusal(s) }
    guard try get(k)?.text == v.text else { throw Say("This Mac's Keychain did not keep it.", kind: "keychain") }
  }
  static func remove(_ k: Kept) throws {
    if selfTest != nil {
      let o = (J.parse(readFile(standIn) ?? Data()) ?? .obj([])).fields.filter { $0.0 != k.rawValue }
      if try standInClosed(k) { throw Say(lockedText, kind: "locked") }
      try writeFile(standIn, J.obj(o).data); unlink(standInClass(k)); return
    }
    let s = SecItemDelete(base(k) as CFDictionary)
    guard s == errSecSuccess || s == errSecItemNotFound else { throw refusal(s) }
  }

  // ---- The items of an earlier version: given the class above --------------------------------------------------------------------
  // Only the class is changed, in one step of the Keychain's own: the value is not written again, so it cannot be lost on
  // the way and is nowhere else. Then the item is read back and compared. While the Mac is locked nothing is done, and it
  // is tried again at the next look. One line in the log says which items were moved, by name only.
  private static var moved = false, saidNot = false
  static func move() {
    if moved { return }
    do { if try Kept.allCases.allSatisfy({ try item($0)?.open ?? true }) { moved = true; return } } catch { return }
    guard let lock = FileLock.now("keychain-move.lock") else { return } // another copy is at it
    defer { lock.release() }
    var done: [String] = [], not: [String] = []
    for k in Kept.allCases {
      do { if try moveOne(k) { done.append(k.name) } } catch { not.append("\(k.name) (\((error as? Say)?.text ?? "refused"))") }
    }
    if !done.isEmpty { log("KEYCHAIN", "moved", "\(done.joined(separator: ", ")): readable from now on once this Mac has been unlocked since it started, also with the screen locked; read back and unchanged") }
    if !not.isEmpty, !saidNot { saidNot = true; log("KEYCHAIN", "not moved", "\(not.joined(separator: ", ")): as before; tried again at the next look") }
    moved = not.isEmpty
  }
  private static func moveOne(_ k: Kept) throws -> Bool {
    // Another copy may save a new value between the two reads: then once more, with that value.
    for _ in 0..<3 {
      guard let was = try item(k), !was.open else { return false }
      try setClass(k)
      if let now = try item(k), now.open, now.data == was.data { return true }
    }
    guard let now = try item(k), now.open else { throw Say("it did not read back as it was", kind: "keychain") }
    return true
  }
  private static func setClass(_ k: Kept) throws {
    if let t = selfTest {
      if exists(t.standIns + "/keychain-fail.txt") { throw Say("This Mac's Keychain refused (made up).", kind: "keychain") }
      try writeFile(standInClass(k), Data("after the first unlock\n".utf8)); return
    }
    let s = SecItemUpdate(base(k) as CFDictionary, [kSecAttrAccessible as String: opened] as CFDictionary)
    guard s == errSecSuccess else { throw refusal(s) }
  }
  // For the status: each item kept and its class. "open" the class above, "old" the one before, "unread" not readable now.
  static func classes() -> J {
    .obj(Kept.allCases.compactMap { k in do { return try item(k).map { (k.rawValue, .str($0.open ? "open" : "old")) } } catch { return (k.rawValue, .str("unread")) } })
  }

  // ---- The key ----------------------------------------------------------------------------------------------------------------
  // The key is kept with the time it was stored.
  // The form of a Google key. Google AI Studio has issued auth keys since 28 May 2026: "AQ." and then letters, digits,
  // dots, - and _ (Google's page gives no length; keys of 53 and of about 106 characters are reported, so 40 to 512 are
  // taken). The older standard keys are "AIza" and 35 letters, digits, - or _ (39 in all). Answers the rule that failed,
  // in words, or "" when the form is right. The key itself is never in the answer.
  // What is read back from the Keychain only has to be safe to send in a header line: those characters, and a length.
  static func validKey(_ k: String) -> Bool { matches(k, "[A-Za-z0-9._-]{30,512}") }
  static func keyProblem(_ k: String) -> String {
    let again = "Copy it again with Copy key in Google AI Studio and paste it once more."
    let sc = k.unicodeScalars
    if sc.contains(where: { invisibleScalars.contains($0.value) }) { return "it holds an invisible character (pasting sometimes adds one). \(again)" }
    if sc.contains(where: { CharacterSet.newlines.contains($0) }) { return "it holds a line break. \(again)" }
    if sc.contains(where: { CharacterSet.whitespaces.contains($0) }) { return "it holds a space. \(again)" }
    if k.contains("..") || k.contains("\u{2026}") || k.contains("\u{2022}") || k.contains("*") { return "it looks like the shortened form that Google AI Studio shows in its list of keys. Open the key there and use Copy key." }
    let aq = k.hasPrefix("AQ."), old = k.hasPrefix("AIza")
    guard aq || old else { return "it begins neither with AQ. (Google's keys since May 2026) nor with AIza (the older keys)." }
    guard matches(k, aq ? "AQ\\.[A-Za-z0-9._-]+" : "AIza[A-Za-z0-9_-]+") else { return "it holds a character that is not in a Google key (a key \(aq ? "beginning with AQ. holds only letters, digits, dots, - and _" : "beginning with AIza holds only letters, digits, - and _"))." }
    if aq, k.count < 40 || k.count > 512 { return "it has \(k.count) characters, and a key beginning with AQ. has from 40 to 512. \(again)" }
    if old, k.count != 39 { return "it has \(k.count) characters, and a key beginning with AIza has 39. \(again)" }
    return ""
  }
  static func key() throws -> String? { try get(.key)?["key"]?.string }
  static func keyStored() throws -> Bool { try key() != nil }
  static func keyStoredAt() -> String { ((try? get(.key)) ?? nil)?["stored_at"]?.string ?? "" }
  static func setKey(_ k: String) throws { try set(.key, .obj([("key", .str(k)), ("stored_at", .str(isoNow()))])) }
}
