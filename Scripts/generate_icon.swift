#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])

func renderPNGData(size: Int) throws -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    NSGraphicsContext.saveGraphicsState()
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

    // Rounded macOS squircle background
    let margin = s * 0.08
    let bgRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let corner = s * 0.22
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        NSColor(red: 0.13, green: 0.14, blue: 0.22, alpha: 1).cgColor,
        NSColor(red: 0.06, green: 0.065, blue: 0.10, alpha: 1).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: s / 2, y: bgRect.minY), end: CGPoint(x: s / 2, y: bgRect.maxY), options: [])
    }

    // Comic panel grid motif
    let pad = s * 0.19
    let innerW = s - pad * 2
    let innerH = s - pad * 2
    let gap = s * 0.042

    // Top wide panel (highlighted orange spotlight!)
    let p1 = CGRect(x: pad, y: pad, width: innerW, height: innerH * 0.44)
    let p1Path = CGPath(roundedRect: p1, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    let orangeGradColors = [
        NSColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1).cgColor,
        NSColor(red: 0.94, green: 0.36, blue: 0.14, alpha: 1).cgColor
    ] as CFArray
    ctx.saveGState()
    ctx.addPath(p1Path)
    ctx.clip()
    if let og = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: orangeGradColors, locations: [0, 1]) {
        ctx.drawLinearGradient(og, start: CGPoint(x: p1.minX, y: p1.minY), end: CGPoint(x: p1.maxX, y: p1.maxY), options: [])
    }
    ctx.restoreGState()

    // Bottom-left panel
    let p2 = CGRect(x: pad, y: p1.maxY + gap, width: innerW * 0.46, height: innerH - p1.height - gap)
    let p2Path = CGPath(roundedRect: p2, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    NSColor(white: 1.0, alpha: 0.15).setFill()
    ctx.addPath(p2Path)
    ctx.fillPath()

    // Bottom-right panel
    let p3 = CGRect(x: p2.maxX + gap, y: p1.maxY + gap, width: innerW - p2.width - gap, height: innerH - p1.height - gap)
    let p3Path = CGPath(roundedRect: p3, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    NSColor(white: 1.0, alpha: 0.24).setFill()
    ctx.addPath(p3Path)
    ctx.fillPath()

    // Crisp play triangle centered in the active orange panel
    let playSize = p1.height * 0.44
    let cx = p1.midX + playSize * 0.08
    let cy = p1.midY
    let playPath = CGMutablePath()
    playPath.move(to: CGPoint(x: cx - playSize * 0.48, y: cy - playSize * 0.56))
    playPath.addLine(to: CGPoint(x: cx + playSize * 0.56, y: cy))
    playPath.addLine(to: CGPoint(x: cx - playSize * 0.48, y: cy + playSize * 0.56))
    playPath.closeSubpath()
    NSColor.white.setFill()
    ctx.addPath(playPath)
    ctx.fillPath()

    ctx.restoreGState()

    // Subtle glass border
    NSColor(white: 1.0, alpha: 0.16).setStroke()
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.addPath(bgPath)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    let cgImage = ctx.makeImage()!
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    return data as Data
}

// Assemble standard multi-resolution Apple .icns file (PNG chunks)
let entries: [(fourCC: String, size: Int)] = [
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

var chunks = Data()
for entry in entries {
    let png = try renderPNGData(size: entry.size)
    chunks.append(contentsOf: entry.fourCC.utf8)
    var chunkLen = UInt32(png.count + 8).bigEndian
    chunks.append(Data(bytes: &chunkLen, count: 4))
    chunks.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(chunks.count + 8).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(chunks)

try icns.write(to: outputICNS)
