# Wallpaper Manager

A small macOS menu bar app that works alongside the wallpaper shuffle in **System Settings ›
Wallpaper**. It finds out which picture macOS is showing on each of your screens, so you can:

- **Move to Trash**: get rid of a picture you don't like; that screen shows a new picture right away
- **Show in Finder**: jump to the file so you can rotate, edit, rename, or move it
- **Next Picture**: skip ahead without waiting for the timer
- **Put Back**: undo the last Move to Trash

There's nothing to set up in the app. Keep choosing folders and intervals in System Settings as
usual. With several displays, each shuffling its own folder, every screen gets its own section
in the menu:

```
Studio Display · Landscapes
  [preview] hills.jpg
  Move to Trash
  Show in Finder
  macOS changes it every 10 minutes
DELL U2723QE · City Nights
  [preview] tokyo.jpg
  Move to Trash
  Show in Finder
  macOS changes it every 5 minutes
─────────────
Next Picture on All Screens
Put Back “bridge.jpg”
─────────────
Open at Login
Quit Wallpaper Manager
```

Click the menu bar icon (left or right click) to open it. Click a preview to open the picture,
or hover over it to see the full path.

## How it works, and its limits

macOS has no official way for apps to ask which picture its shuffle is showing, so the app
relies on two undocumented details, both observed on macOS 26:

- **Folders:** System Settings stores each display's wallpaper in
  `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`. The app reads the
  folder and the shuffle interval for each display from there.
- **Current picture:** macOS's wallpaper process keeps the picture on screen open. The app checks
  which file in each screen's folder that process has open: every second, and four times a second
  while the menu is open or right after a picture changed (each check takes about 10 ms of CPU;
  checks pause while the displays sleep). macOS opens the new file the moment the picture starts
  changing, so the menu keeps up within about a second. After Next or Move to Trash, macOS needs
  one or two more seconds to load the new pictures. Each file is matched to the screen whose
  current folder contains it, so two screens never show the same file in the menu.

**Next Picture changes all screens at once.** It works by restarting macOS's wallpaper agent
(`killall WallpaperAgent`), which makes every screen pick a new picture from its folder and keeps
all your System Settings options. The screens may flash briefly. macOS offers no way to advance
just one screen without resetting that screen's shuffle settings.

**Move to Trash shows that screen's next picture within a couple of seconds, but your other
screens may change too, and every countdown starts over.** After moving the file to the Trash,
the app restarts macOS's wallpaper image extension (`WallpaperImageExtension`), the process that
runs each screen's shuffle and its countdown. macOS starts it again right away, and the screen
whose picture is gone loads a new one. In tests on macOS 26, the other screens usually got a new
picture as well. Either way, every screen's countdown starts over at that moment. Your System
Settings options stay as they are.

Tested on macOS 26: there's no way to advance one screen and leave the others' countdowns running.
macOS's own "skip to the next picture" request is only accepted from Apple's apps. Changing one
screen's folder through the official API resets that screen's interval to 30 minutes, and edits
to Index.plist only take effect when the wallpaper agent restarts, which changes every screen.

Because these details aren't documented, a future macOS update could change them.

## Troubleshooting

If a screen shows the wrong picture, or "Finding the current picture…" for a long time, run:

```bash
"/Applications/Wallpaper Manager.app/Contents/MacOS/WallpaperManager" --status
```

It prints each display's folder, the picture the app detects, the wallpaper settings entries it
found, and the picture files macOS has open. Include that output when you report a problem.

To see each change the app detects as it happens, with timestamps:

```bash
log stream --predicate 'subsystem == "io.github.d-jiao.WallpaperManager"'
```

## Requirements

- macOS 13 Ventura or later (tested on macOS 26)
- Xcode, or just the Xcode Command Line Tools (`xcode-select --install`)

## Install

```bash
git clone https://github.com/d-jiao/mac-wallpaper-manager.git
cd mac-wallpaper-manager
make install
```

This builds the app, copies it to `/Applications/Wallpaper Manager.app`, and starts it. Then
choose **Open at Login** in the menu so it starts with your Mac. Run `make install` again to
update after pulling changes.

## Notes

- **Trash is the normal macOS Trash.** Trashed pictures can be recovered with **Put Back** in
  the menu, or from the Trash in Finder, until you empty it.
- **Permissions:** if a wallpaper folder is in Desktop, Documents, Downloads, iCloud Drive, or on
  an external drive, macOS asks once whether Wallpaper Manager may access it. Because the app is
  signed locally (not with an Apple Developer ID), macOS may ask again after you rebuild it.
- Built-in wallpapers, Photos albums, and Aerials have no file to act on, so those screens only
  show "Not shuffling a folder".

## Uninstall

Turn off **Open at Login** first, then:

```bash
make uninstall
```

## Development

```bash
make test   # unit tests for reading the wallpaper settings and finding the current picture
make run    # build and run without installing
```

Project layout:

```
Sources/WallpaperCore/      Reads Index.plist, works out the current picture (pure Swift, unit tested)
Sources/WallpaperManager/   Menu bar app: menu, polling, Trash/Finder actions
Tests/WallpaperCoreTests/   Unit tests
Resources/Info.plist        App bundle metadata
scripts/build-app.sh        Builds the .app bundle
```

GitHub Actions builds the app and runs the tests on macOS for every push to `main`.
