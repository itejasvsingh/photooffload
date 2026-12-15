import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $settings.deleteAfterBackup) {
                        Label {
                            Text("Delete from iPhone after backup")
                        } icon: {
                            Image(systemName: "trash.fill")
                                .foregroundStyle(.red)
                        }
                    }
                    .tint(.blue)

                    Toggle(isOn: $settings.includeEditedVersions) {
                        Label {
                            Text("Include edited versions")
                        } icon: {
                            Image(systemName: "wand.and.stars")
                                .foregroundStyle(.purple)
                        }
                    }
                    .tint(.blue)

                    Toggle(isOn: $settings.thoroughVerification) {
                        Label {
                            Text("Thorough verification (checksum, slower)")
                        } icon: {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .tint(.blue)
                } header: {
                    Text("Backup Options")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if settings.deleteAfterBackup {
                            Text("After any backup (Auto Sync or manual selection), you can delete the verified items. They move to Recently Deleted for 30 days. Only items whose files were all copied and verified are offered.")
                        }
                        if settings.includeEditedVersions {
                            Text("Edited versions are saved with an '_edited' suffix.")
                        }
                        if settings.thoroughVerification {
                            Text("Computes CRC32 checksum of each file after copying to the SSD and verifies it matches the source. Slower but detects silent data corruption.")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Section {
                    Label {
                        Text("Free Apple ID signing expires after 7 days. Re-run the app from Xcode to continue using it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.blue)
                    }
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
