# Big C — tuned AMD RDNA2 build of VIctory + launcher

**Big C** is a tuned build of [VIctory](https://github.com/Marvisak/VIctory), the Xbox Series
compatibility layer for Windows, aimed at AMD RDNA2 graphics cards, plus a small WPF launcher that
drives it.

- `engine-source/` — the full Rust source of the engine: the
  [eikkapine/victory-amd](https://github.com/eikkapine/victory-amd) fork at commit `5d91fde`
  plus the Big C patches 00-19.
- `launcher/` — the Big C launcher: a PowerShell/WPF window, the `.bat` start chain, the
  tuned settings and saved profiles.
- `docs/CHANGELOG.md` — every Big C patch: what it does, its switch, whether it is on, and
  what it measured.

> **You must own the game you run.** This repository and its releases contain **no game files**
> of any kind: no executables, assets, shaders, dumps or keys. You supply your own legally
> obtained copy of the Xbox Series version of the title.

## Quick start (players)

**Download the Release zip, not the repo.** The repo is the source code. The Release zip is
ready to play:

1. Go to **Releases** (right side of this page) and download the latest `Big C` zip.
2. Unzip it anywhere (a short path without special characters is best).
3. Run `Big C.bat`. The first time, it asks for your game's main `.exe`.
4. The profile **"RECOMMENDED - Smooth + all fixes"** is picked for you: press **Load**, then
   **PLAY**. `Play.bat` (no window) uses the same fixes.

The first sessions stutter while shaders are built (or press **PRE-HEAT SHADERS** once). After
that they are cached.

Questions, crash reports, screenshots: **[Join Fluxer](https://fluxer.gg/GvltmZvo)**.

### New in the final update (2026-12-05)

- **Trees and props stop blinking.** Trees, bushes, fences and props no longer blink or pop in,
  also on RX 6000 cards where they vanished at some camera angles.
- **Tattoos and shirt prints are back.** Tattoos, T-shirt prints, logos and jersey numbers show.
- **More crash and freeze guards.** A culling crash guard, a freeze guard and an AMD shader
  cache start guard.
- **New fps panel.** A see-through glass panel (F3) with CPU clock and, on AMD cards, GPU
  temperature and clocks. Size and see-through are in the Display tab.
- **Profiles for each kind of PC**, with a short line under the dropdown that says who each one
  is for.
- The fixes cost some fps. If you want the most fps, pick **PERFORMANCE**.

### Profiles

| Profile | Who it is for | What it does |
|---|---|---|
| **RECOMMENDED - Smooth + all fixes** | Most players | SMOOTH MAX settings plus every fix and guard. A little less fps than PERFORMANCE. |
| **HIGH-END - Best looks** | 12 GB+ graphics card, 32 GB RAM, fast CPU | RECOMMENDED plus a fixed 1920x1080 output. Sharp textures and frame generation on. |
| **PERFORMANCE - Fastest, no visual fixes** | Players who want the most fps | SMOOTH MAX only. Picture fixes off (trees may blink, no tattoos or prints). Crash and freeze guards stay on. |
| **LOW-END - 8 GB VRAM, 16 GB RAM (untested)** | 8 GB graphics card, 16 GB RAM | Smaller memory budgets, 512 textures, picture fixes off, guards on. |
| **16 GB RAM - 10-12 GB card (untested)** | 16 GB RAM with a 10-12 GB card | Uses less RAM: 512 textures, smaller spares, picture fixes off, guards on. |
| Proven defaults | Anyone who wants the plain tuned settings | Exactly what `Play.bat` uses (all fixes on). |

The two untested profiles have not been run on a real 8 GB card or a 16 GB PC yet. Please
report how they run on Fluxer.

Ray tracing in this build is software only (no hardware RT yet). On RX 6000 it costs a lot of
fps for little visible change, so no profile turns it on. Leave it off.

### The Fixes tab

All of these are off in the engine unless set. `tuned.bat` turns them all on (= RECOMMENDED).

| Fix | What it does | Switch |
|---|---|---|
| Tree & prop blink fix | Stops trees, bushes, fences and props blinking or popping in. Costs some CPU. | `VICTORY_RAW_MOVE_PROBE=1` |
| Tree flicker fix (camera angle) | RX 6000: trees and props no longer vanish at some camera angles. | `VICTORY_PLACED_BY_VIEW=1` |
| Tattoos & shirt prints | Shows tattoos, T-shirt prints, logos, jersey numbers. Extra GPU copies. | `VICTORY_PLACED_COPIED=1` |
| Tattoo/print paint shaders | Lets all decal paint shaders get their textures (goes with the one above). | `VICTORY_BAKE_BY_NAME=1` |
| Streaming texture refresh | Fixes blurry or black textures while the world loads in. A bit more CPU. | `VICTORY_PARTIAL_WRITTEN=1` |
| Crash guard (culling) | Guards against a known crash. 16 = recommended; much higher may hide props. | `VICTORY_CULL_FLOOR_MB=16` |
| Freeze guard | Stops a rare endless wait. | `VICTORY_RELAY_IDLE_GIVEUP=1` |
| Shader cache start guard | Avoids an AMD driver crash at start with some cache sizes. | `VICTORY_LIBRARY_PAGE_SAFE=1` |
| Reuse memory windows | Reuses buffers instead of making new ones. Aims at hitches (gain not measured). | `VICTORY_WINDOW_SPARE_MB=256` |

### Requirements

- Windows 10 version 1909 or newer, or Windows 11, 64-bit.
- A CPU with AVX2 (Intel Haswell 2013 or newer, any AMD Ryzen).
- **32 GB RAM recommended.** 16 GB works only with a big page file: set the Windows page file
  to *System managed* on an NVMe drive with at least 20 GB free, and close other programs.
- Turn on **XMP / EXPO** for your RAM in the BIOS (slow RAM costs a lot of fps here).
- Keep the **`D3D12` folder next to the exe**. Windows 10 needs it (its own DirectX 12 is too old).
- Your own copy of the game (Xbox Series version).

### Frame generation note

Frame generation makes the picture look about twice as smooth, but below about **25 real fps**
it can ghost and smear around moving things. If that bothers you, lower the output size in the
Display tab or turn frame generation off. ML frame generation needs an **RX 9000** card; on
other cards FSR 3 frame generation runs instead.
## What is in the repo and what is only in the Release

| Part | In the repo | In the Release zip | Can you build it from this repo? |
|---|---|---|---|
| Engine source (`engine-source/`) | yes | no | it *is* the source |
| Engine exe (`BigC-Engine.exe`) | no | **yes** | **yes**, see [Build the engine](#build-the-engine) |
| Launcher (`launcher/`) | yes | yes | nothing to build (scripts) |
| AMD FidelityFX DLLs (FSR upscaling + frame generation) | no | **yes** | **no**: these are AMD's prebuilt binaries |

The AMD FidelityFX DLLs (`amd_fidelityfx_loader_dx12.dll`, `amd_fidelityfx_upscaler_dx12.dll`,
`amd_fidelityfx_framegeneration_dx12.dll`) are not in the repo because one of them is about
58 MB and they are AMD's binaries under AMD's own license. Take them from the Release zip, or
from AMD's official
[FidelityFX SDK](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK) releases (versions
in `launcher/system/fidelityfx/README.txt`). Without them, FSR upscaling and frame generation
are not available.

## Features

- **Smooth with the crash fix on.** The copy-back crash fix (`VICTORY_WC_NO_BACK_MIN_KB=256`) used to
  double the copy-back and GPU wait time. The engine now has the card copy those ranges ahead
  (`VICTORY_CB_PREFETCH=1`, patch 19): same smoothness as with the fix off (frame p50 48.5 vs
  54 ms), without the crash.
- **Crash fixes.** The AMD driver descriptor crash is fixed by the view-kind check and copy
  guard (patch 09). The title's own hang watchdog can be turned off (patch 10), so a long
  shader build no longer kills the process. A wider shader-compiler guard is included (patch 06).
- **Memory sections.** The title's physical page pool is split into sections of at most 16 MiB
  (`VICTORY_SECTION_MB=16`, patch 12): about **+15 % fps while moving** and fewer long frames.
- **Texture overflow fix.** Free gaps in card memory blocks are reused, and the old texture view
  is kept instead of a blank one (`VICTORY_PC_HOLES=1`, patch 02). This removed tens of
  thousands of blank textures and most frames over 100 ms in the test spot.
- **Frame generation.** AMD FidelityFX (FSR) upscaling and frame generation, HUD-less, with
  vsync off and tearing allowed so generated frames are not snapped to 60 Hz steps.
- **Output resolution.** The launcher's **Display** tab picks the output size: 1280x720,
  1664x936, 1920x1080, and on Series X also 2560x1440 and 3840x2160 (`VICTORY_OUTPUT`). Series S
  draws the world at 2/3 of it and FSR upscales it. Series S crashes at start above 1080p, so
  the launcher leaves those sizes out there. The same tab picks FSR 4 or FSR 3.1.
- **Frame generation on Series X.** On Series X the title uses its own upscaler, and frame
  generation had nothing to hook. With Console = Series X, the launcher now switches the title
  to AMD FSR (`VICTORY_UPSCALER=7`), so frame generation works. Series X then draws at the
  full output size (no upscale), so it is heavier than Series S.
- **Launcher profiles.** A simple panel with presets, an advanced panel with every switch,
  saved profiles (`launcher/system/profiles/`), a shader pre-heat button, borderless
  fullscreen, and a log per session.
- **Diagnostics.** Per-frame counters, the copy breakdown line (`VICTORY_COPY_STATS`), and a
  progress line for `victory warm`.

Every extra switch the Big C patches add is **off by default in the engine**. The launcher's
`tuned.bat` turns on the ones that were measured to help (see `docs/CHANGELOG.md`).

## Tested hardware

| Part | Model |
|---|---|
| GPU | AMD Radeon RX 6700 XT 12 GB |
| CPU | Intel Core i5-12400F (6 cores / 12 threads) |
| RAM | 32 GB DDR4-3600 |
| OS | Windows 11 |

At the test spot (Series S mode, before frame generation): about **21 fps standing** (the
card is 81-94 % busy, so the GPU is the limit) and about **14.5 fps moving**. Other cards may
work but are untested. NVIDIA and Intel GPUs are not targeted.

**Only one PC has been tested.** 8 GB cards (RX 6600 / 6600 XT), 16 GB RAM and CPUs with fewer
than 12 threads are untested: the memory settings in `launcher/system/tuned.bat` are sized for
12 GB of VRAM and 32 GB of RAM. The release exe is built for any x86-64-v3 CPU (AVX2: Intel
Haswell 2013 or newer, every AMD Ryzen).

## Build the engine

Requirements: Windows 10/11 x64, the Rust toolchain pinned in
`engine-source/rust-toolchain.toml` (**rustc 1.98.1**; `rustup` installs it on its own),
and the MSVC build tools (Visual Studio 2022 "Desktop development with C++").

```bash
cd engine-source
cargo build --release --locked -p victory
# output: target/release/victory.exe
```

This is the build used for the measurements (Git Bash). It is tuned for the build machine's CPU:

```bash
cd engine-source
CARGO_ENCODED_RUSTFLAGS="-Ctarget-cpu=native" CARGO_PROFILE_RELEASE_LTO=fat \
  cargo build --release --locked -p victory
```

The Release exe is built the same way with `-Ctarget-cpu=x86-64-v3` instead of `native`, so it runs
on other PCs (any CPU with AVX2). Use that for an exe you share.

Copy `target/release/victory.exe` to `launcher/system/BigC-Engine.exe`.

On Windows 10, the in-box D3D12 is too old: run `cargo xtask agility` once. It fetches
Microsoft's Agility SDK runtime (hash-checked) into `target/<profile>/D3D12/`. Copy that
`D3D12` folder next to the exe.

## Use the launcher

1. Put `BigC-Engine.exe` in `launcher/system/`. Get it from the GitHub Release, or build it
   as shown above.
2. Put the three AMD FidelityFX DLLs in `launcher/system/fidelityfx/`. They come in the
   Release zip; `launcher/system/fidelityfx/README.txt` lists them.
3. Run `launcher/Big C.bat`. The first time, it asks for your game's main `.exe` and saves the
   path in `launcher/system/config.bat`.
4. Pick a preset or profile, then press **PLAY**. Press **PRE-HEAT SHADERS** once before
   playing for smoother first sessions.

- `Play.bat` starts the game right away with the tuned settings, without the window.
- `F3` toggles the fps panel. Xbox controllers, DualSense and DualShock 4 work directly.

`launcher/README.md` describes every file.

## Credits

Built on [Marvisak/VIctory](https://github.com/Marvisak/VIctory) and
[eikkapine/victory-amd](https://github.com/eikkapine/victory-amd). It also uses ideas ported
from several community forks. The full list is in [CREDITS.md](CREDITS.md).

## License

GPL-3.0-or-later. See [LICENSE](LICENSE). Upstream copyright and attribution notices are kept
in `engine-source/`. The AMD FidelityFX runtime DLLs (distributed only in the Release) are under
AMD's own license (`launcher/system/fidelityfx/LICENSE-AMD-FidelityFX-SDK.md`). The BCPack
tables file `engine-source/crates/victory-formats/src/bcpack-tables.bin` is **not** covered by
the GPL (see `engine-source/docs/asset-policy.md`).

This project is not affiliated with or endorsed by Microsoft, AMD, or any game publisher. All
trademarks belong to their owners.
