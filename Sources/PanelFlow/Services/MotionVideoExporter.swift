import Foundation
import AppKit
import CoreGraphics
import CoreVideo
import CoreMedia
import AVFoundation

enum VideoAspectPreset: String, CaseIterable, Identifiable {
    case landscape1080 = "1080p Wide"
    case vertical1080 = "1080p Vertical"
    case fast720 = "720p Fast"

    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .landscape1080: return CGSize(width: 1920, height: 1080)
        case .vertical1080: return CGSize(width: 1080, height: 1920)
        case .fast720: return CGSize(width: 1280, height: 720)
        }
    }

    var bitrate: Int {
        switch self {
        case .landscape1080, .vertical1080: return 9_000_000
        case .fast720: return 5_000_000
        }
    }

    var subtitle: String {
        switch self {
        case .landscape1080: return "1920×1080 · Cinema / YouTube"
        case .vertical1080: return "1080×1920 · Reels / Shorts"
        case .fast720: return "1280×720 · Compact"
        }
    }
}

enum VideoVisualStyle: String, CaseIterable, Identifiable {
    case spotlight = "Spotlight"
    case focus = "Focus"
    case normal = "Full Page"

    var id: String { rawValue }
}

struct MotionVideoExportOptions {
    var pageRange: ClosedRange<Int>
    var preset: VideoAspectPreset = .landscape1080
    var visualStyle: VideoVisualStyle = .spotlight
    var fps: Int = 30
    var speedMultiplier: Double = 1.0
    var smartOCRPacing: Bool = true
    var fixedDwellSeconds: Double = 3.0
    var kenBurnsEnabled: Bool = true
    var establishingShotEnabled: Bool = false
    var burnCaptions: Bool = false
    var detectionSettings: PanelDetectionSettings = PanelDetectionSettings()
}

struct MotionVideoExportProgress {
    let fraction: Double
    let status: String
}

struct MotionVideoExportResult {
    let outputURL: URL
    let durationSeconds: Double
    let totalFrames: Int
    let fileSizeBytes: Int64
}

enum MotionVideoExportError: LocalizedError {
    case noPagesSelected
    case writerSetupFailed(String)
    case cancelled
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noPagesSelected:
            return "No valid pages were selected for export."
        case .writerSetupFailed(let msg):
            return "Could not initialize MP4 video encoder: \(msg)"
        case .cancelled:
            return "Video export was cancelled."
        case .encodingFailed(let msg):
            return "Video encoding failed: \(msg)"
        }
    }
}

/// Hardware-accelerated on-device MP4 motion comic renderer using AVFoundation + CoreGraphics.
/// Smoothly glides the camera panel-by-panel with cubic ease-in-out pan/zoom, Ken Burns motion,
/// spotlight dimming, crossfades between pages, and optional frosted OCR captions.
final class MotionVideoExporter {

    private struct CameraState {
        var scale: CGFloat
        var offsetX: CGFloat // in viewport pixels, top-left downward Y
        var offsetY: CGFloat
        var holeRect: NormalizedRect
        var dimOpacity: CGFloat
    }

    private struct Shot {
        let pageIndex: Int
        let pageCG: CGImage
        let baseSize: CGSize
        let camera: CameraState
        let dwellSeconds: Double
        let isFullPage: Bool
        let captionText: String?
    }

    /// Estimates total rendered duration (in seconds) before starting export.
    static func estimateDuration(pages: [ComicPage], options: MotionVideoExportOptions) -> Double {
        let clamped = clampedRange(options.pageRange, count: pages.count)
        guard let clamped else { return 0 }
        let speed = max(0.25, options.speedMultiplier)
        let panDur = max(0.22, min(0.58, 0.48 / speed))
        let pageFadeDur = 0.36

        var total = 0.0
        var prevPageIdx: Int? = nil

        for pIdx in clamped {
            let page = pages[pIdx]
            if prevPageIdx != nil { total += pageFadeDur }
            prevPageIdx = pIdx

            if options.visualStyle == .normal {
                let words = page.panels.reduce(0) { $0 + $1.wordCount }
                let dwell = options.smartOCRPacing
                    ? max(1.2, min(18.0, 2.8 + Double(words) * 0.20) / speed)
                    : max(1.0, (options.fixedDwellSeconds * 1.4) / speed)
                total += dwell
                continue
            }

            let isSplash = isSplashOrCover(page: page)
            if isSplash {
                total += max(1.5, 2.6 / speed)
                continue
            }

            if options.establishingShotEnabled {
                total += max(0.8, 1.3 / speed) + panDur
            }

            for (idx, panel) in page.panels.enumerated() {
                if idx > 0 { total += panDur }
                total += panel.dwellDuration(
                    smartOCRPacing: options.smartOCRPacing,
                    fixedDuration: options.fixedDwellSeconds,
                    speedMultiplier: speed
                )
            }
        }
        return total
    }

    /// Exports the selected pages as an H.264 `.mp4` motion comic video.
    static func export(
        pages: [ComicPage],
        options: MotionVideoExportOptions,
        to outputURL: URL,
        onProgress: @escaping @Sendable (MotionVideoExportProgress) -> Void
    ) async throws -> MotionVideoExportResult {
        guard let range = clampedRange(options.pageRange, count: pages.count) else {
            throw MotionVideoExportError.noPagesSelected
        }

        let viewport = options.preset.size
        let width = Int(viewport.width)
        let height = Int(viewport.height)
        let fps = max(15, options.fps)
        let speed = max(0.25, options.speedMultiplier)
        let panDuration = max(0.22, min(0.58, 0.48 / speed))
        let pageFadeDuration = 0.36

        // 1. Ensure all selected pages have panels detected & load their CGImages
        let selectedIndices = Array(range)
        var preparedShots: [Shot] = []

        for (step, pIdx) in selectedIndices.enumerated() {
            if Task.isCancelled { throw MotionVideoExportError.cancelled }
            onProgress(MotionVideoExportProgress(
                fraction: 0.12 * Double(step) / Double(max(1, selectedIndices.count)),
                status: "Preparing page \(pIdx + 1) of \(pages.count)…"
            ))

            var page = pages[pIdx]
            if page.analysisState != .ready && options.visualStyle != .normal {
                let detected = PanelDetector.detectPanels(imageURL: page.imageURL, settings: options.detectionSettings)
                page.panels = detected
                page.analysisState = .ready
            }

            guard let cgImg = loadPageCGImage(url: page.imageURL, maxSide: max(width, height) * 2) else {
                continue
            }
            let baseSize = fittedPageSize(
                for: CGSize(width: cgImg.width, height: cgImg.height),
                in: viewport
            )

            if options.visualStyle == .normal {
                let words = page.panels.reduce(0) { $0 + $1.wordCount }
                let dwell = options.smartOCRPacing
                    ? max(1.2, min(18.0, 2.8 + Double(words) * 0.20) / speed)
                    : max(1.0, (options.fixedDwellSeconds * 1.4) / speed)
                let cam = CameraState(scale: 1.0, offsetX: 0, offsetY: 0, holeRect: .fullPage, dimOpacity: 0.0)
                preparedShots.append(Shot(
                    pageIndex: pIdx,
                    pageCG: cgImg,
                    baseSize: baseSize,
                    camera: cam,
                    dwellSeconds: dwell,
                    isFullPage: true,
                    captionText: nil
                ))
                continue
            }

            let splash = isSplashOrCover(page: page)
            if splash || page.panels.isEmpty {
                let cam = CameraState(scale: 1.0, offsetX: 0, offsetY: 0, holeRect: .fullPage, dimOpacity: 0.0)
                preparedShots.append(Shot(
                    pageIndex: pIdx,
                    pageCG: cgImg,
                    baseSize: baseSize,
                    camera: cam,
                    dwellSeconds: max(1.5, 2.6 / speed),
                    isFullPage: true,
                    captionText: nil
                ))
                continue
            }

            if options.establishingShotEnabled {
                let cam = CameraState(scale: 1.0, offsetX: 0, offsetY: 0, holeRect: .fullPage, dimOpacity: 0.0)
                preparedShots.append(Shot(
                    pageIndex: pIdx,
                    pageCG: cgImg,
                    baseSize: baseSize,
                    camera: cam,
                    dwellSeconds: max(0.8, 1.3 / speed),
                    isFullPage: true,
                    captionText: nil
                ))
            }

            let targetDim: CGFloat = options.visualStyle == .focus ? 0.985 : 0.78
            for panel in page.panels {
                let cam = computeCamera(
                    baseSize: baseSize,
                    viewport: viewport,
                    panelRect: panel.rect,
                    dimOpacity: targetDim
                )
                let dwell = panel.dwellDuration(
                    smartOCRPacing: options.smartOCRPacing,
                    fixedDuration: options.fixedDwellSeconds,
                    speedMultiplier: speed
                )
                let cap: String? = (options.burnCaptions && !panel.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    ? panel.ocrText
                    : nil
                preparedShots.append(Shot(
                    pageIndex: pIdx,
                    pageCG: cgImg,
                    baseSize: baseSize,
                    camera: cam,
                    dwellSeconds: dwell,
                    isFullPage: false,
                    captionText: cap
                ))
            }
        }

        guard !preparedShots.isEmpty else {
            throw MotionVideoExportError.noPagesSelected
        }

        // 2. Build frame timeline (dwell frames + smooth same-page pan frames + cross-page fade frames)
        enum RenderInstruction {
            case dwell(shotIdx: Int, localProgress: Double)
            case samePagePan(fromShotIdx: Int, toShotIdx: Int, t: Double)
            case crossPageFade(fromShotIdx: Int, toShotIdx: Int, t: Double)
        }

        var timeline: [RenderInstruction] = []
        let panFrames = max(4, Int(round(panDuration * Double(fps))))
        let fadeFrames = max(4, Int(round(pageFadeDuration * Double(fps))))

        for idx in preparedShots.indices {
            let shot = preparedShots[idx]
            if idx > 0 {
                let prev = preparedShots[idx - 1]
                if prev.pageIndex == shot.pageIndex {
                    for f in 1...panFrames {
                        let t = Double(f) / Double(panFrames + 1)
                        timeline.append(.samePagePan(fromShotIdx: idx - 1, toShotIdx: idx, t: easeInOutCubic(t)))
                    }
                } else {
                    for f in 1...fadeFrames {
                        let t = Double(f) / Double(fadeFrames + 1)
                        timeline.append(.crossPageFade(fromShotIdx: idx - 1, toShotIdx: idx, t: easeInOutCubic(t)))
                    }
                }
            }

            let dwellFrames = max(fps / 2, Int(round(shot.dwellSeconds * Double(fps))))
            for f in 0..<dwellFrames {
                let prog = dwellFrames > 1 ? Double(f) / Double(dwellFrames - 1) : 1.0
                timeline.append(.dwell(shotIdx: idx, localProgress: prog))
            }
        }

        // 3. Set up AVAssetWriter (hardware H.264 MP4)
        let fm = FileManager.default
        if fm.fileExists(atPath: outputURL.path) {
            try? fm.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw MotionVideoExportError.writerSetupFailed(error.localizedDescription)
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: options.preset.bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        guard writer.canAdd(writerInput) else {
            throw MotionVideoExportError.writerSetupFailed("Cannot attach H.264 video track.")
        }
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw MotionVideoExportError.writerSetupFailed(writer.error?.localizedDescription ?? "Unknown error")
        }
        writer.startSession(atSourceTime: .zero)

        guard let bufferPool = adaptor.pixelBufferPool else {
            writer.cancelWriting()
            try? fm.removeItem(at: outputURL)
            throw MotionVideoExportError.writerSetupFailed("Could not allocate pixel buffer pool.")
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let totalFrames = timeline.count

        // 4. Render & append frames sequentially with backpressure handling
        for (frameIndex, instruction) in timeline.enumerated() {
            if Task.isCancelled {
                writer.cancelWriting()
                try? fm.removeItem(at: outputURL)
                throw MotionVideoExportError.cancelled
            }

            while !writerInput.isReadyForMoreMediaData {
                if Task.isCancelled {
                    writer.cancelWriting()
                    try? fm.removeItem(at: outputURL)
                    throw MotionVideoExportError.cancelled
                }
                try await Task.sleep(nanoseconds: 4_000_000)
            }

            var maybeBuffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, bufferPool, &maybeBuffer)
            guard status == kCVReturnSuccess, let pixelBuffer = maybeBuffer else {
                writer.cancelWriting()
                try? fm.removeItem(at: outputURL)
                throw MotionVideoExportError.encodingFailed("Failed to create frame pixel buffer (\(status)).")
            }

            autoreleasepool {
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

                if let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer),
                   let ctx = CGContext(
                        data: baseAddr,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                   ) {
                    ctx.interpolationQuality = .high
                    ctx.setShouldAntialias(true)

                    // Cinema backdrop
                    ctx.setFillColor(red: 0.047, green: 0.050, blue: 0.063, alpha: 1.0)
                    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

                    switch instruction {
                    case .dwell(let sIdx, let prog):
                        let shot = preparedShots[sIdx]
                        let kb: CGFloat = (options.kenBurnsEnabled && !shot.isFullPage)
                            ? (1.0 + CGFloat(prog) * 0.042)
                            : 1.0
                        let cam = CameraState(
                            scale: shot.camera.scale * kb,
                            offsetX: shot.camera.offsetX * kb,
                            offsetY: shot.camera.offsetY * kb,
                            holeRect: shot.camera.holeRect,
                            dimOpacity: shot.camera.dimOpacity
                        )
                        drawShot(
                            ctx: ctx,
                            shot: shot,
                            camera: cam,
                            viewport: viewport,
                            alpha: 1.0,
                            showBorder: options.visualStyle == .spotlight && !shot.isFullPage
                        )
                        if let caption = shot.captionText {
                            drawCaptionPill(ctx: ctx, text: caption, viewport: viewport)
                        }

                    case .samePagePan(let fromIdx, let toIdx, let t):
                        let fromShot = preparedShots[fromIdx]
                        let toShot = preparedShots[toIdx]
                        let fromKB: CGFloat = (options.kenBurnsEnabled && !fromShot.isFullPage) ? 1.042 : 1.0
                        let c1 = CameraState(
                            scale: fromShot.camera.scale * fromKB,
                            offsetX: fromShot.camera.offsetX * fromKB,
                            offsetY: fromShot.camera.offsetY * fromKB,
                            holeRect: fromShot.camera.holeRect,
                            dimOpacity: fromShot.camera.dimOpacity
                        )
                        let interp = lerpCamera(c1, toShot.camera, t: CGFloat(t))
                        drawShot(
                            ctx: ctx,
                            shot: toShot,
                            camera: interp,
                            viewport: viewport,
                            alpha: 1.0,
                            showBorder: options.visualStyle == .spotlight && interp.dimOpacity > 0.1
                        )

                    case .crossPageFade(let fromIdx, let toIdx, let t):
                        let fromShot = preparedShots[fromIdx]
                        let toShot = preparedShots[toIdx]
                        let fromKB: CGFloat = (options.kenBurnsEnabled && !fromShot.isFullPage) ? 1.042 : 1.0
                        let c1 = CameraState(
                            scale: fromShot.camera.scale * fromKB,
                            offsetX: fromShot.camera.offsetX * fromKB,
                            offsetY: fromShot.camera.offsetY * fromKB,
                            holeRect: fromShot.camera.holeRect,
                            dimOpacity: fromShot.camera.dimOpacity
                        )
                        drawShot(
                            ctx: ctx,
                            shot: fromShot,
                            camera: c1,
                            viewport: viewport,
                            alpha: CGFloat(1.0 - t),
                            showBorder: options.visualStyle == .spotlight && !fromShot.isFullPage
                        )
                        drawShot(
                            ctx: ctx,
                            shot: toShot,
                            camera: toShot.camera,
                            viewport: viewport,
                            alpha: CGFloat(t),
                            showBorder: options.visualStyle == .spotlight && !toShot.isFullPage
                        )
                    }
                }
            }

            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
            if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
                writer.cancelWriting()
                try? fm.removeItem(at: outputURL)
                throw MotionVideoExportError.encodingFailed(writer.error?.localizedDescription ?? "Frame append failed.")
            }

            if frameIndex % 6 == 0 || frameIndex == totalFrames - 1 {
                let frac = 0.12 + 0.85 * (Double(frameIndex + 1) / Double(max(1, totalFrames)))
                onProgress(MotionVideoExportProgress(
                    fraction: frac,
                    status: "Rendering frame \(frameIndex + 1) / \(totalFrames)…"
                ))
            }
        }

        // 5. Finalize MP4 container
        onProgress(MotionVideoExportProgress(fraction: 0.98, status: "Finalizing MP4 video…"))
        writerInput.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }

        if writer.status != .completed {
            try? fm.removeItem(at: outputURL)
            throw MotionVideoExportError.encodingFailed(writer.error?.localizedDescription ?? "Writer did not complete.")
        }

        let attrs = try? fm.attributesOfItem(atPath: outputURL.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let durationSec = Double(totalFrames) / Double(fps)

        onProgress(MotionVideoExportProgress(fraction: 1.0, status: "Export complete!"))
        return MotionVideoExportResult(
            outputURL: outputURL,
            durationSeconds: durationSec,
            totalFrames: totalFrames,
            fileSizeBytes: bytes
        )
    }

    // MARK: - CoreGraphics Drawing (Exact Top-Left Normalized -> Bottom-Left CGContext Mapping)

    private static func drawShot(
        ctx: CGContext,
        shot: Shot,
        camera: CameraState,
        viewport: CGSize,
        alpha: CGFloat,
        showBorder: Bool
    ) {
        guard alpha > 0.005 else { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)

        let drawW = shot.baseSize.width * camera.scale
        let drawH = shot.baseSize.height * camera.scale
        // Top-left visual center of page in viewport (SwiftUI offsetX/offsetY where +Y is downward)
        let centerX = viewport.width * 0.5 + camera.offsetX
        let centerYFromTop = viewport.height * 0.5 + camera.offsetY
        // Convert center to CoreGraphics bottom-left coordinate space
        let cgCenterY = viewport.height - centerYFromTop

        let pageRect = CGRect(
            x: centerX - drawW * 0.5,
            y: cgCenterY - drawH * 0.5,
            width: drawW,
            height: drawH
        )

        // Draw crisp comic page image
        ctx.draw(shot.pageCG, in: pageRect)

        // Draw spotlight / focus dimming cutout outside active panel
        if camera.dimOpacity > 0.01 {
            let hr = camera.holeRect
            let holeW = hr.width * drawW
            let holeH = hr.height * drawH
            let holeX = pageRect.minX + hr.x * drawW
            // Top-left normalized hr.y -> bottom-left CG y inside pageRect
            let holeY = pageRect.maxY - (hr.y + hr.height) * drawH
            let holeRect = CGRect(x: holeX, y: holeY, width: holeW, height: holeH)

            ctx.saveGState()
            let maskPath = CGMutablePath()
            maskPath.addRect(CGRect(origin: .zero, size: viewport))
            maskPath.addRoundedRect(in: holeRect, cornerWidth: 6, cornerHeight: 6)
            ctx.addPath(maskPath)
            ctx.setFillColor(red: 0.035, green: 0.038, blue: 0.048, alpha: camera.dimOpacity)
            ctx.fillPath(using: .evenOdd)

            if showBorder {
                let borderPath = CGPath(roundedRect: holeRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                ctx.addPath(borderPath)
                ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.24)
                ctx.setLineWidth(2.0)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private static func drawCaptionPill(ctx: CGContext, text: String, viewport: CGSize) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let fontSize = max(20.0, viewport.height * 0.025)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: para
        ]

        let maxTextW = viewport.width * 0.78
        let maxTextH = fontSize * 3.8
        let attrStr = NSAttributedString(string: trimmed, attributes: attrs)
        let bounds = attrStr.boundingRect(
            with: CGSize(width: maxTextW, height: maxTextH),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let padH: CGFloat = 24
        let padV: CGFloat = 14
        let boxW = min(maxTextW + padH * 2, ceil(bounds.width) + padH * 2)
        let boxH = min(maxTextH + padV * 2, ceil(bounds.height) + padV * 2)
        let boxX = (viewport.width - boxW) * 0.5
        let boxY: CGFloat = max(28, viewport.height * 0.045)
        let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)

        ctx.saveGState()
        let bgPath = CGPath(roundedRect: boxRect, cornerWidth: 16, cornerHeight: 16, transform: nil)
        ctx.addPath(bgPath)
        ctx.setFillColor(red: 0.06, green: 0.065, blue: 0.085, alpha: 0.84)
        ctx.fillPath()

        ctx.addPath(bgPath)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        // Draw NSAttributedString in CoreGraphics context via NSGraphicsContext
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let textRect = CGRect(
            x: boxRect.minX + padH,
            y: boxRect.minY + padV - 2,
            width: boxRect.width - padH * 2,
            height: boxRect.height - padV * 2 + 4
        )
        attrStr.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    // MARK: - Math & Image Helpers

    private static func clampedRange(_ range: ClosedRange<Int>, count: Int) -> ClosedRange<Int>? {
        guard count > 0 else { return nil }
        let lo = max(0, min(count - 1, range.lowerBound))
        let hi = max(lo, min(count - 1, range.upperBound))
        return lo...hi
    }

    private static func isSplashOrCover(page: ComicPage) -> Bool {
        if page.panels.count == 1, let only = page.panels.first, only.rect.area >= 0.70 { return true }
        if page.index == 0, page.panels.contains(where: { $0.rect.area >= 0.62 }) { return true }
        return false
    }

    private static func fittedPageSize(for imageSize: CGSize, in viewport: CGSize) -> CGSize {
        let padW = max(120, viewport.width * 0.94)
        let padH = max(120, viewport.height * 0.94)
        let imgAspect = max(0.1, imageSize.width / max(1, imageSize.height))
        let viewAspect = padW / padH
        if imgAspect > viewAspect {
            return CGSize(width: padW, height: padW / imgAspect)
        } else {
            return CGSize(width: padH * imgAspect, height: padH)
        }
    }

    private static func computeCamera(
        baseSize: CGSize,
        viewport: CGSize,
        panelRect: NormalizedRect,
        dimOpacity: CGFloat
    ) -> CameraState {
        let panelW = max(12, baseSize.width * panelRect.width)
        let panelH = max(12, baseSize.height * panelRect.height)

        let availW = max(120, viewport.width * 0.88)
        let availH = max(120, viewport.height * 0.86)

        let rawScale = min(availW / panelW, availH / panelH)
        let scale = min(5.0, max(1.0, rawScale))

        let dx = (panelRect.midX - 0.5) * baseSize.width
        let dy = (panelRect.midY - 0.5) * baseSize.height

        return CameraState(
            scale: scale,
            offsetX: -dx * scale,
            offsetY: -dy * scale,
            holeRect: panelRect,
            dimOpacity: dimOpacity
        )
    }

    private static func lerpCamera(_ a: CameraState, _ b: CameraState, t: CGFloat) -> CameraState {
        let lerp: (CGFloat, CGFloat) -> CGFloat = { $0 + ($1 - $0) * t }
        let lerpD: (Double, Double) -> Double = { $0 + ($1 - $0) * Double(t) }
        return CameraState(
            scale: lerp(a.scale, b.scale),
            offsetX: lerp(a.offsetX, b.offsetX),
            offsetY: lerp(a.offsetY, b.offsetY),
            holeRect: NormalizedRect(
                x: lerpD(a.holeRect.x, b.holeRect.x),
                y: lerpD(a.holeRect.y, b.holeRect.y),
                width: lerpD(a.holeRect.width, b.holeRect.width),
                height: lerpD(a.holeRect.height, b.holeRect.height)
            ),
            dimOpacity: lerp(a.dimOpacity, b.dimOpacity)
        )
    }

    private static func easeInOutCubic(_ t: Double) -> Double {
        let c = min(1, max(0, t))
        return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
    }

    private static func loadPageCGImage(url: URL, maxSide: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
