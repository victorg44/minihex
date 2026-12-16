// Draws MiniHex's app icon (1024x1024 PNG) to the path given as argument.
import AppKit
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(calibratedRed: 0.96, green: 0.33, blue: 0.36, alpha: 1),
                    NSColor(calibratedRed: 0.45, green: 0.22, blue: 0.85, alpha: 1)])!.draw(in: path, angle: -60)
let cfg = NSImage.SymbolConfiguration(pointSize: 440, weight: .semibold)
if let mic = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let tinted = NSImage(size: mic.size)
    tinted.lockFocus()
    mic.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
    NSColor.white.set()
    NSRect(origin: .zero, size: mic.size).fill(using: .sourceAtop)
    tinted.unlockFocus()
    let r = NSRect(x: (size - mic.size.width) / 2, y: (size - mic.size.height) / 2, width: mic.size.width, height: mic.size.height)
    tinted.draw(in: r)
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
