# SannDrive

![SannDrive desktop and mobile application](docs/images/sanndrive-banner.png)

A personal cloud drive **powered by the Telegram API** — store your files in your own Telegram cloud (Saved Messages): up to **2 GB per file** (4 GB with Telegram Premium), with no storage cap, no third-party server, and a clean Drive-style UI instead of a chat.

> ⚠️ **Alpha / work in progress.** SannDrive is an independent app and is **not affiliated with Telegram**. Your files live in *your own* Telegram account; it is **not a backup service** — if your Telegram account is lost, the files go with it. Telegram may place accounts using unofficial clients under extra review, so use a reasonable pace (SannDrive throttles for you — see [Ban-safety](#ban-safety)).

## Download

Every push to `main` publishes a rolling **[`latest`](https://github.com/TheGuyDangerous/SannDrive/releases/tag/latest)** prerelease with fresh binaries:

- **Windows** — `SannDrive-Setup.exe` (installer) or `SannDrive-windows-x64.zip` (portable)
- **Android** — per-ABI debug APKs (`app-arm64-v8a-debug.apk` for most phones)

## What works today

- **Sign in with your Telegram account inside the app** — phone number, the login code Telegram sends (in Telegram, by SMS or by call), your two-step password if you have one, and a login email when Telegram asks for it. Like any third-party Telegram app built on TDLib; nothing to register yourself. The session stays signed in across restarts, and the TDLib database is encrypted with a key kept in the system keychain.
- **A drive on your Saved Messages** — only Saved Messages are read, never your other chats. Folders, tags, rename, move, delete, search (names, tags, notes; `#tag` for one tag), upload (files or whole folders) and download with progress; changes made from another device show up live.
- **Two designs from one codebase**: a phone layout and a desktop file-manager layout.
- **Upload queue** with real progress, **ban-safety throttling**, and automatic `FLOOD_WAIT` back-off.
- **TDLib is bundled and loads natively** (Windows DLLs ship next to the exe; Android `.so` per ABI).

### Telegram app credentials

Every Telegram app identifies itself with an `api_id`/`api_hash` registered once by its developer. SannDrive's builds get them at build time from the `TG_API_ID`/`TG_API_HASH` repository secrets (`--dart-define`), so users never need their own. A build compiled without them says so on launch. Developers can still use their own pair under **Settings → Advanced → App credentials**.

## How it works

Files are sent to your **Saved Messages** as documents. Their caption describes them, so any device can rebuild the drive from Telegram alone:

```text
Anything you wrote yourself stays on top.
#sanndrive Tax statement 2026.pdf
📁 Documents/Taxes
#tax #y2026
```

`#sanndrive <name>` is the display name (renaming edits it), `📁 <path>` the folder and the hashtags the tags — still searchable and tappable in Telegram. Photos, videos and other files you save to Saved Messages from Telegram itself appear too, in the root. Telegram gives every account free cloud storage with **2 GB/file** (4 GB with Premium) and no total cap. A local SQLite index mirrors it for fast browsing and is resynced on sign-in. Deleting a file deletes its message from Saved Messages on every device.

## Ban-safety

Telegram rate-limits how fast a client can send. SannDrive keeps you safe by design:

- Uploads run **strictly one at a time** with a minimum gap between them — no spamming.
- `FLOOD_WAIT` responses **pause the queue and auto-resume** after the cooldown, with a clear "Telegram asked us to slow down — this keeps your account safe" banner.
- **Settings → Storage** explains the limits and why they exist.

## Architecture

One Flutter codebase, UI split by form factor over a shared logic layer:

```
lib/
  main.dart              # desktop init (sqflite ffi, window), runApp
  app.dart               # routes by setup + auth + platform (mobile vs desktop)
  theme/                 # Freelexity (mobile) + TelDrive (desktop) Material 3 themes
  shared/                # no UI — used by both form factors
    core/                # env, form-factor, formatting
    models/              # DriveItem, UploadTask
    services/telegram/   # TdTransport (tdjson via dart:ffi), TdlibClient, credentials, keys
    services/drive/      # the caption format (name, folder, tags)
    services/upload/     # serial, throttled, FLOOD_WAIT-aware upload queue
    services/download/   # downloads with progress
    services/index/      # SQLite drive index
    controllers/         # Riverpod state (auth, setup, drive)
  ui/mobile/             # Freelexity-styled phone screens
  ui/desktop/            # TelDrive-styled desktop file manager
  ui/common/             # shared widgets (brand mark, error/flood banners)
```

- **State:** Riverpod · **Index:** SQLite · **Telegram:** TDLib (`tdjson`) via `dart:ffi` in a background isolate.
- `TdlibClient` talks to TDLib through `TdTransport`; tests run it over a scripted fake TDLib (`test/support/fake_tdlib.dart`), so CI needs neither the network nor the native library.
- **Mobile** follows the [Freelexity](https://github.com/TheGuyDangerous/Freelexity) look; **desktop** follows [TelDrive](https://github.com/tgdrive/teldrive-ui)'s Material 3 file manager.

## Build

```bash
flutter pub get
flutter run --dart-define=TG_API_ID=<id> --dart-define=TG_API_HASH=<hash>
flutter build windows --release     # desktop (bundles the TDLib DLLs next to the exe)
flutter build apk --split-per-abi   # Android (packages libtdjson.so per ABI)
```

The prebuilt TDLib native libraries are committed under `windows/tdlib/` and `android/app/src/main/jniLibs/`; CI can also fetch them on demand. Pass the same two `--dart-define`s to `flutter build`; without them the build runs but can't sign in.

## CI

`.github/workflows/build.yml` runs `flutter analyze`, builds Android + Windows, and publishes the rolling `latest` prerelease with the installer, zip, and APKs on every push to `main`.
