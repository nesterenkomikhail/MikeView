# MikeView

MikeView is a portable disk space analyzer for Windows. It draws a map of your files so you can spot a large video, an old backup, or a folder full of small files at a glance. Hover over a rectangle to see the full path and size. Click once to open the containing folder in File Explorer with the file selected.

**[Download MikeView 0.5 for Windows x64](https://github.com/nesterenkomikhail-pixel/MikeView/releases/download/v0.5/MikeView-0.5.exe)** · [Release notes](https://github.com/nesterenkomikhail-pixel/MikeView/releases/tag/v0.5)

## Getting started

Run `MikeView-0.5.exe` on Windows 10 version 1703 or later, or Windows 11. No installation is required. MikeView scans locally, leaves your files unchanged, and sends no telemetry.

MikeView starts scanning `C:\` when you launch it. To scan a different drive or folder, press **Esc** to stop the current scan, then press **Ctrl+O** or drag a folder into the window.

Choose **View → Language → English** to switch the interface to English. If the menus appear in Russian, open the second menu and select **English** from its last submenu.

## Exploring the map

Each rectangle represents a file. Its area reflects the file's logical size, and its color indicates the file type. Files in the same folder appear together.

| Action | Control |
| --- | --- |
| Zoom in on a folder | Click its label |
| Go up one level | Backspace |
| Switch between Map and List | Tab |
| Select a file in File Explorer | Single-click it on the map, or double-click it in the list |
| Copy the selected path | Ctrl+C |
| Refresh the scan | F5 |
| Stop scanning | Esc |
| Show keyboard shortcuts | F1 |

Choose **View → Highlight by type** to focus on one category. For example, choose **Video** to see how much of a folder consists of video files.

| Color | File type | Examples |
| --- | --- | --- |
| Red | Video | MP4, MOV, MKV |
| Orange | Images | JPEG, PNG, RAW |
| Yellow | Audio | MP3, FLAC, WAV |
| Green | Documents | PDF, DOCX, XLSX |
| Emerald | Other | Files with unrecognized extensions |
| Cyan | Archives and disk images | ZIP, 7Z, ISO |
| Blue | Applications | EXE, MSI, MSIX |
| Indigo | Libraries | DLL, OCX, LIB |
| Violet | Source code | C, Python, JavaScript |
| Gray | System and temporary files | `pagefile.sys`, `hiberfil.sys`, TMP |

## Understanding the results

**Why does the total differ from Windows drive properties?** MikeView adds up logical file sizes. Disk allocation, compression, and sparse files can change how many bytes a file occupies on disk. Each hard link counts separately. Zero-byte files appear in List view.

**What did the scan skip?** Open **File → Skipped** or click **Skipped** in **Drive information**. The report lists full paths and reasons. You can filter by reason, copy a path, or copy the filtered list. MikeView skips inaccessible entries and reparse points, including symbolic links and junctions. If a folder is skipped, its contents are excluded from the scan.

## Building from source

MikeView is written in C using the Win32 API. [MikeView.c](MikeView.c) includes the icon resources and a MinGW-w64 build command.

To cross-compile on x86-64 Linux, use GCC, GNU Binutils with the `i386pep` linker target, Python 3, and standard shell utilities. Run the following command from the repository root.

```sh
sh build.sh
```

The script writes `MikeView-0.5.exe` and prints its SHA-256 checksum. To reproduce the 0.5 release build, use Debian GCC 14.2.0 and GNU Binutils 2.44 with the original build timestamp.

```sh
SOURCE_DATE_EPOCH=1797586622 sh build.sh
```

SHA-256 for the [0.5 release](https://github.com/nesterenkomikhail-pixel/MikeView/releases/tag/v0.5)

```text
7676317eb4c702888efc0d7a38b37ed74bf0ec1235bb64f26c370cc7db713301
```
