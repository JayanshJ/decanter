# Decanter

A Mac app for running Windows programs through Wine, one isolated "bottle" at a time.

## Build and run

```sh
./build.sh                 # tests, release build, build/Decanter.app (Wine found at runtime)
./build.sh --link-runtime  # also link ../runtime/wine into the app
./build.sh --copy-runtime  # also copy it in (self-contained, ~850 MB)
open build/Decanter.app
```

## Checks without the window

```sh
.build/release/Decanter --check        # Wine path and version
.build/release/Decanter --self-test    # temporary bottle, cmd /c echo, Windows version, run + stop, delete
.build/release/Decanter --list         # bottles and their Start Menu programs
.build/release/Decanter --create-bottle "Games" --windows win10
.build/release/Decanter --screenshot shots/now.png [--bottle Games --tab settings --appearance light --width 1100 --height 800 --sample --show-log]
swift test                              # unit tests (no Wine needed)
```

## Games

Games need a different Wine from the everyday one: Direct3D has to be translated to Metal, and plain Wine only pretends to. Decanter downloads a "gaming engine" for this (about 420 MB to download, 1.3 GB installed):

- Wine 11 built from the Wine source that CodeWeavers publishes for CrossOver 26.3 (LGPL), by the open-source Highball project
- [DXMT](https://github.com/3Shain/dxmt) (Direct3D 10/11 to Metal, MIT), DXVK and MoltenVK, and the Sikarugir project's library pack

Every part is checked against a pinned SHA-256 before anything is unpacked. They are community builds, not signed by a company. Apple's D3DMetal, which the library pack also carries, is deleted during install and the install fails if any of it remains.

In the app: Settings › Gaming Engine › Download, then New Bottle › Games. A game bottle's page offers the game stores (launcher recipes and Epic) until they are installed, and its Settings have a Games section (graphics layer, Test). Right-click a program for Launch Options (extra arguments, a different graphics layer for that one program). Windows tools, Quit All Programs and the log are in the toolbar's More menu. `--sample` fills the Programs page with made-up programs in screenshots; nothing is written.

```sh
Decanter --engines                       # what is installed, what each part is and who built it
Decanter --install-engine                # download, verify, install
Decanter --graphics-test                 # draws with Direct3D 11 in a temporary bottle and reads the pixels back
Decanter --create-bottle "Games" --gaming [--graphics dxmt|dxvk|wine]
Decanter --setup rockstar --bottle "Games" [--settings-only]   # also: steam
Decanter --run "Games" "drive_c/Program Files/App/app.exe" [arguments…]
Decanter --start "Games" "Rockstar Games Launcher"      # an installed program, by its Start Menu name
Decanter --epic status | setup | login | logout | list [text] | installed
Decanter --epic install "<game>" --bottle "Games"       # background download into C:\Games; resumes
Decanter --epic progress | stop "<game>" | run "<game>"
```

Epic games go through Legendary, an open-source Epic client (GPL-3.0) that Decanter downloads, verifies by SHA-256 and runs as a separate program. Its files, the sign-in token and the download logs are in `~/Library/Application Support/Decanter/Epic`. A download is its own background process, so it survives quitting Decanter; its progress is read back from its log. It runs in its own process group, and Stop signals the whole group, because the client's workers otherwise outlive it.

A game is started by Decanter's own Wine with the details Legendary gives (`launch --no-wine --json`). Rockstar's games are started through `C:\windows\command\EpicGamesLauncher.exe`, a copy of the bottle's `start.exe`: Rockstar's launcher reads the name of the program that started the game and only then treats an Epic copy as owned. Grand Theft Auto V also gets `-nobattleye`.

What to expect: Direct3D 10 and 11 games without kernel anti-cheat are the target. Direct3D 12-only games and games whose anti-cheat needs a Windows kernel driver (GTA Online, Valorant, Fortnite) do not run. In the graphics test DXVK starts but draws wrongly, so treat it as a fallback for a launcher window that stays black. A program passes its graphics layer on to whatever it starts, so switch the launcher back to DXMT and Quit All Programs before starting a game from it.

The graphics test program is `Tools/d3d11probe.c`; `Tools/embed-probe.sh` rebuilds it and the Swift file that carries it.

## Where things are

- Bottles: `~/Library/Application Support/Decanter/Bottles/<name>/` — the folder is the Wine prefix, `Bottle.json` holds its settings.
- Wine is searched for in this order: `DECANTER_WINE_ROOT`, the folder chosen in Settings, `Decanter.app/Contents/Resources/wine`, then `../runtime/wine` beside this folder.
- `DECANTER_DATA_ROOT` moves the data folder (handy for testing).
- Engines: `~/Library/Application Support/Decanter/Engines/<id>/`; `DECANTER_ENGINES_ROOT` moves it. A gaming bottle only ever runs on its own engine.

## Code layout

- `Sources/DecanterCore` — bottle store, runtime discovery, engines and their installer, launcher recipes, Epic Games support, the graphics test, process running, Start Menu shortcut reading, self-test. No UI.
- `Sources/Decanter` — the SwiftUI app, command-line options, icon drawing.
- `Tests/DecanterCoreTests` — unit tests for the core.

To rename the app, change `Sources/DecanterCore/AppInfo.swift`, the variables at the top of `build.sh`, and the target names in `Package.swift`.
