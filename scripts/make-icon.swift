#!/usr/bin/env swift
// Draws the app icon and writes Resources/AppIcon.icns: the session pet on a ledge.
// Run it from the repo root after a change to the drawing, then commit the new .icns file:
//   swift scripts/make-icon.swift
// To examine the PNG files, give a folder: swift scripts/make-icon.swift --png <folder>
// `make app` does not run this script. It copies the .icns file that is in the repo.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The rows and the colors are the same as in `SessionPetWidget` (eyes open, feet apart). Each row has 14 columns.
let petRows = [
    "..bb......bb..",
    ".bpbb....bbpb.",
    ".bbbbbbbbbbbb.",
    "bbbbbbbbbbbbbb",
    "bbbebbbbbbebbb",
    "bbbebbbbbbebbb",
    "bbbbbbppbbbbbb",
    "bbbbbbbbbbbbbb",
    ".bbbbbbbbbbbb.",
    "..bbbbbbbbbb..",
    "..bbb....bbb..",
]
// A smaller drawing of the same animal for the two smallest sizes, where 14 columns do not fit as whole pixels.
let smallPetRows = [
    ".bb....bb.",
    ".bbbbbbbb.",
    "bbbbbbbbbb",
    "bbebbbbebb",
    "bbbbppbbbb",
    "bbbbbbbbbb",
    ".bbbbbbbb.",
    ".bb....bb.",
]

func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

let petColors: [Character: CGColor] = [
    "b": rgb(0.96, 0.94, 0.9),
    "p": rgb(1, 0.62, 0.68),
    "e": rgb(0.11, 0.11, 0.118),
]
// `WidgetTheme.blue` and `WidgetTheme.highlight`.
let ledgeColors = [rgb(0.04, 0.52, 1), rgb(0.39, 0.82, 1)]
let bodyColors = [rgb(0.23, 0.23, 0.25), rgb(0.08, 0.08, 0.086)]

/// Below this size in pixels, the icon uses the smaller drawing.
let smallPetLimit = 64

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
}

/// One square image of the icon. The origin of the drawing is the top left corner.
func drawIcon(size: Int) -> CGImage {
    let side = CGFloat(size)
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = .high

    // The icon grid of macOS: a body of 824 points in a canvas of 1024 points, with a corner radius of 185.4 points.
    let margin = side * 100 / 1024
    let body = CGRect(x: margin, y: margin, width: side - 2 * margin, height: side - 2 * margin)
    let radius = side * 185.4 / 1024
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -side * 10 / 1024), blur: side * 12 / 1024, color: rgb(0, 0, 0, 0.3))
    context.addPath(bodyPath)
    context.setFillColor(bodyColors[1])
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    context.drawLinearGradient(
        gradient(bodyColors), start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
    context.restoreGState()

    // A thin light edge. It is too thin to draw below 64 pixels.
    if size >= 64 {
        let line = side / 128
        let inner = body.insetBy(dx: line / 2, dy: line / 2)
        context.addPath(CGPath(
            roundedRect: inner, cornerWidth: radius - line / 2, cornerHeight: radius - line / 2, transform: nil))
        context.setStrokeColor(rgb(1, 1, 1, 0.1))
        context.setLineWidth(line)
        context.strokePath()
    }

    // One pet pixel is a whole number of image pixels, so that the drawing stays sharp at each size.
    let rows = size < smallPetLimit ? smallPetRows : petRows
    let pixel = max(1, (side * 0.5 / CGFloat(rows[0].count)).rounded())
    let petWidth = CGFloat(rows[0].count) * pixel
    let petHeight = CGFloat(rows.count) * pixel
    let ledgeHeight = max(2, (side * 0.085).rounded())
    let ledgeWidth = (side * 0.66 / 2).rounded() * 2
    let left = ((side - petWidth) / 2).rounded()
    // The pet and the ledge together sit a little above the center of the body.
    let top = (body.midY - (petHeight + ledgeHeight) / 2 - side * 0.012).rounded()

    context.setShouldAntialias(false)
    for (row, line) in rows.enumerated() {
        for (column, character) in line.enumerated() {
            guard let color = petColors[character] else { continue }
            context.setFillColor(color)
            context.fill(CGRect(
                x: left + CGFloat(column) * pixel, y: top + CGFloat(row) * pixel, width: pixel, height: pixel))
        }
    }
    context.setShouldAntialias(true)

    let ledge = CGRect(x: (side - ledgeWidth) / 2, y: top + petHeight, width: ledgeWidth, height: ledgeHeight)
    let ledgeRadius = min(ledgeHeight / 2, side * 0.03)
    context.saveGState()
    context.addPath(CGPath(roundedRect: ledge, cornerWidth: ledgeRadius, cornerHeight: ledgeRadius, transform: nil))
    context.clip()
    context.drawLinearGradient(
        gradient(ledgeColors), start: CGPoint(x: ledge.minX, y: 0), end: CGPoint(x: ledge.maxX, y: 0), options: [])
    context.restoreGState()

    return context.makeImage()!
}

func zoomed(_ image: CGImage, factor: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: image.width * factor, height: image.height * factor, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width * factor, height: image.height * factor))
    return context.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

// The names that iconutil reads, with the pixel size of each file.
let iconsetFiles: [(name: String, size: Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

let arguments = CommandLine.arguments.dropFirst()
let files = FileManager.default

do {
    if arguments.first == "--png", arguments.count == 2 {
        let folder = URL(fileURLWithPath: arguments.last!, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in Set(iconsetFiles.map(\.size)).sorted() {
            let image = drawIcon(size: size)
            try writePNG(image, to: folder.appendingPathComponent("icon-\(size).png"))
            // A small size is hard to examine. The zoom file shows each of its pixels as a square of 8 pixels.
            if size <= 64 {
                try writePNG(zoomed(image, factor: 8), to: folder.appendingPathComponent("zoom-\(size).png"))
            }
        }
        print("PNG files: \(folder.path)")
    } else if arguments.isEmpty {
        let output = URL(fileURLWithPath: "Resources/AppIcon.icns")
        guard files.fileExists(atPath: "Resources/Info.plist") else {
            FileHandle.standardError.write(Data("make-icon: run this script from the repo root\n".utf8))
            exit(2)
        }
        let iconset = files.temporaryDirectory
            .appendingPathComponent("ledge-icon-\(ProcessInfo.processInfo.processIdentifier)")
            .appendingPathComponent("AppIcon.iconset")
        try files.createDirectory(at: iconset, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: iconset.deletingLastPathComponent()) }
        for file in iconsetFiles {
            try writePNG(drawIcon(size: file.size), to: iconset.appendingPathComponent(file.name))
        }
        let iconutil = Process()
        iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        iconutil.arguments = ["--convert", "icns", "--output", output.path, iconset.path]
        try iconutil.run()
        iconutil.waitUntilExit()
        guard iconutil.terminationStatus == 0 else {
            FileHandle.standardError.write(Data("make-icon: iconutil failed\n".utf8))
            exit(1)
        }
        print("icon: \(output.path)")
    } else {
        FileHandle.standardError.write(Data("usage: swift scripts/make-icon.swift [--png <folder>]\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("make-icon: \(error)\n".utf8))
    exit(1)
}
