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

## Set up free device sync

1. Install Syncthing on your Linux and Windows devices. On Android, use a maintained Syncthing-compatible client; the original Android wrapper is archived, and the community [Syncthing-Fork project](https://github.com/researchxxl/syncthing-android) is one current option.
2. Share the same folder between your devices in Syncthing. Syncthing requires each device to know about the others and the folder to be shared with them; see its [Getting Started guide](https://docs.syncthing.net/intro/getting-started.html).
3. Open FinTrack on each device, go to Settings, and choose that local shared folder.

FinTrack adds `FinTrack/events/` within the folder. Each device writes its own monthly append-only event files, which keeps simultaneous additions from overwriting one another. The app refreshes the selected month at launch, when returning to the foreground, every 30 seconds while open, and when you tap Refresh. Syncthing transfers files between its devices independently of FinTrack.

Transactions are also cached in the app's private storage so they remain available offline. Shared files are readable JSON lines; protect the folder using your device account and Syncthing settings. Syncthing is a sync mechanism, not a separate backup, so keep an independent backup if you need recovery from accidental edits or deletions.

## Features

- Fast expense and income entry with category, date, and optional note
- Cash and online payment methods with separate monthly net totals
- Edit and delete transactions
- Responsive transaction sheet with horizontal desktop columns and vertical mobile cards; rows are editable
- Monthly income, spending, net, and category summaries
- Monthly spending budgets synced through the shared event log
- Add custom expense categories; category lists sync through the shared event log
- Credit tracking for money lent and borrowed, including a person/source
- NPR formatting by default
- System, light, and dark appearance choices with translucent glass-style surfaces
- Custom accent color saved per device
- Compact phone navigation and an expanded desktop rail
- Local-first storage and optional folder-based sync
