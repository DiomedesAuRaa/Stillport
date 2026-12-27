# Stillport

Stillport is a native macOS app for importing original photos and videos from USB cameras and memory cards. It checks what's already in your destination, copies only the files you choose, and verifies each completed copy.

## Install

1. Download the ZIP from [Releases](https://github.com/DiomedesAuRaa/Stillport/releases/latest).
2. Unzip it and move `Stillport.app` to Applications.
3. Open Stillport and allow access to removable volumes if macOS asks.

Requires macOS 14 or later. The ZIP contains a self-contained app for Apple Silicon and Intel. macOS supplies its runtime libraries. You can run it without Python, FFmpeg, Homebrew, or developer tools. The app is ad hoc signed and distributed without Apple notarization. If macOS blocks the first launch, follow Apple's instructions for allowing a specific trusted app in Privacy & Security. [Apple Support](https://support.apple.com/en-us/102445)

## Import

1. Connect a USB camera, insert a card, or choose a source folder.
2. Choose a destination. You can use a local folder, external drive, or mounted network share. **Preserve folders** keeps the source layout and includes sidecars.
3. Review **Missing here**, **Needs verification**, and **Conflicts** in the sidebar. Search or filter to narrow the current results.
4. Choose **Import New Files** or select individual files to import. Bulk actions apply to the current results. Use **Verify Matches** to compare existing copies.

Stillport remembers each recognized USB camera's last destination and scans it when the camera reconnects. To have macOS open Stillport on connection, select the connected camera in Image Capture and choose Stillport under **Connecting this camera opens**. [Image Capture User Guide](https://support.apple.com/guide/image-capture/welcome/mac)

## Organize by month or trip

Choose **Set Up Import Folders** on the welcome screen or open **Month or Trip → Folder Settings** after loading a source. The default root is Desktop, so October 2026 looks for existing folders such as `Desktop/2026/october`. Choose an archive root or a specific year, pick a month naming style, and optionally set a separate starting folder for trips.

Use a suggested month to review and import those files only. For mixed dates, choose each month in turn. The app uses embedded capture dates where available and source creation dates otherwise. Files without either date can be imported by choosing a folder manually. **Choose Trip Folder** opens the folder picker for an entire trip across dates.

Sort in the toolbar by filename, capture or creation date, modification date, file size, or type. Use **Canon**, **GoPro**, or **Other / Unknown** to filter. For files from a card or folder, identification uses available photo metadata and recognizable names.

GoPro LRV previews and recognizable GoPro THM sidecars are hidden by default. Use the hidden previews link or the destination menu to include them. Original video and audio files stay visible. [GoPro Labs documentation](https://github.com/gopro/labs/blob/master/docs/control/extensions/README.md)

## What verification means

| Status | Meaning |
| --- | --- |
| Missing here | No file exists at the planned destination. |
| Needs verification | The destination has a file with the same name and size. |
| Verified duplicate | The source and destination matched in a SHA-256 comparison. |
| Verified earlier | A previous comparison matched and the saved file identifiers and timestamps still match. Use **Verify Again** to reread the bytes. |
| Imported | Stillport copied the file and verified the written bytes. |
| Conflict | The file contents, size, type, or planned destination conflict. |

Stillport copies originals in bounded chunks. It verifies temporary output before publishing it and uses an exclusive rename to protect existing files. Import operations read camera media. Imports and source removal require separate explicit actions. After an interruption, retry the unfinished file from the beginning.

Previously verified results rely on metadata to detect changes. If you want a fresh byte comparison, choose **Verify Again** or **Recheck Saved Matches**. The app stores verification records and known copy paths locally in a database capped at 4 MiB. It also keeps destination preferences and an import log on the Mac. The log can contain filenames and paths. Redact these before sharing diagnostics. Stillport runs offline.

## Find verified copies and remove originals

Choose **Imported Anywhere** to see files with a verified copy Stillport can still find. Right-click a file to reveal a saved copy in Finder. Stillport looks up its local records and validates their file metadata. It does not search the entire Mac. Older verification records gain a location when you rescan their destination or verify them again. Copies moved by another app need a new verification.

Select files and choose **Review Source Removal** to see the exact originals and saved paths. When you confirm, Stillport rereads the original and the saved copy, checks that both match the stored SHA-256, and stops at the first failure. Supported USB cameras delete their originals permanently. Supported mounted removable media use the Mac’s Trash. Arbitrary source folders cannot be deleted through Stillport. Camera deletion depends on the camera and has not been validated on physical hardware.

## Compatibility

The Canon EOS R6 Mark III was tested over USB with JPEG, CR3 RAW, and a 4K MP4. The app recognizes Canon HEIF, CRM RAW video, MP4 proxies, and XML sidecars. USB support and thumbnails depend on the camera and macOS. For very large recordings or cameras with limited USB support, use a mounted card. See [hardware notes](HARDWARE.md) for the tested paths and limitations.

## Build and test

Install Xcode or Apple's Command Line Tools, then run:

```sh
./test.sh
./package.sh
open dist/Stillport.app
```

The build uses Swift and macOS frameworks with no third-party runtime dependencies. Use `./test.sh --large` to exercise a transfer over 4 GiB. It needs about 4.3 GB of free temporary space.

To build and archive both architectures, run `./package.sh --release`. The app, ZIP, and SHA-256 checksum are written to `dist/`. Verify a downloaded ZIP alongside its checksum with `shasum -a 256 -c Stillport-<version>-macOS-universal.zip.sha256`, replacing `<version>` with the release version.

## Automated releases

GitHub Actions tests and packages every push to `main`, then publishes a universal ZIP and its SHA-256 checksum under a build-numbered tag such as `v0.4.1-build.12`. Pull requests run the same build and tests. Publishing uses the repository's GitHub Actions token.

Licensed under the [MIT License](LICENSE).
