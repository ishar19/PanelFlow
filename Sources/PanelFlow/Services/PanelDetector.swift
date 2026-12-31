import Foundation
import CoreGraphics
import ImageIO
import Vision

final class PanelDetector {

    struct DetectionOutput {
        let panels: [ComicPanel]
        let detectedGutterColor: (r: UInt8, g: UInt8, b: UInt8)
    }

    /// Analyzes a comic page image URL and returns ordered panels (enriched with full-resolution per-panel Vision OCR).
    static func detectPanels(
        imageURL: URL,
        settings: PanelDetectionSettings
    ) -> [ComicPanel] {
        guard let cgImage = loadWorkingCGImage(url: imageURL, maxDimension: 900) else {
            return [ComicPanel(rect: .fullPage)]
        }
        var geometryOnlySettings = settings
        geometryOnlySettings.enableOCR = false
        var panels = detectPanels(cgImage: cgImage, settings: geometryOnlySettings)

        // Run accurate Vision OCR on FULL-RESOLUTION panel crops (never on the 900px downsampled preview!)
        if settings.enableOCR {
            panels = OCREngine.annotatePanelsFullRes(
                panels: panels,
                imageURL: imageURL,
                direction: settings.readingDirection,
                accurate: settings.accurateOCR
            )
        }
        return panels
    }

    static func detectPanels(
        cgImage: CGImage,
        settings: PanelDetectionSettings
    ) -> [ComicPanel] {
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 32, height >= 32 else {
            return [ComicPanel(rect: .fullPage)]
        }

        // Primary Engine: On-device Core ML RF-DETR Panel Detector (trained on 15k+ pages, handles full-bleed, painted, dark-gutter, inset, and borderless layouts)
        if let mlRects = CoreMLPanelDetector.shared.detectPanels(
            cgImage: cgImage,
            sensitivity: settings.sensitivity
        ), !mlRects.isEmpty {
            let ordered = sortReadingOrder(rects: mlRects, direction: settings.readingDirection)
            var panels = ordered.map { ComicPanel(rect: $0) }
            if settings.enableOCR {
                panels = OCREngine.annotatePanels(
                    panels: panels,
                    cgImage: cgImage,
                    direction: settings.readingDirection,
                    accurate: settings.accurateOCR
                )
            }
            return panels
        }

        guard let rgba = extractRGBA(from: cgImage) else {
            return [ComicPanel(rect: .fullPage)]
        }

        // 1. Estimate dominant gutter/margin color
        let bg = estimateGutterColor(rgba: rgba, width: width, height: height)

        // 2. Build pixel-level gutter mask (color proximity + low local gradient)
        let tolerance = Int(22 + settings.sensitivity * 26) // ~22...48
        let isGutter = buildGutterMask(
            rgba: rgba,
            width: width,
            height: height,
            bg: bg,
            tolerance: tolerance
        )

        // 3. Erode gutter mask by 1px before flood-fill so tiny ink-border gaps don't leak into white panel interiors
        let floodMask = erodeMask(isGutter, width: width, height: height)
        let outerGutter = floodFillGutters(
            isGutter: floodMask,
            width: width,
            height: height,
            sensitivity: settings.sensitivity
        )

        // 4. Connected components on content pixels (!outerGutter)
        var rawBoxes = extractConnectedComponentBoxes(
            outerGutter: outerGutter,
            width: width,
            height: height
        )

        // Merge tiny fragmented nearby components (helps borderless panels with floating bubbles/art)
        rawBoxes = mergeNearbyFragments(
            boxes: rawBoxes,
            isGutter: isGutter,
            width: width,
            height: height
        )

        // 5. Recursively split any oversized boxes along interior gutter valleys (rescues bridged panels)
        var refinedBoxes: [PixelRect] = []
        for box in rawBoxes {
            let splits = recursiveXYCut(
                box: box,
                isGutter: isGutter,
                imgWidth: width,
                imgHeight: height,
                sensitivity: settings.sensitivity,
                depth: 0
            )
            refinedBoxes.append(contentsOf: splits)
        }

        // 6. Convert to normalized rects & filter noise / near-empty boxes
        let minW = 0.075
        let minH = 0.06
        let minArea = 0.014

        var normRects: [NormalizedRect] = refinedBoxes.compactMap { box in
            let trimmed = trimGutterMargins(box: box, isGutter: isGutter, imgWidth: width, imgHeight: height)
            guard trimmed.width > 0, trimmed.height > 0 else { return nil }
            let nw = Double(trimmed.width) / Double(width)
            let nh = Double(trimmed.height) / Double(height)
            guard nw >= minW, nh >= minH, (nw * nh) >= minArea else { return nil }

            let fillRatio = contentRatio(in: trimmed, isGutter: isGutter, imgWidth: width)
            guard fillRatio >= 0.06 else { return nil }

            return NormalizedRect(
                x: Double(trimmed.minX) / Double(width),
                y: Double(trimmed.minY) / Double(height),
                width: nw,
                height: nh
            )
        }

        normRects = deduplicateAndResolveContainment(normRects)

        // 7. Fallback: If <= 1 panel detected, try Vision rectangle detection (for full-bleed colored backgrounds)
        if normRects.count <= 1 {
            let visionRects = detectVisionRectangles(cgImage: cgImage)
            if visionRects.count >= 2 {
                let totalVisionArea = visionRects.reduce(0.0) { $0 + $1.area }
                if totalVisionArea >= 0.28 {
                    normRects = deduplicateAndResolveContainment(visionRects)
                }
            }
        }

        // 8. If still empty, fall back to full page (or content bounds)
        if normRects.isEmpty {
            normRects = [.fullPage]
        }

        // Add subtle visual breathing room around panel borders so edges aren't clipped
        let padded = normRects.map { rect -> NormalizedRect in
            if rect.width > 0.96 && rect.height > 0.96 {
                return rect.clamped()
            }
            return rect.expanded(by: 0.008).clamped()
        }

        // 9. Sort into comic reading order (Western LTR or Manga RTL)
        let ordered = sortReadingOrder(rects: padded, direction: settings.readingDirection)

        var panels = ordered.map { ComicPanel(rect: $0) }

        // 10. Enrich with on-device Apple Vision OCR if enabled
        if settings.enableOCR {
            panels = OCREngine.annotatePanels(
                panels: panels,
                cgImage: cgImage,
                direction: settings.readingDirection,
                accurate: settings.accurateOCR
            )
        }

        return panels
    }

    /// Re-sorts existing panels when the user switches between Western (LTR) and Manga (RTL).
    static func reorderPanels(_ panels: [ComicPanel], direction: ReadingDirection) -> [ComicPanel] {
        guard panels.count > 1 else { return panels }
        let orderedRects = sortReadingOrder(rects: panels.map(\.rect), direction: direction)
        var remaining = panels
        var result: [ComicPanel] = []
        for rect in orderedRects {
            if let idx = remaining.firstIndex(where: { $0.rect == rect }) {
                result.append(remaining.remove(at: idx))
            }
        }
        result.append(contentsOf: remaining)
        return result
    }

    // MARK: - Reading Order (Recursive XY-Cut Spatial Sort)

    static func sortReadingOrder(
        rects: [NormalizedRect],
        direction: ReadingDirection
    ) -> [NormalizedRect] {
        guard rects.count > 1 else { return rects }
        return recursiveOrder(rects, direction: direction, depth: 0)
    }

    private static func recursiveOrder(
        _ rects: [NormalizedRect],
        direction: ReadingDirection,
        depth: Int
    ) -> [NormalizedRect] {
        guard rects.count > 1, depth < 12 else {
            return fallbackRowSort(rects, direction: direction)
        }

        // 1. Try to find a clean horizontal cut separating the set into top and bottom groups
        if let (topGroup, bottomGroup) = findCleanHorizontalCut(rects) {
            return recursiveOrder(topGroup, direction: direction, depth: depth + 1)
                + recursiveOrder(bottomGroup, direction: direction, depth: depth + 1)
        }

        // 2. Try to find a clean vertical cut separating left and right groups
        if let (leftGroup, rightGroup) = findCleanVerticalCut(rects) {
            switch direction {
            case .leftToRight:
                return recursiveOrder(leftGroup, direction: direction, depth: depth + 1)
                    + recursiveOrder(rightGroup, direction: direction, depth: depth + 1)
            case .rightToLeft:
                return recursiveOrder(rightGroup, direction: direction, depth: depth + 1)
                    + recursiveOrder(leftGroup, direction: direction, depth: depth + 1)
            }
        }

        // 3. Fallback: row-clustered sort
        return fallbackRowSort(rects, direction: direction)
    }

    private static func findCleanHorizontalCut(_ rects: [NormalizedRect]) -> ([NormalizedRect], [NormalizedRect])? {
        let sortedByBottom = rects.sorted { $0.maxY < $1.maxY }
        let candidates = sortedByBottom.map(\.maxY)

        for cutY in candidates {
            var above: [NormalizedRect] = []
            var below: [NormalizedRect] = []
            var straddles = false

            for r in rects {
                let tol = r.height * 0.16
                if r.maxY <= cutY + tol {
                    above.append(r)
                } else if r.minY >= cutY - tol {
                    below.append(r)
                } else {
                    straddles = true
                    break
                }
            }

            if !straddles && !above.isEmpty && !below.isEmpty {
                return (above, below)
            }
        }
        return nil
    }

    private static func findCleanVerticalCut(_ rects: [NormalizedRect]) -> ([NormalizedRect], [NormalizedRect])? {
        let sortedByRight = rects.sorted { $0.maxX < $1.maxX }
        let candidates = sortedByRight.map(\.maxX)

        for cutX in candidates {
            var left: [NormalizedRect] = []
            var right: [NormalizedRect] = []
            var straddles = false

            for r in rects {
                let tol = r.width * 0.16
                if r.maxX <= cutX + tol {
                    left.append(r)
                } else if r.minX >= cutX - tol {
                    right.append(r)
                } else {
                    straddles = true
                    break
                }
            }

            if !straddles && !left.isEmpty && !right.isEmpty {
                return (left, right)
            }
        }
        return nil
    }

    private static func fallbackRowSort(
        _ rects: [NormalizedRect],
        direction: ReadingDirection
    ) -> [NormalizedRect] {
        let avgH = rects.map(\.height).reduce(0, +) / Double(max(1, rects.count))
        let rowTolerance = avgH * 0.35

        let byTop = rects.sorted { $0.minY < $1.minY }
        var rows: [[NormalizedRect]] = []

        for rect in byTop {
            if var lastRow = rows.last,
               let anchor = lastRow.first,
               abs(rect.minY - anchor.minY) <= rowTolerance {
                lastRow.append(rect)
                rows[rows.count - 1] = lastRow
            } else {
                rows.append([rect])
            }
        }

        return rows.flatMap { row in
            row.sorted { a, b in
                // If two panels overlap horizontally by >50% of the narrower panel, they are stacked vertically -> sort top-to-bottom
                let horizOverlap = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
                let minW = min(a.width, b.width)
                if minW > 0 && (horizOverlap / minW) > 0.50 {
                    return a.minY < b.minY
                }
                switch direction {
                case .leftToRight: return a.midX < b.midX
                case .rightToLeft: return a.midX > b.midX
                }
            }
        }
    }

    // MARK: - Pixel Processing Internals

    private struct PixelRect {
        var minX: Int
        var minY: Int
        var maxX: Int // inclusive
        var maxY: Int // inclusive

        var width: Int { max(0, maxX - minX + 1) }
        var height: Int { max(0, maxY - minY + 1) }
        var area: Int { width * height }
    }

    private static func loadWorkingCGImage(url: URL, maxDimension: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func extractRGBA(from image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &buffer,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return nil
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private static func estimateGutterColor(
        rgba: [UInt8],
        width: Int,
        height: Int
    ) -> (r: Int, g: Int, b: Int) {
        // Quantize border pixels into 16x16x16 color histogram (4 bits per channel)
        var histogram: [Int: (count: Int, sumR: Int, sumG: Int, sumB: Int)] = [:]
        let borderX = max(2, Int(Double(width) * 0.025))
        let borderY = max(2, Int(Double(height) * 0.025))

        func sample(x: Int, y: Int, weight: Int) {
            let idx = (y * width + x) * 4
            let r = Int(rgba[idx])
            let g = Int(rgba[idx + 1])
            let b = Int(rgba[idx + 2])
            let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            var entry = histogram[key] ?? (0, 0, 0, 0)
            entry.count += weight
            entry.sumR += r * weight
            entry.sumG += g * weight
            entry.sumB += b * weight
            histogram[key] = entry
        }

        // Sample top & bottom border strips
        for y in 0..<borderY {
            for x in stride(from: 0, to: width, by: 2) {
                sample(x: x, y: y, weight: 2)
                sample(x: x, y: height - 1 - y, weight: 2)
            }
        }
        // Sample left & right border strips
        for y in stride(from: borderY, to: height - borderY, by: 2) {
            for x in 0..<borderX {
                sample(x: x, y: y, weight: 2)
                sample(x: width - 1 - x, y: y, weight: 2)
            }
        }

        guard let best = histogram.values.max(by: { $0.count < $1.count }), best.count > 0 else {
            return (255, 255, 255)
        }
        return (best.sumR / best.count, best.sumG / best.count, best.sumB / best.count)
    }

    private static func buildGutterMask(
        rgba: [UInt8],
        width: Int,
        height: Int,
        bg: (r: Int, g: Int, b: Int),
        tolerance: Int
    ) -> [Bool] {
        var mask = [Bool](repeating: false, count: width * height)
        let gradLimit = max(16, Int(Double(tolerance) * 0.95))

        for y in 0..<height {
            let rowOffset = y * width
            for x in 0..<width {
                let p = (rowOffset + x) * 4
                let r = Int(rgba[p])
                let g = Int(rgba[p + 1])
                let b = Int(rgba[p + 2])

                let dr = abs(r - bg.r)
                let dg = abs(g - bg.g)
                let db = abs(b - bg.b)
                let maxDiff = max(dr, max(dg, db))
                if maxDiff > tolerance { continue }

                // Check immediate right & bottom neighbor for sharp border edges
                var localEdge = 0
                if x + 1 < width {
                    let pR = p + 4
                    localEdge = max(
                        localEdge,
                        abs(r - Int(rgba[pR])),
                        abs(g - Int(rgba[pR + 1])),
                        abs(b - Int(rgba[pR + 2]))
                    )
                }
                if y + 1 < height {
                    let pD = p + width * 4
                    localEdge = max(
                        localEdge,
                        abs(r - Int(rgba[pD])),
                        abs(g - Int(rgba[pD + 1])),
                        abs(b - Int(rgba[pD + 2]))
                    )
                }

                if localEdge <= gradLimit {
                    mask[rowOffset + x] = true
                }
            }
        }
        return mask
    }

    private static func erodeMask(_ mask: [Bool], width: Int, height: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: width * height)
        // Preserve border pixels as-is so outer seeding always works
        for x in 0..<width {
            out[x] = mask[x]
            out[(height - 1) * width + x] = mask[(height - 1) * width + x]
        }
        for y in 0..<height {
            out[y * width] = mask[y * width]
            out[y * width + width - 1] = mask[y * width + width - 1]
        }
        guard width > 2, height > 2 else { return out }
        for y in 1..<(height - 1) {
            let row = y * width
            let up = row - width
            let down = row + width
            for x in 1..<(width - 1) {
                if mask[row + x]
                    && mask[row + x - 1]
                    && mask[row + x + 1]
                    && mask[up + x]
                    && mask[down + x] {
                    out[row + x] = true
                }
            }
        }
        return out
    }

    private static func floodFillGutters(
        isGutter: [Bool],
        width: Int,
        height: Int,
        sensitivity: Double
    ) -> [Bool] {
        let total = width * height
        var visited = [Bool](repeating: false, count: total)
        var queue = [Int]()
        queue.reserveCapacity(width * 4 + height * 4)

        func enqueueIfGutter(_ idx: Int) {
            if isGutter[idx] && !visited[idx] {
                visited[idx] = true
                queue.append(idx)
            }
        }

        // Seed from all 4 image edges
        for x in 0..<width {
            enqueueIfGutter(x)
            enqueueIfGutter((height - 1) * width + x)
        }
        for y in 0..<height {
            enqueueIfGutter(y * width)
            enqueueIfGutter(y * width + (width - 1))
        }

        // Also seed full-span horizontal/vertical gutter lines (rescues full-bleed edge art)
        let lineThreshold = 0.88 - sensitivity * 0.08
        for y in 1..<(height - 1) {
            let base = y * width
            var count = 0
            for x in 0..<width where isGutter[base + x] { count += 1 }
            if Double(count) / Double(width) >= lineThreshold {
                for x in 0..<width { enqueueIfGutter(base + x) }
            }
        }
        for x in 1..<(width - 1) {
            var count = 0
            for y in 0..<height where isGutter[y * width + x] { count += 1 }
            if Double(count) / Double(height) >= lineThreshold {
                for y in 0..<height { enqueueIfGutter(y * width + x) }
            }
        }

        // BFS 4-connected flood fill
        var head = 0
        while head < queue.count {
            let idx = queue[head]
            head += 1
            let x = idx % width
            let y = idx / width

            if x > 0 { enqueueIfGutter(idx - 1) }
            if x + 1 < width { enqueueIfGutter(idx + 1) }
            if y > 0 { enqueueIfGutter(idx - width) }
            if y + 1 < height { enqueueIfGutter(idx + width) }
        }

        return visited
    }

    private static func extractConnectedComponentBoxes(
        outerGutter: [Bool],
        width: Int,
        height: Int
    ) -> [PixelRect] {
        let total = width * height
        var visited = [Bool](repeating: false, count: total)
        var boxes: [PixelRect] = []
        var stack: [Int] = []
        stack.reserveCapacity(4096)

        for startIdx in 0..<total {
            if outerGutter[startIdx] || visited[startIdx] { continue }

            visited[startIdx] = true
            stack.removeAll(keepingCapacity: true)
            stack.append(startIdx)

            let sx = startIdx % width
            let sy = startIdx / width
            var minX = sx, maxX = sx, minY = sy, maxY = sy
            var pixelCount = 0

            while let idx = stack.popLast() {
                pixelCount += 1
                let x = idx % width
                let y = idx / width
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }

                if x > 0 {
                    let n = idx - 1
                    if !outerGutter[n] && !visited[n] { visited[n] = true; stack.append(n) }
                }
                if x + 1 < width {
                    let n = idx + 1
                    if !outerGutter[n] && !visited[n] { visited[n] = true; stack.append(n) }
                }
                if y > 0 {
                    let n = idx - width
                    if !outerGutter[n] && !visited[n] { visited[n] = true; stack.append(n) }
                }
                if y + 1 < height {
                    let n = idx + width
                    if !outerGutter[n] && !visited[n] { visited[n] = true; stack.append(n) }
                }
            }

            if pixelCount >= 36 {
                boxes.append(PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY))
            }
        }

        return boxes
    }

    private static func mergeNearbyFragments(
        boxes: [PixelRect],
        isGutter: [Bool],
        width: Int,
        height: Int
    ) -> [PixelRect] {
        guard boxes.count > 1 else { return boxes }
        // Only merge very small fragments into an enclosing or nearly touching neighbor
        let maxGapX = max(3, Int(Double(width) * 0.008))
        let maxGapY = max(3, Int(Double(height) * 0.008))

        var current = boxes
        var merged = true
        var pass = 0

        while merged && pass < 4 {
            merged = false
            pass += 1
            var next: [PixelRect] = []
            var used = [Bool](repeating: false, count: current.count)

            for i in 0..<current.count {
                if used[i] { continue }
                var a = current[i]
                used[i] = true

                for j in (i + 1)..<current.count {
                    if used[j] { continue }
                    let b = current[j]

                    let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                    let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY)

                    // Merge if overlapping significantly OR tiny fragment touching a larger box
                    let isOverlapping = overlapX >= 0 && overlapY >= 0
                    let aSmall = Double(a.area) / Double(width * height) < 0.015
                    let bSmall = Double(b.area) / Double(width * height) < 0.015
                    let touchingSmall = (aSmall || bSmall) && overlapX >= -maxGapX && overlapY >= -maxGapY

                    if isOverlapping || touchingSmall {
                        a = PixelRect(
                            minX: min(a.minX, b.minX),
                            minY: min(a.minY, b.minY),
                            maxX: max(a.maxX, b.maxX),
                            maxY: max(a.maxY, b.maxY)
                        )
                        used[j] = true
                        merged = true
                    }
                }
                next.append(a)
            }
            current = next
        }

        return current
    }

    private static func recursiveXYCut(
        box: PixelRect,
        isGutter: [Bool],
        imgWidth: Int,
        imgHeight: Int,
        sensitivity: Double,
        depth: Int
    ) -> [PixelRect] {
        let minBoxW = max(24, Int(Double(imgWidth) * 0.09))
        let minBoxH = max(24, Int(Double(imgHeight) * 0.075))
        let normArea = Double(box.area) / Double(imgWidth * imgHeight)

        if depth >= 6 || box.width < minBoxW * 2 && box.height < minBoxH * 2 || normArea < 0.08 {
            return [box]
        }

        let gutterThreshold = 0.92 - sensitivity * 0.08 // 0.88 at default sensitivity 0.5
        let minBandThickness = max(2, Int(Double(min(imgWidth, imgHeight)) * 0.004))

        // Evaluate best horizontal split
        var bestHSplit: (start: Int, end: Int, score: Double)? = nil
        if box.height >= minBoxH * 2 {
            var runStart = -1
            for y in (box.minY + minBoxH)...(box.maxY - minBoxH) {
                var gutterCount = 0
                let base = y * imgWidth
                for x in box.minX...box.maxX where isGutter[base + x] {
                    gutterCount += 1
                }
                let ratio = Double(gutterCount) / Double(max(1, box.width))
                if ratio >= gutterThreshold {
                    if runStart == -1 { runStart = y }
                } else {
                    if runStart != -1 {
                        let thickness = y - runStart
                        if thickness >= minBandThickness {
                            let score = Double(thickness)
                            if bestHSplit == nil || score > bestHSplit!.score {
                                bestHSplit = (runStart, y - 1, score)
                            }
                        }
                        runStart = -1
                    }
                }
            }
            if runStart != -1 {
                let endY = box.maxY - minBoxH
                let thickness = endY - runStart + 1
                if thickness >= minBandThickness {
                    let score = Double(thickness)
                    if bestHSplit == nil || score > bestHSplit!.score {
                        bestHSplit = (runStart, endY, score)
                    }
                }
            }
        }

        // Evaluate best vertical split
        var bestVSplit: (start: Int, end: Int, score: Double)? = nil
        if box.width >= minBoxW * 2 {
            var runStart = -1
            for x in (box.minX + minBoxW)...(box.maxX - minBoxW) {
                var gutterCount = 0
                for y in box.minY...box.maxY where isGutter[y * imgWidth + x] {
                    gutterCount += 1
                }
                let ratio = Double(gutterCount) / Double(max(1, box.height))
                if ratio >= gutterThreshold {
                    if runStart == -1 { runStart = x }
                } else {
                    if runStart != -1 {
                        let thickness = x - runStart
                        if thickness >= minBandThickness {
                            let score = Double(thickness)
                            if bestVSplit == nil || score > bestVSplit!.score {
                                bestVSplit = (runStart, x - 1, score)
                            }
                        }
                        runStart = -1
                    }
                }
            }
            if runStart != -1 {
                let endX = box.maxX - minBoxW
                let thickness = endX - runStart + 1
                if thickness >= minBandThickness {
                    let score = Double(thickness)
                    if bestVSplit == nil || score > bestVSplit!.score {
                        bestVSplit = (runStart, endX, score)
                    }
                }
            }
        }

        // Choose stronger split (prefer horizontal splits slightly on ties, as comics organize by rows)
        if let h = bestHSplit, bestVSplit == nil || h.score >= bestVSplit!.score * 0.85 {
            let top = trimGutterMargins(
                box: PixelRect(minX: box.minX, minY: box.minY, maxX: box.maxX, maxY: h.start - 1),
                isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight
            )
            let bottom = trimGutterMargins(
                box: PixelRect(minX: box.minX, minY: h.end + 1, maxX: box.maxX, maxY: box.maxY),
                isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight
            )
            var out: [PixelRect] = []
            if top.width >= minBoxW && top.height >= minBoxH {
                out.append(contentsOf: recursiveXYCut(box: top, isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight, sensitivity: sensitivity, depth: depth + 1))
            }
            if bottom.width >= minBoxW && bottom.height >= minBoxH {
                out.append(contentsOf: recursiveXYCut(box: bottom, isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight, sensitivity: sensitivity, depth: depth + 1))
            }
            return out.isEmpty ? [box] : out
        } else if let v = bestVSplit {
            let left = trimGutterMargins(
                box: PixelRect(minX: box.minX, minY: box.minY, maxX: v.start - 1, maxY: box.maxY),
                isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight
            )
            let right = trimGutterMargins(
                box: PixelRect(minX: v.end + 1, minY: box.minY, maxX: box.maxX, maxY: box.maxY),
                isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight
            )
            var out: [PixelRect] = []
            if left.width >= minBoxW && left.height >= minBoxH {
                out.append(contentsOf: recursiveXYCut(box: left, isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight, sensitivity: sensitivity, depth: depth + 1))
            }
            if right.width >= minBoxW && right.height >= minBoxH {
                out.append(contentsOf: recursiveXYCut(box: right, isGutter: isGutter, imgWidth: imgWidth, imgHeight: imgHeight, sensitivity: sensitivity, depth: depth + 1))
            }
            return out.isEmpty ? [box] : out
        }

        return [box]
    }

    private static func trimGutterMargins(
        box: PixelRect,
        isGutter: [Bool],
        imgWidth: Int,
        imgHeight: Int
    ) -> PixelRect {
        guard box.minX <= box.maxX, box.minY <= box.maxY else {
            return PixelRect(minX: 0, minY: 0, maxX: -1, maxY: -1)
        }
        var minX = max(0, box.minX)
        var maxX = min(imgWidth - 1, box.maxX)
        var minY = max(0, box.minY)
        var maxY = min(imgHeight - 1, box.maxY)

        func rowHasContent(_ y: Int) -> Bool {
            let base = y * imgWidth
            var content = 0
            for x in minX...maxX where !isGutter[base + x] { content += 1 }
            return content >= max(2, (maxX - minX + 1) / 40)
        }

        func colHasContent(_ x: Int) -> Bool {
            var content = 0
            for y in minY...maxY where !isGutter[y * imgWidth + x] { content += 1 }
            return content >= max(2, (maxY - minY + 1) / 40)
        }

        while minY < maxY && !rowHasContent(minY) { minY += 1 }
        while maxY > minY && !rowHasContent(maxY) { maxY -= 1 }
        while minX < maxX && !colHasContent(minX) { minX += 1 }
        while maxX > minX && !colHasContent(maxX) { maxX -= 1 }

        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private static func contentRatio(in box: PixelRect, isGutter: [Bool], imgWidth: Int) -> Double {
        guard box.area > 0 else { return 0 }
        var content = 0
        for y in box.minY...box.maxY {
            let base = y * imgWidth
            for x in box.minX...box.maxX where !isGutter[base + x] {
                content += 1
            }
        }
        return Double(content) / Double(box.area)
    }

    private static func deduplicateAndResolveContainment(_ rects: [NormalizedRect]) -> [NormalizedRect] {
        // Sort largest first so enclosing panels survive over duplicate inner rectangles
        let sorted = rects.sorted { $0.area > $1.area }
        var kept: [NormalizedRect] = []

        for candidate in sorted {
            var skip = false
            for existing in kept {
                let inter = candidate.intersectionArea(with: existing)
                let candidateCoverage = candidate.area > 0 ? inter / candidate.area : 0
                if candidate.iou(with: existing) > 0.55 || candidateCoverage > 0.80 {
                    skip = true
                    break
                }
            }
            if !skip {
                kept.append(candidate)
            }
        }
        return kept
    }

    // MARK: - Vision Rectangle Fallback

    private static func detectVisionRectangles(cgImage: CGImage) -> [NormalizedRect] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 16
        request.minimumConfidence = 0.55
        request.minimumSize = 0.12
        request.minimumAspectRatio = 0.18
        request.maximumAspectRatio = 1.0
        request.quadratureTolerance = 18.0

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results else { return [] }
        return observations.map { obs in
            let bb = obs.boundingBox
            // Vision uses bottom-left origin -> convert to top-left origin
            return NormalizedRect(
                x: bb.origin.x,
                y: 1.0 - bb.origin.y - bb.size.height,
                width: bb.size.width,
                height: bb.size.height
            ).clamped()
        }
    }
}
