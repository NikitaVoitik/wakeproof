// Builds a labelled contact sheet / filmstrip from screenshots.
// usage: sheet <out.png> <title> <label=path> [label=path ...]
// Frames go in one row (max 5 per row); the result is capped at 1568 px on its long side.
import AppKit

var args = Array(CommandLine.arguments.dropFirst())
let out = args.removeFirst()
let title = args.removeFirst()
let items: [(String, NSImage)] = args.map {
    let parts = $0.split(separator: "=", maxSplits: 1).map(String.init)
    guard let image = NSImage(contentsOfFile: parts[1]) else { fatalError("can't read \(parts[1])") }
    return (parts[0], image)
}

func pixels(_ image: NSImage) -> CGSize {
    let rep = image.representations.first!
    return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
}

let perRow = 5
let rows = stride(from: 0, to: items.count, by: perRow).map { Array(items[$0..<min($0 + perRow, items.count)]) }
let frameH = items.map { pixels($0.1).height }.max()!
let frameW = { (i: NSImage) in pixels(i).width * frameH / pixels(i).height }
let gap: CGFloat = 32
let rowWidths = rows.map { $0.map { frameW($0.1) }.reduce(0, +) + gap * CGFloat($0.count + 1) }
let rawW = rowWidths.max()!
let rawH = CGFloat(rows.count) * (frameH + gap) + gap
let scale = min(1, 1568 / max(rawW, rawH * 1.12))
// Text is sized for the *output* so it stays legible after scaling.
let labelSize = 20 / scale, titleSize = 26 / scale
let labelH = labelSize * 1.7, titleH = titleSize * 2
let W = rawW
let H = titleH + CGFloat(rows.count) * (frameH + labelH + gap) + gap
let outW = Int(W * scale), outH = Int(H * scale)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: outW, pixelsHigh: outH, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
NSColor(white: 0.42, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()

let white = NSColor.white
(title as NSString).draw(at: NSPoint(x: gap, y: H - titleH + titleSize * 0.4),
                         withAttributes: [.font: NSFont.boldSystemFont(ofSize: titleSize), .foregroundColor: white])
var top = H - titleH
for row in rows {
    var x = gap
    let labelY = top - labelH + labelSize * 0.35
    let frameY = top - labelH - frameH
    for (label, image) in row {
        let w = frameW(image)
        (label as NSString).draw(at: NSPoint(x: x, y: labelY),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: labelSize, weight: .semibold), .foregroundColor: white])
        image.draw(in: NSRect(x: x, y: frameY, width: w, height: frameH))
        x += w + gap
    }
    top = frameY - gap
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
