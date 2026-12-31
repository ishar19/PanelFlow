import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Clean modal sheet for configuring and exporting a panel-by-panel MP4 motion comic video.
struct MotionVideoExportSheet: View {
    @ObservedObject var vm: ComicReaderViewModel
    @Environment(\.dismiss) private var dismiss

    enum ExportEngine: String, CaseIterable, Identifiable {
        case localMotion = "Local Motion"
        case freeLocalAI = "Free Local AI"
        case googleVeo = "Veo 3.1 Cloud"
        var id: String { rawValue }
    }

    enum PageScope: String, CaseIterable, Identifiable {
        case currentPage = "Current Page"
        case customRange = "Page Range"
        case fullComic = "Full Comic"
        var id: String { rawValue }
    }

    @State private var engine: ExportEngine = .localMotion

    // Local Motion state
    @State private var scope: PageScope = .currentPage
    @State private var startPage: Int = 1
    @State private var endPage: Int = 1
    @State private var preset: VideoAspectPreset = .landscape1080
    @State private var visualStyle: VideoVisualStyle = .spotlight
    @State private var speedMultiplier: Double = 1.0
    @State private var kenBurns: Bool = true
    @State private var establishingShot: Bool = false
    @State private var burnCaptions: Bool = false

    // Free Local AI (Apple MLX) state
    @State private var mlxRuntimeReady: Bool = LocalMLXVideoService.isRuntimeInstalled
    @State private var mlxModel: LocalMLXModelOption = .wan22TI2V5BQ8
    @State private var mlxCustomRepo: String = ""
    @State private var mlxScope: LocalMLXScope = .activePanel
    @State private var mlxAspect: VeoAspectRatio = .wide16x9
    @State private var mlxQuality: LocalMLXQualityPreset = .fast
    @State private var mlxFrames: Int = 49
    @State private var mlxDirection: String = ""
    @State private var mlxIncludeDialogue: Bool = true
    @State private var mlxAudioLTX: Bool = false

    // Google Veo 3.1 state
    @State private var geminiAPIKey: String = ""
    @State private var veoModel: VeoModelOption = .fast
    @State private var veoMode: VeoAnimationMode = .activePanel
    @State private var veoAspect: VeoAspectRatio = .wide16x9
    @State private var veoResolution: VeoResolution = .p720
    @State private var veoDuration: Int = 6
    @State private var veoDirection: String = ""
    @State private var veoIncludeDialogue: Bool = true

    @State private var isExporting: Bool = false
    @State private var progressFraction: Double = 0.0
    @State private var progressStatus: String = ""
    @State private var exportResult: MotionVideoExportResult? = nil
    @State private var exportError: String? = nil
    @State private var exportTask: Task<Void, Never>? = nil

    private var selectedZeroBasedRange: ClosedRange<Int> {
        let maxIdx = max(0, vm.totalPages - 1)
        switch scope {
        case .currentPage:
            let cur = min(maxIdx, max(0, vm.cursor.pageIndex))
            return cur...cur
        case .customRange:
            let lo = min(maxIdx, max(0, startPage - 1))
            let hi = min(maxIdx, max(lo, endPage - 1))
            return lo...hi
        case .fullComic:
            return 0...maxIdx
        }
    }

    private var currentOptions: MotionVideoExportOptions {
        MotionVideoExportOptions(
            pageRange: selectedZeroBasedRange,
            preset: preset,
            visualStyle: visualStyle,
            fps: 30,
            speedMultiplier: speedMultiplier,
            smartOCRPacing: vm.smartOCRPacing,
            fixedDwellSeconds: vm.fixedDwellSeconds,
            kenBurnsEnabled: kenBurns,
            establishingShotEnabled: establishingShot,
            burnCaptions: burnCaptions,
            detectionSettings: vm.detectionSettings
        )
    }

    private var estimatedDurationText: String {
        let secs = Int(round(MotionVideoExporter.estimateDuration(pages: vm.pages, options: currentOptions)))
        let mins = secs / 60
        let rem = secs % 60
        return String(format: "%d:%02d", mins, rem)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("Export Motion Video")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                Spacer()
                Button {
                    cancelAndDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().opacity(0.16)

            if let result = exportResult {
                completedView(result: result)
            } else if isExporting {
                exportingView
            } else {
                VStack(spacing: 0) {
                    // Engine switcher: Local on-device Motion vs. Google Veo 3.1 AI Video
                    pillSegmentedRow(items: ExportEngine.allCases, selected: engine) {
                        engine = $0
                        exportError = nil
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 14)

                    if engine == .localMotion {
                        configurationForm
                    } else if engine == .freeLocalAI {
                        localMLXConfigurationForm
                    } else {
                        veoConfigurationForm
                    }
                }
            }
        }
        .frame(width: 520)
        .background(Color(red: 0.065, green: 0.068, blue: 0.084))
        .preferredColorScheme(.dark)
        .onAppear {
            let cur = vm.cursor.pageIndex + 1
            startPage = cur
            endPage = min(vm.totalPages, cur + 4)
            speedMultiplier = vm.speedMultiplier
            kenBurns = vm.kenBurnsEnabled
            establishingShot = vm.establishingShotEnabled
            burnCaptions = vm.showCaptions
            geminiAPIKey = VeoAnimationService.savedAPIKey
            mlxRuntimeReady = LocalMLXVideoService.isRuntimeInstalled
            switch vm.stageStyle {
            case .spotlight: visualStyle = .spotlight
            case .cleanCrop: visualStyle = .focus
            case .normal: visualStyle = .normal
            }
        }
        .onDisappear {
            exportTask?.cancel()
        }
    }

    // MARK: - Settings Form

    private var configurationForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 1. Page Scope
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("PAGES")
                pillSegmentedRow(items: PageScope.allCases, selected: scope) { scope = $0 }

                if scope == .customRange && vm.totalPages > 1 {
                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Text("From")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Stepper(value: $startPage, in: 1...max(1, vm.totalPages)) {
                                Text("Page \(startPage)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .frame(width: 66, alignment: .leading)
                            }
                            .onChange(of: startPage) { _, newVal in
                                if endPage < newVal { endPage = newVal }
                            }
                        }

                        Spacer()

                        HStack(spacing: 6) {
                            Text("To")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Stepper(value: $endPage, in: startPage...max(startPage, vm.totalPages)) {
                                Text("Page \(endPage)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .frame(width: 66, alignment: .leading)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            // 2. Format & Resolution
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("FORMAT")
                pillSegmentedRow(items: VideoAspectPreset.allCases, selected: preset) { preset = $0 }
                Text(preset.subtitle + " · 30 fps H.264 MP4")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            // 3. Visual Style & Speed
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("STYLE")
                    pillSegmentedRow(items: VideoVisualStyle.allCases, selected: visualStyle) { visualStyle = $0 }
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("SPEED")
                    HStack(spacing: 3) {
                        ForEach([0.75, 1.0, 1.25, 1.5], id: \.self) { mult in
                            let isSel = abs(speedMultiplier - mult) < 0.01
                            Button {
                                speedMultiplier = mult
                            } label: {
                                Text(String(format: "%.2gx", mult))
                                    .font(.system(size: 10.5, weight: isSel ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(isSel ? .black : .secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(isSel ? Color.orange : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }
            }

            // 4. Motion & Caption Toggles
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Ken Burns Slow Zoom", isOn: $kenBurns)
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                if visualStyle != .normal {
                    Toggle("Full-Page Establishing Shot", isOn: $establishingShot)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                    Toggle("Burn-in OCR Dialogue Captions", isOn: $burnCaptions)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            if let exportError {
                Text(exportError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red.opacity(0.9))
            }

            // Footer summary + Export button
            HStack {
                let pageCount = selectedZeroBasedRange.count
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(pageCount) page\(pageCount == 1 ? "" : "s") · est. \(estimatedDurationText)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Hardware H.264 MP4")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                Button {
                    chooseDestinationAndExport()
                } label: {
                    Label("Export MP4…", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .padding(20)
    }

    // MARK: - Free Local AI (Apple MLX) Form

    private var mlxClipCount: Int {
        mlxScope == .activePanel ? 1 : activePagePanelCount
    }

    private var localMLXConfigurationForm: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Runtime status banner
            HStack(spacing: 10) {
                Circle()
                    .fill(mlxRuntimeReady ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    Text(mlxRuntimeReady ? "Apple MLX Video Engine Ready · 100% Free & Offline" : "Free Local AI Engine Not Installed")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(mlxRuntimeReady
                         ? (LocalMLXVideoService.isModelDownloaded(for: mlxModel)
                            ? "Wan 2.2 5B weights cached locally · \(LocalMLXVideoService.systemRAMGB) GB Unified Memory"
                            : "Zero API keys · First run caches open weights locally (\(LocalMLXVideoService.systemRAMGB) GB RAM)")
                         : "One-click install into isolated venv (~1 min, no API key or billing needed)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !mlxRuntimeReady {
                    Button {
                        installLocalMLXRuntime()
                    } label: {
                        Text("Install Engine")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(11)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08), lineWidth: 1))

            // 1. Open-Weight Model Picker
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("FREE OPEN-WEIGHT MODEL (APACHE 2.0 / MLX)")
                pillSegmentedRow(items: LocalMLXModelOption.allCases, selected: mlxModel) { mlxModel = $0 }
                Text(mlxModel.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                if mlxModel == .ltx23Custom {
                    TextField("Hugging Face repo ID or local path (e.g. prince-canuma/LTX-2.3-distilled)", text: $mlxCustomRepo)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }
            }

            // 2. Scope (Active Panel vs Whole Page)
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("SCOPE (PAGE \(vm.cursor.pageIndex + 1) · PANEL \(vm.cursor.panelIndex + 1) OF \(activePagePanelCount))")
                pillSegmentedRow(items: LocalMLXScope.allCases, selected: mlxScope) { mlxScope = $0 }
            }

            // 3. Aspect, Quality, Length
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("ASPECT")
                    HStack(spacing: 2) {
                        ForEach(VeoAspectRatio.allCases) { ar in
                            let isSel = ar == mlxAspect
                            Button { mlxAspect = ar } label: {
                                Text(ar.rawValue)
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(isSel ? .black : .white.opacity(0.75))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(isSel ? Color.orange : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2.5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("QUALITY")
                    pillSegmentedRow(items: LocalMLXQualityPreset.allCases, selected: mlxQuality) { mlxQuality = $0 }
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("LENGTH")
                    HStack(spacing: 2) {
                        ForEach([(49, "2s"), (73, "3s"), (97, "4s")], id: \.0) { frames, label in
                            let isSel = mlxFrames == frames
                            Button { mlxFrames = frames } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(isSel ? .black : .white.opacity(0.75))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(isSel ? Color.orange : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2.5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }
            }

            // 4. Direction + toggles
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("MOTION DIRECTION (OPTIONAL)")
                TextField("e.g. billowing cape, glowing energy aura, subtle camera dolly-in…", text: $mlxDirection)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))

                HStack(spacing: 16) {
                    Toggle("Use panel OCR dialogue context", isOn: $mlxIncludeDialogue)
                        .font(.system(size: 11.5))
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                    if mlxModel == .ltx23Custom {
                        Toggle("Generate AI Audio", isOn: $mlxAudioLTX)
                            .font(.system(size: 11.5))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                }
            }

            if let exportError {
                Text(exportError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Footer
            HStack {
                let dims = mlxQuality.dimensions(for: mlxAspect)
                let secsPerClip = Int(round(Double(mlxFrames) / 24.0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(mlxClipCount) clip\(mlxClipCount == 1 ? "" : "s") · \(dims.width)×\(dims.height) · ~\(mlxClipCount * secsPerClip)s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Free On-Device Apple Silicon GPU (MLX)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                Button {
                    chooseDestinationAndGenerateLocalMLX()
                } label: {
                    Label("Generate Free AI…", systemImage: "cpu.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(!mlxRuntimeReady)
            }
            .padding(.top, 2)
        }
        .padding(20)
    }

    // MARK: - Google Veo 3.1 AI Video Form

    private var activePagePanelCount: Int {
        guard vm.pages.indices.contains(vm.cursor.pageIndex) else { return 0 }
        return max(1, vm.pages[vm.cursor.pageIndex].panels.count)
    }

    private var veoClipCount: Int {
        switch veoMode {
        case .activePanel, .panelToPanel: return 1
        case .currentPage: return activePagePanelCount
        }
    }

    private var effectiveVeoDuration: Int {
        veoMode == .panelToPanel ? 8 : veoDuration
    }

    private var veoConfigurationForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Gemini API Key
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionLabel("GEMINI API KEY")
                    Spacer()
                    Button {
                        if let url = URL(string: "https://aistudio.google.com/apikey") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("Get API Key")
                            Image(systemName: "arrow.up.right.square")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }

                SecureField("AIzaSy… (saved locally on this Mac only)", text: $geminiAPIKey)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.10), lineWidth: 1))
            }

            // 2. Animation Scope (Active Panel / Panel → Next / Whole Page)
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("ANIMATION MODE (PAGE \(vm.cursor.pageIndex + 1) · PANEL \(vm.cursor.panelIndex + 1) OF \(activePagePanelCount))")
                pillSegmentedRow(items: VeoAnimationMode.allCases, selected: veoMode) { veoMode = $0 }
                Text(veoMode.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 3. Veo Model
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("MODEL")
                pillSegmentedRow(items: VeoModelOption.allCases, selected: veoModel) { veoModel = $0 }
                Text(veoModel.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            // 4. Aspect, Resolution, Clip Duration
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("ASPECT")
                    HStack(spacing: 2) {
                        ForEach(VeoAspectRatio.allCases) { ar in
                            let isSel = ar == veoAspect
                            Button { veoAspect = ar } label: {
                                Text(ar.rawValue)
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(isSel ? .black : .white.opacity(0.75))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(isSel ? Color.orange : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2.5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("RES")
                    pillSegmentedRow(items: VeoResolution.allCases, selected: veoResolution) { veoResolution = $0 }
                }

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("CLIP LENGTH")
                    HStack(spacing: 2) {
                        ForEach([4, 6, 8], id: \.self) { secs in
                            let isSel = effectiveVeoDuration == secs
                            let disabled = veoMode == .panelToPanel && secs != 8
                            Button { veoDuration = secs } label: {
                                Text("\(secs)s")
                                    .font(.system(size: 11, weight: isSel ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(isSel ? .black : (disabled ? .secondary.opacity(0.4) : .white.opacity(0.75)))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(isSel ? Color.orange : Color.clear))
                            }
                            .buttonStyle(.plain)
                            .disabled(disabled)
                        }
                    }
                    .padding(2.5)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }
            }

            // 5. Creative Direction + OCR Context Toggle
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("MOTION & AUDIO DIRECTION (OPTIONAL)")
                TextField("e.g. dramatic rain, billowing cape, glowing energy, cinematic camera push…", text: $veoDirection)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))

                Toggle("Include panel OCR dialogue as scene context", isOn: $veoIncludeDialogue)
                    .font(.system(size: 11.5))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            if let exportError {
                Text(exportError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Footer
            HStack {
                let totalSecs = veoClipCount * effectiveVeoDuration
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(veoClipCount) Veo clip\(veoClipCount == 1 ? "" : "s") · ~\(totalSecs)s total")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Cloud GPU · Native Audio MP4")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                Button {
                    chooseDestinationAndGenerateVeo()
                } label: {
                    Label("Generate with Veo…", systemImage: "sparkles")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 2)
        }
        .padding(20)
    }

    // MARK: - Live Exporting View

    private var exportingView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.08), lineWidth: 5)
                    .frame(width: 68, height: 68)
                Circle()
                    .trim(from: 0, to: max(0.03, progressFraction))
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 68, height: 68)
                    .animation(.easeOut(duration: 0.15), value: progressFraction)
                Text("\(Int(round(progressFraction * 100)))%")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 5) {
                Text(engine == .googleVeo
                     ? "Generating with Google Veo 3.1…"
                     : (engine == .freeLocalAI ? "Running Free Local AI (Apple MLX)…" : "Rendering Motion Comic…"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(progressStatus.isEmpty ? "Initializing video encoder…" : progressStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Cancel") {
                exportTask?.cancel()
                isExporting = false
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(34)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Export Completed View

    private func completedView(result: MotionVideoExportResult) -> some View {
        let sizeStr = ByteCountFormatter.string(fromByteCount: result.fileSizeBytes, countStyle: .file)
        let secs = Int(round(result.durationSeconds))
        let durStr = String(format: "%d:%02d", secs / 60, secs % 60)

        return VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)

            VStack(spacing: 4) {
                Text("Motion Video Ready")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("\(result.outputURL.lastPathComponent) · \(durStr) · \(sizeStr)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 10) {
                Button {
                    NSWorkspace.shared.open(result.outputURL)
                } label: {
                    Label("Play Video", systemImage: "play.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Color.orange, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([result.outputURL])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Helpers

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(.secondary)
    }

    private func pillSegmentedRow<T: Identifiable & RawRepresentable & Equatable>(
        items: [T],
        selected: T,
        onSelect: @escaping (T) -> Void
    ) -> some View where T.RawValue == String {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSel = item == selected
                Button {
                    onSelect(item)
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                        .foregroundStyle(isSel ? .black : .white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSel ? Color.orange : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08), lineWidth: 1))
    }

    private func chooseDestinationAndExport() {
        let savePanel = NSSavePanel()
        savePanel.title = "Export Motion Comic Video"
        savePanel.allowedContentTypes = [.mpeg4Movie]
        let cleanTitle = ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle)
        let suffix = scope == .currentPage ? " - Page \(vm.cursor.pageIndex + 1)" : ""
        savePanel.nameFieldStringValue = "\(cleanTitle)\(suffix).mp4"

        guard savePanel.runModal() == .OK, let destURL = savePanel.url else { return }

        exportError = nil
        exportResult = nil
        progressFraction = 0
        progressStatus = "Starting export…"
        isExporting = true

        let pagesSnap = vm.pages
        let opts = currentOptions

        exportTask = Task {
            do {
                let res = try await MotionVideoExporter.export(
                    pages: pagesSnap,
                    options: opts,
                    to: destURL
                ) { prog in
                    Task { @MainActor in
                        self.progressFraction = prog.fraction
                        self.progressStatus = prog.status
                    }
                }
                await MainActor.run {
                    self.isExporting = false
                    self.exportResult = res
                }
            } catch MotionVideoExportError.cancelled {
                await MainActor.run {
                    self.isExporting = false
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.exportError = error.localizedDescription
                }
            }
        }
    }

    private func installLocalMLXRuntime() {
        exportError = nil
        exportResult = nil
        progressFraction = 0.05
        progressStatus = "Installing isolated Apple MLX video runtime…"
        isExporting = true

        exportTask = Task {
            do {
                try await LocalMLXVideoService.installRuntime { prog in
                    Task { @MainActor in
                        self.progressFraction = prog.fraction
                        self.progressStatus = prog.status
                    }
                }
                await MainActor.run {
                    self.mlxRuntimeReady = LocalMLXVideoService.isRuntimeInstalled
                    self.isExporting = false
                }
            } catch {
                await MainActor.run {
                    self.mlxRuntimeReady = LocalMLXVideoService.isRuntimeInstalled
                    self.isExporting = false
                    self.exportError = error.localizedDescription
                }
            }
        }
    }

    private func chooseDestinationAndGenerateLocalMLX() {
        guard vm.pages.indices.contains(vm.cursor.pageIndex) else {
            exportError = LocalMLXError.noPanelsAvailable.localizedDescription
            return
        }

        let savePanel = NSSavePanel()
        savePanel.title = "Save Free Local AI Video (Apple MLX)"
        savePanel.allowedContentTypes = [.mpeg4Movie]
        let cleanTitle = ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle)
        let pageNum = vm.cursor.pageIndex + 1
        let panelNum = vm.cursor.panelIndex + 1
        let suffix = mlxScope == .activePanel
            ? " - P\(pageNum) Panel \(panelNum) (Local AI)"
            : " - Page \(pageNum) (Local AI)"
        savePanel.nameFieldStringValue = "\(cleanTitle)\(suffix).mp4"

        guard savePanel.runModal() == .OK, let destURL = savePanel.url else { return }

        exportError = nil
        exportResult = nil
        progressFraction = 0.02
        progressStatus = "Preparing panel for Apple MLX (\(mlxModel.rawValue))…"
        isExporting = true

        let targetPage = vm.pages[vm.cursor.pageIndex]
        let activeIdx = vm.cursor.panelIndex
        let opts = LocalMLXExportOptions(
            model: mlxModel,
            customModelRepo: mlxCustomRepo,
            scope: mlxScope,
            aspectRatio: mlxAspect,
            quality: mlxQuality,
            numFrames: mlxFrames,
            customDirection: mlxDirection,
            includeDialogueContext: mlxIncludeDialogue,
            enableAudioForLTX: mlxAudioLTX,
            detectionSettings: vm.detectionSettings
        )

        exportTask = Task {
            do {
                let res = try await LocalMLXVideoService.generateAndExport(
                    page: targetPage,
                    activePanelIndex: activeIdx,
                    options: opts,
                    to: destURL
                ) { prog in
                    Task { @MainActor in
                        self.progressFraction = prog.fraction
                        self.progressStatus = prog.status
                    }
                }
                await MainActor.run {
                    self.isExporting = false
                    self.exportResult = res
                }
            } catch LocalMLXError.cancelled {
                await MainActor.run { self.isExporting = false }
            } catch is CancellationError {
                await MainActor.run { self.isExporting = false }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.exportError = error.localizedDescription
                }
            }
        }
    }

    private func chooseDestinationAndGenerateVeo() {
        let trimmedKey = geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            exportError = VeoError.missingAPIKey.localizedDescription
            return
        }
        guard vm.pages.indices.contains(vm.cursor.pageIndex) else {
            exportError = VeoError.noPanelsAvailable.localizedDescription
            return
        }

        // Persist API key locally on this Mac only (never bundled in DMG/app)
        VeoAnimationService.savedAPIKey = trimmedKey

        let savePanel = NSSavePanel()
        savePanel.title = "Save Google Veo AI Video"
        savePanel.allowedContentTypes = [.mpeg4Movie]
        let cleanTitle = ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle)
        let pageNum = vm.cursor.pageIndex + 1
        let panelNum = vm.cursor.panelIndex + 1
        let suffix: String
        switch veoMode {
        case .activePanel: suffix = " - P\(pageNum) Panel \(panelNum) (Veo)"
        case .panelToPanel: suffix = " - P\(pageNum) Panel \(panelNum)-\(panelNum + 1) (Veo)"
        case .currentPage: suffix = " - Page \(pageNum) (Veo)"
        }
        savePanel.nameFieldStringValue = "\(cleanTitle)\(suffix).mp4"

        guard savePanel.runModal() == .OK, let destURL = savePanel.url else { return }

        exportError = nil
        exportResult = nil
        progressFraction = 0.02
        progressStatus = "Preparing comic panel for Google Veo 3.1…"
        isExporting = true

        let targetPage = vm.pages[vm.cursor.pageIndex]
        let activeIdx = vm.cursor.panelIndex
        let opts = VeoExportOptions(
            apiKey: trimmedKey,
            model: veoModel,
            mode: veoMode,
            aspectRatio: veoAspect,
            resolution: veoResolution,
            durationSeconds: effectiveVeoDuration,
            customDirection: veoDirection,
            includeDialogueContext: veoIncludeDialogue,
            detectionSettings: vm.detectionSettings
        )

        exportTask = Task {
            do {
                let res = try await VeoAnimationService.generateAndExport(
                    page: targetPage,
                    activePanelIndex: activeIdx,
                    options: opts,
                    to: destURL
                ) { prog in
                    Task { @MainActor in
                        self.progressFraction = prog.fraction
                        self.progressStatus = prog.status
                    }
                }
                await MainActor.run {
                    self.isExporting = false
                    self.exportResult = res
                }
            } catch VeoError.cancelled {
                await MainActor.run {
                    self.isExporting = false
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.isExporting = false
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.exportError = error.localizedDescription
                }
            }
        }
    }

    private func cancelAndDismiss() {
        exportTask?.cancel()
        dismiss()
    }
}
