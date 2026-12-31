import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Clean modal sheet for configuring and exporting a panel-by-panel MP4 motion comic video.
struct MotionVideoExportSheet: View {
    @ObservedObject var vm: ComicReaderViewModel
    @Environment(\.dismiss) private var dismiss

    enum PageScope: String, CaseIterable, Identifiable {
        case currentPage = "Current Page"
        case customRange = "Page Range"
        case fullComic = "Full Comic"
        var id: String { rawValue }
    }

    @State private var scope: PageScope = .currentPage
    @State private var startPage: Int = 1
    @State private var endPage: Int = 1
    @State private var preset: VideoAspectPreset = .landscape1080
    @State private var visualStyle: VideoVisualStyle = .spotlight
    @State private var speedMultiplier: Double = 1.0
    @State private var kenBurns: Bool = true
    @State private var establishingShot: Bool = false
    @State private var burnCaptions: Bool = false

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
                configurationForm
            }
        }
        .frame(width: 480)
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
                Text("Rendering Motion Comic…")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(progressStatus.isEmpty ? "Initializing video encoder…" : progressStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Button("Cancel Export") {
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

    private func cancelAndDismiss() {
        exportTask?.cancel()
        dismiss()
    }
}
