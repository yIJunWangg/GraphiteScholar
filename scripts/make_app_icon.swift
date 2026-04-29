#!/usr/bin/env swift
import AppKit
import Foundation

let outputPath = CommandLine.arguments.dropFirst().first ?? "dist/GraphiteScholar.icns"
let outputURL = URL(fileURLWithPath: outputPath)
let iconsetURL = outputURL.deletingLastPathComponent().appendingPathComponent("GraphiteScholar.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func makeIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: CGSize(width: size, height: size))
    image.lockFocus()
    defer { image.unlockFocus() }

    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let background = NSBezierPath(
        roundedRect: rect.insetBy(dx: size * 0.04, dy: size * 0.04),
        xRadius: size * 0.18,
        yRadius: size * 0.18
    )
    NSColor(calibratedRed: 0.07, green: 0.085, blue: 0.10, alpha: 1).setFill()
    background.fill()
    NSColor(calibratedWhite: 1, alpha: 0.10).setStroke()
    background.lineWidth = size * 0.012
    background.stroke()

    NSColor(calibratedWhite: 1, alpha: 0.12).setStroke()
    for index in 0..<5 {
        let y = size * (0.30 + CGFloat(index) * 0.10)
        let line = NSBezierPath()
        line.move(to: CGPoint(x: size * 0.18, y: y))
        line.line(to: CGPoint(x: size * 0.82, y: y))
        line.lineWidth = max(1, size * 0.003)
        line.stroke()
    }

    let dataPath = NSBezierPath()
    dataPath.move(to: CGPoint(x: size * 0.22, y: size * 0.33))
    dataPath.line(to: CGPoint(x: size * 0.38, y: size * 0.54))
    dataPath.line(to: CGPoint(x: size * 0.54, y: size * 0.45))
    dataPath.line(to: CGPoint(x: size * 0.76, y: size * 0.70))
    NSColor(calibratedRed: 0.0, green: 0.82, blue: 0.92, alpha: 1).setStroke()
    dataPath.lineWidth = size * 0.055
    dataPath.lineCapStyle = .round
    dataPath.lineJoinStyle = .round
    dataPath.stroke()

    let nodes = [
        CGPoint(x: size * 0.22, y: size * 0.33),
        CGPoint(x: size * 0.38, y: size * 0.54),
        CGPoint(x: size * 0.54, y: size * 0.45),
        CGPoint(x: size * 0.76, y: size * 0.70)
    ]
    for (index, point) in nodes.enumerated() {
        let nodeRect = CGRect(
            x: point.x - size * 0.055,
            y: point.y - size * 0.055,
            width: size * 0.11,
            height: size * 0.11
        )
        (index == 3
         ? NSColor(calibratedRed: 0.68, green: 0.95, blue: 0.39, alpha: 1)
         : NSColor(calibratedRed: 0.0, green: 0.82, blue: 0.92, alpha: 1)).setFill()
        NSBezierPath(ovalIn: nodeRect).fill()
    }
    return image
}

func writePNG(size: Int, scale: Int, name: String) throws {
    let pixelSize = size * scale
    let image = makeIcon(size: CGFloat(pixelSize))
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let data = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: iconsetURL.appendingPathComponent(name))
}

try writePNG(size: 16, scale: 1, name: "icon_16x16.png")
try writePNG(size: 16, scale: 2, name: "icon_16x16@2x.png")
try writePNG(size: 32, scale: 1, name: "icon_32x32.png")
try writePNG(size: 32, scale: 2, name: "icon_32x32@2x.png")
try writePNG(size: 128, scale: 1, name: "icon_128x128.png")
try writePNG(size: 128, scale: 2, name: "icon_128x128@2x.png")
try writePNG(size: 256, scale: 1, name: "icon_256x256.png")
try writePNG(size: 256, scale: 2, name: "icon_256x256@2x.png")
try writePNG(size: 512, scale: 1, name: "icon_512x512.png")
try writePNG(size: 512, scale: 2, name: "icon_512x512@2x.png")

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    throw CocoaError(.fileWriteUnknown)
}
