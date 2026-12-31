import Foundation
import SwiftUI
import AppKit
import Combine

struct DialogueSearchHit: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let panelIndex: Int
    let text: String
}

enum LibrarySection: Hashable {
    case home
    case favorites
    case allComics
    case cloud
    case wiki
    case folder(String) // folder path ID
}

enum LibrarySortOption: String, CaseIterable, Identifiable {
    case name = "Name"
    case recent = "Recently Opened"
    case unread = "Unread First"
    case format = "Format"

    var id: String { rawValue }
}

enum LibraryFilterOption: String, CaseIterable, Identifiable {
    case all = "All"
    case inProgress = "In Progress"
    case unread = "Unread"
    case favorites = "Favorites"

    var id: String { rawValue }
}

@MainActor
final class ComicReaderViewModel: ObservableObject {

    private let historyStore: ReadingHistoryStore

    // MARK: - Home & Multi-Folder Library State
    @Published var selectedLibrarySection: LibrarySection = .home
    @Published var importedFolders: [ImportedFolderEntry] = []
    @Published var folderItemsByPath: [String: [ComicLibraryItem]] = [:]
    @Published var recentComics: [RecentComicEntry] = []
    @Published var isShowingLibrary: Bool = true
    @Published var isScanningLibrary: Bool = false
    @Published var librarySearchQuery: String = ""
    @Published var librarySort: LibrarySortOption = .name
    @Published var libraryFilter: LibraryFilterOption = .all

    // MARK: - Neon Cloud Sync State
    @Published var isCloudConnected: Bool = NeonCloudSyncService.shared.isConfigured
    @Published var cloudComics: [CloudComicRecord] = []
    @Published var cloudSyncStatus: CloudSyncStatus? = nil
    @Published var activeCloudComicID: String? = nil
    @Published var isCloudBusy: Bool = false
    @Published var cloudProgress: Double = 0.0
    @Published var cloudStatusMessage: String = ""
    @Published var cloudErrorMessage: String? = nil

    /// True only when connected with an Owner/Admin Neon role that has INSERT/DELETE permissions.
    var canUploadToCloud: Bool {
        cloudSyncStatus?.canWrite == true
    }

    // MARK: - Active Comic State
    @Published var bookTitle: String = ""
    @Published var sourceURL: URL? = nil
    @Published var pages: [ComicPage] = []
    @Published var cursor: GlobalPanelCursor = GlobalPanelCursor(pageIndex: 0, panelIndex: 0, isEstablishingShot: false)
    @Published var currentBookmarks: Set<Int> = []
    @Published var isLoadingArchive: Bool = false
    @Published var errorMessage: String? = nil

    // MARK: - Slideshow, Normal Mode, Zoom & Spread Controls
    @Published var isPlaying: Bool = false
    @Published var panelProgress: Double = 0.0
    @Published var smartOCRPacing: Bool = true
    @Published var fixedDwellSeconds: Double = 3.0
    @Published var speedMultiplier: Double = 1.0
    @Published var loopSlideshow: Bool = false
    @Published var kenBurnsEnabled: Bool = true
    @Published var establishingShotEnabled: Bool = false
    @Published var stageStyle: StageStyle = .spotlight
    @Published var transitionStyle: TransitionStyle = .cinematicPan
    @Published var normalFitMode: NormalFitMode = .fitHeight
    @Published var twoPageSpread: Bool = false
    @Published var zoomScale: CGFloat = 1.0
    @Published var panOffset: CGSize = .zero
    /// Incremented to tell Fit-Width ScrollView to nudge vertically on Up/Down arrow keys.
    @Published var fitWidthScrollCommand: (id: UUID, deltaY: CGFloat)? = nil

    // MARK: - Detection & OCR Controls
    @Published var detectionSettings = PanelDetectionSettings()
    @Published var showCaptions: Bool = false

    // MARK: - UI Toggles (Minimal by default so artwork takes center stage)
    @Published var showSidebar: Bool = false
    @Published var showInspector: Bool = false
    @Published var isEditingPanels: Bool = false
    @Published var isChromeHidden: Bool = false
    @Published var showJumpToPagePopover: Bool = false
    @Published var showExportVideoSheet: Bool = false
    @Published var showShortcutsSheet: Bool = false
    @Published var searchQuery: String = ""

    private var lastPanelStyle: StageStyle = .spotlight
    private var extractionDirectory: URL? = nil
    private var analysisTask: Task<Void, Never>? = nil
    private var playbackTimer: Timer? = nil
    private var lastTickDate: Date = Date()
    private var openPanelDelegate: ComicOpenPanelDelegate? = nil

    init(historyStore: ReadingHistoryStore = ReadingHistoryStore()) {
        self.historyStore = historyStore
        migrateLegacyLastFolderIfNeeded()
        syncFromHistoryStore()
        rescanAllImportedFolders()
        if isCloudConnected {
            refreshCloudLibrary()
        }
    }

    deinit {
        let dir = extractionDirectory
        CBZLoader.cleanupExtractionDirectory(dir)
    }

    // MARK: - Reading Mode & Zoom Helpers

    var isNormalMode: Bool { stageStyle == .normal }
    var isFitWidthActive: Bool { isNormalMode && normalFitMode == .fitWidth && !isEditingPanels }

    func setNormalFitMode(_ mode: NormalFitMode) {
        normalFitMode = mode
        if mode == .fitWidth {
            twoPageSpread = false
            if !isNormalMode {
                setStageStyle(.normal)
            }
        }
        resetZoom()
    }

    func toggleFitWidth() {
        if isFitWidthActive {
            setNormalFitMode(.fitHeight)
        } else {
            setNormalFitMode(.fitWidth)
        }
    }

    func nudgeFitWidthScroll(by deltaY: CGFloat) {
        fitWidthScrollCommand = (UUID(), deltaY)
    }

    func setStageStyle(_ style: StageStyle) {
        if !style.isNormalPageMode {
            lastPanelStyle = style
            resetZoom()
        }
        stageStyle = style
        panelProgress = 0
        lastTickDate = Date()
    }

    func toggleNormalMode() {
        if isNormalMode {
            setStageStyle(lastPanelStyle)
        } else {
            lastPanelStyle = stageStyle
            setStageStyle(.normal)
        }
    }

    func toggleTwoPageSpread() {
        twoPageSpread.toggle()
        resetZoom()
        if twoPageSpread {
            normalFitMode = .fitHeight
            if !isNormalMode {
                setStageStyle(.normal)
            }
        }
    }

    func zoomIn() {
        if !isNormalMode { setStageStyle(.normal) }
        zoomScale = min(3.5, (zoomScale + 0.35).rounded(toPlaces: 2))
    }

    func zoomOut() {
        let next = max(1.0, (zoomScale - 0.35).rounded(toPlaces: 2))
        zoomScale = next
        if next <= 1.01 {
            panOffset = .zero
        }
    }

    func resetZoom() {
        zoomScale = 1.0
        panOffset = .zero
    }

    func toggleDoubleClickZoom() {
        guard isNormalMode else { return }
        if zoomScale > 1.05 {
            resetZoom()
        } else {
            zoomScale = 1.85
            panOffset = .zero
        }
    }

    // MARK: - Computed Library & Reader Stats

    var hasComicLoaded: Bool { !pages.isEmpty }
    var hasAnyLibraryContent: Bool { !importedFolders.isEmpty || !recentComics.isEmpty }

    var allLibraryComics: [ComicLibraryItem] {
        var seen = Set<String>()
        var combined: [ComicLibraryItem] = []
        for folder in importedFolders {
            for item in folderItemsByPath[folder.id] ?? [] {
                if seen.insert(item.url.standardizedFileURL.path).inserted {
                    combined.append(item)
                }
            }
        }
        return combined
    }

    var continueReadingComics: [RecentComicEntry] {
        recentComics.filter { !$0.isCompleted && $0.lastPageIndex > 0 }
            .prefix(4)
            .map { $0 }
    }

    var favoriteItems: [ComicLibraryItem] {
        let allByPath = Dictionary(uniqueKeysWithValues: allLibraryComics.map { ($0.url.standardizedFileURL.path, $0) })
        return recentComics
            .filter(\.isFavorite)
            .map { entry in
                allByPath[entry.id] ?? entry.libraryItem
            }
    }

    var favoriteCount: Int {
        recentComics.filter(\.isFavorite).count
    }

    var currentSectionTitle: String {
        switch selectedLibrarySection {
        case .home: return "Home"
        case .favorites: return "Favorites"
        case .allComics: return "All Comics"
        case .cloud: return "Cloud Library"
        case .wiki: return "Comic Wiki"
        case .folder(let path):
            return importedFolders.first(where: { $0.id == path })?.name ?? URL(fileURLWithPath: path).lastPathComponent
        }
    }

    var activeSectionItems: [ComicLibraryItem] {
        let base: [ComicLibraryItem]
        switch selectedLibrarySection {
        case .home:
            base = recentComics.map(\.libraryItem)
        case .favorites:
            base = favoriteItems
        case .allComics:
            base = allLibraryComics
        case .cloud, .wiki:
            base = []
        case .folder(let path):
            base = folderItemsByPath[path] ?? []
        }

        let q = librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = base.filter { item in
            if !q.isEmpty {
                let matches = item.title.localizedCaseInsensitiveContains(q)
                    || (item.subtitle?.localizedCaseInsensitiveContains(q) ?? false)
                    || item.format.rawValue.localizedCaseInsensitiveContains(q)
                if !matches { return false }
            }
            if selectedLibrarySection != .home && selectedLibrarySection != .favorites {
                let rec = historyEntry(for: item.url)
                switch libraryFilter {
                case .all: break
                case .inProgress:
                    guard let rec, !rec.isCompleted, rec.lastPageIndex > 0 else { return false }
                case .unread:
                    if let rec, rec.isCompleted || rec.lastPageIndex > 0 { return false }
                case .favorites:
                    guard rec?.isFavorite == true else { return false }
                }
            }
            return true
        }

        if selectedLibrarySection != .home {
            switch librarySort {
            case .name:
                result.sort { lhs, rhs in
                    let lSub = lhs.subtitle ?? ""
                    let rSub = rhs.subtitle ?? ""
                    if lSub != rSub { return lSub.localizedStandardCompare(rSub) == .orderedAscending }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            case .recent:
                result.sort { lhs, rhs in
                    let d1 = historyEntry(for: lhs.url)?.lastOpenedAt ?? .distantPast
                    let d2 = historyEntry(for: rhs.url)?.lastOpenedAt ?? .distantPast
                    if d1 != d2 { return d1 > d2 }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            case .unread:
                result.sort { lhs, rhs in
                    let r1 = historyEntry(for: lhs.url)?.isCompleted == true ? 1 : 0
                    let r2 = historyEntry(for: rhs.url)?.isCompleted == true ? 1 : 0
                    if r1 != r2 { return r1 < r2 }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            case .format:
                result.sort { lhs, rhs in
                    if lhs.format.rawValue != rhs.format.rawValue {
                        return lhs.format.rawValue < rhs.format.rawValue
                    }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            }
        }
        return result
    }

    /// The active ordered list of comics in the current folder/library for Next/Prev issue navigation.
    var activeIssueList: [ComicLibraryItem] {
        if case .folder(let path) = selectedLibrarySection, let items = folderItemsByPath[path], !items.isEmpty {
            return items
        }
        if let src = sourceURL?.standardizedFileURL {
            for folder in importedFolders {
                if let items = folderItemsByPath[folder.id],
                   items.contains(where: { $0.url.standardizedFileURL == src }) {
                    return items
                }
            }
        }
        return allLibraryComics
    }

    var currentLibraryIndex: Int? {
        guard let src = sourceURL?.standardizedFileURL else { return nil }
        return activeIssueList.firstIndex { $0.url.standardizedFileURL == src }
    }

    var nextLibraryIssue: ComicLibraryItem? {
        guard let idx = currentLibraryIndex, idx + 1 < activeIssueList.count else { return nil }
        return activeIssueList[idx + 1]
    }

    var hasNextIssue: Bool { nextLibraryIssue != nil }

    var hasPreviousIssue: Bool {
        guard let idx = currentLibraryIndex else { return false }
        return idx > 0
    }

    var isAtEndOfComic: Bool {
        guard hasComicLoaded, !pages.isEmpty else { return false }
        if isNormalMode {
            let step = secondarySpreadPage != nil ? 2 : 1
            return cursor.pageIndex + step >= pages.count
        }
        guard let page = currentPage else { return false }
        return cursor.pageIndex >= pages.count - 1 && cursor.panelIndex >= max(0, page.panels.count - 1)
    }

    var currentPage: ComicPage? {
        guard pages.indices.contains(cursor.pageIndex) else { return nil }
        return pages[cursor.pageIndex]
    }

    /// Second page shown beside `currentPage` when Two-Page Spread is enabled in Normal mode.
    /// Keeps Cover (Page 1) and landscape double-page spreads single!
    var secondarySpreadPage: ComicPage? {
        guard isNormalMode, twoPageSpread, !isEditingPanels,
              let current = currentPage,
              cursor.pageIndex > 0,
              current.aspectRatio < 1.15,
              pages.indices.contains(cursor.pageIndex + 1) else {
            return nil
        }
        let next = pages[cursor.pageIndex + 1]
        return next.aspectRatio < 1.15 ? next : nil
    }

    var currentPanel: ComicPanel? {
        guard let page = currentPage, page.panels.indices.contains(cursor.panelIndex) else { return nil }
        return page.panels[cursor.panelIndex]
    }

    var isCurrentPageBookmarked: Bool {
        currentBookmarks.contains(cursor.pageIndex)
    }

    var sortedBookmarkedPages: [Int] {
        currentBookmarks.filter { pages.indices.contains($0) }.sorted()
    }

    var isCurrentComicFavorite: Bool {
        guard let url = sourceURL else { return false }
        return historyStore.isFavorite(url: url)
    }

    var totalPages: Int { pages.count }

    var totalDetectedPanels: Int {
        pages.reduce(0) { $0 + $1.panels.count }
    }

    var analyzedPageCount: Int {
        pages.filter {
            if case .ready = $0.analysisState { return true }
            return false
        }.count
    }

    var isAnalyzing: Bool {
        pages.contains {
            switch $0.analysisState {
            case .pending, .analyzing: return true
            default: return false
            }
        }
    }

    var globalPanelIndex: Int {
        guard !pages.isEmpty else { return 0 }
        var total = 0
        for idx in 0..<min(cursor.pageIndex, pages.count) {
            total += pages[idx].panels.count
        }
        return total + cursor.panelIndex
    }

    var overallProgressFraction: Double {
        if isNormalMode {
            let furthest = secondarySpreadPage != nil ? cursor.pageIndex + 2 : cursor.pageIndex + 1
            return min(1.0, Double(furthest) / Double(max(1, pages.count)))
        }
        let total = max(1, totalDetectedPanels)
        return Double(globalPanelIndex + 1) / Double(total)
    }

    var currentDwellDuration: Double {
        if isNormalMode {
            let speed = max(0.25, speedMultiplier)
            if !smartOCRPacing {
                return max(1.0, (fixedDwellSeconds * 1.5) / speed)
            }
            var pageWords = currentPage?.panels.reduce(0) { $0 + $1.wordCount } ?? 0
            if let second = secondarySpreadPage {
                pageWords += second.panels.reduce(0) { $0 + $1.wordCount }
            }
            let raw = min(24.0, max(3.5, 3.0 + Double(pageWords) * 0.24))
            return max(1.0, raw / speed)
        }
        if cursor.isEstablishingShot {
            return max(0.7, 1.3 / max(0.25, speedMultiplier))
        }
        guard let panel = currentPanel else { return fixedDwellSeconds }
        return panel.dwellDuration(
            smartOCRPacing: smartOCRPacing,
            fixedDuration: fixedDwellSeconds,
            speedMultiplier: speedMultiplier
        )
    }

    var searchResults: [DialogueSearchHit] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var hits: [DialogueSearchHit] = []
        for page in pages {
            for (pIdx, panel) in page.panels.enumerated() {
                if panel.ocrText.localizedCaseInsensitiveContains(q) {
                    hits.append(DialogueSearchHit(pageIndex: page.index, panelIndex: pIdx, text: panel.ocrText))
                }
            }
        }
        return hits
    }

    // MARK: - History, Bookmarks & Favorites Actions

    func historyEntry(for url: URL) -> RecentComicEntry? {
        historyStore.entry(for: url)
    }

    func toggleFavorite(for url: URL, title: String? = nil) {
        _ = historyStore.toggleFavorite(for: url, title: title)
        syncFromHistoryStore()
    }

    func toggleCurrentComicFavorite() {
        guard let url = sourceURL else { return }
        toggleFavorite(for: url, title: bookTitle)
    }

    func toggleCurrentPageBookmark() {
        guard let url = sourceURL, hasComicLoaded else { return }
        historyStore.toggleBookmark(pageIndex: cursor.pageIndex, for: url)
        currentBookmarks = historyStore.bookmarks(for: url)
    }

    func setCompleted(_ completed: Bool, for url: URL, title: String? = nil) {
        historyStore.setCompleted(completed, for: url, title: title)
        syncFromHistoryStore()
    }

    func removeFromRecents(_ entry: RecentComicEntry) {
        historyStore.removeRecent(id: entry.id)
        syncFromHistoryStore()
    }

    func clearRecents() {
        historyStore.clearRecents()
        syncFromHistoryStore()
    }

    func removeImportedFolder(_ folder: ImportedFolderEntry) {
        historyStore.removeImportedFolder(id: folder.id)
        folderItemsByPath.removeValue(forKey: folder.id)
        syncFromHistoryStore()
        if case .folder(let activePath) = selectedLibrarySection, activePath == folder.id {
            selectedLibrarySection = .home
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func syncFromHistoryStore() {
        recentComics = historyStore.existingRecents
        importedFolders = historyStore.importedFolders.filter {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private func persistCurrentProgress() {
        if let url = sourceURL, !pages.isEmpty {
            historyStore.updateProgress(
                for: url,
                pageIndex: cursor.pageIndex,
                panelIndex: cursor.panelIndex,
                totalPages: pages.count
            )
            recentComics = historyStore.existingRecents
        }
        if let cloudID = activeCloudComicID, isCloudConnected, !pages.isEmpty {
            let pIdx = cursor.pageIndex
            let panIdx = cursor.panelIndex
            let total = pages.count
            if let localIdx = cloudComics.firstIndex(where: { $0.id == cloudID }) {
                cloudComics[localIdx].lastPageIndex = pIdx
                cloudComics[localIdx].lastPanelIndex = panIdx
                if total > 1 && pIdx >= total - 1 {
                    cloudComics[localIdx].isCompleted = true
                }
            }
            if canUploadToCloud {
                Task.detached(priority: .utility) {
                    await NeonCloudSyncService.shared.syncProgress(
                        comicID: cloudID,
                        pageIndex: pIdx,
                        panelIndex: panIdx,
                        totalPages: total
                    )
                }
            }
        }
    }

    // MARK: - Neon Cloud Sync Actions

    func connectNeon(connectionString: String) {
        isCloudBusy = true
        cloudErrorMessage = nil
        cloudStatusMessage = "Connecting to Neon PostgreSQL…"
        cloudProgress = 0.2

        Task {
            do {
                let status = try await NeonCloudSyncService.shared.connectAndInitializeSchema(connectionString: connectionString)
                let comics = try await NeonCloudSyncService.shared.listCloudComics()
                self.isCloudConnected = true
                self.cloudSyncStatus = status
                self.cloudComics = comics
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudStatusMessage = ""
            } catch {
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    func disconnectNeon() {
        NeonCloudSyncService.shared.disconnect()
        isCloudConnected = false
        cloudComics = []
        cloudSyncStatus = nil
        activeCloudComicID = nil
        cloudErrorMessage = nil
    }

    func useReadOnlyCloud() {
        NeonCloudSyncService.shared.resetToReadOnlyDefault()
        isCloudConnected = NeonCloudSyncService.shared.isConfigured
        cloudErrorMessage = nil
        refreshCloudLibrary()
    }

    func refreshCloudLibrary() {
        guard isCloudConnected else { return }
        isCloudBusy = true
        cloudErrorMessage = nil
        cloudStatusMessage = "Refreshing Cloud Library…"
        cloudProgress = 0.3

        Task {
            do {
                async let statusReq = NeonCloudSyncService.shared.fetchSyncStatus()
                async let listReq = NeonCloudSyncService.shared.listCloudComics()
                let (status, comics) = try await (statusReq, listReq)
                self.cloudSyncStatus = status
                self.cloudComics = comics
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudStatusMessage = ""
            } catch {
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    func uploadCurrentComicToCloud() {
        guard hasComicLoaded else { return }
        guard isCloudConnected else {
            showLibrary(section: .cloud)
            return
        }
        guard canUploadToCloud else {
            cloudErrorMessage = "Cloud library is in Read-Only mode. Open Cloud Settings (gear icon) and connect with your owner Neon string to upload."
            showLibrary(section: .cloud)
            return
        }
        isCloudBusy = true
        cloudErrorMessage = nil
        cloudProgress = 0.02
        cloudStatusMessage = "Preparing upload…"

        let titleSnap = bookTitle
        let urlSnap = sourceURL
        let pagesSnap = pages
        let settingsSnap = detectionSettings
        let pageIdx = cursor.pageIndex
        let panelIdx = cursor.panelIndex
        let fav = isCurrentComicFavorite

        Task {
            do {
                let record = try await NeonCloudSyncService.shared.uploadComic(
                    title: titleSnap,
                    sourceURL: urlSnap,
                    pages: pagesSnap,
                    detectionSettings: settingsSnap,
                    lastPageIndex: pageIdx,
                    lastPanelIndex: panelIdx,
                    isFavorite: fav
                ) { frac, msg in
                    Task { @MainActor in
                        self.cloudProgress = frac
                        self.cloudStatusMessage = msg
                    }
                }
                self.activeCloudComicID = record.id
                let status = try? await NeonCloudSyncService.shared.fetchSyncStatus()
                let comics = try? await NeonCloudSyncService.shared.listCloudComics()
                if let status { self.cloudSyncStatus = status }
                if let comics { self.cloudComics = comics }
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudStatusMessage = ""
            } catch {
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    func pickAndUploadComicToCloud() {
        guard isCloudConnected else {
            showLibrary(section: .cloud)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Comic (.cbz, .cbr) to Upload to Neon Cloud"
        panel.prompt = "Upload"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let delegate = ComicOpenPanelDelegate(foldersOnly: false)
        self.openPanelDelegate = delegate
        panel.delegate = delegate
        let picked = panel.runModal() == .OK ? panel.url : nil
        self.openPanelDelegate = nil
        guard let url = picked else { return }

        isCloudBusy = true
        cloudErrorMessage = nil
        cloudProgress = 0.02
        cloudStatusMessage = "Extracting \(url.lastPathComponent)…"
        let settingsSnap = detectionSettings

        Task {
            do {
                let archive = try await Task.detached(priority: .userInitiated) {
                    try CBZLoader.load(from: url)
                }.value
                defer { CBZLoader.cleanupExtractionDirectory(archive.extractionDirectory) }

                let record = try await NeonCloudSyncService.shared.uploadComic(
                    title: archive.title,
                    sourceURL: archive.sourceURL,
                    pages: archive.pages,
                    detectionSettings: settingsSnap,
                    lastPageIndex: 0,
                    lastPanelIndex: 0,
                    isFavorite: false
                ) { frac, msg in
                    Task { @MainActor in
                        self.cloudProgress = frac
                        self.cloudStatusMessage = msg
                    }
                }
                self.activeCloudComicID = record.id
                let status = try? await NeonCloudSyncService.shared.fetchSyncStatus()
                let comics = try? await NeonCloudSyncService.shared.listCloudComics()
                if let status { self.cloudSyncStatus = status }
                if let comics { self.cloudComics = comics }
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudStatusMessage = ""
            } catch {
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    func openCloudComic(_ record: CloudComicRecord) {
        stopPlayback()
        analysisTask?.cancel()
        isCloudBusy = true
        cloudErrorMessage = nil
        cloudProgress = 0.05
        cloudStatusMessage = "Downloading \(record.title)…"

        Task {
            do {
                let (cacheDir, loadedPages) = try await NeonCloudSyncService.shared.downloadCloudComic(record: record) { frac, msg in
                    Task { @MainActor in
                        self.cloudProgress = frac
                        self.cloudStatusMessage = msg
                    }
                }
                PageImageCache.shared.clear()
                self.extractionDirectory = nil // Keep cloud cache reusable across opens
                self.sourceURL = cacheDir
                self.bookTitle = record.title
                self.pages = loadedPages
                self.activeCloudComicID = record.id
                self.resetZoom()

                let resumePage = (!record.isCompleted && loadedPages.indices.contains(record.lastPageIndex)) ? record.lastPageIndex : 0
                let resumePanel = (resumePage == record.lastPageIndex) ? record.lastPanelIndex : 0
                self.cursor = GlobalPanelCursor(pageIndex: resumePage, panelIndex: resumePanel, isEstablishingShot: false)
                self.currentBookmarks = self.historyStore.bookmarks(for: cacheDir)
                self.isEditingPanels = false
                self.isChromeHidden = false
                self.isShowingLibrary = false
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudStatusMessage = ""
                if loadedPages.contains(where: { $0.analysisState == .pending }) {
                    self.startBackgroundAnalysis(prioritizing: resumePage)
                }
            } catch {
                self.isCloudBusy = false
                self.cloudProgress = 0
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    func deleteCloudComic(_ record: CloudComicRecord) {
        guard canUploadToCloud else {
            cloudErrorMessage = "Cloud library is in Read-Only mode. Owner credentials are required to delete comics."
            return
        }
        isCloudBusy = true
        cloudErrorMessage = nil
        cloudStatusMessage = "Deleting \(record.title)…"
        Task {
            do {
                try await NeonCloudSyncService.shared.deleteCloudComic(id: record.id)
                self.cloudComics.removeAll { $0.id == record.id }
                if self.activeCloudComicID == record.id { self.activeCloudComicID = nil }
                self.cloudSyncStatus = try? await NeonCloudSyncService.shared.fetchSyncStatus()
                self.isCloudBusy = false
                self.cloudStatusMessage = ""
            } catch {
                self.isCloudBusy = false
                self.cloudErrorMessage = error.localizedDescription
            }
        }
    }

    private func migrateLegacyLastFolderIfNeeded() {
        let key = "PanelFlow.lastLibraryFolderPath"
        guard let legacyPath = UserDefaults.standard.string(forKey: key), !legacyPath.isEmpty else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: legacyPath, isDirectory: &isDir), isDir.boolValue {
            historyStore.addImportedFolder(URL(fileURLWithPath: legacyPath))
        }
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func rescanAllImportedFolders() {
        let folders = importedFolders
        guard !folders.isEmpty else { return }
        Task.detached(priority: .utility) {
            var scanned: [String: [ComicLibraryItem]] = [:]
            for folder in folders {
                if case .library(_, _, let items) = ComicLibraryService.scanFolder(at: folder.url) {
                    scanned[folder.id] = items
                }
            }
            let result = scanned
            await MainActor.run {
                self.folderItemsByPath = result
            }
        }
    }

    // MARK: - Opening Comics & Importing Folders

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "Open Comic (.cbz, .cbr) or Folder"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let delegate = ComicOpenPanelDelegate(foldersOnly: false)
        self.openPanelDelegate = delegate
        panel.delegate = delegate

        if panel.runModal() == .OK, let url = panel.url {
            openInput(from: url)
        }
        self.openPanelDelegate = nil
    }

    func openFolderPicker() {
        let panel = NSOpenPanel()
        panel.title = "Import Comic Folder"
        panel.message = "Choose a folder containing .cbz, .cbr, or image comic folders."
        panel.prompt = "Import Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let delegate = ComicOpenPanelDelegate(foldersOnly: true)
        self.openPanelDelegate = delegate
        panel.delegate = delegate

        if panel.runModal() == .OK, let url = panel.url {
            importFolder(from: url)
        }
        self.openPanelDelegate = nil
    }

    func openInput(from url: URL) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            importFolder(from: url)
        } else {
            loadComic(from: url)
        }
    }

    func importFolder(from folderURL: URL) {
        stopPlayback()
        isScanningLibrary = true
        errorMessage = nil

        Task.detached(priority: .userInitiated) {
            let outcome = ComicLibraryService.scanFolder(at: folderURL)
            await MainActor.run {
                self.isScanningLibrary = false
                switch outcome {
                case .library(let url, _, let items):
                    let stdPath = url.standardizedFileURL.path
                    self.historyStore.addImportedFolder(url)
                    self.folderItemsByPath[stdPath] = items
                    self.syncFromHistoryStore()
                    self.selectedLibrarySection = .folder(stdPath)
                    self.librarySearchQuery = ""
                    self.isShowingLibrary = true
                    self.isEditingPanels = false
                    self.isChromeHidden = false
                case .singleComic(let comicFolderURL):
                    self.loadComic(from: comicFolderURL)
                case .empty:
                    self.errorMessage = "No .cbz, .cbr, or comic images were found in \"\(folderURL.lastPathComponent)\"."
                }
            }
        }
    }

    func openLibraryItem(_ item: ComicLibraryItem, startFromBeginning: Bool = false) {
        loadComic(from: item.url, startFromBeginning: startFromBeginning)
    }

    func showLibrary(section: LibrarySection? = nil) {
        stopPlayback()
        isEditingPanels = false
        isChromeHidden = false
        if let section {
            selectedLibrarySection = section
        }
        isShowingLibrary = true
    }

    func resumeCurrentComic() {
        guard hasComicLoaded else { return }
        isShowingLibrary = false
    }

    func openNextIssue() {
        guard let next = nextLibraryIssue else { return }
        openLibraryItem(next)
    }

    func openPreviousIssue() {
        guard let idx = currentLibraryIndex, idx > 0 else { return }
        openLibraryItem(activeIssueList[idx - 1])
    }

    func loadComic(from url: URL, startFromBeginning: Bool = false) {
        stopPlayback()
        analysisTask?.cancel()

        isLoadingArchive = true
        errorMessage = nil

        let oldDir = extractionDirectory
        extractionDirectory = nil
        PageImageCache.shared.clear()

        Task.detached(priority: .userInitiated) {
            CBZLoader.cleanupExtractionDirectory(oldDir)
            do {
                let archive = try CBZLoader.load(from: url)
                await MainActor.run {
                    self.extractionDirectory = archive.extractionDirectory
                    self.sourceURL = archive.sourceURL
                    self.bookTitle = archive.title
                    self.pages = archive.pages
                    let candidateCloudID = NeonCloudSyncService.stableComicID(title: archive.title, pageCount: archive.pages.count)
                    self.activeCloudComicID = self.cloudComics.contains(where: { $0.id == candidateCloudID }) ? candidateCloudID : nil
                    self.resetZoom()

                    // Record in Recently Opened and resume where user left off (unless finished or starting fresh)
                    let saved = self.historyStore.recordOpen(
                        url: archive.sourceURL,
                        title: archive.title,
                        totalPages: archive.pages.count
                    )
                    let resumePage = (!startFromBeginning && !saved.isCompleted && archive.pages.indices.contains(saved.lastPageIndex))
                        ? saved.lastPageIndex
                        : 0
                    let resumePanel = (!startFromBeginning && resumePage == saved.lastPageIndex)
                        ? saved.lastPanelIndex
                        : 0

                    self.currentBookmarks = self.historyStore.bookmarks(for: archive.sourceURL)
                    self.syncFromHistoryStore()

                    self.cursor = GlobalPanelCursor(
                        pageIndex: resumePage,
                        panelIndex: resumePanel,
                        isEstablishingShot: resumePage == 0 && self.establishingShotEnabled
                    )
                    self.panelProgress = 0
                    self.isEditingPanels = false
                    self.isChromeHidden = false
                    self.isShowingLibrary = false
                    self.isLoadingArchive = false
                    self.startBackgroundAnalysis(prioritizing: resumePage)
                }
            } catch {
                await MainActor.run {
                    self.isLoadingArchive = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func loadDemoComic() {
        stopPlayback()
        isLoadingArchive = true
        errorMessage = nil
        Task.detached(priority: .userInitiated) {
            do {
                let demoCBZ = try SampleComicGenerator.generateSampleCBZ()
                await MainActor.run {
                    self.loadComic(from: demoCBZ, startFromBeginning: true)
                }
            } catch {
                await MainActor.run {
                    self.isLoadingArchive = false
                    self.errorMessage = "Could not generate demo comic: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Panel Detection & OCR Pipeline

    func startBackgroundAnalysis(prioritizing priorityPage: Int) {
        analysisTask?.cancel()
        let snapshotPages = pages.map { ($0.index, $0.imageURL, $0.analysisState) }
        let settings = detectionSettings

        analysisTask = Task {
            if snapshotPages.indices.contains(priorityPage) {
                let (idx, url, state) = snapshotPages[priorityPage]
                if state != .ready {
                    await analyzeSinglePage(index: idx, url: url, settings: settings)
                }
            }

            let remaining = snapshotPages.filter { $0.0 != priorityPage && $0.2 != .ready }
            let batchSize = 4
            var offset = 0
            while offset < remaining.count {
                if Task.isCancelled { return }
                let end = min(offset + batchSize, remaining.count)
                let slice = Array(remaining[offset..<end])

                await withTaskGroup(of: Void.self) { group in
                    for (idx, url, _) in slice {
                        group.addTask {
                            await self.analyzeSinglePage(index: idx, url: url, settings: settings)
                        }
                    }
                }
                offset = end
            }
        }
    }

    private func analyzeSinglePage(index: Int, url: URL, settings: PanelDetectionSettings) async {
        guard !Task.isCancelled else { return }
        await MainActor.run {
            if self.pages.indices.contains(index) {
                self.pages[index].analysisState = .analyzing
            }
        }

        let detected = await Task.detached(priority: .userInitiated) {
            PanelDetector.detectPanels(imageURL: url, settings: settings)
        }.value

        guard !Task.isCancelled else { return }

        await MainActor.run {
            guard self.pages.indices.contains(index) else { return }
            self.pages[index].panels = detected
            self.pages[index].analysisState = .ready
            if self.cursor.pageIndex == index {
                self.cursor.panelIndex = min(self.cursor.panelIndex, max(0, detected.count - 1))
            }
        }
    }

    func redetectCurrentPage() {
        guard let page = currentPage else { return }
        let idx = page.index
        let url = page.imageURL
        let settings = detectionSettings
        Task {
            await analyzeSinglePage(index: idx, url: url, settings: settings)
        }
    }

    func redetectAllPages() {
        for i in pages.indices {
            pages[i].analysisState = .pending
        }
        startBackgroundAnalysis(prioritizing: cursor.pageIndex)
    }

    func setReadingDirection(_ direction: ReadingDirection) {
        guard detectionSettings.readingDirection != direction else { return }
        detectionSettings.readingDirection = direction
        for i in pages.indices {
            pages[i].panels = PanelDetector.reorderPanels(pages[i].panels, direction: direction)
        }
        cursor.panelIndex = min(cursor.panelIndex, max(0, (currentPage?.panels.count ?? 1) - 1))
    }

    // MARK: - Navigation

    func nextPanel(autoTriggered: Bool = false) {
        guard hasComicLoaded, !isShowingLibrary else { return }
        panelProgress = 0
        lastTickDate = Date()

        if isNormalMode {
            let step = secondarySpreadPage != nil ? 2 : 1
            if cursor.pageIndex + step < pages.count {
                jumpToPage(cursor.pageIndex + step, panelIndex: 0, establishing: false)
            } else if autoTriggered && loopSlideshow {
                jumpToPage(0, panelIndex: 0, establishing: false)
            } else if autoTriggered {
                stopPlayback()
            }
            return
        }

        if cursor.isEstablishingShot {
            cursor.isEstablishingShot = false
            cursor.panelIndex = 0
            return
        }

        guard let page = currentPage else { return }
        if cursor.panelIndex + 1 < page.panels.count {
            cursor.panelIndex += 1
            persistCurrentProgress()
        } else if cursor.pageIndex + 1 < pages.count {
            jumpToPage(cursor.pageIndex + 1, establishing: establishingShotEnabled)
        } else {
            if autoTriggered && loopSlideshow {
                jumpToPage(0, establishing: establishingShotEnabled)
            } else if autoTriggered {
                stopPlayback()
            }
        }
    }

    func previousPanel() {
        guard hasComicLoaded, !isShowingLibrary else { return }
        panelProgress = 0
        lastTickDate = Date()

        if isNormalMode {
            guard cursor.pageIndex > 0 else { return }
            let backStep = (twoPageSpread && cursor.pageIndex >= 3) ? 2 : 1
            jumpToPage(max(0, cursor.pageIndex - backStep), panelIndex: 0, establishing: false)
            return
        }

        if cursor.isEstablishingShot {
            if cursor.pageIndex > 0 {
                let prevPage = pages[cursor.pageIndex - 1]
                cursor = GlobalPanelCursor(
                    pageIndex: prevPage.index,
                    panelIndex: max(0, prevPage.panels.count - 1),
                    isEstablishingShot: false
                )
                persistCurrentProgress()
            }
            return
        }

        if cursor.panelIndex > 0 {
            cursor.panelIndex -= 1
            persistCurrentProgress()
        } else if cursor.pageIndex > 0 {
            let prevPage = pages[cursor.pageIndex - 1]
            cursor = GlobalPanelCursor(
                pageIndex: prevPage.index,
                panelIndex: max(0, prevPage.panels.count - 1),
                isEstablishingShot: false
            )
            ensurePageAnalyzed(prevPage.index)
            persistCurrentProgress()
        }
    }

    func nextPage() {
        guard !isShowingLibrary else { return }
        let step = (isNormalMode && secondarySpreadPage != nil) ? 2 : 1
        guard cursor.pageIndex + step < pages.count else { return }
        jumpToPage(cursor.pageIndex + step, establishing: !isNormalMode && establishingShotEnabled)
    }

    func previousPage() {
        guard !isShowingLibrary, cursor.pageIndex > 0 else { return }
        let backStep = (isNormalMode && twoPageSpread && cursor.pageIndex >= 3) ? 2 : 1
        jumpToPage(max(0, cursor.pageIndex - backStep), establishing: !isNormalMode && establishingShotEnabled)
    }

    func jumpToPage(_ pageIndex: Int, panelIndex: Int = 0, establishing: Bool = false) {
        guard pages.indices.contains(pageIndex) else { return }
        let maxPanel = max(0, pages[pageIndex].panels.count - 1)
        cursor = GlobalPanelCursor(
            pageIndex: pageIndex,
            panelIndex: min(max(0, panelIndex), maxPanel),
            isEstablishingShot: establishing
        )
        panelProgress = 0
        lastTickDate = Date()
        resetZoom()
        ensurePageAnalyzed(pageIndex)
        persistCurrentProgress()
    }

    func jumpToGlobalFraction(_ fraction: Double) {
        let clamped = min(1, max(0, fraction))
        if isNormalMode {
            let targetPage = min(max(0, pages.count - 1), Int(round(clamped * Double(max(0, pages.count - 1)))))
            jumpToPage(targetPage, panelIndex: 0, establishing: false)
            return
        }
        let total = max(1, totalDetectedPanels)
        let targetGlobal = min(total - 1, Int(round(clamped * Double(total - 1))))

        var running = 0
        for page in pages {
            if targetGlobal < running + page.panels.count {
                jumpToPage(page.index, panelIndex: targetGlobal - running, establishing: false)
                return
            }
            running += page.panels.count
        }
    }

    private func ensurePageAnalyzed(_ pageIndex: Int) {
        guard pages.indices.contains(pageIndex) else { return }
        if pages[pageIndex].analysisState == .pending {
            let url = pages[pageIndex].imageURL
            let settings = detectionSettings
            Task {
                await analyzeSinglePage(index: pageIndex, url: url, settings: settings)
            }
        }
    }

    // MARK: - Auto Slideshow Playback

    func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }

    func startPlayback() {
        guard hasComicLoaded, !isShowingLibrary else { return }
        if isEditingPanels { isEditingPanels = false }
        isPlaying = true
        lastTickDate = Date()

        playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPlayback()
            }
        }
    }

    func stopPlayback() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    private func tickPlayback() {
        guard isPlaying, hasComicLoaded, !isShowingLibrary else { return }
        let now = Date()
        let dt = now.timeIntervalSince(lastTickDate)
        lastTickDate = now

        let dwell = max(0.4, currentDwellDuration)
        panelProgress += dt / dwell

        if panelProgress >= 1.0 {
            nextPanel(autoTriggered: true)
        }
    }

    // MARK: - Interactive Panel Editing

    func addManualPanel(_ rect: NormalizedRect) {
        guard pages.indices.contains(cursor.pageIndex) else { return }
        let clamped = rect.clamped()
        guard clamped.width >= 0.03, clamped.height >= 0.03 else { return }

        var newPanel = ComicPanel(rect: clamped, isManual: true)
        if detectionSettings.enableOCR {
            let annotated = OCREngine.annotatePanelsFullRes(
                panels: [newPanel],
                imageURL: pages[cursor.pageIndex].imageURL,
                direction: detectionSettings.readingDirection,
                accurate: detectionSettings.accurateOCR
            )
            if let first = annotated.first {
                newPanel = first
            }
        }
        pages[cursor.pageIndex].panels.append(newPanel)
        pages[cursor.pageIndex].panels = PanelDetector.reorderPanels(
            pages[cursor.pageIndex].panels,
            direction: detectionSettings.readingDirection
        )
        if let newIdx = pages[cursor.pageIndex].panels.firstIndex(where: { $0.id == newPanel.id }) {
            cursor.panelIndex = newIdx
        }
    }

    func deletePanel(at index: Int) {
        guard pages.indices.contains(cursor.pageIndex),
              pages[cursor.pageIndex].panels.count > 1,
              pages[cursor.pageIndex].panels.indices.contains(index) else { return }
        pages[cursor.pageIndex].panels.remove(at: index)
        cursor.panelIndex = min(cursor.panelIndex, pages[cursor.pageIndex].panels.count - 1)
    }

    func movePanel(from index: Int, by delta: Int) {
        guard pages.indices.contains(cursor.pageIndex) else { return }
        let target = index + delta
        guard pages[cursor.pageIndex].panels.indices.contains(index),
              pages[cursor.pageIndex].panels.indices.contains(target) else { return }
        pages[cursor.pageIndex].panels.swapAt(index, target)
        cursor.panelIndex = target
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let divisor = pow(10.0, Double(places))
        return CGFloat((Double(self) * divisor).rounded() / divisor)
    }
}
