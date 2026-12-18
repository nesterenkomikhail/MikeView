# MikeView 2.0 beta 1 for macOS

This branch builds the Swift and SwiftUI edition for macOS 12 or later on Apple silicon and Intel. The stable Windows and Linux downloads remain at [1.1](https://github.com/nesterenkomikhail/MikeView/releases/tag/v1.1). On a Mac, run `bash macOS/build.sh --test` from the repository root with Xcode command line tools and Python 3 installed. The build verifies the universal executable and the disk image in `macOS/out`. Its ad hoc signature has no Apple notarization. Gatekeeper may block the first launch.

## Checking disk usage

MikeView opens the startup disk. Choose **File → Open Folder** (⌘O) or drop a folder onto the window for a smaller scan. Switch languages in **View → Language** or use the EN / RU menu in the header. MikeView remembers this setting.

The drive header uses the capacity and free space reported by macOS, with Used calculated as capacity minus free. It stays at volume scope when you zoom. The file map uses allocated storage. Hover to check the full path and byte counts. Click once to select the file in Finder. Click a folder label or ⌘-click a tile to zoom in. Press Delete to go up, Tab to switch views and Esc to stop a scan.

| List column | Meaning |
| --- | --- |
| Size | Length of the file's data fork. This can exceed the physical disk capacity for a sparse image. |
| On disk | Storage allocated to the file, including its forks. |
| Counted | Contribution to the map after deduplication. Additional hard links or recognized full APFS clones can have zero contribution. |

Folders aggregate the entries counted in the scan. Finder may account for extra forks, shared space, purgeable data or permissions differently. Partially shared APFS blocks cannot be attributed exactly with these attributes. Snapshots and system metadata can occupy disk space outside the map. A tile does not predict how much space deleting that file would reclaim.

The scanner reads metadata in batches through Darwin's getattrlistbulk and uses descriptor-relative stat calls when needed. It skips symbolic links, duplicate directory identities, other volumes, dataless cloud items, Trash and selected system history folders. Click **Skipped** for the paths and reasons. The app reads local metadata without opening the contents of scanned files.

## Changes during a scan

MikeView subscribes to file events before scanning. It rechecks affected entries and removes obsolete paths from the map and list. Hover and Finder actions verify the path and file identity again. New names and newly created files enter the map on **Refresh** (⌘R). Refresh after moving or removing a member of a shared group to reassign its allocation. On a volume without a live event stream, the drive information panel indicates manual refresh.

## Build and regression tests

The app is built from Swift sources only. Core.c, Core.h and Tests.c remain inputs to the Linux build. The former Objective-C client is unused by this build.

The test suite checks logical and allocated sizes against lstat, duplicate names, Unicode, sparse files, hard links, APFS clones when supported, Trash, symlinks, live deletions, name reuse, Retina hit testing and a large directory. The optional graphical test launches the built SwiftUI app on temporary files. It does not scan the build machine's startup disk.
