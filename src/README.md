# Source

Swift and SwiftUI menu-bar app, version 0.2.3 (build 203). Search goes through Spotlight (`NSMetadataQuery`), with a directory walk when Spotlight returns nothing. Application copies are grouped from the bundle on disk. A result row for one ordinary local file can be dragged out as a copy. The global shortcut is registered with Carbon's `RegisterEventHotKey` and can be changed from the menu-bar menu. Filetor's search only filters the current folder and is not used here; see [NOTICE](NOTICE).

## Build

Requires macOS 14 and the Swift toolchain from Xcode. Verified with Swift 6.3.

```bash
cd src
chmod +x build-app.sh
./build-app.sh
```

With no argument the app is written to `~/Applications/LastOpened.app`. Pass another path to write it elsewhere: `./build-app.sh /tmp/LastOpened.app`.

Compile only: `swift build -c release`.

## Run

```bash
open "$HOME/Applications/LastOpened.app"
```

A magnifying glass appears in the menu bar. The default shortcut is ⇧⌥Space. ⌘Space is Spotlight, and ⌥⌘Space, ⌃Space and ⌃⌥Space are often already taken, so those are not the default. Click the menu-bar icon to change the shortcut.

The build is ad-hoc signed. On first launch, right-click the app and choose Open.
