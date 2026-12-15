# PhotoOffload

Minimal iOS app to back up all photos and videos from iPhone to an external USB-C SSD, with optional deletion from the phone after verified backup.

## Features

- **One main screen** — drive picker, new-items count, backup button with progress
- **Settings sheet** — "Delete after backup" (OFF by default), "Include edited versions", and "Thorough verification (checksum, slower)"
- **Date-based folders** — `YYYY/MonthName` (e.g., `2026/December/`)
- **File numbering** — `DDMMM` prefix with sequential numbers: `01DEC.heic`, `01DEC_02.mov`, `01DEC_edited.heic`, etc.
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
- Key = `originalFilename|creationDateMs|fileSize` (3-part key prevents collisions)
- Checks ledger (local + merged from SSD hidden file `.photooffload_ledger.jsonl`)

### Copy Process (Sequential)
1. `PHAssetResourceManager` writes original to temp file (allows iCloud download)
2. Copy temp → SSD as `.partial`
3. Verify byte-for-byte size match
4. Rename `.partial` → final filename
5. Preserve `creationDate` & `modificationDate`
6. Write ledger entry locally + on SSD

### Folder & File Naming
```
<drive root>/
  2026/
    December/
      01DEC.heic
      01DEC_02.mov          (Live Photo video)
      01DEC_edited.heic     (if edited versions enabled)
      01DEC_03.jpg
    January/
      01JAN.heic
  2025/
    December/
      01DEC.heic
```
- Two-level folders: `YYYY/MonthName/` (e.g., `2026/December/`)
- Filename format: `DDMMM` prefix with zero-padded sequence number for 2nd+ items on same day
  - 1st item: `01DEC.heic` (no number suffix)
  - 2nd item: `01DEC_02.mov`
  - 3rd item: `01DEC_03.jpg`
  - Edited versions: `01DEC_edited.heic` (or `01DEC_02_edited.heic` for 2nd+ item)
- Live Photo image + paired video share the same `DDMMM[_NN]` stem
- Numbering continues from highest existing in folder

### Delete Flow
- Only if "Delete after backup" = ON in Settings
- After successful run with 0 failures
- Lists exact count of VERIFIED items
- Calls `PHAssetChangeRequest.deleteAssets` (iOS shows its own confirmation)
- Items stay in Recently Deleted for 30 days

## Testing

```bash
xcodebuild test -project PhotoOffload.xcodeproj -scheme PhotoOffload -destination 'platform=iOS Simulator,name=iPhone 16'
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