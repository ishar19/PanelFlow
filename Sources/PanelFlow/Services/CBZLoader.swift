import Foundation
import AppKit
import ImageIO

enum CBZLoaderError: LocalizedError {
    case unsupportedFormat
    case extractionFailed(String)
    case noImagesFound

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return "Please select a .cbz, .cbr, .zip, .rar, or .cb7 comic archive, or a folder of comic images."
        case .extractionFailed(let detail):
            return "Could not extract comic archive: \(detail)"
        case .noImagesFound:
            return "No supported image pages (JPG, PNG, WebP, HEIC, GIF, TIFF) were found in this archive."
        }
    }
}

struct LoadedComicArchive {
    let title: String
    let sourceURL: URL
    let extractionDirectory: URL?
    let pages: [ComicPage]
}

final class CBZLoader {
    static let supportedImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff", "heic", "heif"
    ]

    static let supportedArchiveExtensions: Set<String> = [
        "cbz", "cbr", "cb7", "cbt", "zip", "rar", "7z", "tar"
    ]

    /// Legacy alias kept for compatibility.
    static var supportedExtensions: Set<String> { supportedImageExtensions }

    enum ArchiveKind {
        case zip
        case rar
        case sevenZip
        case unknown
    }

    static func load(from url: URL) throws -> LoadedComicArchive {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw CBZLoaderError.unsupportedFormat
        }

        let imageURLs: [URL]
        var tempExtractionDir: URL? = nil

        if isDir.boolValue {
            imageURLs = collectImages(in: url)
        } else {
            let ext = url.pathExtension.lowercased()
            if supportedArchiveExtensions.contains(ext) {
                let cacheRoot = fm.temporaryDirectory.appendingPathComponent("PanelFlowCache", isDirectory: true)
                let sessionDir = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)
                do {
                    try extractArchive(archiveURL: url, destination: sessionDir)
                } catch {
                    try? fm.removeItem(at: sessionDir)
                    throw error
                }
                tempExtractionDir = sessionDir
                imageURLs = collectImages(in: sessionDir)
            } else if supportedImageExtensions.contains(ext) {
                imageURLs = [url]
            } else {
                throw CBZLoaderError.unsupportedFormat
            }
        }

        guard !imageURLs.isEmpty else {
            if let dir = tempExtractionDir {
                try? fm.removeItem(at: dir)
            }
            throw CBZLoaderError.noImagesFound
        }

        let pages: [ComicPage] = imageURLs.enumerated().map { idx, imgURL in
            let size = readImageDimensions(url: imgURL) ?? CGSize(width: 1200, height: 1800)
            return ComicPage(
                id: UUID(),
                index: idx,
                filename: imgURL.lastPathComponent,
                imageURL: imgURL,
                pixelSize: size,
                panels: [ComicPanel(rect: .fullPage)],
                analysisState: .pending
            )
        }

        let rawTitle = url.deletingPathExtension().lastPathComponent
        let title = ComicLibraryService.cleanDisplayTitle(from: rawTitle)
        return LoadedComicArchive(
            title: title,
            sourceURL: url,
            extractionDirectory: tempExtractionDir,
            pages: pages
        )
    }

    static func cleanupExtractionDirectory(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Multi-Format Extraction (CBZ / ZIP / CBR / RAR4 / RAR5 / CB7)

    static func detectArchiveKind(at url: URL) -> ArchiveKind {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? fh.close() }
        let header = (try? fh.read(upToCount: 8)) ?? Data()
        let bytes = [UInt8](header)

        // ZIP: PK\x03\x04 or PK\x05\x06 or PK\x07\x08
        if bytes.count >= 4, bytes[0] == 0x50, bytes[1] == 0x4B,
           (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07) {
            return .zip
        }
        // RAR4 (Rar!\x1a\x07\x00) & RAR5 (Rar!\x1a\x07\x01\x00)
        if bytes.count >= 6,
           bytes[0] == 0x52, bytes[1] == 0x61, bytes[2] == 0x72, bytes[3] == 0x21,
           bytes[4] == 0x1A, bytes[5] == 0x07 {
            return .rar
        }
        // 7-Zip: 37 7A BC AF 27 1C
        if bytes.count >= 6,
           bytes[0] == 0x37, bytes[1] == 0x7A, bytes[2] == 0xBC, bytes[3] == 0xAF,
           bytes[4] == 0x27, bytes[5] == 0x1C {
            return .sevenZip
        }
        return .unknown
    }

    private static func extractArchive(archiveURL: URL, destination: URL) throws {
        let sig = detectArchiveKind(at: archiveURL)
        let ext = archiveURL.pathExtension.lowercased()
        var errors: [String] = []

        // 1. Misnamed .cbr that is actually a ZIP, or standard .cbz/.zip
        if sig == .zip || (sig == .unknown && (ext == "cbz" || ext == "zip")) {
            if let err = runExtractor(
                executable: "/usr/bin/unzip",
                arguments: ["-qq", "-o", archiveURL.path, "-d", destination.path],
                allowedExitCodes: [0, 1]
            ) {
                errors.append("unzip: \(err)")
            } else if !collectImages(in: destination).isEmpty {
                return
            }
        }

        // 2. Built-in macOS bsdtar (libarchive supports RAR4, RAR5, 7-Zip, TAR, and ZIP natively!)
        if let err = runExtractor(
            executable: "/usr/bin/bsdtar",
            arguments: ["-xf", archiveURL.path, "-C", destination.path],
            allowedExitCodes: [0]
        ) {
            errors.append("bsdtar: \(err)")
        } else if !collectImages(in: destination).isEmpty {
            return
        }

        // 3. Optional external fallbacks for solid/edge-case RAR5 archives if installed on the user's Mac
        let fallbackExtractors: [(paths: [String], args: (URL, URL) -> [String], okCodes: Set<Int32>)] = [
            (["/opt/homebrew/bin/unar", "/usr/local/bin/unar"], { ["-quiet", "-force-overwrite", "-output-directory", $1.path, $0.path] }, [0]),
            (["/opt/homebrew/bin/unrar", "/usr/local/bin/unrar"], { ["x", "-o+", "-inul", $0.path, $1.path + "/"] }, [0]),
            (["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7z"], { ["x", "-y", "-o" + $1.path, $0.path] }, [0])
        ]

        let fm = FileManager.default
        for fallback in fallbackExtractors {
            if let exe = fallback.paths.first(where: { fm.isExecutableFile(atPath: $0) }) {
                if let err = runExtractor(
                    executable: exe,
                    arguments: fallback.args(archiveURL, destination),
                    allowedExitCodes: fallback.okCodes
                ) {
                    errors.append("\(URL(fileURLWithPath: exe).lastPathComponent): \(err)")
                } else if !collectImages(in: destination).isEmpty {
                    return
                }
            }
        }

        // 4. Last-resort unzip try if signature wasn't detected as ZIP
        if sig != .zip {
            if let err = runExtractor(
                executable: "/usr/bin/unzip",
                arguments: ["-qq", "-o", archiveURL.path, "-d", destination.path],
                allowedExitCodes: [0, 1]
            ) {
                errors.append("unzip: \(err)")
            } else if !collectImages(in: destination).isEmpty {
                return
            }
        }

        let summary = errors.last ?? "Unsupported or corrupted archive format."
        let lowerSummary = summary.lowercased()
        if sig == .rar && lowerSummary.contains("encrypt") {
            throw CBZLoaderError.extractionFailed("This .cbr archive is password-protected.")
        }
        if sig == .rar && (lowerSummary.contains("ppmd") || lowerSummary.contains("unsupported") || lowerSummary.contains("solid")) {
            throw CBZLoaderError.extractionFailed("This .cbr uses an older RAR compression mode not supported by macOS bsdtar. Install unar (`brew install unar`) to enable it automatically.")
        }
        throw CBZLoaderError.extractionFailed(summary)
    }

    /// Runs an archive extractor tool and returns `nil` on success, or an error string on failure.
    private static func runExtractor(
        executable: String,
        arguments: [String],
        allowedExitCodes: Set<Int32>
    ) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return "Executable not found: \(executable)"
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return error.localizedDescription
        }

        if allowedExitCodes.contains(process.terminationStatus) {
            return nil
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return errText.isEmpty ? "Exit code \(process.terminationStatus)" : errText
    }

    private static func collectImages(in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isHiddenKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            let pathComponents = fileURL.pathComponents
            if pathComponents.contains("__MACOSX") { continue }
            let name = fileURL.lastPathComponent
            if name.hasPrefix("._") || name == ".DS_Store" || name == "Thumbs.db" { continue }
            let ext = fileURL.pathExtension.lowercased()
            if supportedImageExtensions.contains(ext) {
                results.append(fileURL)
            }
        }

        return results.sorted { lhs, rhs in
            let lRel = lhs.path.replacingOccurrences(of: directory.path, with: "")
            let rRel = rhs.path.replacingOccurrences(of: directory.path, with: "")
            return lRel.localizedStandardCompare(rRel) == .orderedAscending
        }
    }

    static func readImageDimensions(url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat else {
            return nil
        }
        // Respect EXIF orientation if rotated 90/270
        if let orientation = props[kCGImagePropertyOrientation] as? Int,
           [5, 6, 7, 8].contains(orientation) {
            return CGSize(width: h, height: w)
        }
        return CGSize(width: w, height: h)
    }
}

/// Lightweight bounded cache for full-resolution comic page images and thumbnails.
final class PageImageCache {
    static let shared = PageImageCache()

    private let fullCache = NSCache<NSURL, NSImage>()
    private let thumbCache = NSCache<NSURL, NSImage>()

    private init() {
        fullCache.countLimit = 10
        thumbCache.countLimit = 80
    }

    func fullImage(for url: URL) -> NSImage? {
        if let cached = fullCache.object(forKey: url as NSURL) {
            return cached
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        fullCache.setObject(image, forKey: url as NSURL)
        return image
    }

    func thumbnail(for url: URL, maxPixelSize: Int = 220) -> NSImage? {
        if let cached = thumbCache.object(forKey: url as NSURL) {
            return cached
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let img = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
        thumbCache.setObject(img, forKey: url as NSURL)
        return img
    }

    func clear() {
        fullCache.removeAllObjects()
        thumbCache.removeAllObjects()
    }
}
