import SwiftUI

struct LedgerHistoryView: View {
    @ObservedObject var ledgerManager: LedgerManager
    @Environment(\ .dismiss) private var dismiss
    @State private var searchText = ""
    @State private var showingClearAlert = false

    private var filteredEntries: [LedgerEntry] {
        if searchText.isEmpty {
            return ledgerManager.entries
        }
        return ledgerManager.entries.filter { entry in
            entry.originalFilename.localizedCaseInsensitiveContains(searchText) ||
            (entry.relativePath ?? "").localizedCaseInsensitiveContains(searchText)
        }
    }

    private var totalSize: Int64 {
        filteredEntries.reduce(0) { $0 + $1.fileSize }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search by filename or path", text: $searchText)
                        .textInputAutocapitalization(.never)
                }
                .padding(12)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.top, 12)

                // Summary
                HStack {
                    Label("\(filteredEntries.count) items", systemImage: "doc.on.doc.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Label(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file),
                          systemImage: "externaldrive.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Divider()

                // List
                if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "No Backup History" : "No Matches",
                        systemImage: searchText.isEmpty ? "doc.on.doc.fill" : "magnifyingglass",
                        description: Text(searchText.isEmpty
                            ? "Items you back up will appear here with date, size, and path."
                            : "Try a different search term.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(filteredEntries) { entry in
                            LedgerEntryRow(entry: entry)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Backup History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        showingClearAlert = true
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            .alert("Clear Local History?", isPresented: $showingClearAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Clear", role: .destructive) {
                    clearLocalHistory()
                }
            } message: {
                Text("This removes the local ledger cache only. The ledger on the SSD is unaffected and will be reloaded next time the drive is connected.")
            }
        }
    }

    private func clearLocalHistory() {
        // Clear local ledger file
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let localURL = base.appendingPathComponent("ledger.jsonl")
        try? FileManager.default.removeItem(at: localURL)
        ledgerManager.clearEntries()
    }
}

private struct LedgerEntryRow: View {
    let entry: LedgerEntry

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useGB, .useMB, .useKB]
        f.countStyle = .file
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.originalFilename)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(Self.dateFormatter.string(from: entry.backedUpAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if let relPath = entry.relativePath, !relPath.isEmpty {
                    Label(relPath, systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(Self.sizeFormatter.string(fromByteCount: entry.fileSize))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
