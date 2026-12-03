import AppKit

let size = 1024
let canvas = NSRect(x: 0, y: 0, width: size, height: size)
let image = NSImage(size: canvas.size)
image.lockFocus()

NSColor(srgbRed: 125.0 / 255, green: 206.0 / 255, blue: 196.0 / 255, alpha: 1).setFill()
canvas.fill()

let ink = NSColor(srgbRed: 28.0 / 255, green: 25.0 / 255, blue: 23.0 / 255, alpha: 1)

func rounded(_ points: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: points, weight: weight)
    guard let descriptor = base.fontDescriptor.withDesign(.rounded),
          let font = NSFont(descriptor: descriptor, size: points) else {
        return base
    }
    return font
}

func draw(_ label: String, points: CGFloat, weight: NSFont.Weight, color: NSColor, center: NSPoint) {
    let text = NSAttributedString(string: label, attributes: [
        .font: rounded(points, weight),
        .foregroundColor: color,
    ])
    let box = text.size()
    text.draw(at: NSPoint(x: center.x - box.width / 2, y: center.y - box.height / 2))
}

draw("$", points: 188, weight: .bold, color: ink.withAlphaComponent(0.62), center: NSPoint(x: 512, y: 655))
draw("R$", points: 400, weight: .bold, color: ink, center: NSPoint(x: 512, y: 430))

image.unlockFocus()
guard
    let tiff = image.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiff),
    let png = bitmap.representation(using: .png, properties: [:]),
    CommandLine.arguments.count == 2
else {
    fatalError("Could not render converter icon")
}
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
