import AppKit

let arg = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let outDirURL: URL = arg.hasSuffix(".icns")
    ? URL(fileURLWithPath: arg).deletingLastPathComponent()
    : URL(fileURLWithPath: arg, isDirectory: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // 1. Multi-stop 3D emerald-jade gradient clipped to squircle (no baked outer shadow)
    cg.saveGState()
    squircle.addClip()

    let bgGradient = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 0.25, green: 0.87, blue: 0.50, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.11, green: 0.72, blue: 0.42, alpha: 1.0), 0.48),
        (NSColor(srgbRed: 0.04, green: 0.50, blue: 0.35, alpha: 1.0), 1.0)
    )!
    bgGradient.draw(in: rect, angle: -72)

    // Soft top-left radial specular sheen for sculpted glass depth
    let sheenRect = NSRect(x: rect.minX - rect.width * 0.15, y: rect.midY + rect.height * 0.02, width: rect.width * 1.30, height: rect.height * 0.65)
    let sheenPath = NSBezierPath(ovalIn: sheenRect)
    let sheenGrad = NSGradient(starting: NSColor.white.withAlphaComponent(0.24), ending: NSColor.white.withAlphaComponent(0.0))!
    sheenGrad.draw(in: sheenPath, angle: -90)

    // Inner specular rim highlight
    let innerRect = rect.insetBy(dx: max(0.8, s * 0.008), dy: max(0.8, s * 0.008))
    let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: radius * 0.96, yRadius: radius * 0.96)
    NSColor.white.withAlphaComponent(0.32).setStroke()
    innerPath.lineWidth = max(1, s * 0.014)
    innerPath.stroke()

    // 3. Recessed 3D zipper channel (full-size & centered)
    let totalH = rect.height * 0.70
    let baseY = rect.midY - totalH / 2.0

    let trackW = rect.width * 0.175
    let trackRect = NSRect(x: rect.midX - trackW / 2.0, y: baseY, width: trackW, height: totalH)
    let trackPath = NSBezierPath(roundedRect: trackRect, xRadius: trackW * 0.44, yRadius: trackW * 0.44)

    let grooveGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.01, green: 0.24, blue: 0.16, alpha: 0.88),
        NSColor(srgbRed: 0.03, green: 0.36, blue: 0.24, alpha: 0.82)
    ])!
    grooveGrad.draw(in: trackPath, angle: 0)

    NSColor(srgbRed: 0.45, green: 0.96, blue: 0.68, alpha: 0.35).setStroke()
    trackPath.lineWidth = max(0.8, s * 0.009)
    trackPath.stroke()

    // 4. 3D brushed metallic silver zipper teeth with shadow
    let toothW = trackW * 0.50
    let toothH = totalH * 0.078
    let teethBottom = baseY + totalH * 0.06
    let teethTop = baseY + totalH * 0.56
    let count = 6
    let step = (teethTop - teethBottom - toothH) / CGFloat(count - 1)

    let toothGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.98, green: 1.00, blue: 0.99, alpha: 1.0),
        NSColor(srgbRed: 0.80, green: 0.87, blue: 0.84, alpha: 1.0),
        NSColor(srgbRed: 0.62, green: 0.72, blue: 0.68, alpha: 1.0)
    ])!

    for i in 0..<count {
        let y = teethBottom + CGFloat(i) * step
        let x = (i % 2 == 0) ? (trackRect.minX + trackW * 0.09) : (trackRect.maxX - toothW - trackW * 0.09)
        let tRect = NSRect(x: x, y: y, width: toothW, height: toothH)
        let tPath = NSBezierPath(roundedRect: tRect, xRadius: toothH * 0.42, yRadius: toothH * 0.42)

        cg.saveGState()
        let tShadow = NSShadow()
        tShadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
        tShadow.shadowOffset = NSSize(width: 0, height: -max(0.5, s * 0.004))
        tShadow.shadowBlurRadius = max(0.8, s * 0.008)
        tShadow.set()
        NSColor.white.setFill()
        tPath.fill()
        cg.restoreGState()

        toothGrad.draw(in: tPath, angle: -90)
    }

    // 5. 3D Sculpted Metallic + Warm Champagne-Gold Zipper Pull Assembly
    let sliderW = rect.width * 0.27
    let sliderH = totalH * 0.39
    let sliderY = baseY + totalH - sliderH
    let sliderRect = NSRect(x: rect.midX - sliderW / 2.0, y: sliderY, width: sliderW, height: sliderH)
    let sliderPath = NSBezierPath(roundedRect: sliderRect, xRadius: sliderW * 0.32, yRadius: sliderW * 0.32)

    // Cast shadow beneath slider body
    cg.saveGState()
    let sliderShadow = NSShadow()
    sliderShadow.shadowColor = NSColor(srgbRed: 0.0, green: 0.14, blue: 0.08, alpha: 0.48)
    sliderShadow.shadowOffset = NSSize(width: 0, height: -s * 0.018)
    sliderShadow.shadowBlurRadius = s * 0.030
    sliderShadow.set()
    NSColor(srgbRed: 0.96, green: 0.80, blue: 0.38, alpha: 1.0).setFill()
    sliderPath.fill()
    cg.restoreGState()

    // Warm brushed champagne-gold metallic gradient on the pull tab
    let goldGrad = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 1.00, green: 0.95, blue: 0.76, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.97, green: 0.78, blue: 0.30, alpha: 1.0), 0.48),
        (NSColor(srgbRed: 0.82, green: 0.56, blue: 0.12, alpha: 1.0), 1.0)
    )!
    goldGrad.draw(in: sliderPath, angle: -80)

    // Specular edge highlight on pull tab
    NSColor.white.withAlphaComponent(0.65).setStroke()
    sliderPath.lineWidth = max(0.8, s * 0.010)
    sliderPath.stroke()

    // Top metallic silver clasp cap bridging the zipper groove & gold pull
    let capW = sliderW * 0.74
    let capH = sliderH * 0.34
    let capRect = NSRect(x: rect.midX - capW / 2.0, y: sliderRect.maxY - capH * 0.82, width: capW, height: capH)
    let capPath = NSBezierPath(roundedRect: capRect, xRadius: capH * 0.42, yRadius: capH * 0.42)
    let silverCapGrad = NSGradient(colors: [
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
        NSColor(srgbRed: 0.84, green: 0.88, blue: 0.86, alpha: 1.0),
        NSColor(srgbRed: 0.65, green: 0.71, blue: 0.69, alpha: 1.0)
    ])!
    silverCapGrad.draw(in: capPath, angle: -90)
    NSColor.white.withAlphaComponent(0.75).setStroke()
    capPath.lineWidth = max(0.6, s * 0.006)
    capPath.stroke()

    // Recessed cutout slot inside the gold pull tab
    let holeW = sliderW * 0.40
    let holeH = sliderH * 0.30
    let holeRect = NSRect(x: sliderRect.midX - holeW / 2.0, y: sliderRect.minY + sliderH * 0.22, width: holeW, height: holeH)
    let holePath = NSBezierPath(roundedRect: holeRect, xRadius: holeW * 0.36, yRadius: holeW * 0.36)
    let holeGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.03, green: 0.34, blue: 0.22, alpha: 1.0),
        NSColor(srgbRed: 0.09, green: 0.58, blue: 0.36, alpha: 1.0)
    ])!
    holeGrad.draw(in: holePath, angle: -90)
    NSColor(srgbRed: 1.0, green: 0.94, blue: 0.74, alpha: 0.55).setStroke()
    holePath.lineWidth = max(0.6, s * 0.007)
    holePath.stroke()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func writeICNS(to url: URL) throws {
    let entries: [(String, Int)] = [
        ("icp4", 16),
        ("icp5", 32),
        ("icp6", 64),
        ("ic07", 128),
        ("ic08", 256),
        ("ic09", 512),
        ("ic10", 1024)
    ]

    var body = Data()
    for (fourCC, px) in entries {
        let png = renderIcon(size: px)
        body.append(fourCC.data(using: .ascii)!)
        appendUInt32BE(&body, UInt32(8 + png.count))
        body.append(png)
    }

    var icns = Data()
    icns.append("icns".data(using: .ascii)!)
    appendUInt32BE(&icns, UInt32(8 + body.count))
    icns.append(body)

    try icns.write(to: url)
}

try FileManager.default.createDirectory(at: outDirURL, withIntermediateDirectories: true)

try writeICNS(to: outDirURL.appendingPathComponent("AppIcon.icns"))
print("Generated 3D emerald/gold/silver AppIcon.icns in", outDirURL.path)
