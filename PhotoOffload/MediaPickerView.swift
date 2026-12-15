import SwiftUI
import Photos

enum MediaFilter: String, CaseIterable, Identifiable {
    case notUploaded = "Not Uploaded"
    case all = "All"
    case uploaded = "Uploaded"
    case photos = "Photos"
    case videos = "Videos"

    var id: String { rawValue }
}

struct MediaPickerView: View {
    @ObservedObject var ledgerManager: LedgerManager
    let isDriveConnected: Bool
    let onUploadSelected: ([PHAsset]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedFilter: MediaFilter = .notUploaded
    @State private var selectedIDs: Set<String> = []

    private var columns: [GridItem] {
        let isIPad = UIDevice.current.userInterfaceIdiom == .pad
        let isLandscape = horizontalSizeClass == .regular
        let minWidth: CGFloat = isIPad ? 120 : 100
        let count = isIPad && isLandscape ? 6 : (isIPad ? 4 : 3)
        return Array(repeating: GridItem(.flexible(minimum: minWidth), spacing: 3), count: count)
    }

    private var filteredAssets: [PHAsset] {
        ledgerManager.allAssets.filter { asset in
            let uploaded = ledgerManager.isAssetUploaded(asset)
            switch selectedFilter {
            case .all:
                return true
            case .notUploaded:
                return !uploaded
            case .uploaded:
                return uploaded
            case .photos:
                return asset.mediaType == .image
            case .videos:
                return asset.mediaType == .video
            }
        }
    }

    private var selectedAssets: [PHAsset] {
        ledgerManager.allAssets.filter { selectedIDs.contains($0.localIdentifier) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                    .padding(.vertical, 8)
                    .background(.bar)

                Divider()

                if filteredAssets.isEmpty {
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: selectedFilter == .notUploaded ? "checkmark.circle.fill" : "photo.on.rectangle.angled",
                        description: Text(emptyDescription)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(filteredAssets, id: \.localIdentifier) { asset in
                                let isUploaded = ledgerManager.isAssetUploaded(asset)
                                let isSelected = selectedIDs.contains(asset.localIdentifier)

                                AssetThumbnailCell(
                                    asset: asset,
                                    isUploaded: isUploaded,
                                    isSelected: isSelected
                                )
                                .onTapGesture {
                                    toggleSelection(asset.localIdentifier)
                                }
                            }
                        }
                        .padding(3)
                    }
                }

                bottomBar
            }
            .navigationTitle("Select Photos & Videos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            selectAllPending()
                        } label: {
                            Label("Select All Not Uploaded", systemImage: "checkmark.circle")
                        }

                        Button {
                            selectAllVisible()
                        } label: {
                            Label("Select All in Current Filter", systemImage: "checklist")
                        }

                        if !selectedIDs.isEmpty {
                            Button(role: .destructive) {
                                selectedIDs.removeAll()
                            } label: {
                                Label("Clear Selection", systemImage: "xmark.circle")
                            }
                        }
                    } label: {
                        Text("Select")
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    // MARK: - Subviews

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MediaFilter.allCases) { filter in
                    let active = selectedFilter == filter
                    Button {
                        selectedFilter = filter
                    } label: {
                        Text(filterLabel(for: filter))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(
                                active ? Color.blue : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(selectedIDs.count) selected")
                        .font(.subheadline.weight(.semibold))
                    Text(isDriveConnected ? "Ready to upload to SSD" : "Connect SSD to upload")
                        .font(.caption2)
                        .foregroundStyle(isDriveConnected ? Color.secondary : Color.orange)
                }

                Spacer()

                Button {
                    let chosen = selectedAssets
                    dismiss()
                    onUploadSelected(chosen)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("Upload Selected")
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty || !isDriveConnected)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - Helpers

    private func filterLabel(for filter: MediaFilter) -> String {
        switch filter {
        case .notUploaded:
            return "Not Uploaded (\(ledgerManager.pendingCount ?? 0))"
        case .uploaded:
            return "Uploaded (\(ledgerManager.uploadedCount))"
        case .all:
            return "All (\(ledgerManager.totalLibraryCount))"
        case .photos:
            return "Photos"
        case .videos:
            return "Videos"
        }
    }

    private var emptyTitle: String {
        switch selectedFilter {
        case .notUploaded: return "All Caught Up"
        case .uploaded: return "Nothing Uploaded Yet"
        case .photos: return "No Photos Found"
        case .videos: return "No Videos Found"
        case .all: return "Library is Empty"
        }
    }

    private var emptyDescription: String {
        switch selectedFilter {
        case .notUploaded:
            return "Every photo and video in your library is already backed up to the connected drive."
        case .uploaded:
            return "Uploaded items will appear here with a green checkmark."
        default:
            return "No matching items were found in your photo library."
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func selectAllPending() {
        for asset in ledgerManager.pendingAssets {
            selectedIDs.insert(asset.localIdentifier)
        }
    }

    private func selectAllVisible() {
        for asset in filteredAssets {
            selectedIDs.insert(asset.localIdentifier)
        }
    }
}

// MARK: - Thumbnail Cell

private struct AssetThumbnailCell: View {
    let asset: PHAsset
    let isUploaded: Bool
    let isSelected: Bool

    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.width)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: geo.size.width, height: geo.size.width)
                }

                // Selection dim overlay
                if isSelected {
                    Color.blue.opacity(0.28)
                }

                // Top-left: Uploaded status badge
                VStack {
                    HStack {
                        if isUploaded {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white, .green)
                                .shadow(radius: 2)
                        }
                        Spacer()
                        // Top-right: Selection checkbox
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.85), isSelected ? .blue : .black.opacity(0.35))
                            .shadow(radius: 2)
                    }
                    .padding(6)

                    Spacer()

                    // Bottom bar: Video duration or Live Photo badge
                    HStack {
                        if asset.mediaSubtypes.contains(.photoLive) {
                            Image(systemName: "livephoto")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(radius: 2)
                        }
                        Spacer()
                        if asset.mediaType == .video {
                            Text(formatDuration(asset.duration))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                    }
                    .padding(5)
                }
            }
            .overlay(
                Rectangle()
                    .strokeBorder(isSelected ? Color.blue : Color.clear, lineWidth: 3)
            )
            .task(id: asset.localIdentifier) {
                await loadThumbnail(size: geo.size.width * UIScreen.main.scale)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func loadThumbnail(size: CGFloat) async {
        let targetSize = CGSize(width: max(size, 150), height: max(size, 150))
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        let manager = PHImageManager.default()

        // Use a Sendable box to hold the request ID so it can be captured by both the callback
        // and the cancellation handler
        final class RequestIDBox: @unchecked Sendable {
            var id: PHImageRequestID = PHInvalidImageRequestID
        }
        let box = RequestIDBox()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            box.id = manager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { result, info in
                if let result {
                    Task { @MainActor in
                        self.image = result
                    }
                }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded {
                    continuation.resume()
                }
            }
        }

        await withTaskCancellationHandler {
            // The continuation above keeps this task alive until the image is delivered
            // (or the task is cancelled). The sleep is just to yield briefly.
            try? await Task.sleep(nanoseconds: 1)
        } onCancel: {
            manager.cancelImageRequest(box.id)
        }
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = Int(duration.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
