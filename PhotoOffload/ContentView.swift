import SwiftUI
import Photos
import UniformTypeIdentifiers

@MainActor
struct ContentView: View {
    @StateObject private var settings: AppSettings
    @StateObject private var driveManager: DriveManager
    @StateObject private var ledgerManager: LedgerManager
    @StateObject private var backupEngine: BackupEngine

    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showDeleteConfirmation = false
    @State private var photoAccessMessage: String?
    @State private var deleteMessage: String?

    init() {
        // Everything is created once, here, and shared. The engine and the
        // settings screen both receive this SAME settings object.
        let settings = AppSettings()
        let drive = DriveManager()
        let ledger = LedgerManager(driveManager: drive)
        let engine = BackupEngine(driveManager: drive, ledgerManager: ledger, settings: settings)
        _settings = StateObject(wrappedValue: settings)
        _driveManager = StateObject(wrappedValue: drive)
        _ledgerManager = StateObject(wrappedValue: ledger)
        _backupEngine = StateObject(wrappedValue: engine)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        driveStatusCard
                        newItemsCard
                        actionButtons

                        if backupEngine.isRunning || backupEngine.lastResult != nil {
                            progressSection
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("PhotoOffload")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings)
            }
            .fileImporter(
                isPresented: $driveManager.isPickingFolder,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    driveManager.handlePickedFolder(url)
                }
            }
            .task {
                await prepareLibrary()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && !backupEngine.isRunning { driveManager.refresh() }
            }
            .alert("Delete from iPhone?", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) { }
                Button("Delete \(backupEngine.verifiedAssets.count) items", role: .destructive) {
                    deleteFromLibrary(backupEngine.verifiedAssets)
                }
            } message: {
                Text("This moves \(backupEngine.verifiedAssets.count) verified items to Recently Deleted, where they stay for 30 days.")
            }
        }
    }

    // MARK: - Cards

    private var driveStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("External Drive")
                .font(.headline)

            if let url = driveManager.status.folderURL {
                HStack {
                    Image(systemName: driveManager.status.isConnected
                          ? "externaldrive.connected.to.line.below"
                          : "externaldrive.badge.exclamationmark")
                        .foregroundStyle(driveManager.status.isConnected ? .green : .orange)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text(driveManager.status.isConnected
                             ? "Connected • \(driveManager.formatFreeSpace()) free"
                             : "Not reachable")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            } else {
                HStack {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .foregroundStyle(.orange)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not connected")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text("Choose a folder on your SSD")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            Button(driveManager.status.folderURL == nil ? "Choose SSD folder" : "Change folder") {
                driveManager.pickFolder()
            }
            .buttonStyle(.borderedProminent)
            .disabled(driveManager.isPickingFolder)

            if let error = driveManager.status.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }

    private var newItemsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New items to back up")
                .font(.headline)

            if let message = photoAccessMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if ledgerManager.isLoading || ledgerManager.isScanning {
                HStack {
                    ProgressView()
                    Text("Scanning library...")
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Text(ledgerManager.pendingCount.map { String($0) } ?? "—")
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Spacer()
                    if ledgerManager.pendingCount == 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                deleteMessage = nil
                backupEngine.startBackup()
            } label: {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                    Text(backupEngine.isRunning ? "Backing up..." : "Back up now")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(backupEngine.isRunning || !driveManager.status.isConnected)

            if backupEngine.isRunning {
                Button {
                    backupEngine.stopBackup()
                } label: {
                    HStack {
                        Image(systemName: "stop.circle.fill")
                        Text("Stop")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .foregroundStyle(.red)
            }

            if let error = backupEngine.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(backupEngine.isRunning ? "Backing up…" : "Backup finished")
                .font(.headline)

            ProgressView(value: backupEngine.progress) {
                HStack {
                    Text(backupEngine.currentFile)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(backupEngine.processedCount) / \(backupEngine.totalCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.blue)

            if let result = backupEngine.lastResult {
                HStack(spacing: 20) {
                    StatPill(label: "Copied", value: "\(result.copied)", color: .green)
                    StatPill(label: "Skipped", value: "\(result.skipped)", color: .gray)
                    StatPill(label: "Failed", value: "\(result.failed.count)", color: .red)
                }

                if !result.failed.isEmpty {
                    DisclosureGroup("Failed items (\(result.failed.count))") {
                        ForEach(result.failed) { item in
                            Text("\(item.name): \(item.reason)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }

                // Only items whose files were ALL copied and verified are ever offered.
                if settings.deleteAfterBackup && !backupEngine.verifiedAssets.isEmpty {
                    Button("Delete \(backupEngine.verifiedAssets.count) verified items from iPhone") {
                        showDeleteConfirmation = true
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.red)
                }
            }

            if let message = deleteMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }

    // MARK: - Actions

    private func prepareLibrary() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        switch status {
        case .authorized:
            photoAccessMessage = nil
        case .limited:
            photoAccessMessage = "Photos access is limited. Allow access to all photos in Settings so everything is backed up."
        default:
            photoAccessMessage = "Photos access is off. Turn it on in Settings > PhotoOffload > Photos."
        }

        await ledgerManager.loadAll()
        if status == .authorized || status == .limited {
            await ledgerManager.refreshPending()
        }
    }

    private func deleteFromLibrary(_ assets: [PHAsset]) {
        let count = assets.count
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }) { success, error in
            let reason = error?.localizedDescription
            Task { @MainActor in
                if success {
                    deleteMessage = "Deleted \(count) items. They stay in Recently Deleted for 30 days."
                    backupEngine.clearVerified()
                } else {
                    deleteMessage = "Nothing was deleted" + (reason.map { ": \($0)" } ?? ".")
                }
            }
        }
    }
}

struct StatPill: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
