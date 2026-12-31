import Foundation
import AppKit
import ImageIO

enum ComicFormatBadge: String, Codable, Hashable {
    case cbz = "CBZ"
    case cbr = "CBR"
    case cb7 = "CB7"
    case zip = "ZIP"
    case rar = "RAR"
    case folder = "FOLDER"
    case image = "IMAGE"

    static func from(url: URL, isDirectory: Bool) -> ComicFormatBadge {
        if isDirectory { return .folder }
        switch url.pathExtension.lowercased() {
        case "cbz": return .cbz
        case "cbr": return .cbr
        case "cb7", "7z": return .cb7
        case "zip": return .zip
        case "rar": return .rar
        default: return .image
        }
    }
}

struct ComicLibraryItem: Identifiable, Hashable {
    let id: String
    let url: URL
    let title: String
    let subtitle: String?
    let format: ComicFormatBadge
    let fileSizeBytes: Int64?

    var formattedSize: String? {
        guard let bytes = fileSizeBytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

enum FolderScanOutcome {
    /// A folder containing comic archives (.cbz/.cbr/...) and/or comic subfolders -> display Library Grid.
    case library(folderURL: URL, folderName: String, items: [ComicLibraryItem])
    /// A folder containing loose comic page images directly -> open directly as a single comic.
    case singleComic(URL)
    /// No comics or images found.
    case empty
}

/// Scans an imported folder for all comics (.cbr, .cbz, .cb7, .rar, .zip, and image folders)
/// and extracts fast cover thumbnails without unpacking full archives.
final class ComicLibraryService {

    private static let coverCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 180
        return c
    }()

    static func clearCoverCache() {
        coverCache.removeAllObjects()
    }

    /// Strips noisy scene/release tags like "(Digital)", "(Zone-Empire)", "(c2c)", "[Scan]"
    /// while preserving issue numbers and release years like "(2015)".
    static func cleanDisplayTitle(from raw: String) -> String {
        var s = raw.replacingOccurrences(of: "_", with: " ")
        // Remove bracketed tags like [Digital], [Minutemen]
        s = s.replacingOccurrences(of: #"\s*\[[^\]]+\]"#, with: "", options: .regularExpression)
        // Remove parenthesized non-year release tags (keep 4-digit years like (2015) or (2015-))
        if let regex = try? NSRegularExpression(pattern: #"\s*\(([^)]+)\)"#) {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            var rebuilt = s
            for m in matches.reversed() {
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let isYear = inner.range(of: #"^(19|20)\d{2}(?:-\d{0,4})?$"#, options: .regularExpression) != nil
                if !isYear, let swiftRange = Range(m.range, in: rebuilt) {
                    rebuilt.removeSubrange(swiftRange)
                }
            }
            s = rebuilt
        }
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? raw : s
    }

    static func scanFolder(at folderURL: URL) -> FolderScanOutcome {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return .empty
        }

        // Check direct children first to see if this is a single loose-image comic folder
        let directContents = (try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var foundItems: [ComicLibraryItem] = []
        var visitedImageFolders = Set<String>()

        // Recursively collect all comic archives (.cbz, .cbr, .cb7, .zip, .rar) and comic image subfolders
        if let enumerator = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isHiddenKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            var directImageCountByDir: [URL: Int] = [:]

            for case let fileURL as URL in enumerator {
                let comps = fileURL.pathComponents
                if comps.contains("__MACOSX") { continue }
                let name = fileURL.lastPathComponent
                if name.hasPrefix("._") || name == ".DS_Store" || name == "Thumbs.db" { continue }

                let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if values?.isDirectory == true { continue }

                let ext = fileURL.pathExtension.lowercased()
                if CBZLoader.supportedArchiveExtensions.contains(ext) {
                    let parent = fileURL.deletingLastPathComponent()
                    let relSubtitle = relativeSubtitle(of: parent, root: folderURL)
                    let size = values?.fileSize.map { Int64($0) }
                    foundItems.append(ComicLibraryItem(
                        id: fileURL.path,
                        url: fileURL,
                        title: cleanDisplayTitle(from: fileURL.deletingPathExtension().lastPathComponent),
                        subtitle: relSubtitle,
                        format: ComicFormatBadge.from(url: fileURL, isDirectory: false),
                        fileSizeBytes: size
                    ))
                } else if CBZLoader.supportedImageExtensions.contains(ext) {
                    let parent = fileURL.deletingLastPathComponent()
                    directImageCountByDir[parent, default: 0] += 1
                }
            }

            // Treat subdirectories with >= 2 images (and not the root folder itself unless archives also exist) as comic folders
            for (dirURL, imgCount) in directImageCountByDir where imgCount >= 1 {
                if dirURL.standardizedFileURL == folderURL.standardizedFileURL { continue }
                if visitedImageFolders.insert(dirURL.standardizedFileURL.path).inserted {
                    let parent = dirURL.deletingLastPathComponent()
                    let relSubtitle = relativeSubtitle(of: parent, root: folderURL)
                    foundItems.append(ComicLibraryItem(
                        id: dirURL.path,
                        url: dirURL,
                        title: dirURL.lastPathComponent,
                        subtitle: relSubtitle,
                        format: .folder,
                        fileSizeBytes: nil
                    ))
                }
            }

            // If no archives and no comic subfolders were found, check if the root folder itself has comic images
            if foundItems.isEmpty {
                let rootImages = directImageCountByDir[folderURL.standardizedFileURL]
                    ?? directContents.filter { CBZLoader.supportedImageExtensions.contains($0.pathExtension.lowercased()) }.count
                if rootImages > 0 {
                    return .singleComic(folderURL)
                }
                return .empty
            }
        }

        // Sort naturally: subfolder group first, then natural issue/title order (Issue 1, Issue 2, ..., Issue 10)
        foundItems.sort { lhs, rhs in
            let lSub = lhs.subtitle ?? ""
            let rSub = rhs.subtitle ?? ""
            if lSub != rSub {
                return lSub.localizedStandardCompare(rSub) == .orderedAscending
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        return .library(
            folderURL: folderURL,
            folderName: folderURL.lastPathComponent,
            items: foundItems
        )
    }

    private static func relativeSubtitle(of parent: URL, root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        guard parentPath != rootPath, parentPath.hasPrefix(rootPath) else { return nil }
        let trimmed = String(parentPath.dropFirst(rootPath.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Fast Single-Page Cover Thumbnail Extraction (CBZ / CBR / CB7 / Folder)

    static func loadCoverThumbnail(for item: ComicLibraryItem, maxPixelSize: Int = 360) -> NSImage? {
        let cacheKey = "\(item.url.path)#\(maxPixelSize)" as NSString
        if let cached = coverCache.object(forKey: cacheKey) {
            return cached
        }

        let image: NSImage?
        switch item.format {
        case .folder:
            image = loadFolderCover(folderURL: item.url, maxPixelSize: maxPixelSize)
        case .image:
            image = PageImageCache.shared.thumbnail(for: item.url, maxPixelSize: maxPixelSize)
        case .cbz, .cbr, .cb7, .zip, .rar:
            image = loadArchiveCover(archiveURL: item.url, maxPixelSize: maxPixelSize)
        }

        if let image {
            coverCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    private static func loadFolderCover(folderURL: URL, maxPixelSize: Int) -> NSImage? {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let images = files
            .filter { CBZLoader.supportedImageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let first = images.first else { return nil }
        return PageImageCache.shared.thumbnail(for: first, maxPixelSize: maxPixelSize)
    }

    private static func loadArchiveCover(archiveURL: URL, maxPixelSize: Int) -> NSImage? {
        // 1. List entries without unpacking the full archive
        let sig = CBZLoader.detectArchiveKind(at: archiveURL)
        let entryNames: [String]
        let preferUnzip = (sig == .zip)

        if preferUnzip {
            let zipList = runOutput(executable: "/usr/bin/unzip", arguments: ["-Z1", archiveURL.path])
            entryNames = zipList.isEmpty
                ? runOutput(executable: "/usr/bin/bsdtar", arguments: ["-tf", archiveURL.path])
                : zipList
        } else {
            let tarList = runOutput(executable: "/usr/bin/bsdtar", arguments: ["-tf", archiveURL.path])
            entryNames = tarList.isEmpty
                ? runOutput(executable: "/usr/bin/unzip", arguments: ["-Z1", archiveURL.path])
                : tarList
        }

        let firstImageEntry = entryNames
            .filter { isValidArchiveImagePath($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .first

        guard let coverEntry = firstImageEntry else { return nil }

        // 2. Stream ONLY that single cover image to stdout and downsample to a crisp thumbnail
        var data: Data?
        if preferUnzip {
            data = runBinaryOutput(executable: "/usr/bin/unzip", arguments: ["-p", archiveURL.path, coverEntry])
            if data == nil || data!.isEmpty {
                data = runBinaryOutput(executable: "/usr/bin/bsdtar", arguments: ["-xOf", archiveURL.path, coverEntry])
            }
        } else {
            data = runBinaryOutput(executable: "/usr/bin/bsdtar", arguments: ["-xOf", archiveURL.path, coverEntry])
            if data == nil || data!.isEmpty {
                data = runBinaryOutput(executable: "/usr/bin/unzip", arguments: ["-p", archiveURL.path, coverEntry])
            }
        }

        guard let imgData = data, !imgData.isEmpty else { return nil }
        return makeThumbnail(from: imgData, maxPixelSize: maxPixelSize)
    }

    private static func isValidArchiveImagePath(_ path: String) -> Bool {
        if path.isEmpty || path.hasSuffix("/") { return false }
        if path.contains("__MACOSX/") { return false }
        let fileName = URL(fileURLWithPath: path).lastPathComponent
        if fileName.hasPrefix(".") || fileName.hasPrefix("._") { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return CBZLoader.supportedImageExtensions.contains(ext)
    }

    private static func makeThumbnail(from data: Data, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
    }

    private static func runOutput(executable: String, arguments: [String]) -> [String] {
        guard let data = runBinaryOutput(executable: executable, arguments: arguments),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        return text.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }

    private static func runBinaryOutput(executable: String, arguments: [String]) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        // Read stdout BEFORE waitUntilExit so large images never deadlock the pipe buffer!
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 || process.terminationStatus == 1 else {
            return nil
        }
        return data
    }
}

/// Ensures `.cbr`, `.cbz`, `.cb7`, `.rar`, `.zip`, folders, and comic images are ALWAYS enabled in macOS NSOpenPanel
/// (avoids macOS dynamic UTType graying out `.cbr` files!).
final class ComicOpenPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    let foldersOnly: Bool

    init(foldersOnly: Bool = false) {
        self.foldersOnly = foldersOnly
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return false
        }
        if isDir.boolValue {
            // Don't allow picking .app bundles as comic folders
            return url.pathExtension.lowercased() != "app"
        }
        if foldersOnly { return false }
        let ext = url.pathExtension.lowercased()
        return CBZLoader.supportedArchiveExtensions.contains(ext)
            || CBZLoader.supportedImageExtensions.contains(ext)
    }
}
