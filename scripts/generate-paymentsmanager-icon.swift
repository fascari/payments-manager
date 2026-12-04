import AppKit

let size = 1024
let canvas = NSRect(x: 0, y: 0, width: size, height: size)
let image = NSImage(size: canvas.size)
image.lockFocus()

let background = NSBezierPath(roundedRect: canvas.insetBy(dx: 28, dy: 28), xRadius: 224, yRadius: 224)
NSGradient(colors: [
    NSColor(srgbRed: 0.02, green: 0.82, blue: 0.54, alpha: 1),
    NSColor(srgbRed: 0.015, green: 0.54, blue: 0.42, alpha: 1),
    NSColor(srgbRed: 0.015, green: 0.30, blue: 0.30, alpha: 1),
])!.draw(in: background, angle: 235)

let border = NSBezierPath(roundedRect: canvas.insetBy(dx: 36, dy: 36), xRadius: 216, yRadius: 216)
NSColor.white.withAlphaComponent(0.20).setStroke()
border.lineWidth = 5
border.stroke()

let globe = NSBezierPath(ovalIn: NSRect(x: 155, y: 155, width: 714, height: 714))
let context = NSGraphicsContext.current!.cgContext
context.saveGState()
globe.addClip()
NSColor(srgbRed: 0.20, green: 0.95, blue: 0.73, alpha: 0.25).setStroke()
for rect in [
    NSRect(x: 155, y: 385, width: 714, height: 250),
    NSRect(x: 300, y: 155, width: 424, height: 714),
    NSRect(x: 390, y: 155, width: 244, height: 714),
] {
    let line = NSBezierPath(ovalIn: rect)
    line.lineWidth = 12
    line.stroke()
}
let equator = NSBezierPath()
equator.move(to: NSPoint(x: 145, y: 510))
equator.line(to: NSPoint(x: 880, y: 510))
equator.lineWidth = 12
equator.stroke()
context.restoreGState()
NSColor(srgbRed: 0.20, green: 0.95, blue: 0.73, alpha: 0.30).setStroke()
globe.lineWidth = 14
globe.stroke()

func drawArrow(
    from start: NSPoint,
    control1: NSPoint,
    control2: NSPoint,
    to end: NSPoint,
    tip: NSPoint,
    wing1: NSPoint,
    wing2: NSPoint,
    color: NSColor
) {
    let path = NSBezierPath()
    path.move(to: start)
    path.curve(to: end, controlPoint1: control1, controlPoint2: control2)
    path.lineWidth = 46
    path.lineCapStyle = .round
    let glow = NSShadow()
    glow.shadowColor = color.withAlphaComponent(0.35)
    glow.shadowBlurRadius = 18
    glow.shadowOffset = .zero
    glow.set()
    color.setStroke()
    path.stroke()
    NSShadow().set()

    let head = NSBezierPath()
    head.move(to: tip)
    head.line(to: wing1)
    head.line(to: wing2)
    head.close()
    color.setFill()
    head.fill()
}

let mint = NSColor(srgbRed: 0.24, green: 0.97, blue: 0.72, alpha: 1)
drawArrow(
    from: NSPoint(x: 190, y: 525),
    control1: NSPoint(x: 250, y: 750),
    control2: NSPoint(x: 550, y: 860),
    to: NSPoint(x: 700, y: 738),
    tip: NSPoint(x: 755, y: 748),
    wing1: NSPoint(x: 650, y: 790),
    wing2: NSPoint(x: 700, y: 675),
    color: mint
)
drawArrow(
    from: NSPoint(x: 834, y: 490),
    control1: NSPoint(x: 745, y: 270),
    control2: NSPoint(x: 475, y: 180),
    to: NSPoint(x: 318, y: 286),
    tip: NSPoint(x: 270, y: 250),
    wing1: NSPoint(x: 367, y: 230),
    wing2: NSPoint(x: 330, y: 345),
    color: NSColor(srgbRed: 0.12, green: 0.85, blue: 0.70, alpha: 1)
)

func draw(_ label: String, size: CGFloat, color: NSColor, center: NSPoint) {
    let text = NSAttributedString(string: label, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: .bold),
        .foregroundColor: color,
    ])
    let bounds = text.size()
    text.draw(at: NSPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2))
}

let titleShadow = NSShadow()
titleShadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
titleShadow.shadowBlurRadius = 22
titleShadow.shadowOffset = NSSize(width: 0, height: -8)
titleShadow.set()
draw(
    "R$",
    size: 286,
    color: NSColor(srgbRed: 0.98, green: 1.0, blue: 0.98, alpha: 1),
    center: NSPoint(x: 512, y: 520)
)
NSShadow().set()

image.unlockFocus()
guard
    let tiff = image.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiff),
    let png = bitmap.representation(using: .png, properties: [:]),
    CommandLine.arguments.count == 2
else {
    fatalError("Could not render paymentsmanager icon")
}
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
