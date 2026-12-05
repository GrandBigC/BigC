# Big C launcher

A Windows launcher for the Big C engine build (VIctory, eikkapine/victory-amd + Big C patches).
It is PowerShell 5.1 + WPF and the `.bat` files Windows already has. It downloads nothing and
needs nothing extra.

## Before the first run

1. `system\BigC-Engine.exe` — the engine. Get it from the GitHub Release, or build it from
   `../engine-source` (see the main README) and rename `victory.exe` to `BigC-Engine.exe`.
2. `system\fidelityfx\*.dll` — the AMD FidelityFX runtime DLLs (FSR upscaling and frame
   generation). They come in the Release zip; `system\fidelityfx\README.txt` lists them.

## How to play

| File | What it does |
|---|---|
| `Big C.bat` | Opens the launcher window: pick settings, press **PLAY**. Use this one. |
| `Play.bat` | Plays right away (no window) with the tuned settings: crash fixes, car fixes and all the 2026-12-05 fixes (trees, tattoos, guards) on. |

**First run:** a window asks for the main `.exe` of your own copy of the game (Xbox Series
version, build 1.0.2.1). The path is saved in `system\config.bat`, so you can edit it by
hand if the game moves. The first sessions stutter while shaders build (`system\cache\`). The
**PRE-HEAT SHADERS** button builds them ahead of time.

**Keys:** `F3` toggles the fps panel. Xbox controllers, DualSense and DualShock 4 work
directly (USB or Bluetooth).

## What is in `system\`

| File | Purpose |
|---|---|
| `BigC.ps1` | The launcher window (tabs: Performance, Fixes, Display, ...) |
| `profiles\` | Setting sets (KEY=VALUE text; the first line is the description shown under the dropdown): RECOMMENDED, HIGH-END, PERFORMANCE, LOW-END (untested), 16 GB RAM (untested), Proven defaults |
| `start.bat` | Base settings, then starts the game (everything calls this) |
| `settings.bat` | This PC's settings, then calls `tuned.bat` and `bigc-env.bat` |
| `tuned.bat` | The Big C tuned settings (crash fixes, memory sections, texture fix, car fixes, the 2026-12-05 fixes, glass fps panel) |
| `keymap-default.txt` | Default keyboard/mouse map |
| `pick-game.ps1` | The first-run "where is the game" window |
| `fullscreen.ps1` | Borderless fullscreen and hidden cursor |
| `collect-stats.ps1` | CPU / RAM / VRAM log every 5 s into `logs\` |
| `fidelityfx\` | AMD FSR / frame generation DLLs (from the Release) and their license |

Made on first run and not part of the repository: `config.bat` (your game path),
`bigc-env.bat` (what the window changed; rewritten at every PLAY), `ui-mode.txt`, `cache\`
(shaders), `data\` (saves) and `logs\` (one `.log`, `.info` and `.csv` per session; the 40
newest are kept).

Settings order (later wins): `start.bat` -> `settings.bat` -> `tuned.bat` -> `bigc-env.bat`.

## Self-test

```
powershell -NoProfile -ExecutionPolicy Bypass -STA -File system\BigC.ps1 -SelfTest
```

This builds the real window and drives its handlers without showing it, and starts nothing.

The game files are never changed. All fixes happen inside the engine while the game runs.
