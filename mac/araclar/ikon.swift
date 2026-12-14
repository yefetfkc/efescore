// SVG ikonunu macOS ikon ölçülerine çevirir.
// Kullanım: swift ikon.swift <girdi.svg> <çıktı.png> <boyut> [menubar]
//   normal: 1024'lük tuvalde %80 boyutta, ortalanmış, hafif gölgeli (macOS ikon ızgarası)
//   menubar: kenar boşluksuz, siyah (şablon görsel)
import AppKit

let args = CommandLine.arguments
guard args.count >= 4, let src = NSImage(contentsOfFile: args[1]), let size = Int(args[3]) else {
    FileHandle.standardError.write("kullanım: ikon.swift girdi.svg çıktı.png boyut [menubar]\n".data(using: .utf8)!)
    exit(1)
}
let menubar = args.count > 4 && args[4] == "menubar"
let s = CGFloat(size)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

if menubar {
    src.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
    NSColor.black.set()
    NSRect(x: 0, y: 0, width: s, height: s).fill(using: .sourceIn)
} else {
    let inner = s * 0.8
    let rect = NSRect(x: (s - inner) / 2, y: (s - inner) / 2 + s * 0.01, width: inner, height: inner)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    src.draw(in: rect)
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
