import Foundation
import AppKit
import CoreGraphics

/// Generates a crisp 4-page demo .cbz comic with varied layouts (splash, 2x2 grid, staggered, dark-gutter)
/// so users can immediately test CBZ loading, panel detection, Vision OCR, and the animated slideshow.
final class SampleComicGenerator {

    static func generateSampleCBZ() throws -> URL {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PanelFlowSampleGen", isDirectory: true)
        let workDir = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let pages: [(String, CGImage)] = [
            ("page_01_cover.png", renderCoverPage()),
            ("page_02_grid.png", renderGridPage()),
            ("page_03_staggered.png", renderStaggeredPage()),
            ("page_04_dark_finale.png", renderDarkGutterPage())
        ]

        for (filename, cgImg) in pages {
            let dest = workDir.appendingPathComponent(filename)
            try savePNG(cgImage: cgImg, to: dest)
        }

        let cbzURL = fm.temporaryDirectory.appendingPathComponent("AstroCat_Demo_Comic.cbz")
        try? fm.removeItem(at: cbzURL)

        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = workDir
        zip.arguments = ["-q", "-r", cbzURL.path, "."]
        try zip.run()
        zip.waitUntilExit()

        guard zip.terminationStatus == 0 else {
            throw NSError(domain: "SampleComicGenerator", code: Int(zip.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "Failed to package sample CBZ."
            ])
        }
        return cbzURL
    }

    // MARK: - Page Renderers

    private static let pageSize = CGSize(width: 1000, height: 1440)

    private static func makeCanvas(bgColor: NSColor, draw: (CGContext, CGSize) -> Void) -> CGImage {
        let w = Int(pageSize.width)
        let h = Int(pageSize.height)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: w * 4,
            bitsPerPixel: 32
        ),
        let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            fatalError("Could not allocate bitmap context")
        }

        NSGraphicsContext.saveGraphicsState()
        // Flip the CGContext AND tell AppKit's NSGraphicsContext it is flipped so NSString draws upright!
        let rawCG = nsCtx.cgContext
        rawCG.translateBy(x: 0, y: pageSize.height)
        rawCG.scaleBy(x: 1, y: -1)
        let flippedCtx = NSGraphicsContext(cgContext: rawCG, flipped: true)
        NSGraphicsContext.current = flippedCtx

        bgColor.setFill()
        rawCG.fill(CGRect(origin: .zero, size: pageSize))
        draw(rawCG, pageSize)

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    /// Page 1: Full-page Splash Cover (1 panel)
    private static func renderCoverPage() -> CGImage {
        makeCanvas(bgColor: .white) { ctx, size in
            let frame = CGRect(x: 42, y: 42, width: size.width - 84, height: size.height - 84)
            drawGradientPanel(
                ctx: ctx,
                rect: frame,
                topColor: NSColor(red: 0.08, green: 0.11, blue: 0.25, alpha: 1),
                bottomColor: NSColor(red: 0.35, green: 0.12, blue: 0.38, alpha: 1),
                borderColor: .black
            )
            drawStars(ctx: ctx, in: frame, seed: 11, count: 65)
            drawPlanet(ctx: ctx, center: CGPoint(x: 500, y: 820), radius: 220, color: NSColor(red: 0.96, green: 0.52, blue: 0.2, alpha: 1))
            drawRocket(ctx: ctx, center: CGPoint(x: 520, y: 580), scale: 1.4)

            drawCaptionBox(
                ctx: ctx,
                rect: CGRect(x: 105, y: 110, width: 790, height: 185),
                title: "ASTRO CAT",
                subtitle: "ISSUE #1 — NEON DRIFT",
                titleSize: 66
            )

            drawSpeechBubble(
                ctx: ctx,
                rect: CGRect(x: 190, y: 1160, width: 620, height: 150),
                text: "ENGINES HOT! TIME TO CROSS THE STARLIGHT BELT!"
            )
        }
    }

    /// Page 2: Classic 2x2 Comic Grid (4 panels, white gutters)
    private static func renderGridPage() -> CGImage {
        makeCanvas(bgColor: .white) { ctx, _ in
            let p1 = CGRect(x: 45, y: 45, width: 435, height: 645)
            let p2 = CGRect(x: 520, y: 45, width: 435, height: 645)
            let p3 = CGRect(x: 45, y: 735, width: 435, height: 655)
            let p4 = CGRect(x: 520, y: 735, width: 435, height: 655)

            // Panel 1 (Top-Left)
            drawGradientPanel(ctx: ctx, rect: p1, topColor: NSColor(red: 0.12, green: 0.2, blue: 0.36, alpha: 1), bottomColor: NSColor(red: 0.2, green: 0.45, blue: 0.58, alpha: 1), borderColor: .black)
            drawStars(ctx: ctx, in: p1, seed: 2, count: 25)
            drawCatHelmet(ctx: ctx, center: CGPoint(x: p1.midX, y: p1.midY + 80), radius: 110)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p1.minX + 26, y: p1.minY + 26, width: p1.width - 52, height: 145), text: "SCANNER CHECK. ALL SYSTEMS GREEN!")

            // Panel 2 (Top-Right)
            drawGradientPanel(ctx: ctx, rect: p2, topColor: NSColor(red: 0.32, green: 0.1, blue: 0.24, alpha: 1), bottomColor: NSColor(red: 0.72, green: 0.24, blue: 0.26, alpha: 1), borderColor: .black)
            drawRadar(ctx: ctx, center: CGPoint(x: p2.midX, y: p2.midY + 60), radius: 135)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p2.minX + 24, y: p2.minY + 26, width: p2.width - 48, height: 185), text: "WAIT A SECOND! A MASSIVE METEOR STORM JUST APPEARED ON LONG RANGE RADAR!")

            // Panel 3 (Bottom-Left — silent action panel for fast OCR pacing!)
            drawGradientPanel(ctx: ctx, rect: p3, topColor: NSColor(red: 0.06, green: 0.08, blue: 0.18, alpha: 1), bottomColor: NSColor(red: 0.15, green: 0.12, blue: 0.32, alpha: 1), borderColor: .black)
            drawStars(ctx: ctx, in: p3, seed: 7, count: 40)
            drawRocket(ctx: ctx, center: CGPoint(x: p3.midX, y: p3.midY), scale: 1.15)
            drawSpeedLines(ctx: ctx, in: p3)

            // Panel 4 (Bottom-Right)
            drawGradientPanel(ctx: ctx, rect: p4, topColor: NSColor(red: 0.1, green: 0.28, blue: 0.24, alpha: 1), bottomColor: NSColor(red: 0.18, green: 0.52, blue: 0.44, alpha: 1), borderColor: .black)
            drawPlanet(ctx: ctx, center: CGPoint(x: p4.midX + 60, y: p4.midY + 120), radius: 130, color: NSColor(red: 0.98, green: 0.78, blue: 0.28, alpha: 1))
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p4.minX + 26, y: p4.minY + 30, width: p4.width - 52, height: 155), text: "HOLD ON TIGHT! FULL THRUST AHEAD!")
        }
    }

    /// Page 3: Staggered Asymmetric Layout (1 wide top + 1 tall left + 2 stacked right = 4 panels)
    private static func renderStaggeredPage() -> CGImage {
        makeCanvas(bgColor: .white) { ctx, _ in
            let p1 = CGRect(x: 45, y: 45, width: 910, height: 390)
            let p2 = CGRect(x: 45, y: 475, width: 410, height: 915)
            let p3 = CGRect(x: 495, y: 475, width: 460, height: 435)
            let p4 = CGRect(x: 495, y: 950, width: 460, height: 440)

            // Panel 1: Wide establishing top
            drawGradientPanel(ctx: ctx, rect: p1, topColor: NSColor(red: 0.08, green: 0.14, blue: 0.30, alpha: 1), bottomColor: NSColor(red: 0.24, green: 0.32, blue: 0.62, alpha: 1), borderColor: .black)
            drawStars(ctx: ctx, in: p1, seed: 31, count: 45)
            drawPlanet(ctx: ctx, center: CGPoint(x: 780, y: 240), radius: 110, color: NSColor(red: 0.38, green: 0.85, blue: 0.92, alpha: 1))
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: 85, y: 85, width: 510, height: 155), text: "THE NEBULA GATE IS OPENING RIGHT IN FRONT OF US!")

            // Panel 2: Tall vertical left panel
            drawGradientPanel(ctx: ctx, rect: p2, topColor: NSColor(red: 0.22, green: 0.09, blue: 0.32, alpha: 1), bottomColor: NSColor(red: 0.56, green: 0.22, blue: 0.48, alpha: 1), borderColor: .black)
            drawRocket(ctx: ctx, center: CGPoint(x: p2.midX, y: p2.midY + 90), scale: 1.2)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p2.minX + 26, y: p2.minY + 34, width: p2.width - 52, height: 180), text: "DIVING STRAIGHT INTO THE HYPER TUNNEL NOW!")

            // Panel 3: Top-right stacked
            drawGradientPanel(ctx: ctx, rect: p3, topColor: NSColor(red: 0.42, green: 0.16, blue: 0.08, alpha: 1), bottomColor: NSColor(red: 0.85, green: 0.44, blue: 0.14, alpha: 1), borderColor: .black)
            drawSpeedLines(ctx: ctx, in: p3)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p3.minX + 28, y: p3.minY + 34, width: p3.width - 56, height: 145), text: "WHOA! SHIELD POWER AT NINETY PERCENT!")

            // Panel 4: Bottom-right stacked
            drawGradientPanel(ctx: ctx, rect: p4, topColor: NSColor(red: 0.07, green: 0.22, blue: 0.34, alpha: 1), bottomColor: NSColor(red: 0.16, green: 0.58, blue: 0.72, alpha: 1), borderColor: .black)
            drawCatHelmet(ctx: ctx, center: CGPoint(x: p4.midX, y: p4.midY + 75), radius: 92)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: p4.minX + 28, y: p4.minY + 26, width: p4.width - 56, height: 140), text: "WE MADE IT THROUGH! LOOK AT THAT VIEW!")
        }
    }

    /// Page 4: Dark-Gutter Widescreen Finale (3 cinematic panels on black background!)
    private static func renderDarkGutterPage() -> CGImage {
        makeCanvas(bgColor: NSColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1)) { ctx, _ in
            let p1 = CGRect(x: 55, y: 55, width: 890, height: 405)
            let p2 = CGRect(x: 55, y: 510, width: 890, height: 405)
            let p3 = CGRect(x: 55, y: 965, width: 890, height: 420)

            // Panel 1
            drawGradientPanel(ctx: ctx, rect: p1, topColor: NSColor(red: 0.16, green: 0.14, blue: 0.36, alpha: 1), bottomColor: NSColor(red: 0.42, green: 0.28, blue: 0.62, alpha: 1), borderColor: NSColor(white: 0.85, alpha: 1))
            drawStars(ctx: ctx, in: p1, seed: 51, count: 55)
            drawPlanet(ctx: ctx, center: CGPoint(x: 240, y: p1.midY), radius: 120, color: NSColor(red: 0.34, green: 0.78, blue: 0.68, alpha: 1))
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: 420, y: p1.minY + 60, width: 480, height: 160), text: "QUIET ORBIT ABOVE EMERALD STATION AT LAST.")

            // Panel 2
            drawGradientPanel(ctx: ctx, rect: p2, topColor: NSColor(red: 0.14, green: 0.26, blue: 0.46, alpha: 1), bottomColor: NSColor(red: 0.92, green: 0.56, blue: 0.32, alpha: 1), borderColor: NSColor(white: 0.85, alpha: 1))
            drawRocket(ctx: ctx, center: CGPoint(x: 320, y: p2.midY + 20), scale: 0.95)
            drawSpeechBubble(ctx: ctx, rect: CGRect(x: 470, y: p2.minY + 60, width: 430, height: 155), text: "DOCKING CLAMPS LOCKED. MISSION COMPLETE!")

            // Panel 3
            drawGradientPanel(ctx: ctx, rect: p3, topColor: NSColor(red: 0.1, green: 0.1, blue: 0.2, alpha: 1), bottomColor: NSColor(red: 0.24, green: 0.18, blue: 0.38, alpha: 1), borderColor: NSColor(white: 0.85, alpha: 1))
            drawStars(ctx: ctx, in: p3, seed: 99, count: 70)
            drawCaptionBox(ctx: ctx, rect: CGRect(x: 210, y: p3.minY + 120, width: 580, height: 175), title: "TO BE CONTINUED", subtitle: "TRY SPACE TO AUTO-PLAY OR ARROWS TO STEP", titleSize: 42)
        }
    }

    // MARK: - Vector Comic Art Helpers

    private static func drawGradientPanel(
        ctx: CGContext,
        rect: CGRect,
        topColor: NSColor,
        bottomColor: NSColor,
        borderColor: NSColor
    ) {
        ctx.saveGState()
        ctx.addRect(rect)
        ctx.clip()

        let colors = [topColor.cgColor, bottomColor.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        borderColor.setStroke()
        ctx.setLineWidth(6)
        ctx.stroke(rect)
        ctx.restoreGState()
    }

    private static func drawStars(ctx: CGContext, in rect: CGRect, seed: Int, count: Int) {
        ctx.saveGState()
        ctx.clip(to: rect)
        NSColor.white.withAlphaComponent(0.85).setFill()
        var s = UInt64(seed * 2654435761)
        for _ in 0..<count {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let fx = Double((s >> 16) & 0xFFFF) / 65535.0
            s = s &* 6364136223846793005 &+ 1442695040888963407
            let fy = Double((s >> 16) & 0xFFFF) / 65535.0
            let r = CGFloat(1.5 + Double(s % 4))
            ctx.fillEllipse(in: CGRect(
                x: rect.minX + fx * rect.width,
                y: rect.minY + fy * rect.height,
                width: r * 2,
                height: r * 2
            ))
        }
        ctx.restoreGState()
    }

    private static func drawPlanet(ctx: CGContext, center: CGPoint, radius: CGFloat, color: NSColor) {
        ctx.saveGState()
        color.setFill()
        ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSColor.white.withAlphaComponent(0.28).setStroke()
        ctx.setLineWidth(8)
        ctx.strokeEllipse(in: CGRect(x: center.x - radius * 1.45, y: center.y - radius * 0.3, width: radius * 2.9, height: radius * 0.6))
        ctx.restoreGState()
    }

    private static func drawRocket(ctx: CGContext, center: CGPoint, scale: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: scale, y: scale)

        // Exhaust flame
        NSColor(red: 1.0, green: 0.68, blue: 0.12, alpha: 1).setFill()
        let flame = CGMutablePath()
        flame.move(to: CGPoint(x: -24, y: 65))
        flame.addLine(to: CGPoint(x: 0, y: 145))
        flame.addLine(to: CGPoint(x: 24, y: 65))
        flame.closeSubpath()
        ctx.addPath(flame)
        ctx.fillPath()

        // Fins
        NSColor(red: 0.9, green: 0.25, blue: 0.22, alpha: 1).setFill()
        let leftFin = CGMutablePath()
        leftFin.move(to: CGPoint(x: -36, y: 20))
        leftFin.addLine(to: CGPoint(x: -74, y: 78))
        leftFin.addLine(to: CGPoint(x: -28, y: 68))
        leftFin.closeSubpath()
        ctx.addPath(leftFin)
        ctx.fillPath()

        let rightFin = CGMutablePath()
        rightFin.move(to: CGPoint(x: 36, y: 20))
        rightFin.addLine(to: CGPoint(x: 74, y: 78))
        rightFin.addLine(to: CGPoint(x: 28, y: 68))
        rightFin.closeSubpath()
        ctx.addPath(rightFin)
        ctx.fillPath()

        // Body
        NSColor(white: 0.94, alpha: 1).setFill()
        ctx.fillEllipse(in: CGRect(x: -42, y: -90, width: 84, height: 165))

        // Window
        NSColor(red: 0.25, green: 0.78, blue: 0.96, alpha: 1).setFill()
        ctx.fillEllipse(in: CGRect(x: -20, y: -36, width: 40, height: 40))
        NSColor.black.setStroke()
        ctx.setLineWidth(4)
        ctx.strokeEllipse(in: CGRect(x: -20, y: -36, width: 40, height: 40))

        ctx.restoreGState()
    }

    private static func drawCatHelmet(ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.saveGState()
        // Glass dome
        NSColor(red: 0.75, green: 0.92, blue: 1.0, alpha: 0.35).setFill()
        ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSColor.white.setStroke()
        ctx.setLineWidth(6)
        ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

        // Cat face
        let r = radius * 0.62
        NSColor(red: 0.96, green: 0.62, blue: 0.24, alpha: 1).setFill()
        ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r * 0.85, width: r * 2, height: r * 1.8))

        // Ears
        let earL = CGMutablePath()
        earL.move(to: CGPoint(x: center.x - r * 0.85, y: center.y - r * 0.4))
        earL.addLine(to: CGPoint(x: center.x - r * 0.65, y: center.y - r * 1.35))
        earL.addLine(to: CGPoint(x: center.x - r * 0.15, y: center.y - r * 0.75))
        earL.closeSubpath()
        ctx.addPath(earL)
        ctx.fillPath()

        let earR = CGMutablePath()
        earR.move(to: CGPoint(x: center.x + r * 0.85, y: center.y - r * 0.4))
        earR.addLine(to: CGPoint(x: center.x + r * 0.65, y: center.y - r * 1.35))
        earR.addLine(to: CGPoint(x: center.x + r * 0.15, y: center.y - r * 0.75))
        earR.closeSubpath()
        ctx.addPath(earR)
        ctx.fillPath()

        // Eyes
        NSColor.black.setFill()
        ctx.fillEllipse(in: CGRect(x: center.x - r * 0.45, y: center.y - r * 0.2, width: r * 0.28, height: r * 0.28))
        ctx.fillEllipse(in: CGRect(x: center.x + r * 0.17, y: center.y - r * 0.2, width: r * 0.28, height: r * 0.28))
        ctx.restoreGState()
    }

    private static func drawRadar(ctx: CGContext, center: CGPoint, radius: CGFloat) {
        ctx.saveGState()
        NSColor(red: 0.04, green: 0.22, blue: 0.14, alpha: 1).setFill()
        ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSColor(red: 0.2, green: 0.95, blue: 0.55, alpha: 0.85).setStroke()
        ctx.setLineWidth(4)
        for mult in [0.35, 0.68, 1.0] as [CGFloat] {
            let r = radius * mult
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        NSColor.red.setFill()
        ctx.fillEllipse(in: CGRect(x: center.x + 35, y: center.y - 55, width: 24, height: 24))
        ctx.fillEllipse(in: CGRect(x: center.x - 65, y: center.y + 18, width: 18, height: 18))
        ctx.restoreGState()
    }

    private static func drawSpeedLines(ctx: CGContext, in rect: CGRect) {
        ctx.saveGState()
        ctx.clip(to: rect)
        NSColor.white.withAlphaComponent(0.32).setStroke()
        ctx.setLineWidth(4)
        for i in 0..<18 {
            let x = rect.minX + CGFloat(i) * (rect.width / 17.0)
            ctx.move(to: CGPoint(x: x, y: rect.minY))
            ctx.addLine(to: CGPoint(x: x + 40, y: rect.maxY))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawSpeechBubble(ctx: CGContext, rect: CGRect, text: String) {
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil)
        NSColor.white.setFill()
        ctx.addPath(path)
        ctx.fillPath()
        NSColor.black.setStroke()
        ctx.setLineWidth(4.5)
        ctx.addPath(path)
        ctx.strokePath()

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 25),
            .foregroundColor: NSColor.black,
            .paragraphStyle: para
        ]
        let textRect = rect.insetBy(dx: 20, dy: 20)
        (text as NSString).draw(in: textRect, withAttributes: attrs)
        ctx.restoreGState()
    }

    private static func drawCaptionBox(ctx: CGContext, rect: CGRect, title: String, subtitle: String, titleSize: CGFloat) {
        ctx.saveGState()
        NSColor(red: 1.0, green: 0.85, blue: 0.24, alpha: 1).setFill()
        ctx.fill(rect)
        NSColor.black.setStroke()
        ctx.setLineWidth(5)
        ctx.stroke(rect)

        let para = NSMutableParagraphStyle()
        para.alignment = .center

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: titleSize, weight: .black),
            .foregroundColor: NSColor.black,
            .paragraphStyle: para
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 21),
            .foregroundColor: NSColor(white: 0.14, alpha: 1),
            .paragraphStyle: para
        ]

        (title as NSString).draw(
            in: CGRect(x: rect.minX + 16, y: rect.minY + 24, width: rect.width - 32, height: titleSize + 18),
            withAttributes: titleAttrs
        )
        (subtitle as NSString).draw(
            in: CGRect(x: rect.minX + 16, y: rect.maxY - 56, width: rect.width - 32, height: 38),
            withAttributes: subAttrs
        )
        ctx.restoreGState()
    }

    private static func savePNG(cgImage: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "SampleComicGenerator", code: 1)
        }
        try data.write(to: url)
    }
}
