import Foundation
import AppKit
import ImageIO
import CryptoKit

struct CloudComicRecord: Identifiable, Hashable {
    let id: String
    let title: String
    let format: ComicFormatBadge
    let pageCount: Int
    let coverBase64: String?
    var lastPageIndex: Int
    var lastPanelIndex: Int
    var isFavorite: Bool
    var isCompleted: Bool
    let updatedAt: String

    var progressFraction: Double {
        if isCompleted { return 1.0 }
        guard pageCount > 0 else { return 0 }
        return min(1.0, max(0.0, Double(lastPageIndex + 1) / Double(pageCount)))
    }

    var progressPercent: Int {
        Int(round(progressFraction * 100))
    }

    var coverImage: NSImage? {
        guard let b64 = coverBase64, !b64.isEmpty,
              let data = Data(base64Encoded: b64),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

struct CloudSyncStatus: Equatable {
    let databaseName: String
    let host: String
    let comicCount: Int
    let storageBytes: Int64
    let canWrite: Bool
}

enum NeonSyncError: LocalizedError {
    case notConfigured
    case invalidConnectionString
    case httpError(Int, String)
    case invalidResponse
    case emptyComic

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Neon database is not connected yet. Paste your free Neon PostgreSQL connection string in Cloud Settings."
        case .invalidConnectionString:
            return "Invalid Neon connection string. Expected format: postgresql://user:password@ep-xxx.neon.tech/neondb?sslmode=require"
        case .httpError(let code, let body):
            return "Neon HTTP error (\(code)): \(body)"
        case .invalidResponse:
            return "Unexpected response from Neon SQL endpoint."
        case .emptyComic:
            return "This comic has no readable pages to upload."
        }
    }
}

/// Zero-dependency Neon Serverless PostgreSQL client communicating over Neon's native HTTPS `/sql` endpoint.
/// Shared schema allows uploading once from macOS or Android and reading anywhere with synced progress & panels.
final class NeonCloudSyncService {

    static let shared = NeonCloudSyncService()

    /// Pre-configured strict READ-ONLY Neon role (`panelflow_reader`, SELECT-only) so anyone can read uploaded comics.
    /// Owner/admin credentials are NEVER embedded in the app — paste your owner URI in Cloud Settings on your own device to unlock uploads.
    static let defaultReadOnlyConnectionString = "postgresql://panelflow_reader:pf_ro_YI1zTrn3n7xxRiTNnnyGuSH9Vjyf@ep-round-bonus-bs6g3q44-pooler.c-7.ap-southeast-1.aws.neon.tech/neondb?sslmode=require&channel_binding=require"

    private static let connectionStringKey = "PanelFlow.neonConnectionString"
    private static let disconnectedKey = "PanelFlow.neonExplicitlyDisconnected"

    var isUsingCustomConnection: Bool {
        if UserDefaults.standard.bool(forKey: Self.disconnectedKey) { return false }
        if let saved = UserDefaults.standard.string(forKey: Self.connectionStringKey), !saved.isEmpty {
            return saved != Self.defaultReadOnlyConnectionString
        }
        return false
    }

    var connectionString: String {
        get {
            if UserDefaults.standard.bool(forKey: Self.disconnectedKey) {
                return ""
            }
            if let saved = UserDefaults.standard.string(forKey: Self.connectionStringKey), !saved.isEmpty {
                return saved
            }
            return Self.defaultReadOnlyConnectionString
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.set(true, forKey: Self.disconnectedKey)
                UserDefaults.standard.removeObject(forKey: Self.connectionStringKey)
            } else {
                UserDefaults.standard.set(false, forKey: Self.disconnectedKey)
                UserDefaults.standard.set(trimmed, forKey: Self.connectionStringKey)
            }
        }
    }

    func resetToReadOnlyDefault() {
        UserDefaults.standard.set(false, forKey: Self.disconnectedKey)
        UserDefaults.standard.removeObject(forKey: Self.connectionStringKey)
    }

    var isConfigured: Bool {
        Self.parseEndpoint(from: connectionString) != nil
    }

    struct ParsedNeonEndpoint: Equatable {
        let sqlURL: URL
        let host: String
        let database: String
        let normalizedConnectionString: String
    }

    /// Parses a standard Neon PostgreSQL URI (`postgresql://user:pass@ep-xxx.neon.tech/neondb?sslmode=require`)
    /// into Neon's HTTPS SQL proxy endpoint (`https://ep-xxx.neon.tech/sql`).
    static func parseEndpoint(from raw: String) -> ParsedNeonEndpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.hasPrefix("postgres://") {
            normalized = "postgresql://" + trimmed.dropFirst("postgres://".count)
        } else if trimmed.hasPrefix("postgresql://") {
            normalized = trimmed
        } else {
            return nil
        }

        guard let comps = URLComponents(string: normalized),
              let host = comps.host, !host.isEmpty,
              let sqlURL = URL(string: "https://\(host)/sql") else {
            return nil
        }
        let db = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return ParsedNeonEndpoint(
            sqlURL: sqlURL,
            host: host,
            database: db.isEmpty ? "neondb" : db,
            normalizedConnectionString: normalized
        )
    }

    /// Stable deterministic cloud ID for a comic title + page count so re-uploading updates instead of duplicating.
    static func stableComicID(title: String, pageCount: Int) -> String {
        let clean = ComicLibraryService.cleanDisplayTitle(from: title).lowercased()
        let raw = "\(clean)|\(pageCount)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Low-Level Neon HTTPS SQL Execution

    struct SQLResult {
        let rows: [[String?]]
    }

    func executeSQL(
        _ query: String,
        params: [Any?] = [],
        connectionOverride: String? = nil
    ) async throws -> SQLResult {
        let rawConn = connectionOverride ?? connectionString
        guard let endpoint = Self.parseEndpoint(from: rawConn) else {
            throw rawConn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? NeonSyncError.notConfigured
                : NeonSyncError.invalidConnectionString
        }

        var req = URLRequest(url: endpoint.sqlURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 35.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(endpoint.normalizedConnectionString, forHTTPHeaderField: "Neon-Connection-String")
        req.setValue("true", forHTTPHeaderField: "Neon-Array-Mode")
        req.setValue("true", forHTTPHeaderField: "Neon-Raw-Text-Output")

        let jsonParams: [Any] = params.map { val in
            if let v = val { return v }
            return NSNull()
        }
        let payload: [String: Any] = [
            "query": query,
            "params": jsonParams
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NeonSyncError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NeonSyncError.httpError(http.statusCode, bodyText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NeonSyncError.invalidResponse
        }
        let rawRows = obj["rows"] as? [[Any]] ?? []
        let parsedRows: [[String?]] = rawRows.map { row in
            row.map { cell in
                if cell is NSNull { return nil }
                if let str = cell as? String { return str }
                return "\(cell)"
            }
        }
        return SQLResult(rows: parsedRows)
    }

    // MARK: - Schema Bootstrap & Connection Test

    func connectAndInitializeSchema(connectionString newConn: String) async throws -> CloudSyncStatus {
        guard let endpoint = Self.parseEndpoint(from: newConn) else {
            throw NeonSyncError.invalidConnectionString
        }

        // Check whether schema already exists and whether this role has INSERT privileges.
        // Read-only roles (e.g. panelflow_reader) skip DDL so they connect cleanly without CREATE permission.
        let privRes = try await executeSQL("""
            SELECT
                to_regclass('public.panelflow_comics') IS NOT NULL,
                CASE WHEN to_regclass('public.panelflow_comics') IS NOT NULL
                     THEN has_table_privilege(current_user, 'panelflow_comics', 'INSERT')
                     ELSE TRUE
                END
            """, connectionOverride: endpoint.normalizedConnectionString)

        let tablesExist = (privRes.rows.first?[0] ?? "f").lowercased().hasPrefix("t")
        let canWrite = (privRes.rows.first?[1] ?? "f").lowercased().hasPrefix("t")

        if !tablesExist || canWrite {
            _ = try await executeSQL("""
                CREATE TABLE IF NOT EXISTS panelflow_comics (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    format TEXT NOT NULL DEFAULT 'CBZ',
                    page_count INTEGER NOT NULL DEFAULT 0,
                    cover_b64 TEXT,
                    last_page_index INTEGER NOT NULL DEFAULT 0,
                    last_panel_index INTEGER NOT NULL DEFAULT 0,
                    is_favorite BOOLEAN NOT NULL DEFAULT FALSE,
                    is_completed BOOLEAN NOT NULL DEFAULT FALSE,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """, connectionOverride: endpoint.normalizedConnectionString)

            _ = try await executeSQL("""
                CREATE TABLE IF NOT EXISTS panelflow_pages (
                    comic_id TEXT NOT NULL REFERENCES panelflow_comics(id) ON DELETE CASCADE,
                    page_index INTEGER NOT NULL,
                    width INTEGER NOT NULL,
                    height INTEGER NOT NULL,
                    image_b64 TEXT NOT NULL,
                    panels_json TEXT NOT NULL DEFAULT '[]',
                    PRIMARY KEY (comic_id, page_index)
                )
                """, connectionOverride: endpoint.normalizedConnectionString)
        }

        self.connectionString = endpoint.normalizedConnectionString
        return try await fetchSyncStatus()
    }

    func fetchSyncStatus() async throws -> CloudSyncStatus {
        guard let endpoint = Self.parseEndpoint(from: connectionString) else {
            throw NeonSyncError.notConfigured
        }
        let res = try await executeSQL("""
            SELECT
                (SELECT COUNT(*) FROM panelflow_comics),
                pg_database_size(current_database()),
                has_table_privilege(current_user, 'panelflow_comics', 'INSERT')
            """)
        let row = res.rows.first
        let count = Int(row?[0] ?? "0") ?? 0
        let bytes = Int64(row?[1] ?? "0") ?? 0
        let canWrite = (row?[2] ?? "f").lowercased().hasPrefix("t")
        return CloudSyncStatus(
            databaseName: endpoint.database,
            host: endpoint.host,
            comicCount: count,
            storageBytes: bytes,
            canWrite: canWrite
        )
    }

    // MARK: - List, Upload, Download & Progress Sync

    func listCloudComics() async throws -> [CloudComicRecord] {
        let res = try await executeSQL("""
            SELECT id, title, format, page_count, cover_b64, last_page_index, last_panel_index, is_favorite, is_completed, updated_at
            FROM panelflow_comics
            ORDER BY updated_at DESC
            """)
        return res.rows.compactMap { row in
            guard row.count >= 10, let id = row[0], let title = row[1] else { return nil }
            let fmtStr = (row[2] ?? "CBZ").uppercased()
            let fmt = ComicFormatBadge(rawValue: fmtStr) ?? .cbz
            return CloudComicRecord(
                id: id,
                title: title,
                format: fmt,
                pageCount: Int(row[3] ?? "0") ?? 0,
                coverBase64: row[4],
                lastPageIndex: Int(row[5] ?? "0") ?? 0,
                lastPanelIndex: Int(row[6] ?? "0") ?? 0,
                isFavorite: (row[7] ?? "f").lowercased().hasPrefix("t"),
                isCompleted: (row[8] ?? "f").lowercased().hasPrefix("t"),
                updatedAt: row[9] ?? ""
            )
        }
    }

    /// Uploads a comic (optimized 1440px JPEG pages + RF-DETR panel rects + cover thumbnail) to Neon
    /// so it can be read on Mac or Android anywhere with internet.
    func uploadComic(
        title: String,
        sourceURL: URL?,
        pages: [ComicPage],
        detectionSettings: PanelDetectionSettings,
        lastPageIndex: Int,
        lastPanelIndex: Int,
        isFavorite: Bool,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> CloudComicRecord {
        guard !pages.isEmpty else { throw NeonSyncError.emptyComic }

        let cleanTitle = ComicLibraryService.cleanDisplayTitle(from: title)
        let comicID = Self.stableComicID(title: cleanTitle, pageCount: pages.count)
        let format: ComicFormatBadge = {
            guard let url = sourceURL else { return .cbz }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return ComicFormatBadge.from(url: url, isDirectory: isDir.boolValue)
        }()

        onProgress(0.03, "Preparing cover for \(cleanTitle)…")
        let coverB64 = Self.encodeOptimizedJPEG(url: pages[0].imageURL, maxSide: 360, quality: 0.72)?.base64 ?? ""

        _ = try await executeSQL("""
            INSERT INTO panelflow_comics (id, title, format, page_count, cover_b64, last_page_index, last_panel_index, is_favorite, is_completed, updated_at)
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, NOW())
            ON CONFLICT (id) DO UPDATE SET
                title = EXCLUDED.title,
                format = EXCLUDED.format,
                page_count = EXCLUDED.page_count,
                cover_b64 = EXCLUDED.cover_b64,
                last_page_index = GREATEST(panelflow_comics.last_page_index, EXCLUDED.last_page_index),
                updated_at = NOW()
            """, params: [
                comicID, cleanTitle, format.rawValue, pages.count, coverB64,
                lastPageIndex, lastPanelIndex, isFavorite, lastPageIndex >= max(0, pages.count - 1)
            ])

        let encoder = JSONEncoder()
        for (idx, originalPage) in pages.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            let frac = 0.05 + 0.92 * (Double(idx) / Double(max(1, pages.count)))
            onProgress(frac, "Uploading page \(idx + 1) / \(pages.count)…")

            var page = originalPage
            if page.analysisState != .ready {
                var fastSettings = detectionSettings
                fastSettings.enableOCR = false
                page.panels = PanelDetector.detectPanels(imageURL: page.imageURL, settings: fastSettings)
                page.analysisState = .ready
            }

            guard let encoded = Self.encodeOptimizedJPEG(url: page.imageURL, maxSide: 1440, quality: 0.78) else {
                continue
            }

            // Encode panel rectangles compactly so Android Guided Panel Mode gets exact Mac RF-DETR panels!
            let panelRects = page.panels.map(\.rect)
            let panelsJSON = (try? encoder.encode(panelRects)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"

            _ = try await executeSQL("""
                INSERT INTO panelflow_pages (comic_id, page_index, width, height, image_b64, panels_json)
                VALUES ($1, $2, $3, $4, $5, $6)
                ON CONFLICT (comic_id, page_index) DO UPDATE SET
                    width = EXCLUDED.width,
                    height = EXCLUDED.height,
                    image_b64 = EXCLUDED.image_b64,
                    panels_json = EXCLUDED.panels_json
                """, params: [
                    comicID, idx, encoded.width, encoded.height, encoded.base64, panelsJSON
                ])
        }

        onProgress(1.0, "Uploaded \(cleanTitle) to Neon Cloud!")
        return CloudComicRecord(
            id: comicID,
            title: cleanTitle,
            format: format,
            pageCount: pages.count,
            coverBase64: coverB64,
            lastPageIndex: lastPageIndex,
            lastPanelIndex: lastPanelIndex,
            isFavorite: isFavorite,
            isCompleted: lastPageIndex >= max(0, pages.count - 1),
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
    }

    /// Downloads a cloud comic from Neon into a local cache folder and restores its saved pages & RF-DETR panel boxes.
    func downloadCloudComic(
        record: CloudComicRecord,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> (cacheDir: URL, pages: [ComicPage]) {
        let fm = FileManager.default
        let cachesRoot = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let comicDir = cachesRoot
            .appendingPathComponent("PanelFlowCloud", isDirectory: true)
            .appendingPathComponent(record.id, isDirectory: true)
        try fm.createDirectory(at: comicDir, withIntermediateDirectories: true)

        // Fetch page metadata list first
        let metaRes = try await executeSQL("""
            SELECT page_index, width, height, panels_json
            FROM panelflow_pages
            WHERE comic_id = $1
            ORDER BY page_index ASC
            """, params: [record.id])

        guard !metaRes.rows.isEmpty else {
            throw NeonSyncError.emptyComic
        }

        let decoder = JSONDecoder()
        var loadedPages: [ComicPage] = []
        let total = metaRes.rows.count

        for (step, row) in metaRes.rows.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            let pIdx = Int(row[0] ?? "\(step)") ?? step
            let w = Double(row[1] ?? "1000") ?? 1000
            let h = Double(row[2] ?? "1500") ?? 1500
            let panelsJSON = row[3] ?? "[]"
            let imgFile = comicDir.appendingPathComponent(String(format: "page_%04d.jpg", pIdx))

            if !fm.fileExists(atPath: imgFile.path) {
                onProgress(Double(step) / Double(max(1, total)), "Downloading page \(step + 1) / \(total)…")
                let imgRes = try await executeSQL("""
                    SELECT image_b64 FROM panelflow_pages WHERE comic_id = $1 AND page_index = $2
                    """, params: [record.id, pIdx])
                if let b64 = imgRes.rows.first?[0], let data = Data(base64Encoded: b64) {
                    try data.write(to: imgFile, options: .atomic)
                }
            }

            let rects = (try? decoder.decode([NormalizedRect].self, from: Data(panelsJSON.utf8))) ?? []
            let panels = rects.isEmpty ? [ComicPanel(rect: .fullPage)] : rects.map { ComicPanel(rect: $0) }
            loadedPages.append(ComicPage(
                id: UUID(),
                index: step,
                filename: imgFile.lastPathComponent,
                imageURL: imgFile,
                pixelSize: CGSize(width: w, height: h),
                panels: panels,
                analysisState: rects.isEmpty ? .pending : .ready
            ))
        }

        onProgress(1.0, "Ready!")
        return (comicDir, loadedPages)
    }

    func syncProgress(comicID: String, pageIndex: Int, panelIndex: Int, totalPages: Int) async {
        guard isConfigured else { return }
        let completed = totalPages > 1 && pageIndex >= totalPages - 1
        _ = try? await executeSQL("""
            UPDATE panelflow_comics
            SET last_page_index = $2,
                last_panel_index = $3,
                is_completed = CASE WHEN $4 THEN TRUE ELSE is_completed END,
                updated_at = NOW()
            WHERE id = $1
            """, params: [comicID, pageIndex, panelIndex, completed])
    }

    func deleteCloudComic(id: String) async throws {
        _ = try await executeSQL("DELETE FROM panelflow_comics WHERE id = $1", params: [id])
    }

    func disconnect() {
        connectionString = ""
    }

    // MARK: - Compact JPEG Encoder (fits ~100 full comics into Neon's free 512 MB tier!)

    static func encodeOptimizedJPEG(url: URL, maxSide: Int, quality: CGFloat) -> (base64: String, width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let jpgData = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            return nil
        }
        return (jpgData.base64EncodedString(), cg.width, cg.height)
    }
}
