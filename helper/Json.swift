// JSON kept exactly as written: numbers stay the text they were, the order of the fields is kept, and a field named
// twice is refused (two readers could take it differently, and one of them is Xero).
import Foundation

indirect enum J {
  case null, bool(Bool), num(String), str(String), arr([J]), obj([(String, J)])

  subscript(_ k: String) -> J? { if case .obj(let o) = self { return o.first { $0.0 == k }?.1 }; return nil }
  subscript(_ i: Int) -> J? { if case .arr(let a) = self, i >= 0, i < a.count { return a[i] }; return nil }
  var string: String? { if case .str(let s) = self { return s }; return nil }
  var isTrue: Bool { if case .bool(true) = self { return true }; return false }
  var list: [J] { if case .arr(let a) = self { return a }; return [] }
  var fields: [(String, J)] { if case .obj(let o) = self { return o }; return [] }
  var number: Double? { if case .num(let n) = self { return Double(n) }; return nil }
  var isNull: Bool { if case .null = self { return true }; return false }
  // A value as words, for a window or a log.
  var words: String {
    switch self {
    case .null: return ""
    case .bool(let b): return b ? "yes" : "no"
    case .num(let n): return n
    case .str(let s): return s
    case .arr(let a): return a.map(\.words).joined(separator: "; ")
    case .obj(let o): return o.map { "\($0.0) \($0.1.words)" }.joined(separator: ", ")
    }
  }
  // The same with one field set (in its place, or added at the end), and without some fields at any depth.
  func setting(_ k: String, _ v: J) -> J {
    var o = fields
    if let i = o.firstIndex(where: { $0.0 == k }) { o[i].1 = v } else { o.append((k, v)) }
    return .obj(o)
  }
  func without(_ names: Set<String>) -> J {
    switch self {
    case .arr(let a): return .arr(a.map { $0.without(names) })
    case .obj(let o): return .obj(o.filter { !names.contains($0.0) }.map { ($0.0, $0.1.without(names)) })
    default: return self
    }
  }
  static func strings(_ a: [String]) -> J { .arr(a.map { .str($0) }) }

  var text: String { var s = ""; write(&s); return s }
  var data: Data { Data(text.utf8) }
  private func write(_ out: inout String) {
    switch self {
    case .null: out += "null"
    case .bool(let b): out += b ? "true" : "false"
    case .num(let n): out += n
    case .str(let s): J.quote(s, &out)
    case .arr(let a):
      out += "["
      for (i, v) in a.enumerated() { if i > 0 { out += "," }; v.write(&out) }
      out += "]"
    case .obj(let o):
      out += "{"
      for (i, f) in o.enumerated() { if i > 0 { out += "," }; J.quote(f.0, &out); out += ":"; f.1.write(&out) }
      out += "}"
    }
  }
  // The same, laid out for a person to read (the settings file).
  func pretty(_ depth: Int = 0) -> String {
    let pad = String(repeating: "  ", count: depth + 1); let end = String(repeating: "  ", count: depth)
    switch self {
    case .arr(let a) where !a.isEmpty: return "[\n" + a.map { pad + $0.pretty(depth + 1) }.joined(separator: ",\n") + "\n\(end)]"
    case .obj(let o) where !o.isEmpty: return "{\n" + o.map { "\(pad)\(J.str($0.0).text): \($0.1.pretty(depth + 1))" }.joined(separator: ",\n") + "\n\(end)}"
    default: return text
    }
  }
  private static func quote(_ s: String, _ out: inout String) {
    out += "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\r": out += "\\r"
      case "\t": out += "\\t"
      default: if u.value < 0x20 || u.value == 0x2028 || u.value == 0x2029 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
      }
    }
    out += "\""
  }

  static func parse(_ d: Data) -> J? {
    guard String(data: d, encoding: .utf8) != nil else { return nil }
    var p = Parser(b: [UInt8](d))
    p.space()
    guard let v = p.value(0) else { return nil }
    p.space()
    return p.i == p.b.count ? v : nil
  }
  static func parse(_ s: String) -> J? { parse(Data(s.utf8)) }

  private struct Parser {
    let b: [UInt8]; var i = 0
    mutating func space() { while i < b.count, b[i] == 0x20 || b[i] == 0x0a || b[i] == 0x0d || b[i] == 0x09 { i += 1 } }
    mutating func word(_ w: String, _ v: J) -> J? { let u = Array(w.utf8); guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { return nil }; i += u.count; return v }
    mutating func value(_ depth: Int) -> J? {
      guard depth < 60, i < b.count else { return nil }
      switch b[i] {
      case UInt8(ascii: "n"): return word("null", .null)
      case UInt8(ascii: "t"): return word("true", .bool(true))
      case UInt8(ascii: "f"): return word("false", .bool(false))
      case UInt8(ascii: "\""): return string().map { .str($0) }
      case UInt8(ascii: "["):
        i += 1; space(); var a: [J] = []
        if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .arr(a) }
        while true {
          space(); guard let v = value(depth + 1) else { return nil }
          a.append(v); space(); guard i < b.count else { return nil }
          if b[i] == UInt8(ascii: ",") { i += 1; continue }
          if b[i] == UInt8(ascii: "]") { i += 1; return .arr(a) }
          return nil
        }
      case UInt8(ascii: "{"):
        i += 1; space(); var o: [(String, J)] = []; var names = Set<String>()
        if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .obj(o) }
        while true {
          space(); guard i < b.count, b[i] == UInt8(ascii: "\""), let k = string(), names.insert(k).inserted else { return nil }
          space(); guard i < b.count, b[i] == UInt8(ascii: ":") else { return nil }
          i += 1; space(); guard let v = value(depth + 1) else { return nil }
          o.append((k, v)); space(); guard i < b.count else { return nil }
          if b[i] == UInt8(ascii: ",") { i += 1; continue }
          if b[i] == UInt8(ascii: "}") { i += 1; return .obj(o) }
          return nil
        }
      default: return number()
      }
    }
    mutating func number() -> J? {
      let s = i
      func digit(_ k: Int) -> Bool { k < b.count && b[k] >= 0x30 && b[k] <= 0x39 }
      if i < b.count, b[i] == UInt8(ascii: "-") { i += 1 }
      guard digit(i) else { return nil }
      if b[i] == 0x30 { i += 1 } else { while digit(i) { i += 1 } }
      if i < b.count, b[i] == UInt8(ascii: ".") { i += 1; guard digit(i) else { return nil }; while digit(i) { i += 1 } }
      if i < b.count, b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") {
        i += 1; if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }
        guard digit(i) else { return nil }; while digit(i) { i += 1 }
      }
      return .num(String(decoding: b[s..<i], as: UTF8.self))
    }
    mutating func hex4() -> UInt32? {
      guard i + 4 <= b.count, let v = UInt32(String(decoding: b[i..<i + 4], as: UTF8.self), radix: 16) else { return nil }
      i += 4; return v
    }
    mutating func string() -> String? {
      i += 1; var out: [UInt8] = []
      while i < b.count {
        let c = b[i]
        if c == UInt8(ascii: "\"") { i += 1; return String(decoding: out, as: UTF8.self) }
        if c < 0x20 { return nil }
        if c != UInt8(ascii: "\\") { out.append(c); i += 1; continue }
        i += 1; guard i < b.count else { return nil }
        let e = b[i]; i += 1
        switch e {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(e)
        case UInt8(ascii: "b"): out.append(8)
        case UInt8(ascii: "f"): out.append(12)
        case UInt8(ascii: "n"): out.append(10)
        case UInt8(ascii: "r"): out.append(13)
        case UInt8(ascii: "t"): out.append(9)
        case UInt8(ascii: "u"):
          guard var v = hex4() else { return nil }
          if v >= 0xd800, v < 0xdc00, i + 6 <= b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
            i += 2; guard let lo = hex4() else { return nil }
            v = lo >= 0xdc00 && lo < 0xe000 ? 0x10000 + ((v - 0xd800) << 10) + (lo - 0xdc00) : 0xfffd
          }
          out += Array(String(UnicodeScalar(v) ?? "\u{fffd}").utf8)
        default: return nil
        }
      }
      return nil
    }
  }
}
