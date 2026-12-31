import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpenFiles: (([URL]) -> Void)?
    var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let onOpenFiles {
            onOpenFiles(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct PanelFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var vm = ComicReaderViewModel()

    var body: some Scene {
        WindowGroup("PanelFlow") {
            MainReaderView(vm: vm)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear {
                    appDelegate.onOpenFiles = { urls in
                        if let first = urls.first {
                            vm.openInput(from: first)
                        }
                    }
                    if let pending = appDelegate.pendingURLs.first {
                        appDelegate.pendingURLs.removeAll()
                        vm.openInput(from: pending)
                    }
                    let cliArgs = CommandLine.arguments.dropFirst()
                    if let argPath = cliArgs.first(where: { !$0.hasPrefix("-") }),
                       FileManager.default.fileExists(atPath: argPath) {
                        vm.openInput(from: URL(fileURLWithPath: argPath))
                    }
                }
                .onOpenURL { url in
                    vm.openInput(from: url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Comic Folder…") {
                    vm.openFolderPicker()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("Open Comic (.cbz, .cbr)…") {
                    vm.openFilePicker()
                }
                .keyboardShortcut("o", modifiers: .command)

                Menu("Open Recent") {
                    if vm.recentComics.isEmpty {
                        Text("No Recent Comics")
                    } else {
                        ForEach(vm.recentComics.prefix(12)) { entry in
                            Button("\(entry.title) (Page \(entry.lastPageIndex + 1)/\(entry.totalPages))") {
                                vm.loadComic(from: entry.url)
                            }
                        }
                        Divider()
                        Button("Clear Recent Comics") {
                            vm.clearRecents()
                        }
                    }
                }

                Divider()

                Button("Show Home & Library") {
                    vm.showLibrary()
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("Previous Issue") {
                    vm.openPreviousIssue()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!vm.hasPreviousIssue)

                Button("Next Issue") {
                    vm.openNextIssue()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!vm.hasNextIssue)

                Divider()

                Button("Export Motion Video (.mp4)…") {
                    vm.stopPlayback()
                    vm.showExportVideoSheet = true
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!vm.hasComicLoaded)

                Divider()

                Button("Load Sample Comic") {
                    vm.loadDemoComic()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            CommandMenu("Reader") {
                Button(vm.isNormalMode ? "Switch to Panel Focus" : "Normal Full-Page Mode") {
                    vm.toggleNormalMode()
                }
                Button(vm.isFitWidthActive ? "Fit Page to Height" : "Fit Page to Width (Scrollable)") {
                    vm.toggleFitWidth()
                }
                Button("Two-Page Spread") {
                    vm.toggleTwoPageSpread()
                }
                Divider()
                Button("Zoom In") { vm.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(!vm.hasComicLoaded)
                Button("Zoom Out") { vm.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!vm.hasComicLoaded)
                Button("Actual Size") { vm.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!vm.hasComicLoaded)
                Divider()
                Button(vm.isCurrentPageBookmarked ? "Remove Page Bookmark" : "Bookmark Current Page") {
                    vm.toggleCurrentPageBookmark()
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!vm.hasComicLoaded || vm.isShowingLibrary)

                Button("Go to Page…") {
                    vm.showJumpToPagePopover = true
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(!vm.hasComicLoaded || vm.isShowingLibrary)

                Button(vm.isChromeHidden ? "Show Controls" : "Hide Controls (Zen Mode)") {
                    vm.isChromeHidden.toggle()
                }
                .disabled(!vm.hasComicLoaded || vm.isShowingLibrary)
            }

            CommandMenu("Slideshow") {
                Button(vm.isPlaying ? "Pause Slideshow" : "Play Slideshow") {
                    vm.togglePlayback()
                }
                Divider()
                Button("Next Panel / Page") { vm.nextPanel() }
                Button("Previous Panel / Page") { vm.previousPanel() }
                Button("Next Page") { vm.nextPage() }
                Button("Previous Page") { vm.previousPage() }
                Divider()
                Button("Export Motion Video (.mp4)…") {
                    vm.stopPlayback()
                    vm.showExportVideoSheet = true
                }
                .disabled(!vm.hasComicLoaded)
                Button("Toggle Captions") { vm.showCaptions.toggle() }
                Button("Toggle Panel Editor") { vm.isEditingPanels.toggle() }
                Button("Re-detect All Panels") { vm.redetectAllPages() }
            }
        }
    }
}
