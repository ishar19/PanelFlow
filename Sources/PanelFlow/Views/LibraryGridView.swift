import SwiftUI
import AppKit

/// Native macOS Home & Library hub with Folders sidebar, Continue Reading spotlight,
/// Recently Opened shelf, Favorites, sorting/filtering, and cover-art grid.
struct LibraryGridView: View {
    @ObservedObject var vm: ComicReaderViewModel

    private let gridColumns = [
        GridItem(.adaptive(minimum: 156, maximum: 188), spacing: 20)
    ]

    var body: some View {
        HStack(spacing: 0) {
            librarySidebar
                .frame(width: 214)

            Divider().opacity(0.14)

            Group {
                if vm.selectedLibrarySection == .cloud {
                    CloudLibraryView(vm: vm)
                } else if vm.selectedLibrarySection == .wiki {
                    ComicWikiView(vm: vm)
                } else if vm.selectedLibrarySection == .home && !vm.hasAnyLibraryContent {
                    emptyWelcomeCanvas
                } else if vm.selectedLibrarySection == .home {
                    homeDashboardScroll
                } else {
                    collectionGridScroll
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.047, green: 0.050, blue: 0.063))
        }
    }

    // MARK: - Left Library Sidebar

    private var librarySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        sidebarSectionLabel("LIBRARY")

                        sidebarRow(
                            title: "Home",
                            icon: "house.fill",
                            count: nil,
                            isSelected: vm.selectedLibrarySection == .home
                        ) {
                            vm.selectedLibrarySection = .home
                        }

                        sidebarRow(
                            title: "Favorites",
                            icon: "heart.fill",
                            iconColor: .pink,
                            count: vm.favoriteCount > 0 ? vm.favoriteCount : nil,
                            isSelected: vm.selectedLibrarySection == .favorites
                        ) {
                            vm.selectedLibrarySection = .favorites
                        }

                        sidebarRow(
                            title: "All Comics",
                            icon: "books.vertical.fill",
                            count: vm.allLibraryComics.isEmpty ? nil : vm.allLibraryComics.count,
                            isSelected: vm.selectedLibrarySection == .allComics
                        ) {
                            vm.selectedLibrarySection = .allComics
                        }

                        sidebarRow(
                            title: "Cloud",
                            icon: vm.isCloudConnected ? "icloud.fill" : "icloud",
                            iconColor: vm.isCloudConnected ? .orange : .secondary,
                            count: vm.cloudComics.isEmpty ? nil : vm.cloudComics.count,
                            isSelected: vm.selectedLibrarySection == .cloud
                        ) {
                            vm.selectedLibrarySection = .cloud
                        }

                        sidebarRow(
                            title: "Wiki",
                            icon: "globe.americas.fill",
                            iconColor: Color(red: 0.32, green: 0.72, blue: 0.98),
                            count: ComicWikiCatalog.allEntries.count,
                            isSelected: vm.selectedLibrarySection == .wiki
                        ) {
                            vm.selectedLibrarySection = .wiki
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            sidebarSectionLabel("FOLDERS")
                            Spacer()
                            Button {
                                vm.openFolderPicker()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                            .help("Import Comic Folder (⌘⇧O)")
                        }
                        .padding(.trailing, 4)

                        if vm.importedFolders.isEmpty {
                            Button {
                                vm.openFolderPicker()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.badge.plus")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.orange)
                                    Text("Import Folder…")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                        .foregroundStyle(.white.opacity(0.14))
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        } else {
                            ForEach(vm.importedFolders) { folder in
                                let count = vm.folderItemsByPath[folder.id]?.count ?? 0
                                sidebarRow(
                                    title: folder.name,
                                    icon: "folder.fill",
                                    iconColor: .orange.opacity(0.9),
                                    count: count > 0 ? count : nil,
                                    isSelected: vm.selectedLibrarySection == .folder(folder.id)
                                ) {
                                    vm.selectedLibrarySection = .folder(folder.id)
                                }
                                .contextMenu {
                                    Button("Reveal in Finder") {
                                        vm.revealInFinder(folder.url)
                                    }
                                    Divider()
                                    Button("Remove Folder", role: .destructive) {
                                        vm.removeImportedFolder(folder)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
            }

            Divider().opacity(0.14)

            // Subtle bottom utility actions
            VStack(spacing: 6) {
                Button {
                    vm.openFolderPicker()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 11.5))
                        Text("Import Folder")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button {
                    vm.loadDemoComic()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text("Try Sample Comic")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
            .padding(10)
        }
        .background(Color(red: 0.072, green: 0.076, blue: 0.094))
    }

    private func sidebarSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(.secondary.opacity(0.75))
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
    }

    private func sidebarRow(
        title: String,
        icon: String,
        iconColor: Color? = nil,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .foregroundStyle(isSelected ? .orange : (iconColor ?? .secondary))
                    .frame(width: 18)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? .orange : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(isSelected ? Color.orange.opacity(0.16) : Color.white.opacity(0.06))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.09) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Home Dashboard (Continue Reading + Recently Opened)

    private var homeDashboardScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // 1. Continue Reading spotlight strip
                if !vm.continueReadingComics.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Continue Reading")
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(vm.continueReadingComics) { entry in
                                    ContinueReadingCard(entry: entry) {
                                        vm.loadComic(from: entry.url)
                                    }
                                    .contextMenu {
                                        recentContextMenu(for: entry)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // 2. Recently Opened shelf
                if !vm.recentComics.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Recently Opened")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            Text("\(vm.recentComics.count)")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)

                            Spacer()

                            Button("Clear Recents") {
                                vm.clearRecents()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        }

                        let filteredRecents: [RecentComicEntry] = {
                            let q = vm.librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !q.isEmpty else { return vm.recentComics }
                            return vm.recentComics.filter { $0.title.localizedCaseInsensitiveContains(q) }
                        }()

                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 22) {
                            ForEach(filteredRecents) { entry in
                                LibraryComicCard(
                                    item: entry.libraryItem,
                                    history: entry,
                                    isActive: vm.sourceURL?.standardizedFileURL == entry.url.standardizedFileURL,
                                    onOpen: { vm.loadComic(from: entry.url) },
                                    onToggleFavorite: { vm.toggleFavorite(for: entry.url, title: entry.title) }
                                )
                                .contextMenu {
                                    recentContextMenu(for: entry)
                                }
                            }
                        }
                    }
                } else if !vm.allLibraryComics.isEmpty {
                    // Imported folders exist, no comic opened yet -> preview library right on Home!
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Ready to Read")
                                .font(.system(size: 19, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            Button("View All (\(vm.allLibraryComics.count))") {
                                vm.selectedLibrarySection = .allComics
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.orange)
                        }

                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 22) {
                            ForEach(vm.allLibraryComics.prefix(12)) { item in
                                comicGridCard(item: item)
                            }
                        }
                    }
                }
            }
            .padding(26)
        }
    }

    // MARK: - Folder / All Comics / Favorites Grid

    private var collectionGridScroll: some View {
        VStack(spacing: 0) {
            // Clean header bar with title, filter pills, and sort picker
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.currentSectionTitle)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(vm.activeSectionItems.count) comic\(vm.activeSectionItems.count == 1 ? "" : "s")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if vm.selectedLibrarySection != .favorites {
                    HStack(spacing: 4) {
                        ForEach(LibraryFilterOption.allCases) { opt in
                            let selected = vm.libraryFilter == opt
                            Button {
                                vm.libraryFilter = opt
                            } label: {
                                Text(opt.rawValue)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .black : .secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(selected ? Color.orange : Color.white.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Menu {
                    ForEach(LibrarySortOption.allCases) { sort in
                        Button {
                            vm.librarySort = sort
                        } label: {
                            HStack {
                                Text(sort.rawValue)
                                if vm.librarySort == sort {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10.5))
                        Text(vm.librarySort.rawValue)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 26)
            .padding(.top, 20)
            .padding(.bottom, 12)

            if vm.activeSectionItems.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: vm.selectedLibrarySection == .favorites ? "heart.slash" : "books.vertical")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary.opacity(0.65))
                    Text(emptySectionMessage)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    if !vm.librarySearchQuery.isEmpty || vm.libraryFilter != .all {
                        Button("Reset Filters") {
                            vm.librarySearchQuery = ""
                            vm.libraryFilter = .all
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 22) {
                        ForEach(vm.activeSectionItems) { item in
                            comicGridCard(item: item)
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 14)
                }
            }
        }
    }

    private var emptySectionMessage: String {
        if !vm.librarySearchQuery.isEmpty { return "No comics match \"\(vm.librarySearchQuery)\"." }
        switch vm.selectedLibrarySection {
        case .favorites: return "Heart any comic to pin it to Favorites."
        default: return "No comics match this filter."
        }
    }

    private func comicGridCard(item: ComicLibraryItem) -> some View {
        let hist = vm.historyEntry(for: item.url)
        return LibraryComicCard(
            item: item,
            history: hist,
            isActive: vm.sourceURL?.standardizedFileURL == item.url.standardizedFileURL,
            onOpen: { vm.openLibraryItem(item) },
            onToggleFavorite: { vm.toggleFavorite(for: item.url, title: item.title) }
        )
        .contextMenu {
            itemContextMenu(for: item, history: hist)
        }
    }

    // MARK: - Refined Empty Welcome Hero

    private var emptyWelcomeCanvas: some View {
        ZStack {
            // Subtle warm ambient spotlight behind the icon
            RadialGradient(
                colors: [Color.orange.opacity(0.11), Color.clear],
                center: .center,
                startRadius: 20,
                endRadius: 290
            )
            .offset(y: -45)
            .allowsHitTesting(false)

            VStack(spacing: 22) {
                Spacer()

                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.orange.opacity(0.22), Color.orange.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 82, height: 82)
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                        )

                    Image(systemName: "books.vertical.fill")
                        .font(.system(size: 35))
                        .foregroundStyle(.orange)
                }

                VStack(spacing: 7) {
                    Text("Welcome to PanelFlow")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    Text("Drop a .cbz, .cbr, or comic folder anywhere to start reading\npanel-by-panel or full page.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                HStack(spacing: 12) {
                    Button {
                        vm.openFolderPicker()
                    } label: {
                        Label("Import Folder…", systemImage: "folder.badge.plus")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)

                    Button {
                        vm.openFilePicker()
                    } label: {
                        Label("Open Comic…", systemImage: "doc")
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }

                Spacer()
            }
            .padding(32)
        }
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func itemContextMenu(for item: ComicLibraryItem, history: RecentComicEntry?) -> some View {
        Button("Open") { vm.openLibraryItem(item) }
        if (history?.lastPageIndex ?? 0) > 0 || history?.isCompleted == true {
            Button("Start from Page 1") { vm.openLibraryItem(item, startFromBeginning: true) }
        }
        Divider()
        Button(history?.isFavorite == true ? "Remove from Favorites" : "Add to Favorites") {
            vm.toggleFavorite(for: item.url, title: item.title)
        }
        Button(history?.isCompleted == true ? "Mark as Unread" : "Mark as Read") {
            vm.setCompleted(!(history?.isCompleted ?? false), for: item.url, title: item.title)
        }
        Divider()
        Button("Reveal in Finder") { vm.revealInFinder(item.url) }
    }

    @ViewBuilder
    private func recentContextMenu(for entry: RecentComicEntry) -> some View {
        Button(entry.lastPageIndex > 0 && !entry.isCompleted ? "Resume Page \(entry.lastPageIndex + 1)" : "Open") {
            vm.loadComic(from: entry.url)
        }
        if entry.lastPageIndex > 0 {
            Button("Start from Page 1") { vm.loadComic(from: entry.url, startFromBeginning: true) }
        }
        Divider()
        Button(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            vm.toggleFavorite(for: entry.url, title: entry.title)
        }
        Button(entry.isCompleted ? "Mark as Unread" : "Mark as Read") {
            vm.setCompleted(!entry.isCompleted, for: entry.url, title: entry.title)
        }
        Divider()
        Button("Reveal in Finder") { vm.revealInFinder(entry.url) }
        Button("Remove from Recents", role: .destructive) {
            vm.removeFromRecents(entry)
        }
    }
}

// MARK: - Continue Reading Wide Spotlight Card

private struct ContinueReadingCard: View {
    let entry: RecentComicEntry
    let onResume: () -> Void

    @State private var cover: NSImage? = nil
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onResume) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 72, height: 108)

                    if let cover {
                        GeometryReader { geo in
                            Image(nsImage: cover)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                                .clipped()
                        }
                        .frame(width: 72, height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(entry.format.rawValue)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())

                        Text(entry.lastOpenedAt, style: .relative)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Text(ComicLibraryService.cleanDisplayTitle(from: entry.title))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 2)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Page \(entry.lastPageIndex + 1) of \(entry.totalPages)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(entry.progressPercent)%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.orange)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule()
                                    .fill(Color.orange)
                                    .frame(width: geo.size.width * entry.progressFraction)
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .frame(width: 196, height: 102, alignment: .leading)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.08 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isHovered ? Color.orange.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: isHovered ? 14 : 8, y: 5)
            .scaleEffect(isHovered ? 1.015 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onAppear {
            guard cover == nil else { return }
            let item = entry.libraryItem
            Task.detached(priority: .utility) {
                let loaded = ComicLibraryService.loadCoverThumbnail(for: item, maxPixelSize: 280)
                await MainActor.run { self.cover = loaded }
            }
        }
    }
}

// MARK: - Cover Poster Card

private struct LibraryComicCard: View {
    let item: ComicLibraryItem
    let history: RecentComicEntry?
    let isActive: Bool
    let onOpen: () -> Void
    let onToggleFavorite: () -> Void

    @State private var cover: NSImage? = nil
    @State private var isHovered: Bool = false
    @State private var didAttemptLoad: Bool = false

    private var isFavorite: Bool { history?.isFavorite == true }
    private var isCompleted: Bool { history?.isCompleted == true }
    private var progress: Double { history?.progressFraction ?? 0 }
    private var hasProgress: Bool { !isCompleted && (history?.lastPageIndex ?? 0) > 0 }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .aspectRatio(0.66, contentMode: .fit)
                        .overlay {
                            if let cover {
                                GeometryReader { geo in
                                    Image(nsImage: cover)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                                        .clipped()
                                }
                            } else if didAttemptLoad {
                                VStack(spacing: 8) {
                                    Image(systemName: "book.closed.fill")
                                        .font(.system(size: 28))
                                        .foregroundStyle(.secondary.opacity(0.65))
                                    Text(item.format.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.secondary)
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            // Favorite heart pill (always visible if favorited, otherwise appears cleanly on hover)
                            if isFavorite || isHovered {
                                Button(action: onToggleFavorite) {
                                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(isFavorite ? .pink : .white.opacity(0.9))
                                        .padding(6)
                                        .background(.black.opacity(0.68), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .padding(7)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            HStack(spacing: 4) {
                                if isCompleted {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.green)
                                        .padding(3)
                                        .background(.black.opacity(0.72), in: Circle())
                                }
                                Text(item.format.rawValue)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(.black.opacity(0.72), in: Capsule())
                            }
                            .padding(7)
                        }
                        .overlay(alignment: .bottom) {
                            if hasProgress {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Rectangle().fill(.black.opacity(0.55))
                                        Rectangle()
                                            .fill(Color.orange)
                                            .frame(width: geo.size.width * progress)
                                    }
                                }
                                .frame(height: 4)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isActive ? Color.orange : (isHovered ? Color.orange.opacity(0.65) : Color.white.opacity(0.09)),
                                    lineWidth: isActive ? 2.2 : (isHovered ? 1.5 : 1)
                                )
                        )
                        .shadow(color: .black.opacity(isHovered ? 0.55 : 0.32), radius: isHovered ? 14 : 8, y: isHovered ? 7 : 4)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(ComicLibraryService.cleanDisplayTitle(from: item.title))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if hasProgress, let h = history {
                        Text("Page \(h.lastPageIndex + 1)/\(h.totalPages) · \(h.progressPercent)%")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange.opacity(0.9))
                    } else if isCompleted {
                        Text("Finished")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green.opacity(0.85))
                    } else if let sub = item.subtitle ?? item.formattedSize {
                        Text(sub)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .scaleEffect(isHovered ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onAppear {
            loadCoverIfNeeded()
        }
    }

    private func loadCoverIfNeeded() {
        guard !didAttemptLoad else { return }
        let targetItem = item
        Task.detached(priority: .utility) {
            let loaded = ComicLibraryService.loadCoverThumbnail(for: targetItem, maxPixelSize: 380)
            await MainActor.run {
                self.cover = loaded
                self.didAttemptLoad = true
            }
        }
    }
}
