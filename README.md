# FinTrack

A small, offline-first personal finance tracker for Linux, Windows, and Android. FinTrack keeps transactions on your device and can share them through a folder managed by Syncthing. There is no hosted account or paid sync service.

## Build

Requires Flutter 3.35 or newer.

```sh
flutter pub get
flutter run -d linux
flutter build linux --release
```

On Windows, use `flutter run -d windows` or `flutter build windows --release`. For Android, connect a device or start an emulator, then use `flutter run` or `flutter build apk --release`.

The Android wrapper is in `android/`; the Windows and Linux runners are in their respective platform folders.

## Download builds from GitHub

The `.github/workflows/build-and-release.yml` workflow builds Android, Linux, and Windows packages on pushes to `main`, pull requests to `main`, and manual runs. Each workflow run exposes downloadable build artifacts for 30 days.

To publish permanent downloads, push a version tag, for example:

```sh
git tag v1.0.1
git push origin v1.0.1
```

After the three builds succeed, GitHub creates a Release with the Android APK, Linux `.tar.gz`, and Windows `.zip` attached. On Linux, extract the archive and run `bundle/fintrack`; on Windows, extract the zip and run `fintrack.exe`; on Android, install the APK.

### Android release signing

Android only allows an APK to update an installed app when the package name and signing certificate match. FinTrack's package name is `com.example.fintrack`; keep it and the upload keystore stable for every release. The Android tag workflow requires a production keystore and fails before building if any signing secret is missing. Builds from branches and pull requests use the debug key and are for testing.

Create an upload keystore locally, somewhere outside this repository:

```sh
keytool -genkeypair -v -storetype JKS -keystore fintrack-upload-key.jks -keyalg RSA -keysize 2048 -validity 10000 -alias fintrack-upload
```

In the GitHub repository, open **Settings → Secrets and variables → Actions** and add these repository secrets:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded contents of `fintrack-upload-key.jks` (Linux: `base64 -w 0 fintrack-upload-key.jks`) |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password chosen in `keytool` |
| `ANDROID_KEY_ALIAS` | `fintrack-upload` (or the alias you chose) |
| `ANDROID_KEY_PASSWORD` | Password for that key |

Keep the keystore and passwords backed up securely. Never commit the keystore; Android's gitignore excludes `.jks` and `.keystore` files. After configuring the secrets, pushing a `v*` tag creates an APK signed with this key, using the tag for its app version and an increasing GitHub run number for Android's update version. Branch builds remain installable for testing but cannot update a production-signed install.

Previously published APKs from this workflow used Android's debug key. A production-signed APK cannot update one of those installations because its certificate differs; those users must uninstall the old debug build once before installing the first production-signed release. Future releases signed with the same keystore can update normally.

## Set up free device sync

1. Install Syncthing on your Linux and Windows devices. On Android, use a maintained Syncthing-compatible client; the original Android wrapper is archived, and the community [Syncthing-Fork project](https://github.com/researchxxl/syncthing-android) is one current option.
2. Share the same folder between your devices in Syncthing. Syncthing requires each device to know about the others and the folder to be shared with them; see its [Getting Started guide](https://docs.syncthing.net/intro/getting-started.html).
3. Open FinTrack on each device, go to Settings, and choose that local shared folder.

FinTrack adds `FinTrack/events/` within the folder. Each device writes its own monthly append-only event files, which keeps simultaneous additions from overwriting one another. The app refreshes the selected month at launch, when returning to the foreground, every 30 seconds while open, and when you tap Refresh. Syncthing transfers files between its devices independently of FinTrack.

Transactions are also cached in the app's private storage so they remain available offline. Shared files are readable JSON lines; protect the folder using your device account and Syncthing settings. Syncthing is a sync mechanism, not a separate backup, so keep an independent backup if you need recovery from accidental edits or deletions.

## Features

- Fast expense and income entry with category, date, and optional note
- Filter transaction lists by category and payment mode; apply the same filters to credit records
- Cash and online payment methods with separate monthly net totals
- Edit and delete transactions
- Responsive transaction sheet with horizontal desktop columns and vertical mobile cards; rows are editable
- Export the selected month or full year to a UTF-8 CSV file
- Select sheet rows with checkboxes for bulk deletion or single-row editing; tapping the rest of a row edits it
- Monthly income, spending, net, and category summaries
- Daily income, expense, net expense, starting balance, and ending balance with a per-month opening balance
- Monthly spending budgets synced through the shared event log
- Add custom expense categories; category lists sync through the shared event log
- Credit tracking for money lent and borrowed, including a person/source
- NPR formatting by default
- System, light, and dark appearance choices with translucent glass-style surfaces
- Custom accent color saved per device
- Compact phone navigation and an expanded desktop rail
- Local-first storage and optional folder-based sync
