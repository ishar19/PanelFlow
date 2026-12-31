import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct MainReaderView: View {
    @ObservedObject var vm: ComicReaderViewModel
    @State private var isDropTargeted: Bool = false
    @State private var isScrubbingHovered: Bool = false
    @State private var scrubHoverFraction: Double? = nil
    @State private var isFullScreen: Bool = false

    private var showingReader: Bool {
        vm.hasComicLoaded && !vm.isShowingLibrary
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if !showingReader || !vm.isChromeHidden {
                    unifiedTopBar
                    Divider().opacity(0.14)
                }

                if showingReader {
                    HStack(spacing: 0) {
                        if vm.showSidebar && !vm.isChromeHidden {
                            PageSidebarView(vm: vm)
                                .frame(width: 218)
                            Divider().opacity(0.14)
                        }

                        ComicStageView(vm: vm)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if vm.showInspector && !vm.isChromeHidden {
                            Divider().opacity(0.14)
                            InspectorSidebarView(vm: vm)
                                .frame(width: 264)
                        }
                    }

                    if !vm.isChromeHidden {
                        Divider().opacity(0.14)
                        bottomPlaybackBar
                    }
                } else {
                    LibraryGridView(vm: vm)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(red: 0.047, green: 0.050, blue: 0.063))

            // Drag & drop highlight overlay
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 2.5, dash: [9, 6]))
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        VStack(spacing: 10) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(.orange)
                            Text("Drop .CBZ, .CBR, or a Comic Folder")
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                        }
                    )
                    .padding(18)
                    .allowsHitTesting(false)
            }

            // Cloud upload/download subtle floating toast while reading
            if showingReader && vm.isCloudBusy {
                VStack {
                    HStack(spacing: 10) {
                        ProgressView(value: vm.cloudProgress > 0 ? vm.cloudProgress : nil)
                            .progressViewStyle(.linear)
                            .tint(.orange)
                            .frame(width: 90)
                        Text(vm.cloudStatusMessage.isEmpty ? "Syncing with Neon…" : vm.cloudStatusMessage)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.orange.opacity(0.45), lineWidth: 1))
                    .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Loading / scanning overlay
            if vm.isLoadingArchive || vm.isScanningLibrary {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.1)
                            .tint(.orange)
                        Text(vm.isScanningLibrary ? "Scanning folder…" : "Opening comic…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .preferredColorScheme(.dark)
        .background(WindowChromeConfigurator(isFullScreen: $isFullScreen))
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .alert("Unable to Open Comic", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
        .sheet(isPresented: $vm.showShortcutsSheet) {
            ShortcutsHelpSheet()
        }
        .sheet(isPresented: $vm.showExportVideoSheet) {
            MotionVideoExportSheet(vm: vm)
        }
        .background(KeyboardShortcutMonitor(vm: vm))
    }

    // MARK: - Unified Native Top Title Bar (Single bar aligned cleanly with macOS traffic lights)

    private var unifiedTopBar: some View {
        HStack(spacing: 8) {
            if showingReader {
                // Back to Library / Home
                HoverToolbarPillButton(icon: "chevron.left", title: "Library", help: "Back to Home & Library (⌘L)") {
                    vm.showLibrary()
                }

                ToolbarIconButton(
                    icon: "sidebar.left",
                    isActive: vm.showSidebar,
                    help: "Pages & Bookmarks (B)"
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) { vm.showSidebar.toggle() }
                }

                // Clean comic title (strips scene release tags)
                HStack(spacing: 7) {
                    Text(ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(vm.bookTitle)

                    if vm.isAnalyzing {
                        ProgressView()
                            .controlSize(.mini)
                            .help("Detecting panels (\(vm.analyzedPageCount)/\(vm.totalPages))")
                    }
                }
                .padding(.leading, 4)

                Spacer(minLength: 16)

                // Custom sleek reading mode pill switcher (no truncated "Vi..." label, no clashing blue!)
                HStack(spacing: 2) {
                    ForEach(StageStyle.allCases) { style in
                        let selected = vm.stageStyle == style
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                vm.setStageStyle(style)
                            }
                        } label: {
                            Text(style.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .black : .white.opacity(0.72))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.orange : Color.clear)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                .help("Spotlight · Panel Focus · Normal Full Page (M)")

                Spacer().frame(width: 4)

                ToolbarIconButton(
                    icon: vm.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark",
                    isActive: vm.isCurrentPageBookmarked,
                    help: vm.isCurrentPageBookmarked ? "Remove Bookmark (⌘D)" : "Bookmark This Page (⌘D)"
                ) {
                    vm.toggleCurrentPageBookmark()
                }

                ToolbarIconButton(
                    icon: vm.isEditingPanels ? "checkmark.rectangle" : "rectangle.dashed",
                    isActive: vm.isEditingPanels,
                    help: "Edit Panel Boxes (E)"
                ) {
                    vm.isEditingPanels.toggle()
                }

                if vm.canUploadToCloud {
                    ToolbarIconButton(
                        icon: vm.activeCloudComicID != nil ? "checkmark.icloud.fill" : "icloud.and.arrow.up",
                        isActive: vm.activeCloudComicID != nil || vm.isCloudBusy,
                        help: "Upload Comic to Neon Cloud"
                    ) {
                        vm.uploadCurrentComicToCloud()
                    }
                }

                ToolbarIconButton(
                    icon: "film",
                    isActive: vm.showExportVideoSheet,
                    help: "Export Motion Video (.mp4) (⇧⌘E)"
                ) {
                    vm.stopPlayback()
                    vm.showExportVideoSheet = true
                }

                ToolbarIconButton(
                    icon: "slider.horizontal.3",
                    isActive: vm.showInspector,
                    help: "Reader & Panel Settings (I)"
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) { vm.showInspector.toggle() }
                }
            } else {
                // Library / Home unified top bar
                Text("PanelFlow")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))

                Spacer()

                // Compact search box across Recents / Active Folder / Cloud / Wiki
                if vm.hasAnyLibraryContent || vm.selectedLibrarySection == .wiki || vm.selectedLibrarySection == .cloud {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField(
                            vm.selectedLibrarySection == .wiki ? "Search \(ComicWikiCatalog.allEntries.count) wiki comics…" : "Search comics…",
                            text: $vm.librarySearchQuery
                        )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 210)
                        if !vm.librarySearchQuery.isEmpty {
                            Button { vm.librarySearchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.06), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }

                Spacer()

                if vm.hasComicLoaded {
                    Button {
                        vm.resumeCurrentComic()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "book.fill")
                                .font(.system(size: 11))
                            Text("Continue")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Return to \(ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle))")
                }

                ToolbarIconButton(icon: "doc.badge.plus", isActive: false, help: "Open Comic (.cbz, .cbr) (⌘O)") {
                    vm.openFilePicker()
                }

                ToolbarIconButton(icon: "folder.badge.plus", isActive: false, help: "Import Comic Folder (⌘⇧O)") {
                    vm.openFolderPicker()
                }

                ToolbarIconButton(icon: "questionmark.circle", isActive: false, help: "Keyboard Shortcuts (?)") {
                    vm.showShortcutsSheet = true
                }
            }
        }
        .padding(.leading, isFullScreen ? 16 : 78)
        .padding(.trailing, 14)
        .frame(height: 44)
        .background(
            Color(red: 0.072, green: 0.075, blue: 0.092)
                .ignoresSafeArea(edges: .top)
        )
    }

    // MARK: - Bottom Cinema Playback Bar (with Hover-Preview Scrub & Jump-to-Page Popover)

    private var bottomPlaybackBar: some View {
        VStack(spacing: 0) {
            // Interactive scrub bar that expands smoothly on hover and shows target page tooltip
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.08))

                    Rectangle()
                        .fill(Color.orange.opacity(0.42))
                        .frame(width: geo.size.width * vm.overallProgressFraction)

                    if vm.isPlaying {
                        Rectangle()
                            .fill(Color.orange)
                            .frame(width: geo.size.width * min(1, max(0, vm.panelProgress)))
                    }

                    if let hoverFrac = scrubHoverFraction, isScrubbingHovered {
                        let clamped = min(1, max(0, hoverFrac))
                        let previewPage = min(vm.totalPages, max(1, Int(round(clamped * Double(max(1, vm.totalPages - 1)))) + 1))
                        Text("Page \(previewPage)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.85), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                            .offset(x: min(max(8, geo.size.width * clamped - 30), max(8, geo.size.width - 74)), y: -26)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        isScrubbingHovered = true
                        scrubHoverFraction = loc.x / max(1, geo.size.width)
                    case .ended:
                        isScrubbingHovered = false
                        scrubHoverFraction = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isScrubbingHovered = true
                            scrubHoverFraction = value.location.x / max(1, geo.size.width)
                        }
                        .onEnded { value in
                            let frac = value.location.x / max(1, geo.size.width)
                            vm.jumpToGlobalFraction(frac)
                        }
                )
            }
            .frame(height: isScrubbingHovered ? 7 : 4)
            .animation(.easeOut(duration: 0.14), value: isScrubbingHovered)

            HStack(spacing: 12) {
                // Clickable Page / Panel position readout -> opens Jump-to-Page Popover (⌘G)
                HStack(spacing: 6) {
                    Button {
                        vm.showJumpToPagePopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(pageReadoutLabel)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.92))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Jump to Page (⌘G)")
                    .popover(isPresented: $vm.showJumpToPagePopover, arrowEdge: .top) {
                        JumpToPagePopover(vm: vm)
                    }

                    if !vm.isNormalMode, let page = vm.currentPage {
                        Text("\(vm.cursor.isEstablishingShot ? 0 : vm.cursor.panelIndex + 1)/\(page.panels.count)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                }
                .frame(minWidth: 160, alignment: .leading)

                Spacer()

                // Transport controls
                HStack(spacing: 8) {
                    if !vm.isNormalMode {
                        Button { vm.previousPage() } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.cursor.pageIndex == 0)
                        .help("Previous Page (⇧←)")
                    }

                    Button { vm.previousPanel() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isNormalMode && vm.cursor.pageIndex == 0)
                    .help(vm.isNormalMode ? "Previous Page (←)" : "Previous Panel (←)")

                    Button { vm.togglePlayback() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .bold))
                            Text(vm.isPlaying ? "Pause" : "Play")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Play / Pause Slideshow (Space)")

                    Button { vm.nextPanel() } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isNormalMode && vm.isAtEndOfComic)
                    .help(vm.isNormalMode ? "Next Page (→)" : "Next Panel (→)")

                    if !vm.isNormalMode {
                        Button { vm.nextPage() } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.cursor.pageIndex >= vm.totalPages - 1)
                        .help("Next Page (⇧→)")
                    }
                }

                Spacer()

                // Right quiet controls: Fit Height/Width + Spread + Zoom (Normal mode), Speed menu, Captions, Zen Mode
                HStack(spacing: 9) {
                    if vm.isNormalMode {
                        // Sleek Height / Width fit switcher
                        HStack(spacing: 2) {
                            ForEach(NormalFitMode.allCases) { mode in
                                let selected = vm.normalFitMode == mode
                                Button {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        vm.setNormalFitMode(mode)
                                    }
                                } label: {
                                    Text(mode.shortLabel)
                                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? .black : .white.opacity(0.72))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(selected ? Color.orange : Color.clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(Color.white.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                        .help("Fit Height vs Fit Width Scrollable Reading (W)")

                        Button {
                            vm.toggleTwoPageSpread()
                        } label: {
                            Image(systemName: vm.twoPageSpread ? "book.pages.fill" : "book.pages")
                                .font(.system(size: 12.5))
                                .foregroundStyle(vm.twoPageSpread ? .orange : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Toggle Two-Page Spread (2)")

                        Menu {
                            Button("Zoom In (⌘+)") { vm.zoomIn() }
                            Button("Zoom Out (⌘-)") { vm.zoomOut() }
                            Divider()
                            Button("Actual Size (⌘0)") { vm.resetZoom() }
                        } label: {
                            Text("\(Int(round(vm.zoomScale * 100)))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(vm.zoomScale > 1.02 ? .orange : .white.opacity(0.82))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.07), in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Zoom (⌘+ / ⌘- / Double-Click)")
                    }

                    Menu {
                        Section("Speed") {
                            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { mult in
                                Button {
                                    vm.speedMultiplier = mult
                                } label: {
                                    HStack {
                                        Text(String(format: "%.2gx", mult))
                                        if abs(vm.speedMultiplier - mult) < 0.01 {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Toggle("Smart Reading Pacing", isOn: $vm.smartOCRPacing)
                        Menu("Transition") {
                            ForEach(TransitionStyle.allCases) { style in
                                Button {
                                    vm.transitionStyle = style
                                } label: {
                                    HStack {
                                        Text(style.rawValue)
                                        if vm.transitionStyle == style {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                        Menu("Reading Order") {
                            ForEach(ReadingDirection.allCases) { dir in
                                Button {
                                    vm.setReadingDirection(dir)
                                } label: {
                                    HStack {
                                        Text(dir.rawValue)
                                        if vm.detectionSettings.readingDirection == dir {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(String(format: "%.2gx", vm.speedMultiplier))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.07), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Speed, Pacing & Reading Order")

                    Button {
                        vm.showCaptions.toggle()
                    } label: {
                        Image(systemName: vm.showCaptions ? "captions.bubble.fill" : "captions.bubble")
                            .font(.system(size: 12.5))
                            .foregroundStyle(vm.showCaptions ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle OCR Captions (C)")

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            vm.isChromeHidden.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Zen Mode — Hide Controls (H)")
                }
                .frame(minWidth: 160, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color(red: 0.075, green: 0.079, blue: 0.098))
    }

    private var pageReadoutLabel: String {
        if let second = vm.secondarySpreadPage {
            return "Pages \(vm.cursor.pageIndex + 1)–\(second.index + 1) / \(vm.totalPages)"
        }
        if vm.isNormalMode {
            return "Page \(vm.cursor.pageIndex + 1) / \(vm.totalPages)"
        }
        return "P\(vm.cursor.pageIndex + 1)/\(vm.totalPages)"
    }

    // MARK: - Drag & Drop Handler

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            if let url {
                Task { @MainActor in
                    vm.openInput(from: url)
                }
            }
        }
        return true
    }
}

// MARK: - Jump to Page Popover

private struct JumpToPagePopover: View {
    @ObservedObject var vm: ComicReaderViewModel
    @State private var pageInput: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Go to Page")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Spacer()
                Text("1–\(max(1, vm.totalPages))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField("Page #", text: $pageInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onSubmit { commitPageInput() }

                Button("Go") { commitPageInput() }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
            }

            if vm.totalPages > 1 {
                Slider(
                    value: Binding(
                        get: { Double(vm.cursor.pageIndex + 1) },
                        set: { vm.jumpToPage(Int($0.rounded()) - 1, panelIndex: 0) }
                    ),
                    in: 1...Double(vm.totalPages),
                    step: 1
                )
                .tint(.orange)
            }
        }
        .padding(14)
        .frame(width: 220)
        .onAppear {
            pageInput = "\(vm.cursor.pageIndex + 1)"
        }
    }

    private func commitPageInput() {
        if let num = Int(pageInput.trimmingCharacters(in: .whitespaces)),
           num >= 1, num <= vm.totalPages {
            vm.jumpToPage(num - 1, panelIndex: 0)
            vm.showJumpToPagePopover = false
        }
    }
}

// MARK: - Native Local Keyboard Monitor

private struct KeyboardShortcutMonitor: NSViewRepresentable {
    @ObservedObject var vm: ComicReaderViewModel

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(vm: vm)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.vm = vm
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var vm: ComicReaderViewModel?
        private var monitor: Any?

        func install(vm: ComicReaderViewModel) {
            self.vm = vm
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let vm = self.vm else { return event }

                if let firstResponder = NSApp.keyWindow?.firstResponder,
                   firstResponder is NSTextView {
                    return event
                }

                if event.modifierFlags.contains(.command) {
                    return event
                }

                let inLibrary = MainActor.assumeIsolated { vm.isShowingLibrary }
                if inLibrary {
                    if event.charactersIgnoringModifiers == "?" {
                        Task { @MainActor in vm.showShortcutsSheet.toggle() }
                        return nil
                    }
                    return event
                }

                let shift = event.modifierFlags.contains(.shift)

                switch event.keyCode {
                case 124: // Right Arrow
                    Task { @MainActor in shift ? vm.nextPage() : vm.nextPanel() }
                    return nil
                case 123: // Left Arrow
                    Task { @MainActor in shift ? vm.previousPage() : vm.previousPanel() }
                    return nil
                case 125: // Down Arrow
                    Task { @MainActor in
                        if vm.isFitWidthActive {
                            vm.nudgeFitWidthScroll(by: 160)
                        } else if vm.isNormalMode && vm.zoomScale > 1.02 {
                            withAnimation(.easeOut(duration: 0.12)) {
                                vm.panOffset.height -= 120
                            }
                        } else {
                            vm.nextPanel()
                        }
                    }
                    return nil
                case 126: // Up Arrow
                    Task { @MainActor in
                        if vm.isFitWidthActive {
                            vm.nudgeFitWidthScroll(by: -160)
                        } else if vm.isNormalMode && vm.zoomScale > 1.02 {
                            withAnimation(.easeOut(duration: 0.12)) {
                                vm.panOffset.height += 120
                            }
                        } else {
                            vm.previousPanel()
                        }
                    }
                    return nil
                case 49: // Space
                    Task { @MainActor in vm.togglePlayback() }
                    return nil
                case 115: // Home
                    Task { @MainActor in vm.jumpToPage(0, panelIndex: 0) }
                    return nil
                case 53: // Escape
                    Task { @MainActor in
                        if vm.isEditingPanels {
                            vm.isEditingPanels = false
                        } else if vm.isChromeHidden {
                            vm.isChromeHidden = false
                        } else if vm.zoomScale > 1.02 {
                            vm.resetZoom()
                        } else if vm.isPlaying {
                            vm.stopPlayback()
                        }
                    }
                    return nil
                default:
                    break
                }

                guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return event }
                switch chars {
                case "d", "n", "j":
                    Task { @MainActor in vm.nextPanel() }
                    return nil
                case "a", "p", "k":
                    Task { @MainActor in vm.previousPanel() }
                    return nil
                case "b":
                    Task { @MainActor in
                        withAnimation(.easeInOut(duration: 0.16)) { vm.showSidebar.toggle() }
                    }
                    return nil
                case "c":
                    Task { @MainActor in vm.showCaptions.toggle() }
                    return nil
                case "e":
                    Task { @MainActor in vm.isEditingPanels.toggle() }
                    return nil
                case "h":
                    Task { @MainActor in
                        withAnimation(.easeInOut(duration: 0.18)) { vm.isChromeHidden.toggle() }
                    }
                    return nil
                case "i":
                    Task { @MainActor in
                        withAnimation(.easeInOut(duration: 0.16)) { vm.showInspector.toggle() }
                    }
                    return nil
                case "m":
                    Task { @MainActor in vm.toggleNormalMode() }
                    return nil
                case "w":
                    Task { @MainActor in vm.toggleFitWidth() }
                    return nil
                case "2":
                    Task { @MainActor in vm.toggleTwoPageSpread() }
                    return nil
                case "r":
                    Task { @MainActor in
                        let next: ReadingDirection = vm.detectionSettings.readingDirection == .leftToRight ? .rightToLeft : .leftToRight
                        vm.setReadingDirection(next)
                    }
                    return nil
                case "f":
                    NSApp.keyWindow?.toggleFullScreen(nil)
                    return nil
                case "?":
                    Task { @MainActor in vm.showShortcutsSheet.toggle() }
                    return nil
                default:
                    return event
                }
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

private struct ShortcutsHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let rows: [(key: String, action: String)] = [
        ("→ / ↓ / D / Click", "Next panel or page"),
        ("← / ↑ / A", "Previous panel or page"),
        ("⇧→ / ⇧←", "Next / Previous page"),
        ("Space", "Play / Pause slideshow"),
        ("M", "Toggle Normal Page vs Panel Focus"),
        ("W", "Toggle Fit Width (scrollable) vs Fit Height"),
        ("2", "Toggle Two-Page Spread"),
        ("⌘+ / ⌘- / ⌘0", "Zoom In / Out / Reset (Normal)"),
        ("⌘D", "Bookmark current page"),
        ("⌘G", "Go to page…"),
        ("H", "Zen Mode (hide / show controls)"),
        ("⌘⇧E", "Export Motion Video (.mp4)"),
        ("⌘⇧O / ⌘O", "Import folder / Open file"),
        ("⌘L", "Back to Home & Library"),
        ("⌘[ / ⌘]", "Previous / Next issue"),
        ("B / I / E / C", "Pages · Settings · Edit · Captions"),
        ("R / F", "LTR/RTL · Fullscreen")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Keyboard Shortcuts", systemImage: "keyboard")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            VStack(spacing: 7) {
                ForEach(rows, id: \.key) { row in
                    HStack {
                        Text(row.key)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        Spacer()
                        Text(row.action)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 420)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Sleek Native Hover Toolbar Controls & NSWindow Chrome Configurator

private struct ToolbarIconButton: View {
    let icon: String
    let isActive: Bool
    let help: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? .orange : (isHovered ? .white : .white.opacity(0.75)))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? Color.orange.opacity(0.16) : (isHovered ? Color.white.opacity(0.09) : Color.clear))
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

private struct HoverToolbarPillButton: View {
    let icon: String
    let title: String
    let help: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isHovered ? .white : .white.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.white.opacity(0.11) : Color.white.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

/// Configures the macOS NSWindow for a seamless unified dark titlebar (no dead black strip)
/// and tracks fullscreen state so toolbar leading clearance adapts cleanly.
private struct WindowChromeConfigurator: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(to: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                context.coordinator.attach(to: window)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(isFullScreen: $isFullScreen) }

    final class Coordinator: NSObject {
        @Binding var isFullScreen: Bool
        private weak var attachedWindow: NSWindow?

        init(isFullScreen: Binding<Bool>) {
            _isFullScreen = isFullScreen
        }

        func attach(to window: NSWindow) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.backgroundColor = NSColor(red: 0.047, green: 0.050, blue: 0.063, alpha: 1.0)
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }

            let currentlyFull = window.styleMask.contains(.fullScreen)
            if isFullScreen != currentlyFull {
                isFullScreen = currentlyFull
            }

            guard attachedWindow !== window else { return }
            attachedWindow = window

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFullScreenChange(_:)),
                name: NSWindow.willEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFullScreenChange(_:)),
                name: NSWindow.didEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFullScreenChange(_:)),
                name: NSWindow.willExitFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFullScreenChange(_:)),
                name: NSWindow.didExitFullScreenNotification,
                object: window
            )
        }

        @objc private func handleFullScreenChange(_ note: Notification) {
            guard let window = note.object as? NSWindow else { return }
            let entering = note.name == NSWindow.willEnterFullScreenNotification
                || note.name == NSWindow.didEnterFullScreenNotification
                || window.styleMask.contains(.fullScreen)
            let exiting = note.name == NSWindow.willExitFullScreenNotification
                || note.name == NSWindow.didExitFullScreenNotification
            let nextFull = exiting ? false : entering
            DispatchQueue.main.async {
                self.isFullScreen = nextFull
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
