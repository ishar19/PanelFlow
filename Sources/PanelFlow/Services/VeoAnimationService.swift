import Foundation
import AppKit
import CoreGraphics
import ImageIO
import AVFoundation

enum VeoModelOption: String, CaseIterable, Identifiable {
    case fast = "Veo 3.1 Fast"
    case quality = "Veo 3.1 Quality"

    var id: String { rawValue }

    /// Primary Gemini API model ID plus fallback ID (handles GA vs. preview endpoint availability seamlessly).
    var modelCandidates: [String] {
        switch self {
        case .fast:
            return ["veo-3.1-fast-generate-001", "veo-3.1-fast-generate-preview"]
        case .quality:
            return ["veo-3.1-generate-001", "veo-3.1-generate-preview"]
        }
    }

    var subtitle: String {
        switch self {
        case .fast: return "Faster & lower cost · Native audio"
        case .quality: return "Highest cinematic detail · Native audio"
        }
    }
}

enum VeoAnimationMode: String, CaseIterable, Identifiable {
    case activePanel = "Active Panel"
    case panelToPanel = "Panel → Next"
    case currentPage = "Whole Page"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .activePanel:
            return "Animate the currently focused panel into one AI video clip."
        case .panelToPanel:
            return "Interpolate smoothly from the active panel into the next panel (8s first/last frame)."
        case .currentPage:
            return "Animate every detected panel on this page and stitch them into one MP4 with audio."
        }
    }
}

enum VeoAspectRatio: String, CaseIterable, Identifiable {
    case wide16x9 = "16:9"
    case vertical9x16 = "9:16"

    var id: String { rawValue }

    var displayLabel: String {
        switch self {
        case .wide16x9: return "16:9 Wide"
        case .vertical9x16: return "9:16 Vertical"
        }
    }

    var canvasSize: CGSize {
        switch self {
        case .wide16x9: return CGSize(width: 1280, height: 720)
        case .vertical9x16: return CGSize(width: 720, height: 1280)
        }
    }
}

enum VeoResolution: String, CaseIterable, Identifiable {
    case p720 = "720p"
    case p1080 = "1080p"

    var id: String { rawValue }
}

struct VeoExportOptions {
    var apiKey: String
    var model: VeoModelOption = .fast
    var mode: VeoAnimationMode = .activePanel
    var aspectRatio: VeoAspectRatio = .wide16x9
    var resolution: VeoResolution = .p720
    var durationSeconds: Int = 6
    var customDirection: String = ""
    var includeDialogueContext: Bool = true
    var detectionSettings: PanelDetectionSettings = PanelDetectionSettings()
}

struct VeoExportProgress {
    let fraction: Double
    let status: String
}

enum VeoError: LocalizedError {
    case missingAPIKey
    case noPanelsAvailable
    case needsNextPanelForBridge
    case frameEncodingFailed
    case apiError(Int, String)
    case operationFailed(String)
    case missingVideoURI
    case stitchingFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Enter your Gemini API key from Google AI Studio to generate Veo videos."
        case .noPanelsAvailable:
            return "No panels were found on the current page to animate."
        case .needsNextPanelForBridge:
            return "Panel → Next requires at least one more panel after the currently active panel."
        case .frameEncodingFailed:
            return "Could not crop and encode the comic panel image for Veo."
        case .apiError(let code, let msg):
            return "Gemini Veo API error (\(code)): \(msg)"
        case .operationFailed(let msg):
            return "Veo generation failed: \(msg)"
        case .missingVideoURI:
            return "Veo completed but did not return a downloadable video URI."
        case .stitchingFailed(let msg):
            return "Could not stitch generated Veo clips: \(msg)"
        case .cancelled:
            return "Veo generation was cancelled."
        }
    }
}

/// Native Swift client for Google Veo 3.1 video generation via the Gemini REST API (`:predictLongRunning`).
/// Supports single-panel image-to-video, first/last-frame Panel-to-Panel interpolation, and full-page
/// multi-clip stitching via AVFoundation (preserving Veo's native synchronized audio).
final class VeoAnimationService {

    static let baseURL = "https://generativelanguage.googleapis.com/v1beta"
    private static let apiKeyDefaultsKey = "PanelFlow.geminiAPIKey"

    static var savedAPIKey: String {
        get {
            if let saved = UserDefaults.standard.string(forKey: apiKeyDefaultsKey), !saved.isEmpty {
                return saved
            }
            return ProcessInfo.processInfo.environment["GEMINI_API_KEY"] ?? ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: apiKeyDefaultsKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: apiKeyDefaultsKey)
            }
        }
    }

    // MARK: - Parsed Operation Status

    enum ParsedOperation: Equatable {
        case pending
        case completed(videoURI: URL)
        case failed(message: String)
    }

    /// Parses a Gemini API long-running operation JSON payload into pending / completed(URI) / failed.
    static func parseOperationResponse(data: Data) throws -> ParsedOperation {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw VeoError.operationFailed("Malformed JSON response from Gemini API.")
        }
        if let err = root["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? "Unknown operation error"
            return .failed(message: msg)
        }
        let isDone = (root["done"] as? Bool) ?? false
        guard isDone else { return .pending }

        if let response = root["response"] as? [String: Any] {
            if let genResp = response["generateVideoResponse"] as? [String: Any] {
                if let filtered = genResp["raiMediaFilteredReasons"] as? [String], !filtered.isEmpty {
                    return .failed(message: filtered.joined(separator: "; "))
                }
                if let samples = genResp["generatedSamples"] as? [[String: Any]],
                   let first = samples.first,
                   let video = first["video"] as? [String: Any],
                   let uriStr = video["uri"] as? String,
                   let url = URL(string: uriStr) {
                    return .completed(videoURI: url)
                }
            }
            // Fallback Vertex-style `videos` array if ever returned
            if let videos = response["videos"] as? [[String: Any]],
               let first = videos.first,
               let uriStr = (first["uri"] as? String) ?? (first["gcsUri"] as? String),
               let url = URL(string: uriStr) {
                return .completed(videoURI: url)
            }
        }
        throw VeoError.missingVideoURI
    }

    /// Builds the exact Gemini `:predictLongRunning` JSON request body for Veo 3.1.
    /// Uses `bytesBase64Encoded` + `mimeType` inside `instances[0]` (never `inlineData`).
    static func buildRequestBody(
        prompt: String,
        firstFrameBase64: String,
        lastFrameBase64: String?,
        aspectRatio: VeoAspectRatio,
        resolution: VeoResolution,
        durationSeconds: Int
    ) throws -> Data {
        var instance: [String: Any] = [
            "prompt": prompt,
            "image": [
                "bytesBase64Encoded": firstFrameBase64,
                "mimeType": "image/jpeg"
            ]
        ]

        // Veo frame interpolation (`lastFrame`) requires 8-second clip duration
        let effectiveDuration: Int
        if let lastB64 = lastFrameBase64 {
            instance["lastFrame"] = [
                "bytesBase64Encoded": lastB64,
                "mimeType": "image/jpeg"
            ]
            effectiveDuration = 8
        } else {
            effectiveDuration = [4, 6, 8].contains(durationSeconds) ? durationSeconds : 6
        }

        let parameters: [String: Any] = [
            "aspectRatio": aspectRatio.rawValue,
            "resolution": resolution.rawValue,
            "durationSeconds": effectiveDuration,
            "sampleCount": 1
        ]

        let payload: [String: Any] = [
            "instances": [instance],
            "parameters": parameters
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Builds a comic-aware animation prompt preserving the artist's inked comic style & natural audio.
    static func buildPrompt(
        for panel: ComicPanel,
        nextPanel: ComicPanel?,
        customDirection: String,
        includeDialogueContext: Bool
    ) -> String {
        var parts: [String] = []
        if nextPanel != nil {
            parts.append("Animate a smooth, cinematic motion-comic transition from the starting comic panel into the ending comic panel.")
        } else {
            parts.append("Bring this comic book panel to life as a cinematic motion comic with subtle camera movement, natural character motion, and atmospheric lighting.")
        }
        parts.append("Preserve the original comic book illustration style, ink lines, colors, and character likeness faithfully.")
        parts.append("Add subtle, fitting ambient sound effects and cinematic atmosphere.")

        if includeDialogueContext {
            let trimmedOCR = panel.ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedOCR.isEmpty {
                let snippet = String(trimmedOCR.prefix(180))
                parts.append("Scene dialogue context: \"\(snippet)\".")
            }
        }

        let dir = customDirection.trimmingCharacters(in: .whitespacesAndNewlines)
        if !dir.isEmpty {
            parts.append("Additional direction: \(dir)")
        }
        return parts.joined(separator: " ")
    }

    /// Crops the normalized panel rectangle from the comic page and frames it cleanly onto a dark matte canvas
    /// matching the target Veo aspect ratio so artwork is never stretched or distorted.
    static func preparePanelFrameJPEG(
        pageURL: URL,
        panelRect: NormalizedRect,
        aspectRatio: VeoAspectRatio
    ) -> Data? {
        guard let src = CGImageSourceCreateWithURL(pageURL as CFURL, nil),
              let fullCG = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        let imgW = CGFloat(fullCG.width)
        let imgH = CGFloat(fullCG.height)
        let cropRect = CGRect(
            x: max(0, min(imgW - 1, panelRect.x * imgW)),
            y: max(0, min(imgH - 1, panelRect.y * imgH)),
            width: max(1, min(imgW, panelRect.width * imgW)),
            height: max(1, min(imgH, panelRect.height * imgH))
        ).integral

        let panelCG = fullCG.cropping(to: cropRect) ?? fullCG
        let canvasSize = aspectRatio.canvasSize
        let cw = Int(canvasSize.width)
        let ch = Int(canvasSize.height)

        guard let ctx = CGContext(
            data: nil,
            width: cw,
            height: ch,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Subtle dark studio backdrop so non-matching panel ratios sit cleanly without warping
        ctx.setFillColor(CGColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))

        let pw = CGFloat(panelCG.width)
        let ph = CGFloat(panelCG.height)
        let scale = min(CGFloat(cw) / max(1, pw), CGFloat(ch) / max(1, ph))
        let drawW = pw * scale
        let drawH = ph * scale
        let drawRect = CGRect(
            x: (CGFloat(cw) - drawW) * 0.5,
            y: (CGFloat(ch) - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        ctx.interpolationQuality = .high
        ctx.draw(panelCG, in: drawRect)

        guard let composed = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: composed)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90])
    }

    // MARK: - End-to-End Comic Panel Generation & Stitching

    static func generateAndExport(
        page: ComicPage,
        activePanelIndex: Int,
        options: VeoExportOptions,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (VeoExportProgress) -> Void
    ) async throws -> MotionVideoExportResult {
        let apiKey = options.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw VeoError.missingAPIKey }

        // Ensure panels exist on this page
        var panels = page.panels
        if panels.isEmpty || page.analysisState != .ready {
            onProgress(VeoExportProgress(fraction: 0.03, status: "Detecting panels on Page \(page.index + 1)…"))
            panels = PanelDetector.detectPanels(imageURL: page.imageURL, settings: options.detectionSettings)
        }
        guard !panels.isEmpty else { throw VeoError.noPanelsAvailable }

        let safeIdx = min(max(0, activePanelIndex), panels.count - 1)

        // Build clip jobs based on mode
        struct ClipJob {
            let label: String
            let firstPanel: ComicPanel
            let lastPanel: ComicPanel?
        }

        let jobs: [ClipJob]
        switch options.mode {
        case .activePanel:
            jobs = [ClipJob(label: "Panel \(safeIdx + 1)", firstPanel: panels[safeIdx], lastPanel: nil)]
        case .panelToPanel:
            guard safeIdx + 1 < panels.count else { throw VeoError.needsNextPanelForBridge }
            jobs = [ClipJob(
                label: "Panel \(safeIdx + 1) → \(safeIdx + 2)",
                firstPanel: panels[safeIdx],
                lastPanel: panels[safeIdx + 1]
            )]
        case .currentPage:
            jobs = panels.enumerated().map { idx, p in
                ClipJob(label: "Panel \(idx + 1)/\(panels.count)", firstPanel: p, lastPanel: nil)
            }
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("PanelFlowVeo-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        var clipURLs: [URL] = []

        for (i, job) in jobs.enumerated() {
            if Task.isCancelled { throw VeoError.cancelled }

            let sliceStart = Double(i) / Double(jobs.count) * 0.90
            let sliceSpan = 0.90 / Double(jobs.count)

            onProgress(VeoExportProgress(
                fraction: sliceStart + sliceSpan * 0.05,
                status: "Framing \(job.label) for \(options.model.rawValue)…"
            ))

            guard let firstJPEG = preparePanelFrameJPEG(
                pageURL: page.imageURL,
                panelRect: job.firstPanel.rect,
                aspectRatio: options.aspectRatio
            ) else {
                throw VeoError.frameEncodingFailed
            }

            var lastB64: String? = nil
            if let lastPanel = job.lastPanel {
                guard let lastJPEG = preparePanelFrameJPEG(
                    pageURL: page.imageURL,
                    panelRect: lastPanel.rect,
                    aspectRatio: options.aspectRatio
                ) else {
                    throw VeoError.frameEncodingFailed
                }
                lastB64 = lastJPEG.base64EncodedString()
            }

            let prompt = buildPrompt(
                for: job.firstPanel,
                nextPanel: job.lastPanel,
                customDirection: options.customDirection,
                includeDialogueContext: options.includeDialogueContext
            )

            let body = try buildRequestBody(
                prompt: prompt,
                firstFrameBase64: firstJPEG.base64EncodedString(),
                lastFrameBase64: lastB64,
                aspectRatio: options.aspectRatio,
                resolution: options.resolution,
                durationSeconds: options.durationSeconds
            )

            onProgress(VeoExportProgress(
                fraction: sliceStart + sliceSpan * 0.14,
                status: "Submitting \(job.label) to Google Veo 3.1…"
            ))

            let opName = try await submitPredictLongRunning(
                modelCandidates: options.model.modelCandidates,
                apiKey: apiKey,
                body: body
            )

            // Poll until Veo finishes rendering this clip
            var videoURI: URL? = nil
            var pollCount = 0
            while videoURI == nil {
                if Task.isCancelled { throw VeoError.cancelled }
                pollCount += 1
                let pollProgress = min(0.85, 0.18 + Double(pollCount) * 0.06)
                onProgress(VeoExportProgress(
                    fraction: sliceStart + sliceSpan * pollProgress,
                    status: "Veo rendering \(job.label)… (\(pollCount * 8)s elapsed)"
                ))

                let parsed = try await pollOperation(operationName: opName, apiKey: apiKey)
                switch parsed {
                case .pending:
                    try await Task.sleep(nanoseconds: 8_000_000_000)
                case .completed(let uri):
                    videoURI = uri
                case .failed(let msg):
                    throw VeoError.operationFailed(msg)
                }
            }

            guard let downloadURI = videoURI else { throw VeoError.missingVideoURI }

            onProgress(VeoExportProgress(
                fraction: sliceStart + sliceSpan * 0.92,
                status: "Downloading \(job.label) video…"
            ))

            let clipFile = tempDir.appendingPathComponent(String(format: "clip_%02d.mp4", i))
            try await downloadVideo(from: downloadURI, apiKey: apiKey, to: clipFile)
            clipURLs.append(clipFile)
        }

        // Write single clip directly or stitch multiple clips seamlessly with native audio preserved
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }

        if clipURLs.count == 1 {
            onProgress(VeoExportProgress(fraction: 0.96, status: "Saving Veo MP4…"))
            try fm.copyItem(at: clipURLs[0], to: destinationURL)
        } else {
            onProgress(VeoExportProgress(fraction: 0.94, status: "Stitching \(clipURLs.count) AI clips with audio…"))
            try await stitchClips(clipURLs, to: destinationURL)
        }

        // Measure final output duration & file size
        let asset = AVURLAsset(url: destinationURL)
        let durationCM = (try? await asset.load(.duration)) ?? .zero
        let durationSec = max(0, CMTimeGetSeconds(durationCM))
        let attrs = try? fm.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        onProgress(VeoExportProgress(fraction: 1.0, status: "Veo animation ready!"))
        return MotionVideoExportResult(
            outputURL: destinationURL,
            durationSeconds: durationSec,
            totalFrames: Int(round(durationSec * 24.0)),
            fileSizeBytes: fileSize
        )
    }

    // MARK: - Low-Level Gemini REST Helpers

    private static func submitPredictLongRunning(
        modelCandidates: [String],
        apiKey: String,
        body: Data
    ) async throws -> String {
        var lastError: Error = VeoError.apiError(404, "No Veo model endpoint accepted the request.")

        for modelID in modelCandidates {
            guard let url = URL(string: "\(baseURL)/models/\(modelID):predictLongRunning") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 45
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            req.httpBody = body

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw VeoError.apiError(0, "Invalid HTTP response from Gemini API.")
            }

            if (200...299).contains(http.statusCode) {
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let name = obj["name"] as? String, !name.isEmpty {
                    return name
                }
                throw VeoError.operationFailed("Gemini API did not return an operation name.")
            }

            let errText = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            lastError = VeoError.apiError(http.statusCode, errText)

            // Retry next model candidate only if this model ID isn't found (404)
            if http.statusCode != 404 {
                throw lastError
            }
        }
        throw lastError
    }

    private static func pollOperation(operationName: String, apiKey: String) async throws -> ParsedOperation {
        let cleanName = operationName.hasPrefix("/") ? String(operationName.dropFirst()) : operationName
        guard let url = URL(string: "\(baseURL)/\(cleanName)") else {
            throw VeoError.operationFailed("Invalid operation path: \(operationName)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 30
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw VeoError.apiError(0, "Invalid HTTP response while polling Veo.")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw VeoError.apiError(http.statusCode, errText)
        }
        return try parseOperationResponse(data: data)
    }

    private static func downloadVideo(from uri: URL, apiKey: String, to destination: URL) async throws {
        var req = URLRequest(url: uri)
        req.httpMethod = "GET"
        req.timeoutInterval = 120
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        let (tempFile, resp) = try await URLSession.shared.download(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw VeoError.apiError(code, "Failed to download generated Veo video.")
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: tempFile, to: destination)
    }

    private static func stitchClips(_ urls: [URL], to destination: URL) async throws {
        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw VeoError.stitchingFailed("Could not create video composition track.")
        }
        let compAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var cursor = CMTime.zero
        for url in urls {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let timeRange = CMTimeRange(start: .zero, duration: duration)

            if let vTrack = try await asset.loadTracks(withMediaType: .video).first {
                try compVideo.insertTimeRange(timeRange, of: vTrack, at: cursor)
            }
            if let aTrack = try await asset.loadTracks(withMediaType: .audio).first {
                try? compAudio?.insertTimeRange(timeRange, of: aTrack, at: cursor)
            }
            cursor = CMTimeAdd(cursor, duration)
        }

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw VeoError.stitchingFailed("Could not initialize AVAssetExportSession.")
        }
        exporter.outputURL = destination
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true

        await exporter.export()
        if exporter.status != .completed {
            throw VeoError.stitchingFailed(exporter.error?.localizedDescription ?? "Export session failed.")
        }
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = root["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return msg
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? String(raw!.prefix(260)) : nil
    }
}
