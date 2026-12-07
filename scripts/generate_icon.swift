import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates a valid macOS .icns file directly using standard PNG-backed ICNS chunks.
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"

let chunks: [(ostype: String, pixels: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func renderPNGData(pixels: Int) throws -> Data {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }

    let s = CGFloat(pixels)
    let pad = s * 0.08
    let bgRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)

    // Warm editorial off-black rounded square
    ctx.setFillColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1.0)
    ctx.addPath(roundedRectPath(bgRect, radius: bgRect.width * 0.22))
    ctx.fillPath()

    // Inner minimalist grid mark in warm ivory white
    let gridInset = s * 0.27
    let gridRect = CGRect(x: gridInset, y: gridInset, width: s - gridInset * 2, height: s - gridInset * 2)
    let strokeW = max(1.0, s * 0.048)

    ctx.setStrokeColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1.0)
    ctx.setFillColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1.0)
    ctx.setLineWidth(strokeW)
    ctx.addPath(roundedRectPath(gridRect, radius: gridRect.width * 0.14))
    ctx.strokePath()

    ctx.setLineWidth(max(1.0, s * 0.036))
    ctx.move(to: CGPoint(x: gridRect.midX, y: gridRect.minY))
    ctx.addLine(to: CGPoint(x: gridRect.midX, y: gridRect.maxY))
    ctx.move(to: CGPoint(x: gridRect.minX, y: gridRect.midY))
    ctx.addLine(to: CGPoint(x: gridRect.maxX, y: gridRect.midY))
    ctx.strokePath()

    // Accent solid square in top-left cell
    let cellPad = gridRect.width * 0.11
    let cellSize = gridRect.width * 0.5 - cellPad * 2
    let accentRect = CGRect(
        x: gridRect.minX + cellPad,
        y: gridRect.midY + cellPad,
        width: cellSize,
        height: cellSize
    )
    ctx.addPath(roundedRectPath(accentRect, radius: cellSize * 0.2))
    ctx.fillPath()

    guard let image = ctx.makeImage() else {
        throw NSError(domain: "IconGen", code: 2)
    }

    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 3)
    }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "IconGen", code: 4)
    }
    return mutableData as Data
}

func appendBigEndianUInt32(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
var cache: [Int: Data] = [:]
for chunk in chunks {
    let png = try cache[chunk.pixels] ?? {
        let d = try renderPNGData(pixels: chunk.pixels)
        cache[chunk.pixels] = d
        return d
    }()
    body.append(contentsOf: chunk.ostype.utf8)
    appendBigEndianUInt32(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendBigEndianUInt32(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
