import AppKit

// WellAwake's app icon: a sun like the menu bar's, drawn here because Apple's licence doesn't allow
// SF Symbols in app icons. Innowell sand on bright teal, in the macOS icon grid: an 824-point rounded
// square centred on a 1024 canvas, with a soft shadow. `make icon` turns the PNG into AppIcon.icns.
func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let out = CommandLine.arguments[1]
let ground = rgb(0x44AFB7), ink = rgb(0xFDF8F5)
let canvas = 1024, body: CGFloat = 824, inset = (CGFloat(canvas) - body) / 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: inset, y: inset + 10, width: body, height: body)
let shape = NSBezierPath(roundedRect: rect, xRadius: body * 0.2237, yRadius: body * 0.2237)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowBlurRadius = 20
shadow.shadowOffset = NSSize(width: 0, height: -10)
NSGraphicsContext.saveGraphicsState()
shadow.set()
ground.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

ink.set()
let centre = NSPoint(x: rect.midX, y: rect.midY)
let disc = body * 0.205
NSBezierPath(ovalIn: NSRect(x: centre.x - disc, y: centre.y - disc, width: disc * 2, height: disc * 2)).fill()
for i in 0..<8 {
    let angle = CGFloat(i) * .pi / 4
    let ray = NSBezierPath()
    ray.lineWidth = body * 0.072
    ray.lineCapStyle = .round
    ray.move(to: NSPoint(x: centre.x + cos(angle) * body * 0.305, y: centre.y + sin(angle) * body * 0.305))
    ray.line(to: NSPoint(x: centre.x + cos(angle) * body * 0.39, y: centre.y + sin(angle) * body * 0.39))
    ray.stroke()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
