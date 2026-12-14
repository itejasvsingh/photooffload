import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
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
                            Text("After a run you can delete the verified items. They move to Recently Deleted for 30 days. Only items whose files were all copied and size-checked are offered.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if settings.includeEditedVersions {
                            Text("Edited versions are saved with an '_edited' suffix.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Text("Free Apple ID signing expires after 7 days. Re-run the app from Xcode to continue using it.")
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
