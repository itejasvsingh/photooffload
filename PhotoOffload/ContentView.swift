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
    @State private var showMediaPicker = false
    @State private var showDeleteConfirmation = false
    @State private var showResumeAlert = false
    @State private var showHistory = false
    @State private var photoAccessMessage: String?
    @State private var deleteMessage: String?

    init() {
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
                AppBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        driveStatusCard
                        syncStatusCard
                        actionButtons

                        if backupEngine.isRunning || backupEngine.lastResult != nil {
                            progressSection
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 700 : .infinity)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("PhotoOffload")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .background(.fill.tertiary, in: Circle())
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { showHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .background(.fill.tertiary, in: Circle())
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings)
            }
            .sheet(isPresented: $showHistory) {
                LedgerHistoryView(ledgerManager: ledgerManager)
            }
            .sheet(isPresented: $showMediaPicker) {
                MediaPickerView(
                    ledgerManager: ledgerManager,
                    isDriveConnected: driveManager.status.isConnected
                ) { selectedAssets in
                    deleteMessage = nil
                    backupEngine.startManualBackup(assets: selectedAssets)
                }
            }
            .fileImporter(
                isPresented: $driveManager.isPickingFolder,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    driveManager.handlePickedFolder(url)
                    Task { await ledgerManager.syncAndRefresh() }
                }
            }
            .task {
                await prepareLibrary()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && !backupEngine.isRunning {
                    driveManager.refresh()
                    Task { await ledgerManager.syncAndRefresh() }
                    // Check for resumable backup after drive is connected
                    if backupEngine.resumableBackup != nil {
                        showResumeAlert = true
                    }
                }
            }
            .animation(.spring(duration: 0.35), value: backupEngine.isRunning)
            .animation(.spring(duration: 0.35), value: backupEngine.lastResult != nil)
            .alert("Delete from iPhone?", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) { }
                Button("Delete \(backupEngine.verifiedAssets.count) items", role: .destructive) {
                    deleteFromLibrary(backupEngine.verifiedAssets)
                }
            } message: {
                Text("This moves \(backupEngine.verifiedAssets.count) verified items to Recently Deleted, where they stay for 30 days.")
            }
            .alert("Resume Interrupted Backup?", isPresented: $showResumeAlert) {
                Button("Discard", role: .destructive) {
                    backupEngine.discardResumableBackup()
                }
                Button("Resume") {
                    backupEngine.resumeInterruptedBackup()
                }
            } message: {
                if let state = backupEngine.resumableBackup {
                    let remaining = state.totalCount - state.nextIndex
                    Text("A previous backup was interrupted. \(remaining) items remaining. Resume where it left off?")
                } else {
                    Text("A previous backup was interrupted. Resume where it left off?")
                }
            }
        }
    }

    // MARK: - Cards

    private var driveStatusCard: some View {
        Card {
            HStack(spacing: 14) {
                IconBadge(
                    systemName: driveManager.status.folderURL == nil
                        ? "externaldrive.badge.questionmark"
                        : (driveManager.status.isConnected
                           ? "externaldrive.fill.badge.checkmark"
                           : "externaldrive.badge.exclamationmark"),
                    tint: driveManager.status.folderURL == nil
                        ? .gray
                        : (driveManager.status.isConnected ? .green : .orange)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(driveManager.status.folderURL?.lastPathComponent ?? "No drive selected")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if driveManager.status.folderURL != nil {
                        HStack(spacing: 5) {
                            StatusDot(on: driveManager.status.isConnected)
                            Text(driveManager.status.isConnected
                                 ? "\(driveManager.formatFreeSpace()) free"
                                 : "Not reachable")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Choose a folder on your SSD")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let error = driveManager.status.errorMessage {
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }
                }

                Spacer(minLength: 0)

                Button {
                    driveManager.pickFolder()
                } label: {
                    Text(driveManager.status.folderURL == nil ? "Choose" : "Change")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.blue)
                .disabled(driveManager.isPickingFolder)
            }
        }
    }

    private var syncStatusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    IconBadge(
                        systemName: ledgerManager.pendingCount == 0 ? "checkmark.circle.fill" : "photo.stack.fill",
                        tint: ledgerManager.pendingCount == 0 ? .green : .blue
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("New to upload")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if ledgerManager.isLoading || ledgerManager.isScanning {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Checking drive & library…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 2)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(ledgerManager.pendingCount.map { "\($0)" } ?? "—")
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                    .contentTransition(.numericText())

                                if let pending = ledgerManager.pendingCount, pending > 0 {
                                    Text("(\(ledgerManager.pendingPhotosCount) photos, \(ledgerManager.pendingVideosCount) videos)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Spacer(minLength: 0)

                    Button {
                        Task { await ledgerManager.syncAndRefresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(ledgerManager.isLoading || ledgerManager.isScanning || backupEngine.isRunning)
                }

                Divider()

                HStack {
                    Label("\(ledgerManager.uploadedCount) already on drive", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Spacer()
                    Text("Format: YYYY / Month / DDMMM")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let message = photoAccessMessage {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            // Option 1: Auto-Sync (uploads all new photos & videos automatically)
            Button {
                deleteMessage = nil
                backupEngine.startAutoBackup()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                    Text(autoBackupButtonTitle)
                        .font(.system(size: 17, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .foregroundStyle(.white)
            .background(
                LinearGradient(
                    colors: (backupEngine.isRunning || !driveManager.status.isConnected || (ledgerManager.pendingCount ?? 0) == 0)
                        ? [Color.gray.opacity(0.5), Color.gray.opacity(0.45)]
                        : [Color.blue, Color.blue.opacity(0.78)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .shadow(color: .blue.opacity(driveManager.status.isConnected && !backupEngine.isRunning && (ledgerManager.pendingCount ?? 0) > 0 ? 0.25 : 0), radius: 12, y: 6)
            .disabled(backupEngine.isRunning || !driveManager.status.isConnected || (ledgerManager.pendingCount ?? 0) == 0)

            // Option 2: Browse & Select manually inside the app
            Button {
                showMediaPicker = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Browse & Select Photos / Videos")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
            }
            .foregroundStyle(.blue)
            .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .disabled(backupEngine.isRunning || ledgerManager.allAssets.isEmpty)

            if backupEngine.isRunning {
                // Pause/Resume button
                Button {
                    if backupEngine.isPaused {
                        backupEngine.resumeBackup()
                    } else {
                        backupEngine.pauseBackup()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: backupEngine.isPaused ? "play.fill" : "pause.fill")
                        Text(backupEngine.isPaused ? "Resume" : "Pause")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .foregroundStyle(.orange)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // Stop button
                Button {
                    backupEngine.stopBackup()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill")
                        Text("Stop")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .foregroundStyle(.red)
                .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if let error = backupEngine.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        }
    }

    private var autoBackupButtonTitle: String {
        if backupEngine.isRunning {
            return "Backing up…"
        }
        if let count = ledgerManager.pendingCount {
            if count == 0 {
                return "Everything is backed up"
            }
            return "Auto Sync \(count) New Item\(count == 1 ? "" : "s")"
        }
        return "Auto Sync All New"
    }

    private var progressSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(backupEngine.isRunning ? "Backing up" : "Backup finished")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if backupEngine.isRunning {
                        HStack(spacing: 8) {
                            Text("\(backupEngine.processedCount) / \(backupEngine.totalCount)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.2f%%", backupEngine.progress * 100))
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                    }
                }

                if backupEngine.isRunning {
                    VStack(alignment: .leading, spacing: 6) {
                        // Overall progress
                        HStack(spacing: 8) {
                            ProgressBar(value: backupEngine.progress)
                            Text(String(format: "%.2f%%", backupEngine.progress * 100))
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                                .frame(width: 64, alignment: .trailing)
                        }
                        // Current file progress (always visible during transfer)
                        HStack(spacing: 8) {
                            ProgressBar(value: backupEngine.currentFileProgress)
                            Text(String(format: "%.2f%%", backupEngine.currentFileProgress * 100))
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .foregroundStyle(.blue)
                                .contentTransition(.numericText())
                                .frame(width: 64, alignment: .trailing)
                        }
                        Text(backupEngine.currentFile)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let result = backupEngine.lastResult {
                    HStack(spacing: 10) {
                        StatPill(label: "Copied", value: "\(result.copied)", systemName: "checkmark.circle.fill", color: .green)
                        StatPill(label: "Skipped", value: "\(result.skipped)", systemName: "arrow.uturn.forward.circle.fill", color: .gray)
                        StatPill(label: "Failed", value: "\(result.failed.count)", systemName: "xmark.circle.fill", color: .red)
                    }

                    if !result.failed.isEmpty {
                        let conflicts = result.failed.filter { item in
                            item.reason.contains("already exists on drive") || item.reason.contains("already exists")
                        }
                        let otherFailures = result.failed.filter { item in
                            !conflicts.contains(where: { $0.id == item.id })
                        }

                        if !conflicts.isEmpty {
                            DisclosureGroup("Name conflicts (\(conflicts.count))") {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(conflicts) { item in
                                        Label(item.reason, systemImage: "arrow.triangle.2.circlepath")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .padding(.top, 4)
                            }
                            .font(.caption.weight(.semibold))
                            .tint(.orange)
                        }

                        if !otherFailures.isEmpty {
                            DisclosureGroup("Failed items (\(otherFailures.count))") {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(otherFailures) { item in
                                        Text("\(item.name): \(item.reason)")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                }
                                .padding(.top, 4)
                            }
                            .font(.caption.weight(.semibold))
                            .tint(.primary)
                        }
                    }

                    if settings.deleteAfterBackup && !backupEngine.verifiedAssets.isEmpty {
                        Button {
                            showDeleteConfirmation = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash.fill")
                                Text("Delete \(backupEngine.verifiedAssets.count) verified items from iPhone")
                            }
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .foregroundStyle(.red)
                        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                if let message = deleteMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
                    await ledgerManager.refreshPending()
                } else {
                    deleteMessage = "Nothing was deleted" + (reason.map { ": \($0)" } ?? ".")
                }
            }
        }
    }
}

// MARK: - Shared UI pieces

private struct AppBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(.systemGroupedBackground),
                Color.blue.opacity(0.05)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
    }
}

private struct IconBadge: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 42, height: 42)
            .background(tint.opacity(0.14), in: Circle())
    }
}

private struct StatusDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .fill(on ? Color.green : Color.orange)
            .frame(width: 6, height: 6)
    }
}

private struct ProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(
                        LinearGradient(colors: [.blue, .blue.opacity(0.7)],
                                       startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: max(6, geo.size.width * CGFloat(min(max(value, 0), 1))))
                    .animation(.easeInOut(duration: 0.25), value: value)
            }
        }
        .frame(height: 8)
    }
}

struct StatPill: View {
    let label: String
    let value: String
    var systemName: String? = nil
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            if let systemName {
                Image(systemName: systemName)
                    .font(.caption)
                    .foregroundStyle(color)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
