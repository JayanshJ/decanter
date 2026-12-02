<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Decanter logo: a wine decanter on a wine-red tile">
</p>

<h1 align="center">Decanter</h1>

<p align="center">
  Run Windows programs and games on your Mac, each in its own “bottle”.<br>
  Free and open source, built on <a href="https://www.winehq.org">Wine</a>.
</p>

<p align="center">
  <img src="assets/screenshots/programs.png" width="820" alt="A new game bottle in Decanter: a place to drop a Windows installer, and one-click set-ups for the Rockstar Games Launcher, Steam and Epic Games">
</p>

## What it is

Decanter is a native Mac app (Swift and SwiftUI) that manages Wine for you. You create a bottle, which is a private Windows environment in a folder, and run Windows installers and programs inside it. Nothing in one bottle can break another.

For games it downloads a separate gaming engine: a Wine build with [DXMT](https://github.com/3Shain/dxmt), which translates Direct3D 10 and 11 to Apple's Metal. Plain Wine cannot draw modern games on a Mac; this is the part that makes them run.

## Features

- **Bottles.** Create, rename and delete bottles, each with its own Windows version (Windows 7 to 11).
- **Run anything.** Open `.exe`, `.msi`, `.bat` and `.lnk` files, or drag them onto the window. Installed programs appear from the bottle's Start Menu and can be pinned.
- **Gaming engine.** One click downloads it. Every part is checked against a pinned SHA-256 before it is unpacked.
- **Graphics choice.** Pick Metal (DXMT), Vulkan (DXVK) or Wine's own Direct3D per bottle, or per program.
- **Apple D3DMetal, with your own copy.** Download Apple's Game Porting Toolkit yourself (free, from developer.apple.com) and add the disk image in Settings. Bottles can then draw DirectX 11 and 12 games with Apple's translator. Decanter never includes or downloads D3DMetal.
- **Graphics test.** A built-in Direct3D 11 test draws a picture, reads the pixels back, and tells you which layer really answered.
- **Game launchers.** Install the Rockstar Games Launcher or Steam with the settings they are known to need.
- **Epic Games library.** Sign in, then download and play the Windows games you own on Epic, without Epic's own launcher. Downloads keep going when the app is closed and can be stopped and resumed.
- **Games shelf.** Games installed through Steam or Epic in a bottle appear together at the top of its page, with their store's cover art and one-click Play. Any other program can be put there too (right-click › Show with Games).
- **Game add-ons.** Visual C++ 2015–2022, the .NET Desktop Runtime 8 and 10, and the June 2010 DirectX extras, installed silently from a bottle's Settings. They come from Microsoft, are checked against a pinned SHA-256, and only count as installed once Microsoft's files are really in the bottle.
- **FPS counter.** One switch turns on Apple's Metal performance overlay (frame rate and frame time) in a bottle's games.
- **Launch options.** Extra arguments and a different graphics layer for a single program.
- **Windows tools.** Wine Configuration, Registry Editor, Task Manager, Control Panel and a command prompt for each bottle, in the toolbar's **More** menu.
- **Black, dark or light.** Black is the default: dark mode with pure black behind every page. Change it in Decanter › Settings › Appearance.
- **Log.** See what Wine and your programs print while they run. It stays hidden until you open it from **More › Show Log**, or from a program that stopped with an error.
- **Command line.** Everything important also works without the window, for scripts and checks.

<p align="center">
  <img src="assets/screenshots/settings.png" width="820" alt="Bottle settings in Decanter: name, Windows version, graphics set to Metal with a Test button, and an advanced settings switch">
</p>

## What works today

Measured on an Apple M4 Mac running macOS 27. Nothing here is promised beyond what was actually tried.

| Area | Status |
| --- | --- |
| Bottles, running programs, Windows tools | Works. The self-test creates a bottle, runs programs in it and removes it. |
| Gaming engine download and install | Works. Checksums verified, about 420 MB. |
| Direct3D 11 through DXMT | Works in the built-in test: correct pixels, and Windows sees the Mac's real graphics chip. |
| Rockstar Games Launcher | Installs into a Games bottle, signs in, and starts a game. |
| Grand Theft Auto V | The Epic copy of the Legacy edition starts: the Rockstar launcher accepts it and the game opens its window, without BattlEye, so story mode only. How well it plays has not been measured yet. |
| Epic Games library | Sign-in, reading the library, downloading (with stop and resume) and starting a game work. Tried with one game, Grand Theft Auto V. |
| Game add-ons | All three installed in a test game bottle and in an everyday bottle. Microsoft's Visual C++ DLLs replace Wine's and load ("native" in Wine's trace); `dotnet --list-runtimes` lists 8.0.34 and 10.0.15; with the DirectX extras, d3dx9/d3dx11/d3dcompiler_43 load Microsoft's copies while XInput and XAudio stay Wine's own, and the graphics test still passes. Not yet tried with a game that needed them. |
| FPS counter | Sets Apple's `MTL_HUD_ENABLED`. The overlay has not been seen in a game yet. |
| Games shelf | Steam games are read from the bottle's manifests and shown with Steam's cover art (tried with a sample manifest). Play from the shelf, and Epic's covers, have not been tried with a real installed game. |
| Steam | The recipe is written but has not been run yet. |
| DXVK | Included, but it fails the built-in drawing test. Keep it as a fallback for a launcher window that stays black. |
| Apple D3DMetal | Tried with Game Porting Toolkit 4.0 beta 3. The Direct3D 11 and 12 tests draw correctly, and the macOS loader shows Apple's D3DMetal.framework doing it. DXMT fails the Direct3D 12 test. A 32-bit program in a D3DMetal bottle draws with DXMT. Not yet tried with a real game. |

What will not work, on this or any Wine-based app:

- Games whose anti-cheat needs a Windows kernel driver, such as GTA Online, Valorant and Fortnite.
- Direct3D 12-only games, unless you add your own copy of Apple's D3DMetal (see Features). Its licence does not let other apps ship it, so Decanter never includes it.

## Get started

You need:

- An Apple Silicon Mac. The app targets macOS 14 and later; it has been built and tested on macOS 27 only.
- Rosetta 2 (`softwareupdate --install-rosetta`), because Windows programs and this Wine are Intel code

### Download

Get `Decanter-<version>.zip` from the [latest release](https://github.com/JayanshJ/decanter/releases/latest), unzip it and move **Decanter** to Applications.

The app is not notarized by Apple, so macOS blocks it the first time. Open it once, then choose **Open Anyway** in System Settings › Privacy & Security. Or run `xattr -dr com.apple.quarantine /Applications/Decanter.app` in Terminal.

### Build it yourself

This needs Xcode. It was built with Xcode 27.2 (Swift 6.4). Apple's command line tools on their own are not enough; if `./build.sh` fails on SwiftUI macros, run `sudo xcode-select -s /Applications/Xcode.app`.

```sh
git clone https://github.com/JayanshJ/decanter.git
cd decanter/app
./build.sh
open build/Decanter.app
```

The build is signed for your own Mac only. If you copy the app to another Mac, macOS will ask you to approve it there.

### First steps for games

1. Choose **Download Wine** on the first screen, or in Settings.
2. Create a bottle and pick **Games**.
3. Pick a game store on the bottle's page (Steam, Rockstar Games Launcher or Epic Games), or press **Choose Installer…** and pick a Windows installer.

### Everyday bottles

A bottle made for “Everyday programs” runs on the Wine that Decanter downloads (the gaming engine), unless you give it a Wine of your own. Nothing else needs installing. To use your own, give Decanter any Wine folder for macOS that contains `bin/wine` and `bin/wineserver`, in one of these ways:

- choose the folder in Decanter's Settings
- set the `DECANTER_WINE_ROOT` environment variable
- put it at `runtime/wine` next to the `app` folder

Bottles made before you chose your own Wine keep the Wine they were made with.

### Epic games

Epic's own launcher is reported not to install games under Wine, and its Windows installer is easy to mis-download. Decanter instead uses [Legendary](https://github.com/derrod/legendary), an open-source Epic client, which downloads a game's Windows files straight to the Mac:

1. On a game bottle's page, choose **Epic Games** and then **Set Up**. This downloads Legendary (15 MB) and checks it against a pinned SHA-256.
2. Choose **Open Epic Sign-In**, sign in, and paste the authorization code the page shows. The sign-in token stays on your Mac, in `~/Library/Application Support/Decanter/Epic`; **Sign Out** removes it.
3. Pick a game and choose **Install…**. It goes into the bottle's `C:\Games`.

Rockstar games bought on Epic also need the Rockstar Games Launcher installed and signed in, in the same bottle. Two things are then done for you when you press **Play**:

- Rockstar's launcher only accepts an Epic copy that Epic's launcher started, and otherwise opens its ordinary screen without starting the game (others report it offering to sell the game again). Decanter starts the game through a stand-in named `EpicGamesLauncher.exe`, which is a copy of Wine's own `start` program kept in the bottle.
- Grand Theft Auto V is started with `-nobattleye`, because its anti-cheat cannot run under Wine. Story mode works this way; GTA Online does not.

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

These are community builds, not signed by a company. Decanter pins the exact files by SHA-256 and refuses to install anything that does not match. The library pack also carries a copy of Apple's D3DMetal. Decanter deletes it during install, and the install fails if any of it is left: D3DMetal is only used from a Game Porting Toolkit you downloaded from Apple yourself.

## Command line

The app's own program also runs without the window:

```sh
cd app
BIN=build/Decanter.app/Contents/MacOS/Decanter

$BIN --check                    # which Wine and which engines were found
$BIN --install-engine           # download, verify and install the gaming engine
$BIN --graphics-test            # Direct3D 11 through each graphics layer, in a temporary bottle
$BIN --d3dmetal add ~/Downloads/<Game Porting Toolkit>.dmg   # your own copy of Apple's D3DMetal
$BIN --create-bottle "Games" --gaming
$BIN --setup rockstar --bottle "Games"      # or: steam
$BIN --run "Games" "drive_c/Program Files/App/app.exe"
$BIN --epic list                # Epic: also status, setup, login, install, progress, stop, run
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
- [Legendary](https://github.com/derrod/legendary) by derrod and contributors (GPL-3.0), which Decanter downloads and runs as a separate program for Epic games
- The first version of the app was generated from a written brief with [Craft Anything](https://github.com/storytold/craft-anything)

## Licence

Decanter's own code is released under the [MIT licence](LICENSE): free for anyone to use, change and share.

That licence covers the code in this repository only. The gaming engine parts and Legendary are downloaded separately and keep their own licences, listed above. Windows programs and games are not included; you need your own copies.

Decanter is an independent project. It is not affiliated with or endorsed by CodeWeavers, the Wine project, Apple, Microsoft, Valve or Rockstar Games. CrossOver is a trademark of CodeWeavers, and the other product names belong to their owners.
