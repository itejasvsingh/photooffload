# PhotoOffload

Minimal iOS app to back up all photos and videos from iPhone to an external USB-C SSD, with optional deletion from the phone after verified backup.

## Features

- **One main screen** — drive picker, new-items count, backup button with progress
- **Settings sheet** — "Delete after backup" (OFF by default) and "Include edited versions"
- **Date-based folders** — `d MMM` for current year (e.g., "1 Jan"), `d MMM yyyy` otherwise (e.g., "25 Dec 2023")
- **File numbering** — sequential per folder: `1 Jan - 001.jpg`, `1 Jan - 002.mov`, etc.
- **Live Photo support** — image and paired video share one number
- **Edited versions** — optional, saved with `_edited` suffix
- **Verified copy** — writes to temp → `.partial` → rename, size-verified, preserves dates
- **Ledger on device + SSD** — survives free-provisioning reinstalls (7-day expiry)
- **Delete after backup** — confirms exactly which verified items, moves to Recently Deleted (30 days)
- **NO networking, NO analytics, NO accounts, NO cloud**

## Requirements

- iPhone with USB-C (iPhone 15/16 series) or Lightning-to-USB-C adapter
- External SSD formatted APFS or exFAT
- Xcode 15+, iOS 17+ deployment target
- Free Apple Developer account (or paid)

## Build & Install (Free Apple ID — 7-day signing)

1. **Open in Xcode**
   ```bash
   open PhotoOffload.xcodeproj
   ```

2. **Add your Apple ID**
   - Xcode → Settings → Accounts → + → Apple ID
   - Select your team (Personal Team)

3. **Configure Signing**
   - Select `PhotoOffload` target → Signing & Capabilities
   - Team: your Personal Team
   - Bundle Identifier: change to something unique (e.g., `com.yourname.photooffload`)

4. **Enable Capabilities** (auto-added via entitlements):
   - User-selected file read/write
   - Photos Library access

5. **Connect iPhone** via USB-C
   - Trust the computer on iPhone
   - Enable **Developer Mode**: Settings → Privacy & Security → Developer Mode → On (restart iPhone)

6. **Build & Run** (⌘R)
   - Xcode installs the app (valid 7 days)

7. **Re-sign every 7 days**
   - Open project in Xcode → Product → Run (or ⌘R) with iPhone connected
   - Or: `xcodebuild -project PhotoOffload.xcodeproj -scheme PhotoOffload -destination 'id=YOUR_DEVICE_ID'`

## Usage

1. **Launch app** → Grant Photos permission (Read/Write)
2. **Choose SSD folder** → "Choose SSD folder" → pick a folder on your external drive
3. **Verify** → Shows "New items: N (X GB)" — items not yet in ledger
4. **Back up now** → Progress shows file X of N, overall bar, current filename
5. **Result** → Copied / Skipped / Failed with reasons
6. **Optional Delete** → If enabled in Settings, confirms count → moves to Recently Deleted (30 days)

## How It Works

### Detecting New Items
- Fetches all photos/videos via PhotoKit, sorted by creationDate
- Key = `originalFilename|creationDateMs|fileSize`
- Checks ledger (local + merged from SSD hidden file `.photooffload_ledger.json`)

### Copy Process (Sequential)
1. `PHAssetResourceManager` writes original to temp file (allows iCloud download)
2. Copy temp → SSD as `.partial`
3. Verify byte-for-byte size match
4. Rename `.partial` → final filename
5. Preserve `creationDate` & `modificationDate`
6. Write ledger entry locally + on SSD

### Folder & File Naming
```
<folder per capture date in local time>
  1 Jan/
    1 Jan - 001.jpg
    1 Jan - 002.mov          (Live Photo video)
    1 Jan - 003_edited.jpg   (if edited versions enabled)
    1 Jan - 004.jpg
  2 Jan/
    2 Jan - 001.jpg
```
- Year omitted for current year
- Numbering continues from highest existing in folder
- Live Photo image + video share same number

### Delete Flow
- Only if "Delete after backup" = ON in Settings
- After successful run with 0 failures
- Lists exact count of VERIFIED items
- Calls `PHAssetChangeRequest.deleteAssets` (iOS shows its own confirmation)
- Items stay in Recently Deleted for 30 days

## Testing

```bash
xcodebuild test -project PhotoOffload.xcodeproj -scheme PhotoOffload -destination 'platform=iOS Simulator,name=iPhone 15'
```

Tests cover:
- Folder naming (current year vs previous year)
- File numbering (sequential, empty folder)
- Ledger key format
- Live Photo paired numbering
- Edited version suffix

## Privacy

- **No network requests** — entirely local
- **No analytics** — no tracking, no crash reporting
- **No accounts** — no login, no cloud sync
- **Photos access** — only to read assets and optionally delete
- **Drive access** — only the user-selected folder (security-scoped bookmark)

## License

MIT — use freely.