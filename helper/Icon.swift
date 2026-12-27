// The menu-bar picture, drawn in code from the approved drawing (design/gemini-advisor-menubar.svg, an 88 x 74 grid):
// two speech bubbles in outline, without the tick, with a clear gap cut around the advisor's bubble (lower right).
//   Off:   the whole picture in the menu bar's own colour (#F5F5F7 on a dark menu bar, #1D1D1F on a light one).
//   On:    the first bubble in that colour, the outline of the advisor's bubble gold (#FFD27A dark, #B9770E light), not filled.
//   Power: the same, with the advisor's bubble filled gold.
// The line weight is 6 in every state.
// It is drawn anew whenever the menu bar's appearance changes.
import AppKit

enum Icon {
  static func ink(dark: Bool) -> NSColor { dark ? rgb(0xF5, 0xF5, 0xF7) : rgb(0x1D, 0x1D, 0x1F) }
  static func gold(dark: Bool) -> NSColor { dark ? rgb(0xFF, 0xD2, 0x7A) : rgb(0xB9, 0x77, 0x0E) }
  private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }

  // The two bubbles on the drawing's grid (y downwards, as in the SVG).
  static func first() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 15, y: 6)); p.addLine(to: CGPoint(x: 49, y: 6))
    p.addArc(tangent1End: CGPoint(x: 58, y: 6), tangent2End: CGPoint(x: 58, y: 15), radius: 9); p.addLine(to: CGPoint(x: 58, y: 35))
    p.addArc(tangent1End: CGPoint(x: 58, y: 44), tangent2End: CGPoint(x: 49, y: 44), radius: 9); p.addLine(to: CGPoint(x: 26, y: 44))
    p.addLine(to: CGPoint(x: 14, y: 54)); p.addLine(to: CGPoint(x: 14, y: 44)); p.addLine(to: CGPoint(x: 15, y: 44))
    p.addArc(tangent1End: CGPoint(x: 6, y: 44), tangent2End: CGPoint(x: 6, y: 35), radius: 9); p.addLine(to: CGPoint(x: 6, y: 15))
    p.addArc(tangent1End: CGPoint(x: 6, y: 6), tangent2End: CGPoint(x: 15, y: 6), radius: 9); p.closeSubpath()
    return p
  }
  static func advisor() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 46, y: 28)); p.addLine(to: CGPoint(x: 74, y: 28))
    p.addArc(tangent1End: CGPoint(x: 82, y: 28), tangent2End: CGPoint(x: 82, y: 36), radius: 8); p.addLine(to: CGPoint(x: 82, y: 50))
    p.addArc(tangent1End: CGPoint(x: 82, y: 58), tangent2End: CGPoint(x: 74, y: 58), radius: 8); p.addLine(to: CGPoint(x: 74, y: 68))
    p.addLine(to: CGPoint(x: 63, y: 58)); p.addLine(to: CGPoint(x: 46, y: 58))
    p.addArc(tangent1End: CGPoint(x: 38, y: 58), tangent2End: CGPoint(x: 38, y: 50), radius: 8); p.addLine(to: CGPoint(x: 38, y: 36))
    p.addArc(tangent1End: CGPoint(x: 38, y: 28), tangent2End: CGPoint(x: 46, y: 28), radius: 8); p.closeSubpath()
    return p
  }

  // Draws the glyph into a context whose origin is top left, scaled from the 88 x 74 grid.
  static func draw(_ c: CGContext, mode: String, dark: Bool, scale: CGFloat) {
    c.saveGState(); defer { c.restoreGState() }
    c.scaleBy(x: scale, y: scale)
    c.setLineJoin(.round)
    // The first bubble, in its own layer so that the gap round the advisor's bubble can be cut out of it.
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.addPath(first()); c.setStrokeColor(ink(dark: dark).cgColor); c.setLineWidth(6); c.strokePath()
    c.setBlendMode(.clear)
    c.addPath(advisor()); c.fillPath()
    c.addPath(advisor()); c.setLineWidth(16); c.strokePath()
    c.setBlendMode(.normal)
    c.endTransparencyLayer()
    // The advisor's bubble.
    let colour = (mode == "off" ? ink(dark: dark) : gold(dark: dark)).cgColor
    if mode == "power" { c.addPath(advisor()); c.setFillColor(colour); c.fillPath() }
    c.addPath(advisor()); c.setStrokeColor(colour); c.setLineWidth(6); c.strokePath()
  }

  // For the menu bar: 18 points high.
  static func make(mode: String, dark: Bool) -> NSImage {
    let scale: CGFloat = 18 / 74
    let image = NSImage(size: NSSize(width: (88 * scale).rounded(.up), height: 18), flipped: true) { _ in
      guard let c = NSGraphicsContext.current?.cgContext else { return false }
      draw(c, mode: mode, dark: dark, scale: scale)
      return true
    }
    image.isTemplate = false // coloured on purpose: the gold shows the mode
    return image
  }

  // The six pictures (three states, dark and light), on the menu bar's own background, for the self-check to look at.
  static func png(mode: String, dark: Bool, pixelsHigh: Int) -> Data? {
    let scale = CGFloat(pixelsHigh) / 74, w = Int((88 * scale).rounded(.up))
    guard let c = CGContext(data: nil, width: w, height: pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.setFillColor((dark ? rgb(0x1E, 0x1E, 0x22) : rgb(0xEC, 0xEC, 0xF0)).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: pixelsHigh))
    c.translateBy(x: 0, y: CGFloat(pixelsHigh)); c.scaleBy(x: 1, y: -1) // origin top left, as in the drawing
    draw(c, mode: mode, dark: dark, scale: scale)
    guard let img = c.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
  }
}
