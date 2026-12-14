import SwiftUI
import PhotosUI

struct ContentView: View {
    @StateObject private var driveManager = DriveManager()
    @StateObject private var ledgerManager: LedgerManager
    @StateObject private var backupEngine: BackupEngine
    @StateObject private var settings = AppSettings()
    @State private var showSettings = false
    @State private var showDeleteConfirmation = false
    @State private var itemsToDelete: [PHAsset] = []
    
    init() {
        let dm = DriveManager()
        let lm = LedgerManager(driveManager: dm)
        let be = BackupEngine(driveManager: dm, ledgerManager: lm, settings: settings)
        _driveManager = StateObject(wrappedValue: dm)
        _ledgerManager = StateObject(wrappedValue: lm)
        _backupEngine = StateObject(wrappedValue: be)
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
                SettingsView(settings: $settings)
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
            .onAppear {
                backupEngine.settings = settings
                Task { await ledgerManager.loadAll() }
            }
            .alert("Delete from iPhone?", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) { }
                Button("Delete \(itemsToDelete.count) items", role: .destructive) {
                    deleteFromLibrary(itemsToDelete)
                }
            } message: {
                Text("This will move \(itemsToDelete.count) verified items to Recently Deleted (30 days). This cannot be undone from this app.")
            }
        }
    }
    
    private var driveStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("External Drive")
                .font(.headline)
            
            if let url = driveManager.status.folderURL {
                HStack {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .foregroundStyle(.green)
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent)
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text("Connected • \(driveManager.formatFreeSpace()) free")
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
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
    
    private var newItemsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New items to back up")
                .font(.headline)
            
            if ledgerManager.isLoading {
                HStack {
                    ProgressView()
                    Text("Scanning library...")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            } else {
                let (count, size) = ledgerManager.getNewItemsCount(from: [])
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(count)")
                            .font(.system(size: 48, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    
                    if count == 0 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .padding()
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
    
    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                backupEngine.settings = settings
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
            .disabled(backupEngine.isRunning || driveManager.status.folderURL == nil)
            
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
        }
    }
    
    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if backupEngine.isRunning {
                Text("Backing up…")
                    .font(.headline)
            } else if let result = backupEngine.lastResult {
                Text("Backup complete")
                    .font(.headline)
            }
            
            if backupEngine.isRunning || backupEngine.lastResult != nil {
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
            }
            
            if let result = backupEngine.lastResult {
                HStack(spacing: 20) {
                    StatPill(label: "Copied", value: "\(result.copied)", color: .green)
                    StatPill(label: "Skipped", value: "\(result.skipped)", color: .gray)
                    StatPill(label: "Failed", value: "\(result.failed.count)", color: .red)
                }
                
                if !result.failed.isEmpty {
                    DisclosureGroup("Failed items (\(result.failed.count))") {
                        ForEach(result.failed, id: \.0.localIdentifier) { asset, error in
                            Text("\(asset.value(forKey: "filename") as? String ?? "Unknown"): \(error)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                
                if settings.deleteAfterBackup && result.copied > 0 && result.failed.isEmpty {
                    Button("Delete \(result.copied) items from iPhone") {
                        itemsToDelete = backupEngine.copiedAssetsForDeletion
                        showDeleteConfirmation = true
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.red)
                }
            }
        }
        .padding()
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }
    
    private func deleteFromLibrary(_ assets: [PHAsset]) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }) { success, error in
            if let error = error {
                print("Delete failed: \(error)")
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
