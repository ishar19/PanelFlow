import SwiftUI
import AppKit

/// Left reader sidebar: Pages thumbnails, Bookmarks filter, and quick OCR text search.
struct PageSidebarView: View {
    @ObservedObject var vm: ComicReaderViewModel
    @State private var showBookmarksOnly: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("Search text…", text: $vm.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !vm.searchQuery.isEmpty {
                        Button {
                            vm.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 2) {
                    segmentButton(title: "Pages", isSelected: !showBookmarksOnly) {
                        showBookmarksOnly = false
                    }
                    segmentButton(
                        title: vm.sortedBookmarkedPages.isEmpty ? "Bookmarks" : "Bookmarks (\(vm.sortedBookmarkedPages.count))",
                        isSelected: showBookmarksOnly
                    ) {
                        showBookmarksOnly = true
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.07), lineWidth: 1))
            }
            .padding(10)

            Divider().opacity(0.14)

            if !vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResultsList
            } else if showBookmarksOnly {
                bookmarksList
            } else {
                pagesThumbnailList
            }
        }
        .background(Color(red: 0.072, green: 0.076, blue: 0.094))
    }

    private func segmentButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.white.opacity(0.14) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var bookmarksList: some View {
        let bookmarked = vm.sortedBookmarkedPages.compactMap { idx in
            vm.pages.indices.contains(idx) ? vm.pages[idx] : nil
        }
        return Group {
            if bookmarked.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "bookmark")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("No Bookmarks Yet")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Press ⌘D to bookmark a page.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary.opacity(0.8))
                    Spacer()
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(bookmarked) { page in
                            PageThumbnailRow(
                                page: page,
                                isCurrentPage: page.index == vm.cursor.pageIndex,
                                isBookmarked: true,
                                activePanelIndex: (!vm.isNormalMode && page.index == vm.cursor.pageIndex) ? vm.cursor.panelIndex : nil,
                                onSelectPage: { vm.jumpToPage(page.index, panelIndex: 0) },
                                onSelectPanel: { pIdx in vm.jumpToPage(page.index, panelIndex: pIdx) }
                            )
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private var searchResultsList: some View {
        let hits = vm.searchResults
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if hits.isEmpty {
                    Text("No matches found.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(14)
                } else {
                    ForEach(hits) { hit in
                        Button {
                            vm.jumpToPage(hit.pageIndex, panelIndex: hit.panelIndex)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Page \(hit.pageIndex + 1) · Panel \(hit.panelIndex + 1)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.orange)
                                Text(hit.text)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 8)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var pagesThumbnailList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(vm.pages) { page in
                        PageThumbnailRow(
                            page: page,
                            isCurrentPage: page.index == vm.cursor.pageIndex,
                            isBookmarked: vm.currentBookmarks.contains(page.index),
                            activePanelIndex: (!vm.isNormalMode && page.index == vm.cursor.pageIndex) ? vm.cursor.panelIndex : nil,
                            onSelectPage: { vm.jumpToPage(page.index, panelIndex: 0) },
                            onSelectPanel: { pIdx in vm.jumpToPage(page.index, panelIndex: pIdx) }
                        )
                        .id(page.index)
                    }
                }
                .padding(10)
            }
            .onChange(of: vm.cursor.pageIndex) { _, newPage in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newPage, anchor: .center)
                }
            }
        }
    }
}

private struct PageThumbnailRow: View {
    let page: ComicPage
    let isCurrentPage: Bool
    let isBookmarked: Bool
    let activePanelIndex: Int?
    let onSelectPage: () -> Void
    let onSelectPanel: (Int) -> Void

    @State private var thumb: NSImage? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onSelectPage) {
                HStack(spacing: 10) {
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.black.opacity(0.35))
                            .frame(width: 46, height: 64)

                        if let thumb {
                            GeometryReader { geo in
                                Image(nsImage: thumb)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                                    .clipped()
                            }
                            .frame(width: 46, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            ProgressView().controlSize(.mini)
                        }

                        if isBookmarked {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .padding(3)
                                .background(.black.opacity(0.75), in: Circle())
                                .padding(2)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(isCurrentPage ? Color.orange : Color.white.opacity(0.10), lineWidth: isCurrentPage ? 1.8 : 1)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Page \(page.index + 1)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(isCurrentPage ? .white : .white.opacity(0.85))

                        switch page.analysisState {
                        case .ready:
                            Text("\(page.panels.count) panel\(page.panels.count == 1 ? "" : "s")")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        case .analyzing, .pending:
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text("Scanning…")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        case .failed:
                            Text("1 panel")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isCurrentPage ? Color.orange.opacity(0.14) : Color.white.opacity(0.03))
                )
            }
            .buttonStyle(.plain)

            if let activePanelIndex, page.panels.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(0..<page.panels.count, id: \.self) { idx in
                            let isCurrent = activePanelIndex == idx
                            Button {
                                onSelectPanel(idx)
                            } label: {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .frame(minWidth: 22, minHeight: 20)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(isCurrent ? Color.orange : Color.white.opacity(0.08))
                                    )
                                    .foregroundStyle(isCurrent ? .black : .white.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .onAppear {
            loadThumbIfNeeded()
        }
    }

    private func loadThumbIfNeeded() {
        guard thumb == nil else { return }
        let url = page.imageURL
        Task.detached(priority: .utility) {
            let loaded = PageImageCache.shared.thumbnail(for: url, maxPixelSize: 160)
            await MainActor.run {
                self.thumb = loaded
            }
        }
    }
}

/// Streamlined Right Settings Inspector: Reader pacing + Panel controls.
struct InspectorSidebarView: View {
    @ObservedObject var vm: ComicReaderViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Reader & Slideshow")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 2) {
                        ForEach(ReadingDirection.allCases) { dir in
                            let selected = vm.detectionSettings.readingDirection == dir
                            Button {
                                vm.setReadingDirection(dir)
                            } label: {
                                Text(dir.shortLabel)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Color.white.opacity(0.14) : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.07), lineWidth: 1))

                    HStack {
                        Text("Transition")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            ForEach(TransitionStyle.allCases) { style in
                                Button {
                                    vm.transitionStyle = style
                                } label: {
                                    HStack {
                                        Text(style.rawValue)
                                        if vm.transitionStyle == style { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(vm.transitionStyle.rawValue)
                                    .font(.system(size: 11.5, weight: .medium))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    Toggle("Two-Page Spread (Normal)", isOn: Binding(
                        get: { vm.twoPageSpread },
                        set: { _ in vm.toggleTwoPageSpread() }
                    ))
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    Toggle("Smart Reading Pacing", isOn: $vm.smartOCRPacing)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                    if !vm.smartOCRPacing {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Panel Duration")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.1fs", vm.fixedDwellSeconds))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.orange)
                            }
                            Slider(value: $vm.fixedDwellSeconds, in: 1.0...8.0, step: 0.5)
                                .tint(.orange)
                        }
                    }

                    Toggle("Ken Burns Motion", isOn: $vm.kenBurnsEnabled)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                    Toggle("Page Establishing Shot", isOn: $vm.establishingShotEnabled)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                    Toggle("Loop Slideshow", isOn: $vm.loopSlideshow)
                        .font(.system(size: 12))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                .padding(12)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Panel Detection")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(vm.isEditingPanels ? "Done" : "Edit") {
                            vm.isEditingPanels.toggle()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Sensitivity")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(vm.detectionSettings.sensitivity * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.orange)
                        }
                        Slider(value: $vm.detectionSettings.sensitivity, in: 0.05...0.95, step: 0.05)
                            .tint(.orange)
                    }

                    HStack(spacing: 8) {
                        Button("Re-scan Page") {
                            vm.redetectCurrentPage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Re-scan All") {
                            vm.redetectAllPages()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if let page = vm.currentPage {
                        Divider().opacity(0.18)

                        ForEach(Array(page.panels.enumerated()), id: \.element.id) { idx, panel in
                            InspectorPanelRow(
                                index: idx,
                                panel: panel,
                                totalCount: page.panels.count,
                                isSelected: idx == vm.cursor.panelIndex,
                                onSelect: {
                                    vm.cursor.isEstablishingShot = false
                                    vm.cursor.panelIndex = idx
                                },
                                onMoveUp: { vm.movePanel(from: idx, by: -1) },
                                onMoveDown: { vm.movePanel(from: idx, by: 1) },
                                onDelete: { vm.deletePanel(at: idx) }
                            )
                        }
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(12)
        }
        .background(Color(red: 0.072, green: 0.076, blue: 0.094))
    }
}

private struct InspectorPanelRow: View {
    let index: Int
    let panel: ComicPanel
    let totalCount: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let badgeColor: Color = isSelected ? .black : .orange
        let badgeBg: Color = isSelected ? Color.orange : Color.orange.opacity(0.16)
        let rowBg: Color = isSelected ? Color.white.opacity(0.09) : Color.black.opacity(0.18)

        HStack(spacing: 8) {
            Text("#\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(badgeBg, in: RoundedRectangle(cornerRadius: 4))

            Text("\(Int(panel.rect.width * 100))×\(Int(panel.rect.height * 100))%")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Spacer()

            Button(action: onMoveUp) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .disabled(index == 0)

            Button(action: onMoveDown) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .disabled(index >= totalCount - 1)

            if totalCount > 1 {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(rowBg))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }
}
