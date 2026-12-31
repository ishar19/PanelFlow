import Foundation
import AppKit
import CoreGraphics
import ImageIO
import AVFoundation

enum LocalMLXModelOption: String, CaseIterable, Identifiable {
    case wan22TI2V5BQ8 = "Wan 2.2 5B (8-bit)"
    case ltx23Custom = "LTX-2.3 (Custom Repo)"

    var id: String { rawValue }

    var defaultRepoID: String {
        switch self {
        case .wan22TI2V5BQ8: return "Anes1032/Wan2.2-TI2V-5B-mlx-q8"
        case .ltx23Custom: return "prince-canuma/LTX-2.3-distilled"
        }
    }

    var localFolderName: String {
        switch self {
        case .wan22TI2V5BQ8: return "Wan2.2-TI2V-5B-mlx-q8"
        case .ltx23Custom: return "LTX-2.3-Custom"
        }
    }

    var subtitle: String {
        switch self {
        case .wan22TI2V5BQ8:
            return "Apache 2.0 · Best for 24 GB+ Apple Silicon (~19 GB one-time download)"
        case .ltx23Custom:
            return "Advanced · Any MLX LTX-2/2.3 repo (supports Panel → Next & Audio)"
        }
    }
}

enum LocalMLXQualityPreset: String, CaseIterable, Identifiable {
    case fast = "Fast"
    case balanced = "Balanced"
    case high = "High"

    var id: String { rawValue }

    /// Exact multiples of 64 (valid for both Wan 2.2 `32x` and LTX-2 `64x` requirements).
    func dimensions(for aspect: VeoAspectRatio) -> (width: Int, height: Int) {
        switch (self, aspect) {
        case (.fast, .wide16x9): return (576, 320)
        case (.fast, .vertical9x16): return (320, 576)
        case (.balanced, .wide16x9): return (768, 448)
        case (.balanced, .vertical9x16): return (448, 768)
        case (.high, .wide16x9): return (832, 512)
        case (.high, .vertical9x16): return (512, 832)
        }
    }

    var wanSteps: Int {
        switch self {
        case .fast: return 18
        case .balanced: return 25
        case .high: return 32
        }
    }
}

enum LocalMLXScope: String, CaseIterable, Identifiable {
    case activePanel = "Active Panel"
    case currentPage = "Whole Page"

    var id: String { rawValue }
}

struct LocalMLXExportOptions {
    var model: LocalMLXModelOption = .wan22TI2V5BQ8
    var customModelRepo: String = ""
    var scope: LocalMLXScope = .activePanel
    var aspectRatio: VeoAspectRatio = .wide16x9
    var quality: LocalMLXQualityPreset = .fast
    /// Must satisfy both `4n+1` (Wan 2.2) and `8n+1` (LTX-2): 49 (~2s), 73 (~3s), 97 (~4s) @ 24fps.
    var numFrames: Int = 49
    var customDirection: String = ""
    var includeDialogueContext: Bool = true
    var enableAudioForLTX: Bool = false
    var detectionSettings: PanelDetectionSettings = PanelDetectionSettings()
}

struct LocalMLXProgress {
    let fraction: Double
    let status: String
}

enum LocalMLXError: LocalizedError {
    case appleSiliconRequired
    case pythonNotFound
    case runtimeNotInstalled
    case setupFailed(String)
    case downloadFailed(String)
    case generationFailed(String)
    case noPanelsAvailable
    case frameEncodingFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .appleSiliconRequired:
            return "Free Local AI Video (MLX) requires an Apple Silicon Mac (M1–M5)."
        case .pythonNotFound:
            return "Python 3.11+ was not found. Install it with: brew install python@3.12"
        case .runtimeNotInstalled:
            return "The free local MLX engine isn't installed yet. Click 'Install Free AI Engine' first."
        case .setupFailed(let msg):
            return "Local MLX engine setup failed: \(msg)"
        case .downloadFailed(let msg):
            return "Model weight download failed: \(msg)"
        case .generationFailed(let msg):
            return "Local AI video generation failed: \(msg)"
        case .noPanelsAvailable:
            return "No panels were found on the current page."
        case .frameEncodingFailed:
            return "Could not crop and encode the comic panel frame."
        case .cancelled:
            return "Local AI video generation was cancelled."
        }
    }
}

/// Free, 100% local Apple Silicon AI video generator powered by Apple MLX (`Blaizzy/mlx-video`).
/// Runs open-weight Wan 2.2 TI2V-5B (8-bit, Apache 2.0) or custom LTX-2.3 MLX models offline with zero API keys.
final class LocalMLXVideoService {

    static let comicNegativePrompt =
        "blurry, distorted, low quality, flickering, warped face, extra limbs, corrupted text, watermark, frozen still frame"

    static var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("PanelFlow", isDirectory: true)
    }

    static var venvDir: URL {
        appSupportDir.appendingPathComponent("mlx-video-venv", isDirectory: true)
    }

    static var venvPythonURL: URL {
        venvDir.appendingPathComponent("bin/python")
    }

    static var wanCLIURL: URL {
        venvDir.appendingPathComponent("bin/mlx_video.wan_2.generate")
    }

    static var ltxCLIURL: URL {
        venvDir.appendingPathComponent("bin/mlx_video.ltx_2.generate")
    }

    static var modelsRootDir: URL {
        appSupportDir.appendingPathComponent("models", isDirectory: true)
    }

    static func modelDirectory(for option: LocalMLXModelOption) -> URL {
        modelsRootDir.appendingPathComponent(option.localFolderName, isDirectory: true)
    }

    static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    static var systemRAMGB: Int {
        Int(round(Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0))
    }

    static var isRuntimeInstalled: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: venvPythonURL.path)
            && fm.isExecutableFile(atPath: wanCLIURL.path)
    }

    static func isModelDownloaded(for option: LocalMLXModelOption) -> Bool {
        let dir = modelDirectory(for: option)
        let fm = FileManager.default
        switch option {
        case .wan22TI2V5BQ8:
            return fm.fileExists(atPath: dir.appendingPathComponent("model.safetensors").path)
                && fm.fileExists(atPath: dir.appendingPathComponent("t5_encoder.safetensors").path)
                && fm.fileExists(atPath: dir.appendingPathComponent("vae.safetensors").path)
        case .ltx23Custom:
            return false // Custom HF repo uses Hugging Face cache directly
        }
    }

    /// Finds an installed Python 3.11+ binary on macOS.
    static func findSystemPython311Plus() -> String? {
        let candidates = [
            "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/bin/python3.13",
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.13",
            "/opt/homebrew/bin/python3.11",
            "/opt/homebrew/bin/python3.14",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ]
        let fm = FileManager.default
        for path in candidates where fm.isExecutableFile(atPath: path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["-c", "import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            if (try? p.run()) != nil {
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    return path
                }
            }
        }
        return nil
    }

    // MARK: - Command Builders (Tested Pure Functions)

    static func buildWanArguments(
        modelDir: URL,
        prompt: String,
        imageURL: URL,
        outputURL: URL,
        width: Int,
        height: Int,
        numFrames: Int,
        steps: Int,
        useConservativeTiling: Bool
    ) -> [String] {
        // Align numFrames strictly to 4n+1 as required by Wan 2.2
        let validFrames = max(5, ((max(5, numFrames) - 1) / 4) * 4 + 1)
        return [
            "--model-dir", modelDir.path,
            "--prompt", prompt,
            "--negative-prompt", comicNegativePrompt,
            "--image", imageURL.path,
            "--width", "\(width)",
            "--height", "\(height)",
            "--num-frames", "\(validFrames)",
            "--steps", "\(steps)",
            "--tiling", useConservativeTiling ? "conservative" : "auto",
            "--output-path", outputURL.path
        ]
    }

    static func buildLTXArguments(
        modelRepo: String,
        prompt: String,
        imageURL: URL,
        endImageURL: URL?,
        outputURL: URL,
        width: Int,
        height: Int,
        numFrames: Int,
        enableAudio: Bool,
        useConservativeTiling: Bool
    ) -> [String] {
        // Align numFrames strictly to 8n+1 as required by LTX-2
        let validFrames = max(9, ((max(9, numFrames) - 1) / 8) * 8 + 1)
        var args = [
            "--pipeline", "distilled",
            "--model-repo", modelRepo,
            "--prompt", prompt,
            "--image", imageURL.path,
            "--width", "\(width)",
            "--height", "\(height)",
            "--num-frames", "\(validFrames)",
            "--tiling", useConservativeTiling ? "conservative" : "auto",
            "--output-path", outputURL.path
        ]
        if let endImageURL {
            args.append(contentsOf: ["--end-image", endImageURL.path])
        }
        if enableAudio {
            args.append("--audio")
        }
        return args
    }

    /// Crops a comic panel and frames it cleanly to exact target dimensions without stretching.
    static func preparePanelFramePNG(
        pageURL: URL,
        panelRect: NormalizedRect,
        width: Int,
        height: Int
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

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let pw = CGFloat(panelCG.width)
        let ph = CGFloat(panelCG.height)
        let scale = min(CGFloat(width) / max(1, pw), CGFloat(height) / max(1, ph))
        let drawW = pw * scale
        let drawH = ph * scale
        let drawRect = CGRect(
            x: (CGFloat(width) - drawW) * 0.5,
            y: (CGFloat(height) - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        ctx.interpolationQuality = .high
        ctx.draw(panelCG, in: drawRect)

        guard let composed = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: composed)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - One-Click Runtime Setup

    static func installRuntime(
        onProgress: @escaping @Sendable (LocalMLXProgress) -> Void
    ) async throws {
        guard isAppleSilicon else { throw LocalMLXError.appleSiliconRequired }
        guard let pyBin = findSystemPython311Plus() else { throw LocalMLXError.pythonNotFound }

        let fm = FileManager.default
        try fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)

        if !fm.isExecutableFile(atPath: venvPythonURL.path) {
            onProgress(LocalMLXProgress(fraction: 0.10, status: "Creating isolated Python environment…"))
            try await runStreamingProcess(
                executable: pyBin,
                arguments: ["-m", "venv", venvDir.path]
            ) { _ in }
        }

        onProgress(LocalMLXProgress(fraction: 0.28, status: "Upgrading pip & wheel…"))
        try await runStreamingProcess(
            executable: venvPythonURL.path,
            arguments: ["-m", "pip", "install", "--upgrade", "pip", "wheel", "setuptools"]
        ) { _ in }

        onProgress(LocalMLXProgress(fraction: 0.50, status: "Installing Apple MLX & mlx-video (this takes ~1 min)…"))
        try await runStreamingProcess(
            executable: venvPythonURL.path,
            arguments: [
                "-m", "pip", "install", "--upgrade",
                "mlx>=0.22.0",
                "huggingface_hub[hf_xet]",
                "sentencepiece",
                "protobuf",
                "git+https://github.com/Blaizzy/mlx-video.git"
            ]
        ) { line in
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.hasPrefix("Collecting ") || clean.hasPrefix("Downloading ") || clean.hasPrefix("Installing ") {
                onProgress(LocalMLXProgress(fraction: 0.72, status: String(clean.prefix(76))))
            }
        }

        guard isRuntimeInstalled else {
            throw LocalMLXError.setupFailed("mlx-video CLI entrypoints were not created.")
        }
        onProgress(LocalMLXProgress(fraction: 1.0, status: "Free Local AI (MLX) engine ready!"))
    }

    // MARK: - End-to-End Local Generation & Stitching

    static func generateAndExport(
        page: ComicPage,
        activePanelIndex: Int,
        options: LocalMLXExportOptions,
        to destinationURL: URL,
        onProgress: @escaping @Sendable (LocalMLXProgress) -> Void
    ) async throws -> MotionVideoExportResult {
        guard isAppleSilicon else { throw LocalMLXError.appleSiliconRequired }
        guard isRuntimeInstalled else { throw LocalMLXError.runtimeNotInstalled }

        var panels = page.panels
        if panels.isEmpty || page.analysisState != .ready {
            onProgress(LocalMLXProgress(fraction: 0.03, status: "Detecting panels on Page \(page.index + 1)…"))
            panels = PanelDetector.detectPanels(imageURL: page.imageURL, settings: options.detectionSettings)
        }
        guard !panels.isEmpty else { throw LocalMLXError.noPanelsAvailable }

        let safeIdx = min(max(0, activePanelIndex), panels.count - 1)
        let targetPanels: [(label: String, panel: ComicPanel)]
        switch options.scope {
        case .activePanel:
            targetPanels = [("Panel \(safeIdx + 1)", panels[safeIdx])]
        case .currentPage:
            targetPanels = panels.enumerated().map { ("Panel \($0.offset + 1)/\(panels.count)", $0.element) }
        }

        // Ensure Wan 2.2 local weights are downloaded once into Application Support
        if options.model == .wan22TI2V5BQ8 && !isModelDownloaded(for: .wan22TI2V5BQ8) {
            try await ensureWanModelDownloaded(onProgress: onProgress)
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("PanelFlowMLX-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dims = options.quality.dimensions(for: options.aspectRatio)
        let conservativeTiling = systemRAMGB <= 24
        var clipURLs: [URL] = []

        for (i, item) in targetPanels.enumerated() {
            if Task.isCancelled { throw LocalMLXError.cancelled }

            let sliceStart = 0.08 + Double(i) / Double(targetPanels.count) * 0.84
            let sliceSpan = 0.84 / Double(targetPanels.count)

            onProgress(LocalMLXProgress(
                fraction: sliceStart,
                status: "Framing \(item.label) (\(dims.width)×\(dims.height))…"
            ))

            guard let pngData = preparePanelFramePNG(
                pageURL: page.imageURL,
                panelRect: item.panel.rect,
                width: dims.width,
                height: dims.height
            ) else {
                throw LocalMLXError.frameEncodingFailed
            }

            let frameFile = tempDir.appendingPathComponent(String(format: "panel_%02d.png", i))
            try pngData.write(to: frameFile)

            let clipOut = tempDir.appendingPathComponent(String(format: "clip_%02d.mp4", i))
            let prompt = VeoAnimationService.buildPrompt(
                for: item.panel,
                nextPanel: nil,
                customDirection: options.customDirection,
                includeDialogueContext: options.includeDialogueContext
            )

            let execPath: String
            let args: [String]
            switch options.model {
            case .wan22TI2V5BQ8:
                execPath = wanCLIURL.path
                args = buildWanArguments(
                    modelDir: modelDirectory(for: .wan22TI2V5BQ8),
                    prompt: prompt,
                    imageURL: frameFile,
                    outputURL: clipOut,
                    width: dims.width,
                    height: dims.height,
                    numFrames: options.numFrames,
                    steps: options.quality.wanSteps,
                    useConservativeTiling: conservativeTiling
                )
            case .ltx23Custom:
                execPath = ltxCLIURL.path
                let repo = options.customModelRepo.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedRepo = repo.isEmpty ? options.model.defaultRepoID : repo
                args = buildLTXArguments(
                    modelRepo: resolvedRepo,
                    prompt: prompt,
                    imageURL: frameFile,
                    endImageURL: nil,
                    outputURL: clipOut,
                    width: dims.width,
                    height: dims.height,
                    numFrames: options.numFrames,
                    enableAudio: options.enableAudioForLTX,
                    useConservativeTiling: conservativeTiling
                )
            }

            onProgress(LocalMLXProgress(
                fraction: sliceStart + sliceSpan * 0.08,
                status: "Running \(options.model.rawValue) on Apple Silicon for \(item.label)…"
            ))

            try await runStreamingProcess(executable: execPath, arguments: args) { line in
                let trimmed = stripANSI(line).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }

                // Parse tqdm step progress (e.g. "12/25") if present
                if let match = parseStepProgress(trimmed) {
                    let frac = sliceStart + sliceSpan * (0.20 + 0.68 * match.fraction)
                    onProgress(LocalMLXProgress(
                        fraction: frac,
                        status: "Denoising \(item.label): step \(match.current)/\(match.total)…"
                    ))
                } else if trimmed.localizedCaseInsensitiveContains("Loading T5")
                            || trimmed.localizedCaseInsensitiveContains("Loading text") {
                    onProgress(LocalMLXProgress(fraction: sliceStart + sliceSpan * 0.12, status: "Encoding prompt for \(item.label)…"))
                } else if trimmed.localizedCaseInsensitiveContains("Loading model")
                            || trimmed.localizedCaseInsensitiveContains("Loading transformer") {
                    onProgress(LocalMLXProgress(fraction: sliceStart + sliceSpan * 0.18, status: "Loading MLX video model into Apple GPU…"))
                } else if trimmed.localizedCaseInsensitiveContains("Decoding")
                            || trimmed.localizedCaseInsensitiveContains("VAE") {
                    onProgress(LocalMLXProgress(fraction: sliceStart + sliceSpan * 0.90, status: "Decoding \(item.label) frames…"))
                }
            }

            guard fm.fileExists(atPath: clipOut.path) else {
                throw LocalMLXError.generationFailed("Output clip was not created for \(item.label).")
            }
            clipURLs.append(clipOut)
        }

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }

        if clipURLs.count == 1 {
            onProgress(LocalMLXProgress(fraction: 0.96, status: "Saving MP4…"))
            try fm.copyItem(at: clipURLs[0], to: destinationURL)
        } else {
            onProgress(LocalMLXProgress(fraction: 0.94, status: "Stitching \(clipURLs.count) AI clips…"))
            try await stitchClips(clipURLs, to: destinationURL)
        }

        let asset = AVURLAsset(url: destinationURL)
        let durationCM = (try? await asset.load(.duration)) ?? .zero
        let durationSec = max(0, CMTimeGetSeconds(durationCM))
        let attrs = try? fm.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        onProgress(LocalMLXProgress(fraction: 1.0, status: "Free Local AI video ready!"))
        return MotionVideoExportResult(
            outputURL: destinationURL,
            durationSeconds: durationSec,
            totalFrames: Int(round(durationSec * 24.0)),
            fileSizeBytes: fileSize
        )
    }

    // MARK: - Model Download & Subprocess Helpers

    private static func ensureWanModelDownloaded(
        onProgress: @escaping @Sendable (LocalMLXProgress) -> Void
    ) async throws {
        let targetDir = modelDirectory(for: .wan22TI2V5BQ8)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        onProgress(LocalMLXProgress(
            fraction: 0.05,
            status: "First-time download: Wan 2.2 5B 8-bit weights (~19 GB, cached for offline use)…"
        ))

        let pyScript = """
        from huggingface_hub import snapshot_download
        import sys
        snapshot_download(
            repo_id="\(LocalMLXModelOption.wan22TI2V5BQ8.defaultRepoID)",
            local_dir=sys.argv[1],
        )
        print("MODEL_DOWNLOAD_COMPLETE", flush=True)
        """

        do {
            try await runStreamingProcess(
                executable: venvPythonURL.path,
                arguments: ["-u", "-c", pyScript, targetDir.path]
            ) { line in
                let clean = stripANSI(line).trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.contains("%") || clean.localizedCaseInsensitiveContains("Fetching") || clean.localizedCaseInsensitiveContains("safetensors") {
                    onProgress(LocalMLXProgress(fraction: 0.07, status: "Downloading Wan 2.2: \(String(clean.prefix(68)))"))
                }
            }
        } catch LocalMLXError.cancelled {
            throw LocalMLXError.cancelled
        } catch {
            throw LocalMLXError.downloadFailed(error.localizedDescription)
        }
    }

    private static func runStreamingProcess(
        executable: String,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void
    ) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        // Ensure Homebrew ffmpeg and venv bin are visible to mlx-video
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(venvDir.appendingPathComponent("bin").path):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        final class OutputCollector: @unchecked Sendable {
            private let lock = NSLock()
            var tailLines: [String] = []
            var buffer = ""

            func append(_ chunk: String, emit: (String) -> Void) {
                lock.lock()
                buffer += chunk
                let parts = buffer.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                if parts.count > 1 {
                    for line in parts.dropLast() {
                        let s = line.trimmingCharacters(in: .whitespaces)
                        if !s.isEmpty {
                            tailLines.append(s)
                            if tailLines.count > 25 { tailLines.removeFirst() }
                            emit(s)
                        }
                    }
                    buffer = parts.last ?? ""
                }
                lock.unlock()
            }

            func lastErrorSummary() -> String {
                lock.lock()
                defer { lock.unlock() }
                return tailLines.suffix(4).joined(separator: " | ")
            }
        }

        let collector = OutputCollector()
        let readHandle = pipe.fileHandleForReading
        readHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                collector.append(text, emit: onLine)
            }
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { proc in
                    readHandle.readabilityHandler = nil
                    if proc.terminationReason == .uncaughtSignal || Task.isCancelled {
                        cont.resume(throwing: LocalMLXError.cancelled)
                    } else if proc.terminationStatus == 0 {
                        cont.resume(returning: ())
                    } else {
                        let summary = collector.lastErrorSummary()
                        cont.resume(throwing: LocalMLXError.generationFailed(
                            summary.isEmpty ? "Process exited with code \(proc.terminationStatus)" : summary
                        ))
                    }
                }
                do {
                    try process.run()
                } catch {
                    readHandle.readabilityHandler = nil
                    cont.resume(throwing: LocalMLXError.setupFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private static func stitchClips(_ urls: [URL], to destination: URL) async throws {
        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw LocalMLXError.generationFailed("Could not create video composition track.")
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
            throw LocalMLXError.generationFailed("Could not initialize AVAssetExportSession.")
        }
        exporter.outputURL = destination
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        await exporter.export()
        if exporter.status != .completed {
            throw LocalMLXError.generationFailed(exporter.error?.localizedDescription ?? "Clip stitching failed.")
        }
    }

    private static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: #"\u{001B}\[[0-9;]*[a-zA-Z]"#, with: "", options: .regularExpression)
    }

    static func parseStepProgress(_ line: String) -> (current: Int, total: Int, fraction: Double)? {
        guard let regex = try? NSRegularExpression(pattern: #"\b(\d{1,3})/(\d{1,3})\b"#) else { return nil }
        let ns = line as NSString
        guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              let cur = Int(ns.substring(with: m.range(at: 1))),
              let tot = Int(ns.substring(with: m.range(at: 2))),
              tot >= 5, tot <= 100, cur <= tot else {
            return nil
        }
        return (cur, tot, Double(cur) / Double(tot))
    }
}
