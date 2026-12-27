# LastOpened

A small macOS menu-bar app for one job: find a file by name, and tell copies of the same name apart by when each one was last opened and last modified.

**After you find a file, drag its result row straight into a browser dialog that accepts attachments. You do not need to open Finder first.** The drag carries one ordinary local file. It is not a promise that every site, every browser, or the network upload itself will succeed. Esc cancels the drag. Folders and applications are not dragged this way.

The interface is in Chinese. The public name is LastOpened. Version 0.2.3, build 203.

![Search results for Report.md. The three rows are demo files under /Users/me/Documents/LastOpened-demo. This picture is rendered from the same SwiftUI layout as the app, not a photograph of a running window.](docs/search.png)

## What it does

- A global shortcut (⇧⌥Space by default, changeable from the menu-bar menu) shows a search panel. Esc hides it. The app stays running with no Dock icon.
- Text without `/` matches the file name, and every other word has to appear somewhere in the full path.
- Text with `/` has to appear as one unbroken piece of the full path. `notes/Report` matches `.../LastOpened-demo/notes/Report.md`. It does not match a path that has another folder in between those two pieces.
- Search covers the home directory. Library, `node_modules`, `.git`, DerivedData, caches and logs are skipped by default. Turn that off from the menu.
- Application search also looks in `/Applications`, `/System/Applications`, and `~/Applications`. An absolute path can be typed directly. External disks and network volumes are still excluded.
- Up to 200 results. Applications come before files. Tighter matches come first, then the more recent of last opened and last modified.
- Copies of the same signed application can fold into one row. The row shows the version, and a disclosure lists the other copies. Type the app name and ` @` plus a version or build number to filter those copies. Opening an application launches the path on that row, not a different installation that Launch Services might substitute.
- A result row for one ordinary local file can be dragged out of the panel. The drag is copy-only. If the file changes, or the row is no longer the one that was pressed, the drag is refused.
- Inside a group of identical file names, one row is tagged 最近打开 (opened most recently) and one is tagged 最新修改 (modified most recently). Both tags can land on the same file. A name that appears only once gets no tag.
- Times are shown both relatively and absolutely, for example `打开 今天 13:04` and `修改 3月1日 12:00`. A file with no open record says 未打开过.

Keyboard: ↑↓ move, ↵ opens the selected file or application, ⌘↵ reveals it in Finder, ⌘C copies the full path. Opening a file goes through Launch Services, which is what updates the last-opened time. Opening an application launches that exact path.

## Why not Spotlight / Finder?

Checked on macOS 26.6.2 (build 25G83) with three demo files that share a name, `Report.md`, in `notes`, `drafts` and `archive/2024` under a folder called `LastOpened-demo`. Each file has a different modification date. Each one was opened with TextEdit, and `mdls` then showed a distinct `kMDItemLastUsedDate` for each.

Spotlight (⌘Space) does not answer this. The menu is an app launcher: typing a file name does not produce a file list, so there is no full path, no last-opened time, no sort by last opened, and no result count to raise. Choosing 显示全部 (Show All) hands the query to Finder.

The index itself can do the search. `mdfind -name Report.md` finds files by name, and `kMDItemLastUsedDate` is the last-opened time. A name query for `README.md` on this Mac returned 30,188 hits, so the index is not capped at a short list. `mdfind` prints paths and can count matches. It does not group copies of one name or mark which copy was opened last.

Finder search (⌘F) finds the same files and shows the full path in list view. A saved search is a smart folder with the same results. The list-view columns exposed for a search window are name, modification date, creation date, size, kind, label, version and comment. There is no last-opened column in that set. The View menu's 排序方式 (Arrange By) does include 上次打开日期, so Finder can order a folder by last opened, and `com.apple.finder` has a `dateLastOpened` column, but that column is off by default and is not one of the columns a search window shows. Adding it still would not tag, inside each same-name group, which copy was opened last and which was modified last.

So the system already finds the files, shows their paths, and can sort by last opened. What it does not do in one list is show the last-opened time on every row and mark the newest copy of a repeated name. That is the part LastOpened adds.

## Install

Requires macOS 14 or later and the Swift toolchain that comes with Xcode or the Command Line Tools. Built with Swift 6.3.

```bash
cd src
chmod +x build-app.sh
./build-app.sh
open "$HOME/Applications/LastOpened.app"
```

`./build-app.sh /tmp/LastOpened.app` writes the app somewhere else. `swift build -c release` only compiles it.

The build is ad-hoc signed, not signed with a Developer ID and not notarized. The first time you open it, macOS shows that it cannot verify the developer. Right-click the app, choose Open, and confirm. After that, a normal double-click works.

## Limits

- Last opened comes from Spotlight's `kMDItemLastUsedDate`. A file read from a terminal, opened inside an editor, or written by a script often has no open record, and the row then says 未打开过.
- Spotlight lags behind new and renamed files. When a query matches nothing, the app walks the home directory instead. That walk has no last-opened time.
- File search stays in the home directory, except when you type an absolute path. Application search also covers the standard application folders. External disks and network volumes are not included.
- The directory walk skips `node_modules`, `.git`, `Library` and similar folders even when the menu option is off. The menu option only changes the Spotlight results.
- Dragging a result does not cover folders, application bundles, or more than one file at a time. A site that accepts the drop can still fail later while uploading.

## Credit

The panel follows the search panel of Easy Finder 1.4.11 (closed source). The open-source app underneath it, [Filetor](https://github.com/davidpraznik/Filetor) (MIT), searches inside the current folder of a dual-pane manager. This app does not use Filetor's code. See [src/NOTICE](src/NOTICE).

## License

[MIT](LICENSE).
