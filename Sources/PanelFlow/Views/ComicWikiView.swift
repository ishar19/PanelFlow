import SwiftUI
import AppKit

/// Curated encyclopedia browser for 100 standalone comic books, crossover event books, and running series.
struct ComicWikiView: View {
    @ObservedObject var vm: ComicReaderViewModel

    @State private var selectedCategory: WikiComicCategory? = nil
    @State private var selectedPublisher: String = "All Publishers"
    @State private var activeDetailEntry: WikiComicEntry? = nil

    private let columns = [
        GridItem(.adaptive(minimum: 162, maximum: 196), spacing: 20)
    ]

    private var filteredEntries: [WikiComicEntry] {
        let q = vm.librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return ComicWikiCatalog.allEntries.filter { entry in
            if let cat = selectedCategory, entry.category != cat { return false }
            if selectedPublisher != "All Publishers" && entry.publisher != selectedPublisher { return false }
            if !q.isEmpty {
                let haystack = "\(entry.title) \(entry.era) \(entry.creators) \(entry.publisher) \(entry.tagline) \(entry.keyCharacters.joined(separator: " ")) \(entry.readingOrder.joined(separator: " "))"
                if !haystack.localizedCaseInsensitiveContains(q) { return false }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header with category pills & publisher filter
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Comic Wiki")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(filteredEntries.count) of \(ComicWikiCatalog.allEntries.count) curated guides")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // Category filter pills
                HStack(spacing: 4) {
                    categoryPill(title: "All", isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(WikiComicCategory.allCases) { cat in
                        categoryPill(title: cat.rawValue, isSelected: selectedCategory == cat) {
                            selectedCategory = cat
                        }
                    }
                }

                // Publisher dropdown
                Menu {
                    Button {
                        selectedPublisher = "All Publishers"
                    } label: {
                        HStack {
                            Text("All Publishers")
                            if selectedPublisher == "All Publishers" { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    ForEach(ComicWikiCatalog.publishers, id: \.self) { pub in
                        Button {
                            selectedPublisher = pub
                        } label: {
                            HStack {
                                Text(pub)
                                if selectedPublisher == pub { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "building.2")
                            .font(.system(size: 10.5))
                        Text(selectedPublisher == "All Publishers" ? "Publisher" : selectedPublisher)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.white.opacity(0.86))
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

            if filteredEntries.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "books.vertical")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("No wiki entries match your filter.")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button("Reset Filters") {
                        selectedCategory = nil
                        selectedPublisher = "All Publishers"
                        vm.librarySearchQuery = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(filteredEntries) { entry in
                            let localMatch = matchingLibraryItem(for: entry)
                            WikiPosterCard(
                                entry: entry,
                                isInLibrary: localMatch != nil
                            ) {
                                activeDetailEntry = entry
                            }
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 14)
                }
            }
        }
        .sheet(item: $activeDetailEntry) { entry in
            WikiDetailSheet(
                entry: entry,
                matchingLocalItem: matchingLibraryItem(for: entry),
                onOpenLocal: { item in
                    activeDetailEntry = nil
                    vm.openLibraryItem(item)
                },
                onSelectRelated: { nextEntry in
                    activeDetailEntry = nextEntry
                }
            )
        }
    }

    private func categoryPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? .black : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule().fill(isSelected ? Color.orange : Color.white.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }

    /// Checks whether the user already owns a matching comic in their imported folders or recents!
    private func matchingLibraryItem(for entry: WikiComicEntry) -> ComicLibraryItem? {
        let baseTitle = entry.title
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard baseTitle.count >= 4 else { return nil }

        let allPool = vm.allLibraryComics + vm.recentComics.map(\.libraryItem)
        return allPool.first { item in
            let candidate = ComicLibraryService.cleanDisplayTitle(from: item.title).lowercased()
            return candidate.contains(baseTitle)
        }
    }
}

// MARK: - Editorial Wiki Poster Card

private struct WikiPosterCard: View {
    let entry: WikiComicEntry
    let isInLibrary: Bool
    let onTap: () -> Void

    @State private var cover: NSImage? = nil
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    WikiCoverArtView(entry: entry, cover: cover)
                        .aspectRatio(0.66, contentMode: .fit)
                        .overlay(alignment: .topTrailing) {
                            Text(entry.category.badgeLabel)
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .tracking(0.5)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(entry.category.accentColor.opacity(0.88), in: Capsule())
                                .padding(7)
                        }
                        .overlay(alignment: .topLeading) {
                            if isInLibrary {
                                HStack(spacing: 3) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9))
                                    Text("Owned")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.75), in: Capsule())
                                .padding(7)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isHovered ? Color.orange.opacity(0.7) : Color.white.opacity(0.10), lineWidth: isHovered ? 1.5 : 1)
                        )
                        .shadow(color: .black.opacity(isHovered ? 0.55 : 0.32), radius: isHovered ? 14 : 8, y: isHovered ? 7 : 4)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(entry.era)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(entry.category.accentColor.opacity(0.9))
                        .lineLimit(1)

                    Text("\(entry.publisher) · \(entry.years)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.78))
                        .lineLimit(1)
                }
            }
            .scaleEffect(isHovered ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .task(id: entry.id) {
            if cover == nil {
                cover = await ComicWikiCatalog.fetchCoverImage(for: entry)
            }
        }
    }
}

/// Renders official Wikipedia cover art when loaded, or a bespoke graphic-novel typographic cover offline.
/// Anchored to `Color.clear` + `GeometryReader` overlay so `.fill` images NEVER stretch or distort card proportions.
private struct WikiCoverArtView: View {
    let entry: WikiComicEntry
    let cover: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    LinearGradient(
                        colors: [color(from: entry.coverPalette.top), color(from: entry.coverPalette.bottom)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    if let cover {
                        GeometryReader { geo in
                            Image(nsImage: cover)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                                .clipped()
                        }
                    } else {
                        // Bespoke editorial graphic-novel poster fallback
                        ZStack(alignment: .leading) {
                            // Subtle printed-book spine groove
                            LinearGradient(
                                colors: [.black.opacity(0.38), .white.opacity(0.10), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 14)

                            VStack(alignment: .leading, spacing: 8) {
                                Spacer(minLength: 22)

                                Text(entry.publisher.uppercased())
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                    .tracking(1.1)
                                    .foregroundStyle(.white.opacity(0.68))

                                Text(entry.title)
                                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(4)
                                    .multilineTextAlignment(.leading)
                                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)

                                Spacer()

                                VStack(alignment: .leading, spacing: 2) {
                                    Rectangle()
                                        .fill(.white.opacity(0.28))
                                        .frame(width: 28, height: 2)
                                    Text(entry.years)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }
            .clipped()
    }

    private func color(from hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

// MARK: - Rich Encyclopedia Detail Sheet

private struct WikiDetailSheet: View {
    let entry: WikiComicEntry
    let matchingLocalItem: ComicLibraryItem?
    let onOpenLocal: (ComicLibraryItem) -> Void
    let onSelectRelated: (WikiComicEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cover: NSImage? = nil

    private var relatedEntries: [WikiComicEntry] {
        entry.relatedIDs.compactMap { ComicWikiCatalog.entry(id: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sheet top bar
            HStack {
                HStack(spacing: 6) {
                    Text(entry.category.badgeLabel)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(entry.category.accentColor, in: Capsule())

                    Text("\(entry.publisher) · \(entry.years) · \(entry.issueCount)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)

            Divider().opacity(0.16)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Hero Row: Cover + Title / Creators / Actions
                    HStack(alignment: .top, spacing: 20) {
                        WikiCoverArtView(entry: entry, cover: cover)
                            .frame(width: 156, height: 236)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.5), radius: 16, y: 8)

                        VStack(alignment: .leading, spacing: 10) {
                            Text(entry.title)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            Text("\"\(entry.tagline)\"")
                                .font(.system(size: 13.5, weight: .medium))
                                .italic()
                                .foregroundStyle(.orange.opacity(0.92))

                            // Era / Continuity Context Pill
                            HStack(spacing: 6) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(entry.category.accentColor)
                                Text(entry.era)
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(entry.category.accentColor.opacity(0.14), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(entry.category.accentColor.opacity(0.32), lineWidth: 1)
                            )

                            HStack(spacing: 6) {
                                Image(systemName: "pencil.and.outline")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(entry.creators)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.85))
                            }

                            Text(entry.synopsis)
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineSpacing(4)
                                .padding(.top, 2)

                            Spacer(minLength: 8)

                            HStack(spacing: 10) {
                                if let local = matchingLocalItem {
                                    Button {
                                        onOpenLocal(local)
                                    } label: {
                                        Label("Read from Library", systemImage: "book.fill")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(Color.orange, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let wikiURL = entry.wikipediaURL {
                                    Button {
                                        NSWorkspace.shared.open(wikiURL)
                                    } label: {
                                        Label("Wikipedia", systemImage: "arrow.up.right.square")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.88))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.white.opacity(0.08), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Why Read It Callout
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Why It's Essential", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.orange)
                        Text(entry.whyRead)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineSpacing(3.5)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.22), lineWidth: 1)
                    )

                    // Reading Order + Key Characters side by side
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Continuity & Reading Order", systemImage: "list.number")
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text("\(entry.readingOrder.count) steps")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            VStack(alignment: .leading, spacing: 9) {
                                ForEach(Array(entry.readingOrder.enumerated()), id: \.offset) { idx, step in
                                    let parsed = splitReadingStep(step)
                                    HStack(alignment: .top, spacing: 9) {
                                        Text("\(idx + 1)")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.orange)
                                            .frame(width: 19, height: 19)
                                            .background(Color.orange.opacity(0.16), in: Circle())
                                            .padding(.top, 1)

                                        if let label = parsed.label {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(label.uppercased())
                                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                                    .tracking(0.5)
                                                    .foregroundStyle(entry.category.accentColor)
                                                Text(parsed.body)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.white.opacity(0.9))
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        } else {
                                            Text(step)
                                                .font(.system(size: 12))
                                                .foregroundStyle(.white.opacity(0.88))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 8) {
                            Label("Key Characters", systemImage: "person.3.fill")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(entry.keyCharacters, id: \.self) { charName in
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(entry.category.accentColor)
                                            .frame(width: 5, height: 5)
                                        Text(charName)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.88))
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 220, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    }

                    // Related Comics
                    if !relatedEntries.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Related Comics")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            HStack(spacing: 12) {
                                ForEach(relatedEntries) { rel in
                                    Button {
                                        onSelectRelated(rel)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(rel.category.badgeLabel)
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(rel.category.accentColor)
                                            Text(rel.title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(rel.years)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(11)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 780, height: 650)
        .background(Color(red: 0.062, green: 0.066, blue: 0.082))
        .preferredColorScheme(.dark)
        .task(id: entry.id) {
            cover = await ComicWikiCatalog.fetchCoverImage(for: entry)
        }
    }

    private func splitReadingStep(_ step: String) -> (label: String?, body: String) {
        guard let range = step.range(of: ": ") else { return (nil, step) }
        let prefix = String(step[..<range.lowerBound])
        let body = String(step[range.upperBound...])
        guard !prefix.isEmpty, prefix.count <= 34, !body.isEmpty else {
            return (nil, step)
        }
        return (prefix, body)
    }
}
