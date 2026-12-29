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

The `.github/workflows/build-and-release.yml` workflow builds Android and Linux packages on pushes to `main`, pull requests to `main`, and manual runs. Each workflow run exposes downloadable build artifacts for 30 days. Windows builds remain available locally using the commands above.

To publish permanent downloads, push a version tag, for example:

```sh
git tag v1.0.1
git push origin v1.0.1
```

After both builds succeed, GitHub creates a Release with the Android APK and Linux `.tar.gz` attached. On Linux, extract the archive and run `bundle/fintrack`; on Android, install the APK.

### Install FinTrack on Linux

The release also includes an installer script. On a Linux desktop, run:

```sh
curl -fsSL https://github.com/Nascent-Global/FinTrack/releases/latest/download/FinTrack-install-linux.sh | bash
```

The script downloads the latest Linux release, installs it under `~/.local/opt/fintrack`, and creates `fintrack.desktop` in `${XDG_DATA_HOME:-~/.local/share}/applications` with the FinTrack icon. FinTrack will appear in the desktop's application menu. It installs for the current user and does not need administrator privileges. If your system does not have `curl`, download `FinTrack-install-linux.sh` from the GitHub Release and run it with `bash`.

FinTrack's Linux build uses GTK 3. If the installer reports missing runtime libraries, install the corresponding GTK/runtime packages through your distribution's package manager, then launch FinTrack from the menu.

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

Syncthing transfers files directly between your devices when possible, with no FinTrack account or hosting subscription. You need to install and connect Syncthing separately from FinTrack on every device.

### 1. Install Syncthing

- **Linux:** Install Syncthing from your distribution or the [official downloads page](https://syncthing.net/downloads/), then start it and open its web interface.
- **Windows:** Download Syncthing from the [official downloads page](https://syncthing.net/downloads/), start it, and open the web interface.
- **Android:** Install [Syncthing-Fork from F-Droid](https://f-droid.org/packages/com.github.catfriend1.syncthingfork/) or its [GitHub releases](https://github.com/researchxxl/syncthing-android/releases). The original Syncthing Android app is discontinued.

### 2. Connect your devices and share a folder

1. Start Syncthing on each device. In Syncthing, add the other devices using their device IDs or QR codes, then accept the connection prompts. Each device must approve the pairing. Follow the official [Getting Started guide](https://docs.syncthing.net/intro/getting-started.html) if the device-pairing screens differ in your client.
2. Create a folder for FinTrack data on one device, for example `FinTrack Sync`. In that folder's **Sharing** settings, select every paired device you want to sync with and save.
3. Accept the shared-folder prompt on each other device and choose a local destination. Keep the folder shared and set to **Send & Receive** on every device where you will use FinTrack. The local paths can differ; Syncthing connects the folder contents across devices.
4. Wait until Syncthing reports the folder is up to date on each device.

### 3. Select the folder in FinTrack

On each device, open FinTrack **Settings → Free device sync → Choose Syncthing folder**. Select the local root of the Syncthing folder you just shared (for example, `FinTrack Sync`). Do not select a `FinTrack` or `events` subfolder; FinTrack creates and manages those inside the selected folder. On Android, grant FinTrack access to the folder in the system folder picker.

To verify setup, add a test expense on one device, wait for Syncthing to finish, then open FinTrack on another device and use **Refresh shared folder** from Settings if the expense has not appeared. FinTrack also refreshes at launch, when returning to the foreground, and every 30 seconds while open.

FinTrack stores data under `FinTrack/events/` within the shared folder. Each device writes to its own monthly append-only event files, which helps preserve simultaneous additions. Keep the same shared folder selected in FinTrack on every device.

Transactions are also cached in the app's private storage, so they remain available offline if Syncthing is temporarily stopped. Shared files are readable JSON lines; protect the folder with your device account and Syncthing sharing settings. Syncthing synchronizes changes but is not a separate backup, so keep an independent backup if you need recovery from accidental edits or deletions.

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
- Current and best streaks for consecutive days with at least one expense, plus a seven-day check-in view
- Optional daily expense reminder (8:00 PM by default) with a user-selected time; Android can notify while closed, while desktop reminders run when FinTrack is open
- Monthly spending budgets synced through the shared event log
- Add custom expense categories; category lists sync through the shared event log
- Credit tracking for money lent and borrowed, including a person/source
- NPR formatting by default
- System, light, and dark appearance choices with translucent glass-style surfaces
- Custom accent color saved per device
- Compact phone navigation and an expanded desktop rail
- Local-first storage and optional folder-based sync
