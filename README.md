<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Decanter logo: a wine decanter on a wine-red tile">
</p>

<h1 align="center">Decanter</h1>

<p align="center">
  Run Windows programs and games on your Mac, each in its own “bottle”.<br>
  Free and open source, built on <a href="https://www.winehq.org">Wine</a>.
</p>

<p align="center">
  <img src="assets/screenshots/tools.png" width="820" alt="A Games bottle in Decanter, showing Windows tools and one-click installs for the Rockstar Games Launcher and Steam">
</p>

## What it is

Decanter is a native Mac app (Swift and SwiftUI) that manages Wine for you. You create a bottle, which is a private Windows environment in a folder, and run Windows installers and programs inside it. Nothing in one bottle can break another.

For games it downloads a separate gaming engine: a Wine build with [DXMT](https://github.com/3Shain/dxmt), which translates Direct3D 10 and 11 to Apple's Metal. Plain Wine cannot draw modern games on a Mac; this is the part that makes them run.

## Features

- **Bottles.** Create, rename and delete bottles, each with its own Windows version (Windows 7 to 11).
- **Run anything.** Open `.exe`, `.msi`, `.bat` and `.lnk` files, or drag them onto the window. Installed programs appear from the bottle's Start Menu and can be pinned.
- **Gaming engine.** One click downloads it. Every part is checked against a pinned SHA-256 before it is unpacked.
- **Graphics choice.** Pick DXMT, DXVK or Wine's own Direct3D per bottle, or per program.
- **Graphics test.** A built-in Direct3D 11 test draws a picture, reads the pixels back, and tells you which layer really answered.
- **Game launchers.** Install the Rockstar Games Launcher or Steam with the settings they are known to need.
- **Launch options.** Extra arguments and a different graphics layer for a single program.
- **Windows tools.** Wine Configuration, Registry Editor, Task Manager, Control Panel and a command prompt for each bottle.
- **Live log.** See what Wine and your programs print while they run.
- **Command line.** Everything important also works without the window, for scripts and checks.

<p align="center">
  <img src="assets/screenshots/settings.png" width="820" alt="Bottle settings in Decanter, with the graphics layer set to DXMT and a Test Graphics button">
</p>

## What works today

Measured on an Apple M4 Mac running macOS 27. Nothing here is promised beyond what was actually tried.

| Area | Status |
| --- | --- |
| Bottles, running programs, Windows tools | Works. The self-test creates a bottle, runs programs in it and removes it. |
| Gaming engine download and install | Works. Checksums verified, about 420 MB. |
| Direct3D 11 through DXMT | Works in the built-in test: correct pixels, and Windows sees the Mac's real graphics chip. |
| Rockstar Games Launcher | Installs into a Games bottle. Sign-in and games have not been confirmed yet. |
| Grand Theft Auto V | Not confirmed here yet. Others report the Legacy edition's story mode running on this engine family. |
| Steam | The recipe is written but has not been run yet. |
| DXVK | Included, but it fails the built-in drawing test. Keep it as a fallback for a launcher window that stays black. |

What will not work, on this or any Wine-based app:

- Games whose anti-cheat needs a Windows kernel driver, such as GTA Online, Valorant and Fortnite.
- Direct3D 12-only games. Apple's D3DMetal can run some of them, but its licence does not allow other apps to ship it, so Decanter leaves it out.

## Get started

You need:

- An Apple Silicon Mac. The app targets macOS 14 and later; it has been built and tested on macOS 27 only.
- Rosetta 2 (`softwareupdate --install-rosetta`), because Windows programs and this Wine are Intel code
- Xcode, to build the app. It was built with Xcode 27.2 (Swift 6.4). Apple's command line tools on their own are not enough; if `./build.sh` fails on SwiftUI macros, run `sudo xcode-select -s /Applications/Xcode.app`.

Build and open it:

```sh
git clone https://github.com/JayanshJ/decanter.git
cd decanter/app
./build.sh
open build/Decanter.app
```

Then, for games:

1. Choose **Download Gaming Engine** on the first screen, or in Settings.
2. Create a bottle and pick **Use it for: Games**.
3. Open the bottle's **Tools** tab and install a launcher, or press **Run Program…** and pick a Windows installer.

The build is signed for your own Mac only. If you copy the app to another Mac, macOS will ask you to approve it there.

### Everyday bottles

A bottle made for “Everyday programs” uses an ordinary Wine instead of the gaming engine. Decanter does not download one. Give it any Wine folder for macOS that contains `bin/wine` and `bin/wineserver`, in one of these ways:

- choose the folder in Decanter's Settings
- set the `DECANTER_WINE_ROOT` environment variable
- put it at `runtime/wine` next to the `app` folder

Games bottles do not need this.

## How it works

```
Windows game ──► Direct3D 10/11 ──► DXMT ──► Metal ──► your Mac's graphics chip
     │
     └────────► Windows system calls ──► Wine ──► macOS
```

Wine provides the Windows system itself. DXMT replaces Direct3D with a version that speaks Metal. The gaming engine is made of four downloads:

| Part | What it is | Licence |
| --- | --- | --- |
| Wine 11 | Built by the [Highball](https://github.com/gauthierpiarrette/highball) project from the Wine source that CodeWeavers publish for CrossOver 26.3 | LGPL-2.1 or later |
| DXMT | Direct3D 10/11 to Metal, by [3Shain](https://github.com/3Shain/dxmt), with Highball's changes | MIT |
| MoltenVK | Vulkan on Metal, by the Khronos Group, built by Highball | Apache-2.0 |
| Libraries | The [Sikarugir](https://github.com/Sikarugir-App) project's library pack (GStreamer, DXVK and others) | Mixed open-source licences |

These are community builds, not signed by a company. Decanter pins the exact files by SHA-256 and refuses to install anything that does not match. Apple's D3DMetal, which the library pack also carries, is deleted during install, and the install fails if any of it is left.

## Command line

The app's own program also runs without the window:

```sh
cd app
BIN=build/Decanter.app/Contents/MacOS/Decanter

$BIN --check                    # which Wine and which engines were found
$BIN --install-engine           # download, verify and install the gaming engine
$BIN --graphics-test            # Direct3D 11 through each graphics layer, in a temporary bottle
$BIN --create-bottle "Games" --gaming
$BIN --setup rockstar --bottle "Games"      # or: steam
$BIN --run "Games" "drive_c/Program Files/App/app.exe"
$BIN --list                     # bottles and their programs
$BIN --self-test                # needs an everyday Wine
```

More options, where files are kept and the code layout are in [app/README.md](app/README.md).

## Development

```sh
cd app
swift test        # unit tests, no Wine needed
./build.sh        # tests, release build, build/Decanter.app
```

The package has no third-party dependencies. `DecanterCore` holds everything that is not user interface (bottles, engines, recipes, running Wine) and is covered by the tests. `Decanter` is the SwiftUI app. The app icon is drawn in code in `app/Sources/Decanter/IconRenderer.swift`; [assets/icon.svg](assets/icon.svg) is the same drawing as a vector file.

Issues and pull requests are welcome, especially reports of which games do and do not run.

## Credits

- [Wine](https://www.winehq.org) and its contributors, and CodeWeavers, who fund much of Wine and publish their Wine source
- [DXMT](https://github.com/3Shain/dxmt) by Feifan He
- [Highball](https://github.com/gauthierpiarrette/highball), for its engine builds and for the public-domain (CC0) compatibility data that the launcher recipes are based on
- [Sikarugir](https://github.com/Sikarugir-App), [DXVK](https://github.com/doitsujin/dxvk) and [MoltenVK](https://github.com/KhronosGroup/MoltenVK)
- The first version of the app was generated from a written brief with [Craft Anything](https://github.com/storytold/craft-anything)

## Licence

Decanter's own code is released under the [MIT licence](LICENSE): free for anyone to use, change and share.

That licence covers the code in this repository only. The gaming engine parts are downloaded separately and keep their own licences, listed above. Windows programs and games are not included; you need your own copies.

Decanter is an independent project. It is not affiliated with or endorsed by CodeWeavers, the Wine project, Apple, Microsoft, Valve or Rockstar Games. CrossOver is a trademark of CodeWeavers, and the other product names belong to their owners.
