import Foundation
import CoreGraphics
import ImageIO
import Vision

struct OCRTextBlock {
    let text: String
    let rect: NormalizedRect // top-left origin, normalized to panel or page
    let confidence: Float
}

struct ExtractedSpeechBubble: Equatable {
    let rect: NormalizedRect // top-left origin, normalized to panel
    let text: String
    let isCaptionBox: Bool
}

final class OCREngine {

    /// High-accuracy per-panel OCR directly on the full-resolution comic page image.
    /// Crops each detected panel at full native pixels, resolves overlapping inset panels (smallest enclosing wins),
    /// groups Vision text lines into distinct speech bubbles without merging side-by-side balloons,
    /// and orders bubbles cleanly in comic reading order.
    static func annotatePanelsFullRes(
        panels: [ComicPanel],
        imageURL: URL,
        direction: ReadingDirection,
        accurate: Bool = true
    ) -> [ComicPanel] {
        guard !panels.isEmpty else { return panels }

        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil) else {
            return panels
        }

        // Load full-resolution page (capped at 3600px max side to stay memory-light while keeping lettering razor sharp)
        let fullCG: CGImage?
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let pw = props[kCGImagePropertyPixelWidth] as? Int,
           let ph = props[kCGImagePropertyPixelHeight] as? Int,
           max(pw, ph) <= 3600,
           (props[kCGImagePropertyOrientation] as? Int ?? 1) == 1 {
            fullCG = CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else {
            fullCG = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 3600,
                kCGImageSourceCreateThumbnailWithTransform: true
            ] as CFDictionary)
        }

        guard let cgImage = fullCG else { return panels }
        return annotatePanelsFullRes(panels: panels, fullResCGImage: cgImage, direction: direction, accurate: accurate)
    }

    static func annotatePanelsFullRes(
        panels: [ComicPanel],
        fullResCGImage: CGImage,
        direction: ReadingDirection,
        accurate: Bool = true
    ) -> [ComicPanel] {
        guard !panels.isEmpty else { return panels }

        let imgW = Double(fullResCGImage.width)
        let imgH = Double(fullResCGImage.height)

        // Precompute which panels are smaller inset panels overlapping a larger background panel
        // so text belonging to an inset panel is never duplicated in the background panel.
        var results = panels

        for (pIdx, panel) in panels.enumerated() {
            let cropX = max(0, Int(floor(panel.rect.x * imgW)))
            let cropY = max(0, Int(floor(panel.rect.y * imgH)))
            let cropW = max(1, min(fullResCGImage.width - cropX, Int(ceil(panel.rect.width * imgW))))
            let cropH = max(1, min(fullResCGImage.height - cropY, Int(ceil(panel.rect.height * imgH))))

            guard cropW >= 24, cropH >= 24,
                  let cropped = fullResCGImage.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
                continue
            }

            let rawLines = recognizeTextBlocks(in: cropped, accurate: accurate)
            guard !rawLines.isEmpty else { continue }

            // Filter out lines whose page-space center actually lives inside a smaller overlapping inset panel
            let ownedLines = rawLines.filter { line in
                let pageMidX = panel.rect.x + line.rect.midX * panel.rect.width
                let pageMidY = panel.rect.y + line.rect.midY * panel.rect.height
                let pt = CGPoint(x: pageMidX, y: pageMidY)

                for (otherIdx, other) in panels.enumerated() where otherIdx != pIdx {
                    if other.rect.area < panel.rect.area * 0.85 && other.rect.contains(point: pt) {
                        return false
                    }
                }
                return true
            }

            let bubbles = groupIntoSpeechBubbles(
                lines: ownedLines,
                panelImage: cropped,
                direction: direction
            )

            let cleanedLines = bubbles.map { formatComicTextForReading($0.text) }
            let joined = cleanedLines.joined(separator: " ")

            var updated = panel
            updated.ocrText = joined
            updated.wordCount = countWords(in: joined)
            results[pIdx] = updated
        }

        return results
    }

    /// Legacy single-image entry point (forwards to full-res per-panel cropping on the provided CGImage).
    static func annotatePanels(
        panels: [ComicPanel],
        cgImage: CGImage,
        direction: ReadingDirection,
        accurate: Bool
    ) -> [ComicPanel] {
        annotatePanelsFullRes(panels: panels, fullResCGImage: cgImage, direction: direction, accurate: accurate)
    }

    // MARK: - Speech Bubble Clustering & Reading Order

    /// Clusters individual Vision OCR text lines into distinct speech bubbles without merging
    /// side-by-side touching balloons, then orders bubbles in natural comic reading order.
    static func groupIntoSpeechBubbles(
        lines: [OCRTextBlock],
        panelImage: CGImage?,
        direction: ReadingDirection
    ) -> [ExtractedSpeechBubble] {
        // 1. Filter out extreme giant background sound effects (e.g., "KRSSSHHH", "ZZZAAAKK")
        let filtered = lines.filter { line in
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            let words = trimmed.split(whereSeparator: \.isWhitespace)
            if line.rect.height > 0.13 && words.count <= 2 {
                let upper = trimmed.uppercased()
                if upper.range(of: #"(.)\1\1"#, options: .regularExpression) != nil {
                    return false
                }
            }
            return true
        }
        guard !filtered.isEmpty else { return [] }

        let n = filtered.count
        var adj = Array(repeating: [Int](), count: n)

        // 2. Link vertically adjacent lines that truly belong to the SAME speech bubble
        for i in 0..<n {
            for j in (i + 1)..<n {
                let a = filtered[i].rect
                let b = filtered[j].rect
                let minH = min(a.height, b.height)
                let maxH = max(a.height, b.height)
                guard minH > 0, maxH / minH <= 1.95 else { continue }

                // Determine upper & lower lines
                let upper = a.midY <= b.midY ? a : b
                let lower = a.midY <= b.midY ? b : a
                let vGap = lower.minY - upper.maxY

                // Require clean vertical stacking (NOT side-by-side balloons at the same Y!)
                guard vGap >= -minH * 0.25 && vGap <= maxH * 0.72 else { continue }

                // Require meaningful horizontal overlap so kissing side-by-side bubbles NEVER merge
                let hOverlap = min(upper.maxX, lower.maxX) - max(upper.minX, lower.minX)
                let minW = min(upper.width, lower.width)
                guard minW > 0 else { continue }

                // Also verify centers aren't wildly offset horizontally (prevents staggered touching balloons merging)
                let centerDeltaX = abs(upper.midX - lower.midX)
                let maxAllowedCenterShift = max(upper.width, lower.width) * 0.62

                if hOverlap >= minW * 0.30 && centerDeltaX <= maxAllowedCenterShift {
                    // Optional pixel barrier check: if a dark ink bubble border sits cleanly between upper and lower, do NOT merge!
                    if let img = panelImage,
                       vGap > 0.004,
                       hasDarkBubbleBorderBetween(upper: upper, lower: lower, in: img) {
                        continue
                    }
                    adj[i].append(j)
                    adj[j].append(i)
                }
            }
        }

        // 3. Connected components -> individual speech bubbles
        var visited = Array(repeating: false, count: n)
        var bubbles: [ExtractedSpeechBubble] = []

        for start in 0..<n where !visited[start] {
            var comp: [Int] = []
            var stack = [start]
            visited[start] = true
            while let cur = stack.popLast() {
                comp.append(cur)
                for nxt in adj[cur] where !visited[nxt] {
                    visited[nxt] = true
                    stack.append(nxt)
                }
            }

            let compBoxes = comp.map { filtered[$0] }.sorted { a, b in
                let sameRow = abs(a.rect.midY - b.rect.midY) < min(a.rect.height, b.rect.height) * 0.45
                if sameRow { return a.rect.minX < b.rect.minX }
                return a.rect.minY < b.rect.minY
            }

            var joined = ""
            for box in compBoxes {
                let part = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !part.isEmpty else { continue }
                if joined.isEmpty {
                    joined = part
                } else if joined.hasSuffix("-") && !joined.hasSuffix("--") {
                    joined = String(joined.dropLast()) + part
                } else {
                    joined += " " + part
                }
            }

            let unionRect = compBoxes.dropFirst().reduce(compBoxes[0].rect) { $0.union(with: $1.rect) }
            if !joined.isEmpty {
                let caption = detectIfCaptionBox(rect: unionRect, text: joined, panelImage: panelImage)
                bubbles.append(ExtractedSpeechBubble(rect: unionRect, text: joined, isCaptionBox: caption))
            }
        }

        // 4. Sort bubbles in comic reading order inside the panel
        return sortBubblesReadingOrder(bubbles, direction: direction)
    }

    private static func detectIfCaptionBox(
        rect: NormalizedRect,
        text: String,
        panelImage: CGImage?
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Quoted narrative boxes (e.g. "\"And however well-intentioned...\"") are classic comic narration
        if trimmed.hasPrefix("\"") || trimmed.hasPrefix("“") || trimmed.hasPrefix("...\"") {
            return true
        }
        guard let img = panelImage else { return false }

        // Check background tint/color around the text block:
        // Speech bubbles are bright neutral white; narration boxes are usually colored (blue, yellow, tan, gray, dark)
        let w = img.width
        let h = img.height
        let x0 = max(0, Int(rect.minX * Double(w)))
        let y0 = max(0, Int(rect.minY * Double(h)))
        let cw = max(4, min(w - x0, Int(rect.width * Double(w))))
        let ch = max(4, min(h - y0, Int(rect.height * Double(h))))
        guard let crop = img.cropping(to: CGRect(x: x0, y: y0, width: cw, height: ch)),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return false }

        let sw = 24, sh = 16
        var rgba = [UInt8](repeating: 255, count: sw * sh * 4)
        guard let ctx = CGContext(
            data: &rgba, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return false }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: sw, height: sh))

        // Sample the outer border pixels of the text box (the balloon/caption background color!)
        var whiteCount = 0
        var coloredOrDarkCount = 0
        var total = 0
        for y in 0..<sh {
            for x in 0..<sw {
                if y > 1 && y < sh - 2 && x > 1 && x < sw - 2 { continue }
                let p = (y * sw + x) * 4
                let r = Int(rgba[p]), g = Int(rgba[p + 1]), b = Int(rgba[p + 2])
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let sat = maxC - minC
                let lum = (r * 30 + g * 59 + b * 11) / 100
                total += 1
                if lum >= 218 && sat <= 28 {
                    whiteCount += 1
                } else if sat >= 42 || lum < 175 {
                    coloredOrDarkCount += 1
                }
            }
        }
        guard total > 0 else { return false }
        return Double(coloredOrDarkCount) / Double(total) >= 0.62 && Double(whiteCount) / Double(total) < 0.25
    }

    private static func sortBubblesReadingOrder(
        _ bubbles: [ExtractedSpeechBubble],
        direction: ReadingDirection
    ) -> [ExtractedSpeechBubble] {
        guard bubbles.count > 1 else { return bubbles }
        // Comic reading order: organize into horizontal bands (~22% panel height tolerance)
        // so left-column intro bubbles read before right-column reply bubbles, while clearly higher bubbles go first.
        return bubbles.sorted { a, b in
            let vOverlap = min(a.rect.maxY, b.rect.maxY) - max(a.rect.minY, b.rect.minY)
            let minH = min(a.rect.height, b.rect.height)
            let topDiff = abs(a.rect.minY - b.rect.minY)

            let sameHorizontalBand = (minH > 0 && vOverlap > minH * 0.28) || topDiff < 0.14
            if sameHorizontalBand {
                // If one is clearly stacked right on top of the other horizontally, keep top-to-bottom!
                let hOverlap = min(a.rect.maxX, b.rect.maxX) - max(a.rect.minX, b.rect.minX)
                let minW = min(a.rect.width, b.rect.width)
                if minW > 0 && (hOverlap / minW) > 0.45 && topDiff > 0.03 {
                    return a.rect.minY < b.rect.minY
                }
                switch direction {
                case .leftToRight: return a.rect.midX < b.rect.midX
                case .rightToLeft: return a.rect.midX > b.rect.midX
                }
            }
            return a.rect.minY < b.rect.minY
        }
    }

    /// Checks whether a continuous dark ink line (speech bubble outline) separates two vertically adjacent text lines.
    private static func hasDarkBubbleBorderBetween(
        upper: NormalizedRect,
        lower: NormalizedRect,
        in cgImage: CGImage
    ) -> Bool {
        let w = cgImage.width
        let h = cgImage.height
        let xStart = max(0, Int(max(upper.minX, lower.minX) * Double(w)))
        let xEnd = min(w - 1, Int(min(upper.maxX, lower.maxX) * Double(w)))
        let yStart = max(0, Int(upper.maxY * Double(h)))
        let yEnd = min(h - 1, Int(lower.minY * Double(h)))

        let spanW = xEnd - xStart + 1
        let spanH = yEnd - yStart + 1
        guard spanW >= 8, spanH >= 2, spanH <= 80 else { return false }

        guard let strip = cgImage.cropping(to: CGRect(x: xStart, y: yStart, width: spanW, height: spanH)),
              let cs = CGColorSpace(name: CGColorSpace.sRGB) else {
            return false
        }

        var pixels = [UInt8](repeating: 255, count: spanW * spanH * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: spanW,
            height: spanH,
            bitsPerComponent: 8,
            bytesPerRow: spanW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return false
        }
        ctx.draw(strip, in: CGRect(x: 0, y: 0, width: spanW, height: spanH))

        // If any horizontal row in the gap is >65% dark ink (luminance < 90), there is a bubble border separating them!
        for y in 0..<spanH {
            var darkCount = 0
            let rowBase = y * spanW * 4
            for x in 0..<spanW {
                let p = rowBase + x * 4
                let lum = (Int(pixels[p]) * 30 + Int(pixels[p + 1]) * 59 + Int(pixels[p + 2]) * 11) / 100
                if lum < 95 { darkCount += 1 }
            }
            if Double(darkCount) / Double(spanW) >= 0.65 {
                return true
            }
        }
        return false
    }

    // MARK: - Vision Text Recognition

    static func recognizeTextBlocks(in cgImage: CGImage, accurate: Bool) -> [OCRTextBlock] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0.008

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            return extractBlocks(from: request.results)
        } catch {
            // Fallback to fast English-only if accurate fails
            let fallback = VNRecognizeTextRequest()
            fallback.recognitionLevel = .fast
            fallback.recognitionLanguages = ["en-US"]
            do {
                try handler.perform([fallback])
                return extractBlocks(from: fallback.results)
            } catch {
                return []
            }
        }
    }

    private static func extractBlocks(from observations: [VNRecognizedTextObservation]?) -> [OCRTextBlock] {
        guard let observations else { return [] }
        return observations.compactMap { obs in
            guard let top = obs.topCandidates(1).first else { return nil }
            let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, top.confidence >= 0.25 else { return nil }

            let bb = obs.boundingBox
            let rect = NormalizedRect(
                x: bb.origin.x,
                y: 1.0 - bb.origin.y - bb.size.height,
                width: bb.size.width,
                height: bb.size.height
            ).clamped()
            return OCRTextBlock(text: text, rect: rect, confidence: top.confidence)
        }
    }

    // MARK: - Comic Text Normalization (Natural Casing for Clean Captions & TTS)

    static func formatComicTextForReading(_ text: String, knownProperNouns: [String] = []) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }

        let letters = collapsed.filter(\.isLetter)
        guard !letters.isEmpty else { return collapsed }
        let upperRatio = Double(letters.filter(\.isUppercase).count) / Double(letters.count)

        var out: String
        if upperRatio > 0.80 {
            let lower = collapsed.lowercased()
            out = ""
            var capitalizeNext = true

            for ch in lower {
                if capitalizeNext && ch.isLetter {
                    out.append(contentsOf: ch.uppercased())
                    capitalizeNext = false
                } else {
                    out.append(ch)
                    if ch == "." || ch == "!" || ch == "?" {
                        capitalizeNext = true
                    }
                }
            }
            // Restore standalone English pronoun "I" and contractions ("I'm", "I've", "I'll", "I'd")
            out = out.replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
            out = out.replacingOccurrences(of: #"\bi'(m|ve|ll|d)\b"#, with: "I'$1", options: .regularExpression)
            // Fix spacing after ellipses like "run...As" -> "run... As"
            out = out.replacingOccurrences(of: #"\.\.\.([A-Za-z])"#, with: "... $1", options: .regularExpression)
        } else {
            out = collapsed
        }

        // Restore proper capitalization for discovered character names & common comic proper nouns
        if !knownProperNouns.isEmpty {
            out = restoreProperNouns(in: out, properNouns: knownProperNouns)
        }
        return out
    }

    static func restoreProperNouns(in text: String, properNouns: [String]) -> String {
        var result = text
        // Sort longest first so multi-word names ("Stephen Strange", "Black Panther") match before single words
        let unique = Array(Set(properNouns.filter { $0.count >= 3 })).sorted { $0.count > $1.count }
        for noun in unique {
            let escaped = NSRegularExpression.escapedPattern(for: noun)
            let pattern = #"(?i)\b"# + escaped + #"\b"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: noun))
            }
        }
        return result
    }

    static func countWords(in text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let tokens = text.split { $0.isWhitespace || $0.isNewline }
        return tokens.count
    }
}
