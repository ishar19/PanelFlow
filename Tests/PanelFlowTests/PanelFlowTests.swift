import XCTest
import AppKit
import AVFoundation
@testable import PanelFlow

final class PanelFlowTests: XCTestCase {

    func testSampleCBZEndToEndPanelDetectionAndReadingOrder() throws {
        let cbzURL = try SampleComicGenerator.generateSampleCBZ()
        defer { try? FileManager.default.removeItem(at: cbzURL) }

        let archive = try CBZLoader.load(from: cbzURL)
        defer { CBZLoader.cleanupExtractionDirectory(archive.extractionDirectory) }

        XCTAssertEqual(archive.pages.count, 4, "Demo CBZ should contain 4 pages")

        var settings = PanelDetectionSettings()
        settings.enableOCR = true
        settings.accurateOCR = false
        settings.readingDirection = .leftToRight

        let p1Panels = PanelDetector.detectPanels(imageURL: archive.pages[0].imageURL, settings: settings)
        XCTAssertEqual(p1Panels.count, 1, "Cover splash page should detect 1 panel")

        let p2Panels = PanelDetector.detectPanels(imageURL: archive.pages[1].imageURL, settings: settings)
        XCTAssertEqual(p2Panels.count, 4, "2x2 grid page should detect 4 panels")
        XCTAssertLessThan(p2Panels[0].rect.midX, p2Panels[1].rect.midX)
        XCTAssertLessThan(p2Panels[0].rect.midY, p2Panels[2].rect.midY)
        XCTAssertLessThan(p2Panels[2].rect.midX, p2Panels[3].rect.midX)

        let rtlPanels = PanelDetector.reorderPanels(p2Panels, direction: .rightToLeft)
        XCTAssertGreaterThan(rtlPanels[0].rect.midX, rtlPanels[1].rect.midX, "RTL order should place right panel first")

        let p3Panels = PanelDetector.detectPanels(imageURL: archive.pages[2].imageURL, settings: settings)
        XCTAssertEqual(p3Panels.count, 4, "Staggered layout should detect 4 panels")
        XCTAssertGreaterThan(p3Panels[0].rect.width, 0.75)
        XCTAssertGreaterThan(p3Panels[1].rect.height, 0.5)
        XCTAssertLessThan(p3Panels[2].rect.midY, p3Panels[3].rect.midY)

        let p4Panels = PanelDetector.detectPanels(imageURL: archive.pages[3].imageURL, settings: settings)
        XCTAssertEqual(p4Panels.count, 3, "Dark-gutter widescreen page should detect 3 panels")
        XCTAssertLessThan(p4Panels[0].rect.midY, p4Panels[1].rect.midY)
        XCTAssertLessThan(p4Panels[1].rect.midY, p4Panels[2].rect.midY)
    }

    func testCBRArchiveExtractionSupportsRealRARAndMisnamedZIP() throws {
        // 1. Test genuine RAR4 binary .cbr archive extracted via built-in macOS bsdtar/libarchive
        let pngData = makeTinyTestPNG(width: 120, height: 180)
        let rarBytes = buildMinimalRAR4Archive(entries: [
            ("page_01.png", pngData),
            ("page_02.png", pngData)
        ])

        let rarURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestComic-\(UUID().uuidString).cbr")
        try rarBytes.write(to: rarURL)
        defer { try? FileManager.default.removeItem(at: rarURL) }

        let rarArchive = try CBZLoader.load(from: rarURL)
        defer { CBZLoader.cleanupExtractionDirectory(rarArchive.extractionDirectory) }

        XCTAssertEqual(rarArchive.pages.count, 2, "Genuine RAR4 .cbr should extract 2 comic pages")
        XCTAssertEqual(rarArchive.pages[0].filename, "page_01.png")
        XCTAssertEqual(rarArchive.pages[1].filename, "page_02.png")
        XCTAssertEqual(Int(rarArchive.pages[0].pixelSize.width), 120)
        XCTAssertEqual(Int(rarArchive.pages[0].pixelSize.height), 180)

        // 2. Test misnamed ZIP saved with .cbr extension (common in wild comic archives)
        let cbzURL = try SampleComicGenerator.generateSampleCBZ()
        let zipAsCbrURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("MisnamedZip-\(UUID().uuidString).cbr")
        try FileManager.default.copyItem(at: cbzURL, to: zipAsCbrURL)
        defer {
            try? FileManager.default.removeItem(at: cbzURL)
            try? FileManager.default.removeItem(at: zipAsCbrURL)
        }

        let zipCbrArchive = try CBZLoader.load(from: zipAsCbrURL)
        defer { CBZLoader.cleanupExtractionDirectory(zipCbrArchive.extractionDirectory) }

        XCTAssertEqual(zipCbrArchive.pages.count, 4, "Misnamed ZIP .cbr should extract all 4 pages")
    }

    func testFolderImportScansMixedCBZAndCBRAndExtractsCovers() throws {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory.appendingPathComponent("ComicLibraryTest-\(UUID().uuidString)", isDirectory: true)
        let subSeriesDir = rootDir.appendingPathComponent("Secret Wars", isDirectory: true)
        let looseFolderComic = rootDir.appendingPathComponent("Bonus Sketchbook", isDirectory: true)
        try fm.createDirectory(at: subSeriesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: looseFolderComic, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        // 1. Place a .cbz inside subfolder
        let sampleCBZ = try SampleComicGenerator.generateSampleCBZ()
        let issue1CBZ = subSeriesDir.appendingPathComponent("Secret Wars 001.cbz")
        try fm.moveItem(at: sampleCBZ, to: issue1CBZ)

        // 2. Place a real RAR4 .cbr inside subfolder
        let pngData = makeTinyTestPNG(width: 140, height: 210)
        let rarBytes = buildMinimalRAR4Archive(entries: [
            ("001_cover.png", pngData),
            ("002_page.png", pngData)
        ])
        let issue2CBR = subSeriesDir.appendingPathComponent("Secret Wars 002.cbr")
        try rarBytes.write(to: issue2CBR)

        // 3. Place loose page images inside a comic subfolder
        try pngData.write(to: looseFolderComic.appendingPathComponent("p1.png"))
        try pngData.write(to: looseFolderComic.appendingPathComponent("p2.png"))

        // 4. Verify ComicOpenPanelDelegate enables .cbr, .cbz, and folders
        let delegate = ComicOpenPanelDelegate(foldersOnly: false)
        XCTAssertTrue(delegate.panel(NSObject(), shouldEnable: issue2CBR), ".cbr must always be enabled in Open dialog")
        XCTAssertTrue(delegate.panel(NSObject(), shouldEnable: issue1CBZ), ".cbz must always be enabled in Open dialog")
        XCTAssertTrue(delegate.panel(NSObject(), shouldEnable: rootDir), "Folders must be enabled in Open dialog")

        // 5. Scan root folder -> should discover all 3 comics!
        let outcome = ComicLibraryService.scanFolder(at: rootDir)
        guard case let .library(_, folderName, items) = outcome else {
            return XCTFail("Expected library scan outcome for folder containing multiple comics")
        }
        XCTAssertEqual(folderName, rootDir.lastPathComponent)
        XCTAssertEqual(items.count, 3, "Should find 1 CBZ, 1 CBR, and 1 image-folder comic")

        let cbrItem = try XCTUnwrap(items.first { $0.format == .cbr })
        let cbzItem = try XCTUnwrap(items.first { $0.format == .cbz })
        let folderItem = try XCTUnwrap(items.first { $0.format == .folder })

        XCTAssertEqual(cbrItem.title, "Secret Wars 002")
        XCTAssertEqual(cbrItem.subtitle, "Secret Wars")
        XCTAssertEqual(cbzItem.title, "Secret Wars 001")
        XCTAssertEqual(folderItem.title, "Bonus Sketchbook")

        // 6. Fast single-page cover extraction without unpacking full archives
        let cbrCover = ComicLibraryService.loadCoverThumbnail(for: cbrItem, maxPixelSize: 200)
        let cbzCover = ComicLibraryService.loadCoverThumbnail(for: cbzItem, maxPixelSize: 200)
        let folderCover = ComicLibraryService.loadCoverThumbnail(for: folderItem, maxPixelSize: 200)
        XCTAssertNotNil(cbrCover, "Should extract cover thumbnail directly from .cbr archive")
        XCTAssertNotNil(cbzCover, "Should extract cover thumbnail directly from .cbz archive")
        XCTAssertNotNil(folderCover, "Should load cover thumbnail from image-folder comic")

        // 7. Scanning a single loose-image folder directly should return .singleComic
        let singleOutcome = ComicLibraryService.scanFolder(at: looseFolderComic)
        guard case .singleComic = singleOutcome else {
            return XCTFail("Folder containing only loose page images should open directly as a single comic")
        }
    }

    func testSmartOCRPacingDwellCalculation() {
        let silentPanel = ComicPanel(rect: .fullPage, ocrText: "", wordCount: 0)
        let shortDialogue = ComicPanel(rect: .fullPage, ocrText: "All systems green!", wordCount: 3)
        let longDialogue = ComicPanel(
            rect: .fullPage,
            ocrText: "Wait a second! A massive meteor storm just appeared on long range radar!",
            wordCount: 13
        )

        let tSilent = silentPanel.dwellDuration(smartOCRPacing: true, fixedDuration: 3.0, speedMultiplier: 1.0)
        let tShort = shortDialogue.dwellDuration(smartOCRPacing: true, fixedDuration: 3.0, speedMultiplier: 1.0)
        let tLong = longDialogue.dwellDuration(smartOCRPacing: true, fixedDuration: 3.0, speedMultiplier: 1.0)

        XCTAssertLessThan(tSilent, tShort)
        XCTAssertLessThan(tShort, tLong)

        let tLongFast = longDialogue.dwellDuration(smartOCRPacing: true, fixedDuration: 3.0, speedMultiplier: 2.0)
        XCTAssertEqual(tLongFast, tLong / 2.0, accuracy: 0.05)

        let fixedA = silentPanel.dwellDuration(smartOCRPacing: false, fixedDuration: 3.5, speedMultiplier: 1.0)
        let fixedB = longDialogue.dwellDuration(smartOCRPacing: false, fixedDuration: 3.5, speedMultiplier: 1.0)
        XCTAssertEqual(fixedA, 3.5, accuracy: 0.01)
        XCTAssertEqual(fixedB, 3.5, accuracy: 0.01)
    }

    func testSpeechBubbleGroupingSeparatesSideBySideBalloons() {
        let lines: [OCRTextBlock] = [
            OCRTextBlock(text: "THE WEST HAS", rect: NormalizedRect(x: 0.05, y: 0.10, width: 0.35, height: 0.04), confidence: 0.99),
            OCRTextBlock(text: "ABANDONED SPACE.", rect: NormalizedRect(x: 0.05, y: 0.145, width: 0.35, height: 0.04), confidence: 0.99),
            OCRTextBlock(text: "BUT WE MUST", rect: NormalizedRect(x: 0.48, y: 0.10, width: 0.35, height: 0.04), confidence: 0.99),
            OCRTextBlock(text: "GO FARTHER.", rect: NormalizedRect(x: 0.48, y: 0.145, width: 0.35, height: 0.04), confidence: 0.99)
        ]

        let ltrBubbles = OCREngine.groupIntoSpeechBubbles(lines: lines, panelImage: nil, direction: .leftToRight)
        XCTAssertEqual(ltrBubbles.count, 2, "Side-by-side speech bubbles must not merge")
        XCTAssertEqual(ltrBubbles[0].text, "THE WEST HAS ABANDONED SPACE.")
        XCTAssertEqual(ltrBubbles[1].text, "BUT WE MUST GO FARTHER.")

        let rtlBubbles = OCREngine.groupIntoSpeechBubbles(lines: lines, panelImage: nil, direction: .rightToLeft)
        XCTAssertEqual(rtlBubbles.count, 2)
        XCTAssertEqual(rtlBubbles[0].text, "BUT WE MUST GO FARTHER.")

        XCTAssertEqual(
            OCREngine.formatComicTextForReading("I'M SURE. I HAVE NOTHING TO DO WITH IT!"),
            "I'm sure. I have nothing to do with it!"
        )
    }

    @MainActor
    func testNormalModeNavigatesPageByPageWithoutPanelFocus() {
        let dummyURL = URL(fileURLWithPath: "/tmp/dummy.jpg")
        let vm = ComicReaderViewModel()
        vm.pages = [
            ComicPage(id: UUID(), index: 0, filename: "p1.jpg", imageURL: dummyURL, pixelSize: CGSize(width: 1000, height: 1500), panels: [
                ComicPanel(rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 0.5), wordCount: 5),
                ComicPanel(rect: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5), wordCount: 8)
            ], analysisState: .ready),
            ComicPage(id: UUID(), index: 1, filename: "p2.jpg", imageURL: dummyURL, pixelSize: CGSize(width: 1000, height: 1500), panels: [
                ComicPanel(rect: NormalizedRect(x: 0, y: 0, width: 1, height: 0.5), wordCount: 4),
                ComicPanel(rect: NormalizedRect(x: 0, y: 0.5, width: 1, height: 0.5), wordCount: 6)
            ], analysisState: .ready)
        ]
        vm.isShowingLibrary = false
        vm.setStageStyle(.normal)

        XCTAssertTrue(vm.isNormalMode)
        XCTAssertEqual(vm.cursor.pageIndex, 0)

        // Next in normal mode flips straight to Page 2 (skipping panel 2 of Page 1)
        vm.nextPanel()
        XCTAssertEqual(vm.cursor.pageIndex, 1)
        XCTAssertEqual(vm.cursor.panelIndex, 0)

        // Previous in normal mode flips back to Page 1
        vm.previousPanel()
        XCTAssertEqual(vm.cursor.pageIndex, 0)

        // Toggling normal mode returns cleanly to previous panel style
        vm.toggleNormalMode()
        XCTAssertFalse(vm.isNormalMode)
        XCTAssertEqual(vm.stageStyle, .spotlight)

        // Two-page spread switches to normal mode and keeps Page 1 (cover) single
        vm.toggleTwoPageSpread()
        XCTAssertTrue(vm.twoPageSpread)
        XCTAssertTrue(vm.isNormalMode)
        XCTAssertNil(vm.secondarySpreadPage, "Cover page 1 should remain single in two-page spread")

        // Zoom in / reset
        vm.zoomIn()
        XCTAssertGreaterThan(vm.zoomScale, 1.2)
        vm.resetZoom()
        XCTAssertEqual(vm.zoomScale, 1.0, accuracy: 0.001)

        // Fit Width mode switches cleanly to Normal single-page scrollable mode
        vm.setNormalFitMode(.fitWidth)
        XCTAssertTrue(vm.isFitWidthActive)
        XCTAssertFalse(vm.twoPageSpread)
        vm.toggleFitWidth()
        XCTAssertFalse(vm.isFitWidthActive)
        XCTAssertEqual(vm.normalFitMode, .fitHeight)
    }

    func testReadingHistoryStorePersistsRecentsProgressBookmarksFavoritesAndFolders() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("HistoryTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let stateURL = tempDir.appendingPathComponent("library_state.json")
        let comicA = tempDir.appendingPathComponent("Issue 01.cbz")
        let comicB = tempDir.appendingPathComponent("Issue 02.cbr")
        let folder = tempDir.appendingPathComponent("Marvel", isDirectory: true)
        try Data().write(to: comicA)
        try Data().write(to: comicB)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let store = ReadingHistoryStore(storageURL: stateURL)
        _ = store.recordOpen(url: comicA, title: "Issue 01", totalPages: 24)
        store.updateProgress(for: comicA, pageIndex: 11, panelIndex: 2, totalPages: 24)
        XCTAssertTrue(store.toggleFavorite(for: comicA))
        XCTAssertTrue(store.toggleBookmark(pageIndex: 11, for: comicA))
        XCTAssertTrue(store.toggleBookmark(pageIndex: 4, for: comicA))

        _ = store.recordOpen(url: comicB, title: "Issue 02", totalPages: 20)
        store.updateProgress(for: comicB, pageIndex: 19, panelIndex: 0, totalPages: 20)
        store.addImportedFolder(folder)

        // Reload fresh instance from disk to verify persistence!
        let reloaded = ReadingHistoryStore(storageURL: stateURL)
        XCTAssertEqual(reloaded.existingRecents.count, 2)
        XCTAssertEqual(reloaded.existingRecents[0].title, "Issue 02", "Most recently opened comic should appear first")
        XCTAssertTrue(reloaded.existingRecents[0].isCompleted, "Reaching final page should mark issue completed")

        let entryA = try XCTUnwrap(reloaded.entry(for: comicA))
        XCTAssertEqual(entryA.lastPageIndex, 11)
        XCTAssertEqual(entryA.lastPanelIndex, 2)
        XCTAssertEqual(entryA.progressPercent, 50)
        XCTAssertTrue(entryA.isFavorite)
        XCTAssertEqual(reloaded.bookmarks(for: comicA), Set([4, 11]))
        XCTAssertEqual(reloaded.importedFolders.map(\.name), ["Marvel"])
        XCTAssertEqual(
            ComicLibraryService.cleanDisplayTitle(from: "023 New Avengers 031 (2015) (Digital) (Zone-Empire)"),
            "023 New Avengers 031 (2015)"
        )
    }

    func testComicWikiCatalogHas100ValidCuratedEntries() {
        let entries = ComicWikiCatalog.allEntries
        XCTAssertEqual(entries.count, 100, "Wiki catalog should contain exactly 100 curated comic entries")

        let uniqueIDs = Set(entries.map(\.id))
        XCTAssertEqual(uniqueIDs.count, 100, "Every wiki entry must have a unique ID")

        let standaloneCount = entries.filter { $0.category == .standalone }.count
        let eventCount = entries.filter { $0.category == .event }.count
        let seriesCount = entries.filter { $0.category == .series }.count
        XCTAssertEqual(standaloneCount, 34)
        XCTAssertEqual(eventCount, 32)
        XCTAssertEqual(seriesCount, 34)

        for entry in entries {
            XCTAssertFalse(entry.title.isEmpty)
            XCTAssertFalse(entry.era.isEmpty, "Every wiki entry must declare its continuity/era context ('\(entry.id)')")
            XCTAssertFalse(entry.synopsis.isEmpty)
            XCTAssertFalse(entry.readingOrder.isEmpty)
            XCTAssertFalse(entry.keyCharacters.isEmpty)
            XCTAssertNotNil(entry.wikipediaURL)
            for relID in entry.relatedIDs {
                XCTAssertTrue(uniqueIDs.contains(relID), "Related ID '\(relID)' on '\(entry.id)' must exist in catalog")
            }
        }

        // Spot-check key continuity / era context entries (e.g., Siege inside Dark Reign)
        let siege = ComicWikiCatalog.entry(id: "siege")
        XCTAssertNotNil(siege)
        XCTAssertTrue(siege?.era.localizedCaseInsensitiveContains("Dark Reign") == true)
        XCTAssertTrue(siege?.readingOrder.joined(separator: " ").localizedCaseInsensitiveContains("Secret Invasion") == true)
        XCTAssertTrue(siege?.readingOrder.joined(separator: " ").localizedCaseInsensitiveContains("Dark Avengers") == true)
    }

    func testMotionVideoExportGeneratesValidMP4WithExpectedDimensions() async throws {
        let cbzURL = try SampleComicGenerator.generateSampleCBZ()
        defer { try? FileManager.default.removeItem(at: cbzURL) }

        let archive = try CBZLoader.load(from: cbzURL)
        defer { CBZLoader.cleanupExtractionDirectory(archive.extractionDirectory) }

        // Prepare 2 pages with panels
        var pages = archive.pages
        var settings = PanelDetectionSettings()
        settings.enableOCR = false
        pages[0].panels = [ComicPanel(rect: .fullPage)]
        pages[0].analysisState = .ready
        pages[1].panels = [
            ComicPanel(rect: NormalizedRect(x: 0.04, y: 0.04, width: 0.44, height: 0.44), ocrText: "Panel one!", wordCount: 2),
            ComicPanel(rect: NormalizedRect(x: 0.52, y: 0.04, width: 0.44, height: 0.44), ocrText: "Panel two!", wordCount: 2)
        ]
        pages[1].analysisState = .ready

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionTest-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let options = MotionVideoExportOptions(
            pageRange: 0...1,
            preset: .fast720,
            visualStyle: .spotlight,
            fps: 24,
            speedMultiplier: 1.5,
            smartOCRPacing: false,
            fixedDwellSeconds: 1.2,
            kenBurnsEnabled: true,
            establishingShotEnabled: false,
            burnCaptions: true,
            detectionSettings: settings
        )

        let est = MotionVideoExporter.estimateDuration(pages: pages, options: options)
        XCTAssertGreaterThan(est, 2.0)

        let result = try await MotionVideoExporter.export(
            pages: pages,
            options: options,
            to: outURL
        ) { _ in }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))
        XCTAssertGreaterThan(result.fileSizeBytes, 10_000, "Exported MP4 should contain real encoded video data")
        XCTAssertGreaterThan(result.totalFrames, 40)

        let asset = AVURLAsset(url: outURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let naturalSize = try await tracks[0].load(.naturalSize)
        XCTAssertEqual(Int(naturalSize.width), 1280)
        XCTAssertEqual(Int(naturalSize.height), 720)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(CMTimeGetSeconds(duration), 2.0)
    }

    func testNeonEndpointParsingAndOptimizedComicPageEncoding() throws {
        let parsed = try XCTUnwrap(NeonCloudSyncService.parseEndpoint(
            from: "postgres://alex:secret123@ep-cool-sky-123456-pooler.us-east-2.aws.neon.tech/neondb?sslmode=require"
        ))
        XCTAssertEqual(parsed.sqlURL.absoluteString, "https://ep-cool-sky-123456-pooler.us-east-2.aws.neon.tech/sql")
        XCTAssertEqual(parsed.host, "ep-cool-sky-123456-pooler.us-east-2.aws.neon.tech")
        XCTAssertEqual(parsed.database, "neondb")
        XCTAssertTrue(parsed.normalizedConnectionString.hasPrefix("postgresql://"))

        XCTAssertNil(NeonCloudSyncService.parseEndpoint(from: "https://not-a-postgres-uri.com"))

        // Deterministic cloud ID across scene-tag filename variants
        let id1 = NeonCloudSyncService.stableComicID(title: "Secret Wars 009 (2015) (Digital)", pageCount: 39)
        let id2 = NeonCloudSyncService.stableComicID(title: "Secret Wars 009 (2015)", pageCount: 39)
        XCTAssertEqual(id1, id2)

        // Optimized JPEG encoding compresses cleanly for Neon's free 512 MB tier
        let png = makeTinyTestPNG(width: 800, height: 1200)
        let imgURL = FileManager.default.temporaryDirectory.appendingPathComponent("neon-page-\(UUID().uuidString).png")
        try png.write(to: imgURL)
        defer { try? FileManager.default.removeItem(at: imgURL) }

        let encoded = try XCTUnwrap(NeonCloudSyncService.encodeOptimizedJPEG(url: imgURL, maxSide: 600, quality: 0.78))
        XCTAssertEqual(encoded.height, 600)
        XCTAssertEqual(encoded.width, 400)
        XCTAssertFalse(encoded.base64.isEmpty)
    }

    func testVeoRequestBuildingOperationParsingAndPanelFraming() throws {
        // 1. Single-panel Veo 3.1 request payload uses Vertex/predictLongRunning bytesBase64Encoded schema
        let singleData = try VeoAnimationService.buildRequestBody(
            prompt: "Animate panel",
            firstFrameBase64: "QUJD",
            lastFrameBase64: nil,
            aspectRatio: .wide16x9,
            resolution: .p720,
            durationSeconds: 6
        )
        let singleJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: singleData) as? [String: Any])
        let singleInstances = try XCTUnwrap(singleJSON["instances"] as? [[String: Any]])
        let singleImage = try XCTUnwrap(singleInstances[0]["image"] as? [String: Any])
        XCTAssertEqual(singleImage["bytesBase64Encoded"] as? String, "QUJD")
        XCTAssertEqual(singleImage["mimeType"] as? String, "image/jpeg")
        XCTAssertNil(singleInstances[0]["lastFrame"])
        let singleParams = try XCTUnwrap(singleJSON["parameters"] as? [String: Any])
        XCTAssertEqual(singleParams["durationSeconds"] as? Int, 6)
        XCTAssertEqual(singleParams["aspectRatio"] as? String, "16:9")

        // 2. Panel-to-Panel bridge includes lastFrame and enforces 8s duration requirement
        let bridgeData = try VeoAnimationService.buildRequestBody(
            prompt: "Transition",
            firstFrameBase64: "QUJD",
            lastFrameBase64: "REVF",
            aspectRatio: .vertical9x16,
            resolution: .p1080,
            durationSeconds: 4
        )
        let bridgeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: bridgeData) as? [String: Any])
        let bridgeInstances = try XCTUnwrap(bridgeJSON["instances"] as? [[String: Any]])
        let lastFrame = try XCTUnwrap(bridgeInstances[0]["lastFrame"] as? [String: Any])
        XCTAssertEqual(lastFrame["bytesBase64Encoded"] as? String, "REVF")
        let bridgeParams = try XCTUnwrap(bridgeJSON["parameters"] as? [String: Any])
        XCTAssertEqual(bridgeParams["durationSeconds"] as? Int, 8, "Veo lastFrame interpolation requires 8s duration")
        XCTAssertEqual(bridgeParams["aspectRatio"] as? String, "9:16")

        // 3. Operation response parsing: pending, completed, and failed
        let pending = try VeoAnimationService.parseOperationResponse(data: Data(#"{"name":"operations/123","done":false}"#.utf8))
        XCTAssertEqual(pending, .pending)

        let doneJSON = #"{"done":true,"response":{"generateVideoResponse":{"generatedSamples":[{"video":{"uri":"https://generativelanguage.googleapis.com/v1beta/files/vid123:download?alt=media"}}]}}}"#
        let completed = try VeoAnimationService.parseOperationResponse(data: Data(doneJSON.utf8))
        XCTAssertEqual(completed, .completed(videoURI: URL(string: "https://generativelanguage.googleapis.com/v1beta/files/vid123:download?alt=media")!))

        let errJSON = #"{"done":true,"error":{"code":400,"message":"Quota exceeded"}}"#
        let failed = try VeoAnimationService.parseOperationResponse(data: Data(errJSON.utf8))
        XCTAssertEqual(failed, .failed(message: "Quota exceeded"))

        // 4. Panel cropping & aspect-ratio framing produces exact target JPEG dimensions without stretching
        let png = makeTinyTestPNG(width: 900, height: 1200)
        let pageURL = FileManager.default.temporaryDirectory.appendingPathComponent("veo-page-\(UUID().uuidString).png")
        try png.write(to: pageURL)
        defer { try? FileManager.default.removeItem(at: pageURL) }

        let wideJPEG = try XCTUnwrap(VeoAnimationService.preparePanelFrameJPEG(
            pageURL: pageURL,
            panelRect: NormalizedRect(x: 0.05, y: 0.05, width: 0.45, height: 0.40),
            aspectRatio: .wide16x9
        ))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: wideJPEG))
        XCTAssertEqual(rep.pixelsWide, 1280)
        XCTAssertEqual(rep.pixelsHigh, 720)
    }

    func testLocalMLXArgumentsFrameAlignmentAndProgressParsing() throws {
        // 1. Wan 2.2 argument builder aligns frames to 4n+1 and sets comic-safe negative prompt
        let wanArgs = LocalMLXVideoService.buildWanArguments(
            modelDir: URL(fileURLWithPath: "/tmp/wan"),
            prompt: "Animate cape",
            imageURL: URL(fileURLWithPath: "/tmp/p1.png"),
            outputURL: URL(fileURLWithPath: "/tmp/out.mp4"),
            width: 576,
            height: 320,
            numFrames: 50,
            steps: 18,
            useConservativeTiling: true
        )
        XCTAssertTrue(wanArgs.contains("49"), "Wan 2.2 frames must snap to 4n+1 (50 -> 49)")
        XCTAssertTrue(wanArgs.contains("conservative"))
        XCTAssertTrue(wanArgs.contains(LocalMLXVideoService.comicNegativePrompt))

        // 2. LTX-2.3 argument builder aligns frames to 8n+1 and includes end-image & audio when requested
        let ltxArgs = LocalMLXVideoService.buildLTXArguments(
            modelRepo: "prince-canuma/LTX-2.3-distilled",
            prompt: "Transition",
            imageURL: URL(fileURLWithPath: "/tmp/p1.png"),
            endImageURL: URL(fileURLWithPath: "/tmp/p2.png"),
            outputURL: URL(fileURLWithPath: "/tmp/out.mp4"),
            width: 768,
            height: 448,
            numFrames: 50,
            enableAudio: true,
            useConservativeTiling: true
        )
        XCTAssertTrue(ltxArgs.contains("49"), "LTX-2 frames must snap to 8n+1 (50 -> 49)")
        XCTAssertTrue(ltxArgs.contains("--end-image"))
        XCTAssertTrue(ltxArgs.contains("--audio"))

        // 3. Progress parser extracts tqdm denoising steps
        let prog = try XCTUnwrap(LocalMLXVideoService.parseStepProgress("Denoising:  48%|████▊     | 12/25 [00:24<00:26]"))
        XCTAssertEqual(prog.current, 12)
        XCTAssertEqual(prog.total, 25)
        XCTAssertEqual(prog.fraction, 0.48, accuracy: 0.001)

        // 4. Panel PNG framing matches exact target dimensions
        let png = makeTinyTestPNG(width: 800, height: 1200)
        let pageURL = FileManager.default.temporaryDirectory.appendingPathComponent("mlx-page-\(UUID().uuidString).png")
        try png.write(to: pageURL)
        defer { try? FileManager.default.removeItem(at: pageURL) }

        let framed = try XCTUnwrap(LocalMLXVideoService.preparePanelFramePNG(
            pageURL: pageURL,
            panelRect: NormalizedRect(x: 0.05, y: 0.10, width: 0.45, height: 0.35),
            width: 576,
            height: 320
        ))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: framed))
        XCTAssertEqual(rep.pixelsWide, 576)
        XCTAssertEqual(rep.pixelsHigh, 320)
    }

    // MARK: - Helpers for RAR4 CBR Unit Testing

    private func makeTinyTestPNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemOrange.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }

    private func appendLE16(_ data: inout Data, _ val: UInt16) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
    }

    private func appendLE32(_ data: inout Data, _ val: UInt32) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }

    /// Builds a spec-compliant stored RAR4 archive in memory to verify native CBR extraction end-to-end.
    private func buildMinimalRAR4Archive(entries: [(String, Data)]) -> Data {
        var out = Data()
        // 1. RAR4 Marker Block
        out.append(contentsOf: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])

        // 2. Main Archive Header Block (0x73)
        var mainBody = Data()
        mainBody.append(0x73)
        appendLE16(&mainBody, 0x0000)
        appendLE16(&mainBody, 13)
        appendLE16(&mainBody, 0)
        appendLE32(&mainBody, 0)
        appendLE16(&out, UInt16(crc32(mainBody) & 0xFFFF))
        out.append(mainBody)

        // 3. File Header Blocks (0x74) with Store compression (0x30)
        for (name, payload) in entries {
            let nameBytes = Data(name.utf8)
            var fileBody = Data()
            fileBody.append(0x74)
            appendLE16(&fileBody, 0x8000) // HAS_ADD_SIZE
            appendLE16(&fileBody, UInt16(32 + nameBytes.count))
            appendLE32(&fileBody, UInt32(payload.count))
            appendLE32(&fileBody, UInt32(payload.count))
            fileBody.append(0x03) // Unix host OS
            appendLE32(&fileBody, crc32(payload))
            appendLE32(&fileBody, 0) // FTIME
            fileBody.append(20) // UNP_VER
            fileBody.append(0x30) // METHOD: Store
            appendLE16(&fileBody, UInt16(nameBytes.count))
            appendLE32(&fileBody, 0x0000_01A4) // ATTR
            fileBody.append(nameBytes)

            appendLE16(&out, UInt16(crc32(fileBody) & 0xFFFF))
            out.append(fileBody)
            out.append(payload)
        }

        // 4. End of Archive Block (0x7B)
        out.append(contentsOf: [0xC4, 0x3D, 0x7B, 0x00, 0x40, 0x07, 0x00])
        return out
    }
}
