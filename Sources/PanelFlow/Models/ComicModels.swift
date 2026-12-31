import Foundation
import CoreGraphics

enum ReadingDirection: String, CaseIterable, Identifiable, Codable {
    case leftToRight = "Western (LTR)"
    case rightToLeft = "Manga (RTL)"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .leftToRight: return "LTR"
        case .rightToLeft: return "RTL"
        }
    }
}

enum StageStyle: String, CaseIterable, Identifiable {
    case spotlight = "Spotlight"
    case cleanCrop = "Focus"
    case normal = "Normal"

    var id: String { rawValue }
    var isNormalPageMode: Bool { self == .normal }
}

enum NormalFitMode: String, CaseIterable, Identifiable {
    case fitHeight = "Fit Height"
    case fitWidth = "Fit Width"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .fitHeight: return "Height"
        case .fitWidth: return "Width"
        }
    }
}

enum TransitionStyle: String, CaseIterable, Identifiable {
    case cinematicPan = "Cinematic Pan"
    case smoothFade = "Crossfade"
    case snappy = "Instant"

    var id: String { rawValue }

    var duration: Double {
        switch self {
        case .cinematicPan: return 0.58
        case .smoothFade: return 0.35
        case .snappy: return 0.12
        }
    }
}

struct NormalizedRect: Equatable, Hashable, Codable {
    /// Origin is top-left of the image, values in [0, 1].
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let fullPage = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

    var minX: Double { x }
    var minY: Double { y }
    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var midX: Double { x + width * 0.5 }
    var midY: Double { y + height * 0.5 }
    var area: Double { max(0, width) * max(0, height) }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(cgRect: CGRect) {
        self.x = cgRect.origin.x
        self.y = cgRect.origin.y
        self.width = cgRect.size.width
        self.height = cgRect.size.height
    }

    func clamped() -> NormalizedRect {
        let cx = max(0, min(1, x))
        let cy = max(0, min(1, y))
        let cw = max(0.01, min(1 - cx, width))
        let ch = max(0.01, min(1 - cy, height))
        return NormalizedRect(x: cx, y: cy, width: cw, height: ch)
    }

    func expanded(by fraction: Double) -> NormalizedRect {
        let dx = width * fraction
        let dy = height * fraction
        return NormalizedRect(
            x: max(0, x - dx),
            y: max(0, y - dy),
            width: min(1 - max(0, x - dx), width + 2 * dx),
            height: min(1 - max(0, y - dy), height + 2 * dy)
        )
    }

    func intersectionArea(with other: NormalizedRect) -> Double {
        let ix = max(0, min(maxX, other.maxX) - max(minX, other.minX))
        let iy = max(0, min(maxY, other.maxY) - max(minY, other.minY))
        return ix * iy
    }

    func iou(with other: NormalizedRect) -> Double {
        let inter = intersectionArea(with: other)
        let union = area + other.area - inter
        guard union > 0 else { return 0 }
        return inter / union
    }

    func contains(point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    func union(with other: NormalizedRect) -> NormalizedRect {
        let nx = min(minX, other.minX)
        let ny = min(minY, other.minY)
        let nMaxX = max(maxX, other.maxX)
        let nMaxY = max(maxY, other.maxY)
        return NormalizedRect(x: nx, y: ny, width: nMaxX - nx, height: nMaxY - ny)
    }
}

struct ComicPanel: Identifiable, Equatable, Codable {
    var id: UUID = UUID()
    var rect: NormalizedRect
    var ocrText: String = ""
    var wordCount: Int = 0
    var isManual: Bool = false

    func dwellDuration(
        smartOCRPacing: Bool,
        fixedDuration: Double,
        speedMultiplier: Double
    ) -> Double {
        let speed = max(0.25, speedMultiplier)
        if !smartOCRPacing {
            return max(0.6, fixedDuration / speed)
        }
        // Smart pacing: silent panels stay brisk (~2.1s), dialogue scales cleanly with reading speed (~220 wpm)
        let base: Double = wordCount == 0 ? 2.1 : 1.7
        let perWord: Double = 0.27
        let raw = min(13.0, max(1.6, base + Double(wordCount) * perWord))
        return max(0.7, raw / speed)
    }
}

enum PageAnalysisState: Equatable {
    case pending
    case analyzing
    case ready
    case failed(String)
}

struct ComicPage: Identifiable, Equatable {
    let id: UUID
    let index: Int
    let filename: String
    let imageURL: URL
    let pixelSize: CGSize
    var panels: [ComicPanel]
    var analysisState: PageAnalysisState

    var aspectRatio: CGFloat {
        guard pixelSize.height > 0 else { return 0.68 }
        return pixelSize.width / pixelSize.height
    }
}

struct GlobalPanelCursor: Equatable {
    var pageIndex: Int
    var panelIndex: Int
    var isEstablishingShot: Bool = false
}

struct PanelDetectionSettings: Equatable {
    /// Higher sensitivity splits closer/fainter gutters; range 0.0 ... 1.0, default 0.5
    var sensitivity: Double = 0.5
    var readingDirection: ReadingDirection = .leftToRight
    var enableOCR: Bool = true
    var accurateOCR: Bool = true
}
