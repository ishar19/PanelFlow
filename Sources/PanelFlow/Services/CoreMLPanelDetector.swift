import Foundation
import CoreML
import CoreGraphics
import CoreVideo

/// Native Apple Core ML comic/manga panel detector powered by RF-DETR-Medium (FP16, 576x576).
/// Attribution: Manga Panel Detector by forkger (Apache-2.0), trained on Manga109-s.
final class CoreMLPanelDetector {
    static let shared = CoreMLPanelDetector()

    private let lock = NSLock()
    private var model: MLModel?
    private var detsName: String = ""
    private var labelsName: String = ""
    private var loadAttempted: Bool = false

    private static let modelBaseName = "manga-panel-rfdetr-med-576-fp16"
    private static let inputSize = 576

    private init() {}

    var isAvailable: Bool {
        ensureModelLoaded() != nil
    }

    struct RawDetection {
        let rect: NormalizedRect
        let score: Float
    }

    /// Detects comic panels on a page image using the on-device Core ML RF-DETR model.
    /// Returns `nil` if the Core ML model is unavailable or fails, allowing graceful fallback.
    func detectPanels(
        cgImage: CGImage,
        sensitivity: Double
    ) -> [NormalizedRect]? {
        guard let loaded = ensureModelLoaded() else { return nil }

        // Map user sensitivity (0.05..0.95, default 0.50) to RF-DETR confidence threshold (0.58 down to 0.22; default ~0.38)
        let threshold = Float(max(0.20, min(0.65, 0.58 - sensitivity * 0.40)))

        // For wide double-page spreads (width > 1.25 * height), run on left & right halves separately
        // (RF-DETR was trained on single pages) and also check full spread for spanning panels.
        let aspect = Double(cgImage.width) / Double(max(1, cgImage.height))
        var rawDetections: [RawDetection] = []

        if aspect > 1.25 {
            let halfW = cgImage.width / 2
            let leftRect = CGRect(x: 0, y: 0, width: halfW, height: cgImage.height)
            let rightRect = CGRect(x: halfW, y: 0, width: cgImage.width - halfW, height: cgImage.height)

            if let leftImg = cgImage.cropping(to: leftRect),
               let leftDets = runSingleInference(model: loaded, cgImage: leftImg, threshold: threshold) {
                for d in leftDets {
                    let mapped = NormalizedRect(
                        x: d.rect.x * 0.5,
                        y: d.rect.y,
                        width: d.rect.width * 0.5,
                        height: d.rect.height
                    ).clamped()
                    rawDetections.append(RawDetection(rect: mapped, score: d.score))
                }
            }
            if let rightImg = cgImage.cropping(to: rightRect),
               let rightDets = runSingleInference(model: loaded, cgImage: rightImg, threshold: threshold) {
                for d in rightDets {
                    let mapped = NormalizedRect(
                        x: 0.5 + d.rect.x * 0.5,
                        y: d.rect.y,
                        width: d.rect.width * 0.5,
                        height: d.rect.height
                    ).clamped()
                    rawDetections.append(RawDetection(rect: mapped, score: d.score))
                }
            }
            if rawDetections.isEmpty,
               let fullDets = runSingleInference(model: loaded, cgImage: cgImage, threshold: threshold) {
                rawDetections = fullDets
            }
        } else {
            guard let dets = runSingleInference(model: loaded, cgImage: cgImage, threshold: threshold) else {
                return nil
            }
            rawDetections = dets
        }

        // Post-process: filter tiny noise, clean up duplicate/near-identical boxes while keeping valid insets
        let cleaned = postProcess(rawDetections)
        return cleaned
    }

    /// Detects character body bounding boxes (RF-DETR class 3) for offline character clustering.
    func detectCharacterBodies(cgImage: CGImage, threshold: Float = 0.45) -> [NormalizedRect] {
        guard let loaded = ensureModelLoaded(),
              let pixelBuffer = makeRGBPixelBuffer(from: cgImage, width: Self.inputSize, height: Self.inputSize),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pixelBuffer)]) else {
            return []
        }

        lock.lock()
        let prediction = try? loaded.prediction(from: provider)
        lock.unlock()

        guard let out = prediction,
              let detsArray = out.featureValue(for: detsName)?.multiArrayValue,
              let labelsArray = out.featureValue(for: labelsName)?.multiArrayValue else {
            return []
        }

        let count = detsArray.shape[1].intValue
        var raw: [RawDetection] = []
        for i in 0..<count {
            // Class channel 3 = character body
            let logit = readScalar(from: labelsArray, batch: 0, idx: i, channel: 3)
            let score = 1.0 / (1.0 + exp(-logit))
            guard score >= threshold else { continue }

            let cx = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 0))
            let cy = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 1))
            let bw = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 2))
            let bh = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 3))
            let rect = NormalizedRect(x: cx - bw * 0.5, y: cy - bh * 0.5, width: bw, height: bh).clamped()
            guard rect.area >= 0.005 else { continue }
            raw.append(RawDetection(rect: rect, score: score))
        }

        let sorted = raw.sorted { $0.score > $1.score }
        var kept: [NormalizedRect] = []
        for c in sorted {
            if !kept.contains(where: { c.rect.iou(with: $0) > 0.5 }) {
                kept.append(c.rect)
            }
        }
        return kept
    }

    // MARK: - Inference

    private func runSingleInference(
        model: MLModel,
        cgImage: CGImage,
        threshold: Float
    ) -> [RawDetection]? {
        guard let pixelBuffer = makeRGBPixelBuffer(from: cgImage, width: Self.inputSize, height: Self.inputSize) else {
            return nil
        }

        let inputValue = MLFeatureValue(pixelBuffer: pixelBuffer)
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": inputValue]) else {
            return nil
        }

        // Core ML prediction is serialized via lock for predictable memory footprint across concurrent page tasks
        lock.lock()
        let prediction = try? model.prediction(from: provider)
        lock.unlock()

        guard let out = prediction,
              let detsArray = out.featureValue(for: detsName)?.multiArrayValue,
              let labelsArray = out.featureValue(for: labelsName)?.multiArrayValue else {
            return nil
        }

        let count = detsArray.shape[1].intValue // 300
        var results: [RawDetection] = []
        results.reserveCapacity(16)

        for i in 0..<count {
            // Class channel 1 = panel
            let logit = readScalar(from: labelsArray, batch: 0, idx: i, channel: 1)
            let score = 1.0 / (1.0 + exp(-logit))
            guard score >= threshold else { continue }

            let cx = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 0))
            let cy = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 1))
            let bw = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 2))
            let bh = Double(readScalar(from: detsArray, batch: 0, idx: i, channel: 3))

            let rect = NormalizedRect(
                x: cx - bw * 0.5,
                y: cy - bh * 0.5,
                width: bw,
                height: bh
            ).clamped()

            // Skip degenerate boxes
            guard rect.width >= 0.055, rect.height >= 0.045, rect.area >= 0.008 else { continue }
            results.append(RawDetection(rect: rect, score: score))
        }

        return results
    }

    private func postProcess(_ detections: [RawDetection]) -> [NormalizedRect] {
        guard !detections.isEmpty else { return [] }

        // Sort highest confidence first
        let sorted = detections.sorted { $0.score > $1.score }
        var kept: [RawDetection] = []

        for cand in sorted {
            var suppress = false
            for existing in kept {
                let iou = cand.rect.iou(with: existing.rect)
                // Suppress near-duplicate predictions of the exact same panel
                if iou > 0.58 {
                    suppress = true
                    break
                }
                // If a lower-confidence box is >88% inside a much higher-confidence box of similar size, suppress
                let inter = cand.rect.intersectionArea(with: existing.rect)
                let candCov = cand.rect.area > 0 ? inter / cand.rect.area : 0
                let existCov = existing.rect.area > 0 ? inter / existing.rect.area : 0
                if candCov > 0.88 && existCov > 0.72 {
                    suppress = true
                    break
                }
            }
            if !suppress {
                kept.append(cand)
            }
        }

        // Handle full-page splash + inset panels:
        // If there is a single huge box covering >82% of the page AND multiple smaller panels (>2) covering >45% of it,
        // check whether the huge box is actually a mistaken "whole page wrapper" vs genuine full-bleed background panel.
        if kept.count >= 3 {
            let nonPagePanels = kept.filter { !($0.rect.width > 0.90 && $0.rect.height > 0.90) }
            if let pageWrapperIdx = kept.firstIndex(where: { $0.rect.width > 0.90 && $0.rect.height > 0.90 }),
               nonPagePanels.count >= 2 {
                let coveredByOthers = estimateUnionArea(nonPagePanels.map(\.rect))
                // If the smaller panels already cover >72% of the page, the 95%x95% box is a redundant page-wrapper!
                if coveredByOthers > 0.72 {
                    kept.remove(at: pageWrapperIdx)
                }
            }
        }

        return kept.map { det in
            // Tiny visual breathing margin so panel border ink is preserved
            if det.rect.width > 0.96 && det.rect.height > 0.96 {
                return det.rect.clamped()
            }
            return det.rect.expanded(by: 0.005).clamped()
        }
    }

    private func estimateUnionArea(_ rects: [NormalizedRect]) -> Double {
        // Fast 50x50 grid occupancy estimate
        let n = 50
        var covered = 0
        for gy in 0..<n {
            let py = (Double(gy) + 0.5) / Double(n)
            for gx in 0..<n {
                let px = (Double(gx) + 0.5) / Double(n)
                let pt = CGPoint(x: px, y: py)
                if rects.contains(where: { $0.contains(point: pt) }) {
                    covered += 1
                }
            }
        }
        return Double(covered) / Double(n * n)
    }

    // MARK: - Tensor & PixelBuffer Helpers

    private func readScalar(from array: MLMultiArray, batch: Int, idx: Int, channel: Int) -> Float {
        let s0 = array.strides[0].intValue
        let s1 = array.strides[1].intValue
        let s2 = array.strides[2].intValue
        let offset = batch * s0 + idx * s1 + channel * s2

        switch array.dataType {
        case .float16:
            #if arch(arm64)
            let ptr = array.dataPointer.assumingMemoryBound(to: Float16.self)
            return Float(ptr[offset])
            #else
            return array[[NSNumber(value: batch), NSNumber(value: idx), NSNumber(value: channel)]].floatValue
            #endif
        case .float32:
            let ptr = array.dataPointer.assumingMemoryBound(to: Float32.self)
            return ptr[offset]
        case .double:
            let ptr = array.dataPointer.assumingMemoryBound(to: Double.self)
            return Float(ptr[offset])
        default:
            return array[[NSNumber(value: batch), NSNumber(value: idx), NSNumber(value: channel)]].floatValue
        }
    }

    private func makeRGBPixelBuffer(from cgImage: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pb),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }

        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: baseAddr,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pb
    }

    // MARK: - Model Discovery & Loading

    private func ensureModelLoaded() -> MLModel? {
        lock.lock()
        defer { lock.unlock() }

        if let existing = model { return existing }
        if loadAttempted { return nil }
        loadAttempted = true

        guard let modelURL = locateCompiledModelURL() else {
            return nil
        }

        // Try Neural Engine + GPU + CPU first, then fall back cleanly
        let computePreference: [MLComputeUnits] = [.all, .cpuAndGPU, .cpuOnly]
        for units in computePreference {
            let config = MLModelConfiguration()
            config.computeUnits = units
            if let loaded = try? MLModel(contentsOf: modelURL, configuration: config) {
                var foundDets = ""
                var foundLabels = ""
                for (name, desc) in loaded.modelDescription.outputDescriptionsByName {
                    if let shape = desc.multiArrayConstraint?.shape, shape.count == 3 {
                        if shape[2].intValue == 4 { foundDets = name }
                        if shape[2].intValue == 5 { foundLabels = name }
                    }
                }
                if !foundDets.isEmpty && !foundLabels.isEmpty {
                    self.detsName = foundDets
                    self.labelsName = foundLabels
                    self.model = loaded
                    return loaded
                }
            }
        }
        return nil
    }

    private func locateCompiledModelURL() -> URL? {
        let fm = FileManager.default
        let compiledName = "\(Self.modelBaseName).mlmodelc"

        var candidates: [URL] = []
        if let bundleURL = Bundle.main.url(forResource: Self.modelBaseName, withExtension: "mlmodelc") {
            candidates.append(bundleURL)
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent(compiledName))
            candidates.append(resURL.appendingPathComponent("Models/\(compiledName)"))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Resources/Models/\(compiledName)"))

        if let execURL = Bundle.main.executableURL {
            let parent = execURL.deletingLastPathComponent()
            candidates.append(parent.appendingPathComponent("../Resources/\(compiledName)").standardized)
            candidates.append(parent.appendingPathComponent("../../../Resources/Models/\(compiledName)").standardized)
        }

        // Explicit fallback to project Resources path during swift test
        let sourceDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Services
            .deletingLastPathComponent() // PanelFlow
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // project root
        candidates.append(sourceDir.appendingPathComponent("Resources/Models/\(compiledName)"))

        for url in candidates {
            if fm.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}
