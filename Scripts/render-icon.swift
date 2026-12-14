import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
func render(_ side: Int, at path: String, template: Bool = false) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    AppMark.draw(in: CGRect(x: 0, y: 0, width: side, height: side), template: template)
    NSGraphicsContext.restoreGraphicsState()
    precondition(bitmap.colorAt(x: 0, y: 0)!.alphaComponent < 0.1)
    precondition(bitmap.colorAt(x: side/2, y: side/2)!.alphaComponent > 0.9)
    try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(path))
}
for pt in [16, 32, 128, 256, 512] {
    try render(pt, at: "EnPixPin.iconset/icon_\(pt)x\(pt).png")
    try render(pt * 2, at: "EnPixPin.iconset/icon_\(pt)x\(pt)@2x.png")
}
try render(36, at: "Menu.png", template: true)
