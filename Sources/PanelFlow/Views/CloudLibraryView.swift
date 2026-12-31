import SwiftUI
import AppKit

/// Native Cloud Library powered by Neon Serverless PostgreSQL (free tier).
/// Upload a comic once on Mac or Android and read it anywhere with internet.
struct CloudLibraryView: View {
    @ObservedObject var vm: ComicReaderViewModel

    @State private var connectionInput: String = ""
    @State private var showSettingsSheet: Bool = false

    private let columns = [
        GridItem(.adaptive(minimum: 156, maximum: 188), spacing: 20)
    ]

    private var filteredCloudComics: [CloudComicRecord] {
        let q = vm.librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.cloudComics }
        return vm.cloudComics.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !vm.isCloudConnected {
                neonSetupView
            } else {
                connectedHeader

                if vm.isCloudBusy {
                    cloudProgressBanner
                }

                if let err = vm.cloudErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Button("Dismiss") { vm.cloudErrorMessage = nil }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 26)
                    .padding(.bottom, 10)
                }

                if filteredCloudComics.isEmpty && !vm.isCloudBusy {
                    VStack(spacing: 14) {
                        Spacer()
                        Image(systemName: vm.canUploadToCloud ? "icloud.and.arrow.up" : "icloud")
                            .font(.system(size: 36))
                            .foregroundStyle(.orange.opacity(0.85))
                        Text(vm.cloudComics.isEmpty ? "Cloud Library is Empty" : "No matching cloud comics.")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(vm.canUploadToCloud
                             ? "Upload any .cbz or .cbr once—then read it on both your Mac and Android phone, and share read-only access with friends."
                             : "Comics uploaded by the library owner appear here automatically for reading.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)

                        if vm.canUploadToCloud {
                            HStack(spacing: 10) {
                                if vm.hasComicLoaded {
                                    Button {
                                        vm.uploadCurrentComicToCloud()
                                    } label: {
                                        Label("Upload \"\(ComicLibraryService.cleanDisplayTitle(from: vm.bookTitle))\"", systemImage: "icloud.and.arrow.up")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(Color.orange, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    vm.pickAndUploadComicToCloud()
                                } label: {
                                    Label("Choose Comic to Upload…", systemImage: "doc.badge.plus")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                            ForEach(filteredCloudComics) { record in
                                CloudComicCard(
                                    record: record,
                                    isActive: vm.activeCloudComicID == record.id,
                                    onOpen: { vm.openCloudComic(record) }
                                )
                                .contextMenu {
                                    Button("Read Comic") { vm.openCloudComic(record) }
                                    if vm.canUploadToCloud {
                                        Divider()
                                        Button("Delete from Cloud", role: .destructive) {
                                            vm.deleteCloudComic(record)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 14)
                    }
                }
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            neonSettingsSheet
        }
        .onAppear {
            if vm.isCloudConnected && vm.cloudComics.isEmpty && !vm.isCloudBusy {
                vm.refreshCloudLibrary()
            }
        }
    }

    // MARK: - Connected Header

    private var connectedHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Cloud Library")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(vm.canUploadToCloud ? Color.green : Color.cyan)
                            .frame(width: 6, height: 6)
                        Text(vm.canUploadToCloud ? "Admin · Upload Enabled" : "Read-Only Library")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(vm.canUploadToCloud ? Color.green : Color.cyan)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((vm.canUploadToCloud ? Color.green : Color.cyan).opacity(0.14), in: Capsule())
                }

                if let status = vm.cloudSyncStatus {
                    let used = ByteCountFormatter.string(fromByteCount: status.storageBytes, countStyle: .file)
                    Text("\(status.comicCount) comic\(status.comicCount == 1 ? "" : "s") · \(used) / 512 MB · \(status.host)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if vm.canUploadToCloud {
                if vm.hasComicLoaded {
                    Button {
                        vm.uploadCurrentComicToCloud()
                    } label: {
                        Label("Upload Open Comic", systemImage: "icloud.and.arrow.up")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isCloudBusy)
                }

                Button {
                    vm.pickAndUploadComicToCloud()
                } label: {
                    Label("Upload File…", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isCloudBusy)
            }

            Button {
                vm.refreshCloudLibrary()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(vm.isCloudBusy)
            .help("Refresh Cloud Library")

            Button {
                connectionInput = NeonCloudSyncService.shared.isUsingCustomConnection
                    ? NeonCloudSyncService.shared.connectionString
                    : ""
                showSettingsSheet = true
            } label: {
                Image(systemName: vm.canUploadToCloud ? "key.fill" : "gearshape")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(vm.canUploadToCloud ? "Admin Connection Settings" : "Owner Sign-In / Cloud Settings")
        }
        .padding(.horizontal, 26)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var cloudProgressBanner: some View {
        HStack(spacing: 12) {
            ProgressView(value: vm.cloudProgress > 0 ? vm.cloudProgress : nil)
                .progressViewStyle(.linear)
                .tint(.orange)
                .frame(width: 140)
            Text(vm.cloudStatusMessage.isEmpty ? "Syncing with Neon…" : vm.cloudStatusMessage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 26)
        .padding(.bottom, 10)
    }

    // MARK: - First-Time Neon Setup Hero

    private var neonSetupView: some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.orange.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "icloud.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.orange)
            }

            VStack(spacing: 6) {
                Text("Sync Comics Anywhere with Free Neon")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Upload any comic once to your free Neon PostgreSQL database (512 MB free tier)\nand read it seamlessly on Mac & Android with synced panels and page progress.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("NEON POSTGRESQL CONNECTION STRING")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                SecureField("postgresql://user:password@ep-xxx.neon.tech/neondb?sslmode=require", text: $connectionInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12), lineWidth: 1))

                if let err = vm.cloudErrorMessage {
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red.opacity(0.9))
                }

                HStack(spacing: 10) {
                    Button {
                        vm.connectNeon(connectionString: connectionInput)
                    } label: {
                        HStack(spacing: 6) {
                            if vm.isCloudBusy {
                                ProgressView().controlSize(.mini).tint(.black)
                            }
                            Text(vm.isCloudBusy ? "Connecting…" : "Connect & Create Tables")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(connectionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.isCloudBusy)

                    Button {
                        if let url = URL(string: "https://console.neon.tech") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("Get Free Neon DB", systemImage: "arrow.up.right.square")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .frame(maxWidth: 520)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.08), lineWidth: 1))

            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Neon Settings Sheet

    private var neonSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(vm.canUploadToCloud ? "Admin Cloud Access" : "Cloud Connection & Owner Sign-In", systemImage: vm.canUploadToCloud ? "key.fill" : "icloud.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Button("Done") { showSettingsSheet = false }
                    .keyboardShortcut(.cancelAction)
            }

            Divider().opacity(0.2)

            Text(vm.canUploadToCloud
                 ? "You are signed in with Owner write access on this Mac. You can upload and delete comics in Neon; everyone else uses Read-Only mode automatically."
                 : "PanelFlow connects in Read-Only mode by default so anyone can browse and read uploaded comics. Paste your private Owner Neon connection string below to unlock uploading on this device.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("postgresql://neondb_owner:…@ep-xxx.neon.tech/neondb?sslmode=require", text: $connectionInput)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

            HStack {
                if NeonCloudSyncService.shared.isUsingCustomConnection {
                    Button("Use Read-Only") {
                        vm.useReadOnlyCloud()
                        connectionInput = ""
                        showSettingsSheet = false
                    }
                    .buttonStyle(.bordered)
                }

                Button("Disconnect", role: .destructive) {
                    vm.disconnectNeon()
                    connectionInput = ""
                    showSettingsSheet = false
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(vm.canUploadToCloud ? "Update Connection" : "Unlock Admin") {
                    vm.connectNeon(connectionString: connectionInput)
                    showSettingsSheet = false
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(connectionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .preferredColorScheme(.dark)
    }
}

private struct CloudComicCard: View {
    let record: CloudComicRecord
    let isActive: Bool
    let onOpen: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .aspectRatio(0.66, contentMode: .fit)
                        .overlay {
                            if let img = record.coverImage {
                                GeometryReader { geo in
                                    Image(nsImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                                        .clipped()
                                }
                            } else {
                                Image(systemName: "icloud.fill")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.secondary.opacity(0.65))
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            Image(systemName: "icloud.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .padding(5)
                                .background(.black.opacity(0.72), in: Circle())
                                .padding(7)
                        }
                        .overlay(alignment: .topTrailing) {
                            Text(record.format.rawValue)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.72), in: Capsule())
                                .padding(7)
                        }
                        .overlay(alignment: .bottom) {
                            if record.lastPageIndex > 0 && !record.isCompleted {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Rectangle().fill(.black.opacity(0.55))
                                        Rectangle()
                                            .fill(Color.orange)
                                            .frame(width: geo.size.width * record.progressFraction)
                                    }
                                }
                                .frame(height: 4)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isActive ? Color.orange : (isHovered ? Color.orange.opacity(0.7) : Color.white.opacity(0.10)),
                                    lineWidth: isActive ? 2.2 : (isHovered ? 1.5 : 1)
                                )
                        )
                        .shadow(color: .black.opacity(isHovered ? 0.55 : 0.32), radius: isHovered ? 14 : 8, y: isHovered ? 7 : 4)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if record.isCompleted {
                        Text("Finished · \(record.pageCount)p")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green.opacity(0.85))
                    } else if record.lastPageIndex > 0 {
                        Text("Page \(record.lastPageIndex + 1)/\(record.pageCount) · \(record.progressPercent)%")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.orange.opacity(0.92))
                    } else {
                        Text("\(record.pageCount) pages")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scaleEffect(isHovered ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
