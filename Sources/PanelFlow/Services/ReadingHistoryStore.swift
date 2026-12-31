import Foundation

struct RecentComicEntry: Identifiable, Codable, Hashable {
    /// Canonical standardized file path used as stable unique ID.
    let id: String
    let path: String
    var title: String
    var format: ComicFormatBadge
    var lastPageIndex: Int
    var lastPanelIndex: Int
    var totalPages: Int
    var lastOpenedAt: Date
    var isFavorite: Bool
    var isCompleted: Bool

    var url: URL { URL(fileURLWithPath: path) }

    var progressFraction: Double {
        if isCompleted { return 1.0 }
        guard totalPages > 0 else { return 0 }
        return min(1.0, max(0.0, Double(lastPageIndex + 1) / Double(totalPages)))
    }

    var progressPercent: Int {
        Int(round(progressFraction * 100))
    }

    var libraryItem: ComicLibraryItem {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value
        return ComicLibraryItem(
            id: id,
            url: url,
            title: title,
            subtitle: nil,
            format: format,
            fileSizeBytes: size
        )
    }
}

struct ImportedFolderEntry: Identifiable, Codable, Hashable {
    let id: String
    let path: String
    var name: String
    var addedAt: Date

    var url: URL { URL(fileURLWithPath: path) }
}

struct PersistedLibraryState: Codable {
    var recents: [RecentComicEntry] = []
    var importedFolders: [ImportedFolderEntry] = []
    /// Map of standardized comic path -> sorted bookmarked 0-based page indices.
    var bookmarksByComicPath: [String: [Int]] = [:]
}

/// Persists recently opened comics, reading progress, favorites, page bookmarks, and imported folders
/// cleanly as JSON in Application Support.
final class ReadingHistoryStore {

    private let storageURL: URL
    private(set) var state: PersistedLibraryState

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let dir = appSupport.appendingPathComponent("PanelFlow", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("library_state.json")
        }
        self.state = Self.loadState(from: self.storageURL)
    }

    // MARK: - Recents & Reading Progress

    var recents: [RecentComicEntry] {
        state.recents.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    var existingRecents: [RecentComicEntry] {
        let fm = FileManager.default
        return recents.filter { fm.fileExists(atPath: $0.path) }
    }

    var importedFolders: [ImportedFolderEntry] {
        state.importedFolders
    }

    func entry(for url: URL) -> RecentComicEntry? {
        let key = url.standardizedFileURL.path
        return state.recents.first { $0.id == key }
    }

    func recordOpen(url: URL, title: String, totalPages: Int) -> RecentComicEntry {
        let std = url.standardizedFileURL
        let key = std.path
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: key, isDirectory: &isDir)
        let badge = ComicFormatBadge.from(url: std, isDirectory: isDir.boolValue)

        if let idx = state.recents.firstIndex(where: { $0.id == key }) {
            state.recents[idx].title = title
            state.recents[idx].format = badge
            state.recents[idx].totalPages = max(1, totalPages)
            state.recents[idx].lastOpenedAt = Date()
            if state.recents[idx].lastPageIndex >= totalPages {
                state.recents[idx].lastPageIndex = 0
                state.recents[idx].lastPanelIndex = 0
            }
            let updated = state.recents[idx]
            save()
            return updated
        } else {
            let created = RecentComicEntry(
                id: key,
                path: key,
                title: title,
                format: badge,
                lastPageIndex: 0,
                lastPanelIndex: 0,
                totalPages: max(1, totalPages),
                lastOpenedAt: Date(),
                isFavorite: false,
                isCompleted: false
            )
            state.recents.insert(created, at: 0)
            if state.recents.count > 40 {
                state.recents = Array(state.recents.prefix(40))
            }
            save()
            return created
        }
    }

    func updateProgress(for url: URL, pageIndex: Int, panelIndex: Int, totalPages: Int) {
        let key = url.standardizedFileURL.path
        guard let idx = state.recents.firstIndex(where: { $0.id == key }) else { return }
        state.recents[idx].lastPageIndex = max(0, pageIndex)
        state.recents[idx].lastPanelIndex = max(0, panelIndex)
        state.recents[idx].totalPages = max(1, totalPages)
        state.recents[idx].lastOpenedAt = Date()
        if totalPages > 1 && pageIndex >= totalPages - 1 {
            state.recents[idx].isCompleted = true
        }
        save()
    }

    func setCompleted(_ completed: Bool, for url: URL, title: String? = nil) {
        let std = url.standardizedFileURL
        let key = std.path
        if let idx = state.recents.firstIndex(where: { $0.id == key }) {
            state.recents[idx].isCompleted = completed
            if !completed {
                state.recents[idx].lastPageIndex = 0
                state.recents[idx].lastPanelIndex = 0
            }
            save()
        } else if completed {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: key, isDirectory: &isDir)
            let created = RecentComicEntry(
                id: key,
                path: key,
                title: title ?? std.deletingPathExtension().lastPathComponent,
                format: ComicFormatBadge.from(url: std, isDirectory: isDir.boolValue),
                lastPageIndex: 0,
                lastPanelIndex: 0,
                totalPages: 1,
                lastOpenedAt: Date(),
                isFavorite: false,
                isCompleted: true
            )
            state.recents.insert(created, at: 0)
            save()
        }
    }

    func toggleFavorite(for url: URL, title: String? = nil) -> Bool {
        let std = url.standardizedFileURL
        let key = std.path
        if let idx = state.recents.firstIndex(where: { $0.id == key }) {
            state.recents[idx].isFavorite.toggle()
            let newValue = state.recents[idx].isFavorite
            save()
            return newValue
        } else {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: key, isDirectory: &isDir)
            let created = RecentComicEntry(
                id: key,
                path: key,
                title: title ?? std.deletingPathExtension().lastPathComponent,
                format: ComicFormatBadge.from(url: std, isDirectory: isDir.boolValue),
                lastPageIndex: 0,
                lastPanelIndex: 0,
                totalPages: 1,
                lastOpenedAt: Date(),
                isFavorite: true,
                isCompleted: false
            )
            state.recents.insert(created, at: 0)
            save()
            return true
        }
    }

    func isFavorite(url: URL) -> Bool {
        entry(for: url)?.isFavorite ?? false
    }

    func removeRecent(id: String) {
        state.recents.removeAll { $0.id == id }
        save()
    }

    func clearRecents() {
        // Keep favorites if any, or clear all non-favorite history? Standard macOS "Clear Recent" clears recents cleanly.
        state.recents.removeAll()
        save()
    }

    // MARK: - Page Bookmarks

    func bookmarks(for url: URL) -> Set<Int> {
        let key = url.standardizedFileURL.path
        return Set(state.bookmarksByComicPath[key] ?? [])
    }

    @discardableResult
    func toggleBookmark(pageIndex: Int, for url: URL) -> Bool {
        let key = url.standardizedFileURL.path
        var set = Set(state.bookmarksByComicPath[key] ?? [])
        let added: Bool
        if set.contains(pageIndex) {
            set.remove(pageIndex)
            added = false
        } else {
            set.insert(pageIndex)
            added = true
        }
        if set.isEmpty {
            state.bookmarksByComicPath.removeValue(forKey: key)
        } else {
            state.bookmarksByComicPath[key] = set.sorted()
        }
        save()
        return added
    }

    // MARK: - Imported Library Folders

    func addImportedFolder(_ url: URL) {
        let std = url.standardizedFileURL
        let key = std.path
        if let idx = state.importedFolders.firstIndex(where: { $0.id == key }) {
            state.importedFolders[idx].name = std.lastPathComponent
        } else {
            state.importedFolders.append(ImportedFolderEntry(
                id: key,
                path: key,
                name: std.lastPathComponent,
                addedAt: Date()
            ))
        }
        save()
    }

    func removeImportedFolder(id: String) {
        state.importedFolders.removeAll { $0.id == id }
        save()
    }

    // MARK: - Persistence

    private static func loadState(from url: URL) -> PersistedLibraryState {
        guard let data = try? Data(contentsOf: url) else {
            return PersistedLibraryState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(PersistedLibraryState.self, from: data)) ?? PersistedLibraryState()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: storageURL, options: .atomic)
    }
}
