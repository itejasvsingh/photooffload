import SwiftUI

struct SettingsView: View {
    @Binding var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Delete from iPhone after backup", isOn: $settings.deleteAfterBackup)
                    Toggle("Include edited versions", isOn: $settings.includeEditedVersions)
                } header: {
                    Text("Backup Options")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if settings.deleteAfterBackup {
                            Text("Items will be moved to Recently Deleted where they stay for 30 days. Only verified items are deleted.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if settings.includeEditedVersions {
                            Text("Edited versions will be saved with '_edited' suffix.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                
                Section {
                    Text("Free Apple Developer signing expires after 7 days. Re-sign in Xcode to continue using the app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}