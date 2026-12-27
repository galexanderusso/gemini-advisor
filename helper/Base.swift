// What every part of the helper leans on: its names, the self-test mode, the places on this Mac, the access log, the
// locks shared between the copies that run at once, and text made safe for a window.
import AppKit
import CryptoKit

// The label shown to people is written once in the connector (lib/config.js); the build puts it into Info.plist.
let displayName = (Bundle.main.infoDictionary?["AdvisorDisplayName"] as? String) ?? "The connector"
let helperVersion = (Bundle.main.infoDictionary?["AdvisorVersion"] as? String) ?? "?"
let keychainGroupItem = "com.galexanderusso.advisor-helper"

// ---- The self-test mode ---------------------------------------------------------------------------------------------
// Started as: AdvisorHelper --self-test <...>/self-check-runs/<run> <port>. The helper then works for a stand-in of
// Google on 127.0.0.1 and nothing else: every request goes to that port, the key and the settings' fingerprint are
// made-up ones in a file of the run folder, the windows, the notifications and the menu bar are stood in for by files
// there. There is no way from this mode to the real Keychain items, the real data folder, Google, or a real window, so
// whoever starts it gains nothing. Without those arguments no test setting is read at all, from the environment or
// anywhere else.
struct SelfTest {
  let run: String; let port: Int; let standIns: String
  init?(_ args: [String]) {
    guard args.count >= 4, args[1] == "--self-test", let p = Int(args[3]), p > 1023, p < 65536 else { return nil }
    let real = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath().path
    let parts = real.split(separator: "/").map(String.init)
    guard parts.count > 2, parts[parts.count - 2] == "self-check-runs" else { return nil }
    run = real; port = p; standIns = real + "/stand-ins"
  }
}
let selfTest = SelfTest(CommandLine.arguments)
func testNumber(_ name: String, _ otherwise: Double) -> Double {
  guard selfTest != nil, let s = ProcessInfo.processInfo.environment[name], let n = Double(s), n > 0 else { return otherwise }
  return n
}
func testSetting(_ name: String) -> String { selfTest == nil ? "" : (ProcessInfo.processInfo.environment[name] ?? "") }

// Whether the screen of this Mac is locked, so that no window can be answered. macOS says it in the description of the
// login session; where it says nothing, the screen counts as not locked and an unanswered window ends by itself.
func macLocked() -> Bool {
  if let t = selfTest { return readFile(t.standIns + "/keychain-locked.txt").map { !String(decoding: $0, as: UTF8.self).hasPrefix("refused") } ?? false }
  return ((CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
}

// ---- Places --------------------------------------------------------------------------------------------------------------
// The home folder as the system knows it for this user, never as the environment says.
let homeFolder: String = {
  if let t = selfTest { return t.run + "/home" }
  if let p = getpwuid(getuid()), let d = p.pointee.pw_dir { return String(cString: d) }
  return "/var/empty"
}()
let dataFolder = selfTest.map { $0.run + "/data" } ?? homeFolder + "/AdvisorConnector"
func dataFile(_ name: String) -> String { dataFolder + "/" + name }

func readFile(_ p: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: p)) }
func exists(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }
func remove(_ p: String) { unlink(p) }
// Written beside, then put in place in one step; readable by this user only.
func writeFile(_ p: String, _ d: Data) throws {
  let t = "\(p).\(getpid()).\(UInt32.random(in: 0...UInt32.max)).tmp"
  unlink(t)
  let fd = open(t, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
  guard fd >= 0 else { throw Say("A file in the connector's folder could not be written (\(errno)).") }
  let f = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  do { try f.write(contentsOf: d); try f.close() } catch { unlink(t); throw Say("A file in the connector's folder could not be written.") }
  guard rename(t, p) == 0 else { unlink(t); throw Say("A file in the connector's folder could not be put in place (\(errno)).") }
}
func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

// ---- What goes back to the connector instead of an answer --------------------------------------------------------------
struct Say: Error { // something to tell the user as it is
  let kind: String; let text: String; var status = 0; var detail = ""
  init(_ text: String, kind: String = "user", status: Int = 0, detail: String = "") { self.text = text; self.kind = kind; self.status = status; self.detail = detail }
}
// The request may or may not have reached Google.
func noAnswer(_ t: String) -> Say { Say(t, kind: "doubt") }

// ---- The access log: the same files and lines as the connector's own --------------------------------------------------------
func clock(_ format: String, _ d: Date = Date()) -> String {
  let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = format; return f.string(from: d)
}
func log(_ action: String, _ target: String = "", _ detail: String = "") {
  #if PICTURE
  return // the copy that only draws the windows keeps no log: it would be the user's own
  #else
  let clean = { (s: String) in String(String.UnicodeScalarView(s.unicodeScalars.map { $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029 ? " " : $0 })).prefix(600) }
  let line = "\(clock("yyyy-MM-dd HH:mm:ss")) | \(action.padding(toLength: max(8, action.count), withPad: " ", startingAt: 0)) | \(clean(target))\(detail.isEmpty ? "" : " | " + clean(detail))\n"
  let dir = dataFile("logs"); mkdir(dataFolder, 0o700); mkdir(dir, 0o700)
  let fd = open("\(dir)/access-\(clock("yyyy-MM")).log", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
  guard fd >= 0 else { return }
  _ = line.withCString { write(fd, $0, strlen($0)) }
  close(fd)
  #endif
}

// ---- Locks between copies ----------------------------------------------------------------------------------------------------
// A lock of the system's own on a file: it ends by itself when the program that holds it ends.
// The file can be taken away by any program of the user: this program therefore also remembers which locks it holds, and
// a holder can ask whether its file is still the one in place before it acts (`intact`).
final class FileLock {
  private static var mine = Set<String>(); private static let turn = NSLock()
  private let fd: Int32, name: String
  private init(_ fd: Int32, _ name: String) { self.fd = fd; self.name = name }
  static func now(_ name: String) -> FileLock? {
    turn.lock(); defer { turn.unlock() }
    guard !mine.contains(name) else { return nil }
    mkdir(dataFolder, 0o700)
    let fd = open(dataFile(name), O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return nil }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 || !inPlace(fd, name) { close(fd); return nil }
    mine.insert(name)
    return FileLock(fd, name)
  }
  private static func inPlace(_ fd: Int32, _ name: String) -> Bool {
    var a = stat(), b = stat()
    return fstat(fd, &a) == 0 && lstat(dataFile(name), &b) == 0 && a.st_ino == b.st_ino && a.st_dev == b.st_dev
  }
  var intact: Bool { FileLock.inPlace(fd, name) }
  static func wait(_ name: String, seconds: Double) async -> FileLock? {
    let end = Date().addingTimeInterval(seconds)
    while true {
      if let l = now(name) { return l }
      if Date() > end { return nil }
      await pause(0.05)
    }
  }
  private var held = true
  func release() { if held { held = false; FileLock.turn.lock(); FileLock.mine.remove(name); FileLock.turn.unlock(); flock(fd, LOCK_UN); close(fd) } }
  deinit { release() }
}
func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000)) }
func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
func isoNow() -> String { ISO8601DateFormatter().string(from: Date()) }

// ---- Text ----------------------------------------------------------------------------------------------------------------------
// Characters that are not seen: all of Unicode's "format" kind, the selectors of variants, and fillers that print nothing.
func unseen(_ u: Unicode.Scalar) -> Bool {
  switch u.value {
  case 0x115f, 0x1160, 0x3164, 0xffa0, 0x2800, 0x34f, 0x17b4, 0x17b5, 0x180b...0x180f, 0xfe00...0xfe0f, 0xe0100...0xe01ef: return true
  default: return u.properties.generalCategory == .format
  }
}
// Folded for comparison: accents, capitals and the characters that are not seen are ignored (the same rule as lib/text.js).
func fold(_ s: String) -> String {
  var out = String.UnicodeScalarView()
  for u in s.decomposedStringWithCompatibilityMapping.unicodeScalars {
    if (0x300...0x36f).contains(u.value) || unseen(u) { continue }
    out.append(u)
  }
  return String(out).lowercased()
}
// Text from a request or a file, for one line of a window: nothing in it can start a new line, turn the direction of the
// writing or hide characters.
func shown(_ s: String, _ most: Int = 200) -> String {
  var out = String.UnicodeScalarView()
  for u in s.unicodeScalars {
    switch u.value {
    case 0..<0x20, 0x7f..<0xa0, 0x2028, 0x2029: out.append(" ")
    default: out.append(unseen(u) ? "\u{25ab}" : u)
    }
  }
  let t = String(out)
  return t.count > most ? t.prefix(most) + "... (\(t.count) characters)" : t
}
// An amount: 2 decimals, 4 below one cent (the same rule as lib/text.js).
func money(_ n: Double) -> String {
  let f = NumberFormatter(); f.locale = Locale(identifier: "en_GB"); f.numberStyle = .decimal; f.minimumFractionDigits = 2
  f.maximumFractionDigits = n != 0 && abs(n) < 0.01 ? 4 : 2
  return f.string(from: NSNumber(value: n)) ?? String(n)
}
func whole(_ n: Double) -> String { let f = NumberFormatter(); f.locale = Locale(identifier: "en_GB"); f.numberStyle = .decimal; f.maximumFractionDigits = 0; return f.string(from: NSNumber(value: n)) ?? String(Int(n)) }
func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: "^(?:\(pattern))$", options: .regularExpression) == s.startIndex..<s.endIndex }

// Characters that pasting can bring along unseen: zero-width spaces and joiners, the word joiner, the byte-order mark and
// the soft hyphen. The non-breaking spaces look like a space but are not one.
let invisibleScalars: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD]
let oddSpaceScalars: Set<UInt32> = [0x00A0, 0x2007, 0x202F]
// The text without those: the invisible ones taken out, the odd spaces made plain spaces. `found` tells whether there were any.
func plainText(_ s: String) -> (text: String, found: Bool) {
  var out = String.UnicodeScalarView(); var found = false
  for u in s.unicodeScalars {
    if invisibleScalars.contains(u.value) { found = true; continue }
    if oddSpaceScalars.contains(u.value) { found = true; out.append(" "); continue }
    out.append(u)
  }
  return (String(out), found)
}

// A folder named as the settings name it (Tresorit/..., Box Drive/..., iCloud Drive/..., ~/... or a full path), as a
// place on this Mac (the same reading as lib/guard.js); nil when it is not there.
func placePath(_ a: String) -> String {
  if a.hasPrefix("Tresorit/") { return homeFolder + "/Tresors/" + a.dropFirst(9) }
  if a.hasPrefix("Box Drive/") {
    let cs = homeFolder + "/Library/CloudStorage"
    if let box = ((try? FileManager.default.contentsOfDirectory(atPath: cs)) ?? []).filter({ $0.lowercased().hasPrefix("box") }).sorted().first { return "\(cs)/\(box)/\(a.dropFirst(10))" }
    return ""
  }
  if a.hasPrefix("iCloud Drive/") { return homeFolder + "/Library/Mobile Documents/com~apple~CloudDocs/" + a.dropFirst(13) }
  if a.hasPrefix("~/") { return homeFolder + "/" + a.dropFirst(2) }
  return a.hasPrefix("/") ? a : ""
}
func folderHere(_ a: String) -> String? {
  let p = placePath(a); var dir: ObjCBool = false
  return !p.isEmpty && FileManager.default.fileExists(atPath: p, isDirectory: &dir) && dir.boolValue ? p : nil
}
func missingClosedFolders(_ s: Settings) -> [String] { s.closedFolders.filter { let p = placePath($0); return p.isEmpty || !FileManager.default.fileExists(atPath: p) } }
