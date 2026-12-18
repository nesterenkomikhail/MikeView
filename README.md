# MikeView

**Find the files taking up space on Linux, macOS or Windows.** MikeView turns a drive or folder into a color-coded map. Hover over a rectangle to see the file's full path and size. Click once to select it in your file manager.

## Download MikeView

| Platform | Download | Requirements |
| --- | --- | --- |
| Ubuntu / Linux · Intel and AMD · 1.1 | [Debian package](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/MikeView-1.1-linux-amd64.deb) · [Portable archive](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/MikeView-1.1-linux-amd64.tar.gz) | 64-bit x86 desktop, Ubuntu 22.04 or later |
| Ubuntu / Linux · ARM · 1.1 | [Debian package](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/MikeView-1.1-linux-arm64.deb) · [Portable archive](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/MikeView-1.1-linux-arm64.tar.gz) | 64-bit ARM desktop, Ubuntu 22.04 or later |
| macOS · **2.0 Beta 1** | [MikeView-2.0-beta.1-macOS.dmg](https://github.com/nesterenkomikhail/MikeView/releases/download/v2.0-beta.1/MikeView-2.0-beta.1-macOS.dmg) | macOS 12 or later, Apple silicon or Intel |
| Windows · 1.1 | [MikeView-1.1.exe](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/MikeView-1.1.exe) | Windows 10 version 1703 or later, or Windows 11, x64 |

[Mac release notes](https://github.com/nesterenkomikhail/MikeView/releases/tag/v2.0-beta.1) · [Mac SHA-256](https://github.com/nesterenkomikhail/MikeView/releases/download/v2.0-beta.1/SHA256SUMS.txt) · [Windows and Linux release notes](https://github.com/nesterenkomikhail/MikeView/releases/tag/v1.1) · [Windows and Linux SHA-256](https://github.com/nesterenkomikhail/MikeView/releases/download/v1.1/SHA256SUMS.txt) · [Freeware license](LICENSE.txt)

MikeView is free to use at home and at work. Scans run locally. MikeView reads file metadata, leaves your files unchanged and sends no telemetry.

### Ubuntu and Linux

Most Intel and AMD computers use **amd64**. Run `dpkg --print-architecture` if you are unsure. Open the downloaded `.deb` in your software installer or run this command in the download folder, replacing `amd64` with `arm64` for an ARM computer.

```sh
sudo apt install ./MikeView-1.1-linux-amd64.deb
```

Launch **MikeView** from the applications menu. The first scan starts at `/` and stays on that filesystem. If `/home` is a separate mount, choose **File → Home folder**. Open an external drive with **Ctrl+O**. Run MikeView as a regular user. Protected folders are listed under **File → Skipped**.

For portable use, extract the archive and run `./mikeview` inside the extracted folder. You can also specify a folder, for example `./mikeview "$HOME/Downloads"`. The portable build requires glibc 2.35 or later, Python 3.10 or later, PyGObject, pycairo and GTK 3. On Ubuntu, install them with `sudo apt install python3 python3-gi python3-cairo gir1.2-gtk-3.0`.

Clicking a tile asks a compatible file manager such as GNOME Files (Nautilus) or Thunar to select the file using `org.freedesktop.FileManager1.ShowItems`. The file is never executed. If the file manager declines the request, MikeView selects the item in its own list and offers to copy the path.

### macOS and Windows

**Mac.** [MikeView 2.0 Beta 1](macOS/README.md) replaces the 1.1 Mac download. Quit MikeView, open the disk image and drag MikeView into Applications. Replace the previous copy if prompted. Launch it from Applications to scan your startup disk. This build has an ad hoc signature and has not been notarized by Apple. macOS may block the first launch. Review [Apple's guidance](https://support.apple.com/en-us/102445) before deciding whether to open it. You can also build from source. If you decline access to a folder, the scan continues and lists that folder in the skipped items report.

**Windows.** Run the portable executable. No installation is required. MikeView starts scanning `C:\` when you launch it.

## Reading the header

**Used** and **Free** appear next to the drive letter or volume path. They show filesystem usage reported by the operating system for the whole volume. They stay the same as you zoom into a folder. Refresh the scan to update the figures. On Windows, **Files** counts the files in the current view, including subfolders.

## Exploring the map

Each rectangle represents a file. Its color indicates the file type. Area reflects allocated storage on macOS and logical file size on Windows and Linux. Files in the same folder appear together. On macOS, each application bundle appears as one tile. Click it to select the application in Finder.

Press **Esc** to stop a scan. Choose **File → Open Folder** or drop a folder into the window to scan a different location. MikeView starts in English. Choose **View → Language → Русский** for Russian or **Вид → Язык → English** to switch back. MikeView remembers your choice on this computer.

| Action | macOS | Windows and Linux |
| --- | --- | --- |
| Open a folder | ⌘O | Ctrl+O |
| Zoom in | Click a folder label or ⌘-click a file | Click a folder label |
| Go up one level | ⌘↑ or Delete | Backspace |
| Switch between Map and List | Tab | Tab |
| Select a file in the file manager | Single-click on the map | Single-click on the map |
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
| Blue | Applications | APP, EXE, DEB, RPM |
| Indigo | Libraries | DYLIB, DLL, SO |
| Violet | Source code | C, Python, JavaScript |
| Gray | System and temporary files | Swap files, system logs, TMP |

### Reading the results

**Why does the total differ from drive properties?** Windows and Linux add up logical file sizes and count hard links separately. The Mac map counts each group of hard links or recognized full APFS clones once. Partially shared blocks, snapshots and restricted folders can still cause differences. Zero-byte files appear in List view.

**What do the Mac columns mean?** Size is the length of the data fork, On disk is the allocated space and Counted is the contribution to the map. Hover to check the byte counts. MikeView removes deleted paths as macOS reports changes and skips the Trash. Press **⌘R** for new names or to recompute shared space.

**What did the scan skip?** Open **File → Skipped** or click **Skipped** in **Drive Information**. The report lists full paths and reasons. You can filter by reason, copy a path or copy the filtered list. Skipped folders exclude their contents. The scanner avoids following symbolic links. On macOS it also skips separate volumes and the duplicate path to the startup disk's Data volume. Select an external volume directly to examine it.

## Building from source

### Linux

The [Linux front end](linux) uses GTK 3 and Python. The Linux build uses the C scanner and renderer in [Core.c](macOS/Core.c). On an Ubuntu desktop, run the following from the repository root.

```sh
sudo apt install build-essential python3-gi python3-cairo gir1.2-gtk-3.0 desktop-file-utils xvfb xauth
bash linux/build.sh --test
```

The build produces a Debian package and portable archive in `linux/out/` for the current CPU. The [Linux workflow](.github/workflows/linux.yml) also runs a selection test against Nautilus in an isolated graphical session.

### macOS

The [Mac app](macOS/README.md) uses Swift and SwiftUI. With Xcode Command Line Tools installed on a Mac, run the following command at the repository root.

```sh
bash macOS/build.sh
```

The script runs the core tests, builds both CPU architectures, signs the app locally, and creates and verifies `macOS/out/MikeView-2.0-beta.1-macOS.dmg`. Add `--test` to check pointer targets and live removal from the SwiftUI map in a graphical session with Python 3 installed.

### Windows

[MikeView.c](MikeView.c) uses C and the Win32 API. It includes the icon and a MinGW-w64 build command. To cross-compile from x86-64 Linux, use GCC, GNU Binutils with the `i386pep` linker target, Python 3 and standard shell utilities.

```sh
sh build.sh
```

To reproduce the Windows 1.1 release build, use Debian GCC 14.2.0 and GNU Binutils 2.44 with the original build timestamp.

```sh
SOURCE_DATE_EPOCH=1797586622 sh build.sh
```

## License

MikeView is **freeware** for personal, educational and business use. The source is available for inspection and internal builds. See [LICENSE.txt](LICENSE.txt) for the full terms.
