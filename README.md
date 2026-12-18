# MikeView

**Find the files taking up space on your Mac or Windows PC.** MikeView turns a drive or folder into a color-coded map. Hover over a rectangle to see the file's full path and size. Click once to select it in Finder or File Explorer.

## Download MikeView 0.5

| Platform | Download | Requirements |
| --- | --- | --- |
| macOS | [MikeView-0.5-macOS.dmg](https://github.com/nesterenkomikhail/MikeView/releases/download/v0.5.0/MikeView-0.5-macOS.dmg) | macOS 12 or later, Apple silicon or Intel |
| Windows | [MikeView-0.5.exe](https://github.com/nesterenkomikhail/MikeView/releases/download/v0.5.0/MikeView-0.5.exe) | Windows 10 version 1703 or later, or Windows 11, x64 |

[Release notes](https://github.com/nesterenkomikhail/MikeView/releases/tag/v0.5.0) · [SHA-256 checksums](https://github.com/nesterenkomikhail/MikeView/releases/download/v0.5.0/SHA256SUMS.txt) · [Freeware license](LICENSE.txt)

MikeView is free to use at home and at work. Scans run locally. MikeView reads file metadata, leaves your files unchanged and sends no telemetry.

**Mac.** Open the disk image and drag MikeView into Applications. Launch it from Applications to scan your startup disk. This build has an ad hoc signature and has not been notarized by Apple. macOS may block the first launch. Review [Apple's guidance](https://support.apple.com/en-us/102445) before deciding whether to open it. You can also build from source. If you decline access to a folder, the scan continues and lists that folder in the skipped items report.

**Windows.** Run the portable executable. No installation is required. MikeView starts scanning `C:\` when you launch it.

## Exploring the map

Each rectangle represents a file. Its area reflects the file's logical size, and its color indicates the file type. Files in the same folder appear together. On macOS, each application bundle appears as one tile. Click it to select the application in Finder.

Press **Esc** to stop a scan. Choose **File → Open Folder** or drop a folder into the window to scan a different location. The interface is available in English and Russian under **View → Language**.

| Action | macOS | Windows |
| --- | --- | --- |
| Open a folder | ⌘O | Ctrl+O |
| Zoom in | Click a folder label or ⌘-click a file | Click a folder label |
| Go up one level | ⌘↑ or Delete | Backspace |
| Switch between Map and List | Tab | Tab |
| Select a file in Finder or File Explorer | Single-click on the map | Single-click on the map |
| Reveal a file in List view | Double-click or Return | Double-click or Enter |
| Copy a path | ⌘C | Ctrl+C |
| Refresh | ⌘R | F5 |
| Stop scanning | Esc | Esc |

### File colors

Choose **View → Highlight by Type** to focus on one category. For example, choose **Video** to see how much of a folder consists of video files.

| Color | File type | Examples |
| --- | --- | --- |
| Red | Video | MP4, MOV, MKV |
| Orange | Images | JPEG, PNG, RAW |
| Yellow | Audio | MP3, FLAC, WAV |
| Green | Documents | PDF, DOCX, XLSX |
| Emerald | Other | Files with unrecognized extensions |
| Cyan | Archives and disk images | ZIP, DMG, ISO |
| Blue | Applications | APP, EXE, MSI |
| Indigo | Libraries | DYLIB, DLL, LIB |
| Violet | Source code | C, Python, JavaScript |
| Gray | System and temporary files | Swap files, system logs, TMP |

### Reading the results

**Why does the total differ from drive properties?** MikeView adds up logical file sizes. Disk allocation, compression, sparse files and APFS clones can affect actual storage use. Each hard link counts separately. Zero-byte files appear in List view.

**What did the scan skip?** Open **File → Skipped** or click **Skipped** in **Drive Information**. The report lists full paths and reasons. You can filter by reason, copy a path or copy the filtered list. Skipped folders exclude their contents. The scanner avoids following symbolic links. On macOS it also skips separate volumes and the duplicate path to the startup disk's Data volume. Select an external volume directly to examine it.

## Building from source

### macOS

The [macOS sources](macOS) use Objective-C, AppKit and C. With Xcode Command Line Tools installed on a Mac, run the following command at the repository root.

```sh
bash macOS/build.sh
```

The script runs the core tests, builds both CPU architectures, signs the app locally, and creates and verifies `macOS/out/MikeView-0.5-macOS.dmg`. Add `--test` for the AppKit smoke test in a graphical session with Python 3 installed.

### Windows

[MikeView.c](MikeView.c) uses C and the Win32 API. It includes the icon and a MinGW-w64 build command. To cross-compile from x86-64 Linux, use GCC, GNU Binutils with the `i386pep` linker target, Python 3 and standard shell utilities.

```sh
sh build.sh
```

To reproduce the Windows 0.5 release build, use Debian GCC 14.2.0 and GNU Binutils 2.44 with the original build timestamp.

```sh
SOURCE_DATE_EPOCH=1797586622 sh build.sh
```

## License

MikeView is **freeware** for personal, educational and business use. The source is available for inspection and internal builds. See [LICENSE.txt](LICENSE.txt) for the full terms.
