# Credits

Big C is a small layer of patches and a launcher on top of other people's work. Thank you to all of them.

## Base

| Project | Role |
|---|---|
| [Marvisak/VIctory](https://github.com/Marvisak/VIctory) | The original VIctory Xbox Series compatibility layer. Its architecture and most of its code are the base of everything here. |
| [eikkapine/victory-amd](https://github.com/eikkapine/victory-amd) | The AMD Radeon-focused fork that Big C is built on, at commit `5d91fde`. `engine-source/` is this tree plus the Big C patches. |

eikkapine/victory-amd credits its own lineage as follows (kept unchanged in `engine-source/README.md`):
[RAZDA4A-XEN](https://github.com/crossducking/RAZDA4A-XEN), hazza, LibsMQG/hle-d3d12-amd, VIctory-RX7600 and OP-lite.

## Ideas and code ported into the Big C patches

The source comments mark each port at the place it was used. Each port was read from the fork and
written again by hand. Nothing was copied in as a binary.

| Fork | What came from it | Patch |
|---|---|---|
| readmet3xt-lab / foxhound | Texture overflow handling: textures in free gaps of card blocks, the targets reserve, keeping the shown texture (`PC_HOLES`, `ROOM_REAL`, `TEXTURES_IN_PC`, `TEXTURES_BACK`, `SHOWN_WHEN_FULL`) | 02 |
| trustno1-coder / VIctory-NVIDIA | The `RANGE_MEMO` idea; the shape of `callhook`; the submit-wait line behind `COMING_AT_SUBMIT`; PR #44 behind the section work | 05, 07, 12, 16 |
| mandy (a VIctory fork) | Physical page pool in sections of a few MiB (`SECTION_MB`) and the kernel trace that motivated it, plus the "join leftover placeholders" fallback | 12 |
| OP-lite | The section port (`e5e7120`) that patch 12 was ported from | 12 |
| fluxer, "VIctory Native" | Turning off the title's hang watchdog (`HANG_WATCHDOG_OFF`), direct CBV tables (`DIRECT_CBV_TABLES`), the `NOTE_BLOCKS` idea | 03, 05, 10 |
| the xmem forks (lobomfz/VIctory-xmem, Skrills68/Valhalla-xmem) | Keyboard events for the native key layer | 08 |
| ReZOnGithub / VIctory-lap | Fence waits (`FENCE_WAIT`, `fencewait.rs`) | 11 |
| ImTaneax / VIctory-RTX3050-4gb | `RELAY_EACH` and `MAP_HELD` | 11 |
| gabrielcorreabsb / VictoryRED | Batched descriptor copies (`e54acb6`) | 11 |
| SandBar-developer / VIctory-SandBar | `COMING_AT_SUBMIT`: the heap pass waited at submission | 16 |
| XaviFortes / VIctory-RDNA ("Copperframe") | Card copies into in-place memory (`CARD_COPY_INPLACE`), parallel texture read-backs (`PAR_READBACK`), the finer write-watch journal (`JOURNAL_FINE`) | 14, 15, 16 |

The fork authors' names are their GitHub handles, as given in their repositories. If a credit is
wrong or missing, please open an issue.

## Third-party components

| Component | License | Where |
|---|---|---|
| AMD FidelityFX SDK runtime DLLs (loader, upscaler, frame generation) | AMD binary redistribution license, **not** GPL (`launcher/system/fidelityfx/LICENSE-AMD-FidelityFX-SDK.md`) | GitHub Release only, not in the repository |
| Microsoft DirectX 12 Agility SDK runtime (`D3D12Core.dll`) | Microsoft Agility SDK license | Not shipped. `cargo xtask agility` fetches it on demand. |
| BCPack format constant tables (`engine-source/crates/victory-formats/src/bcpack-tables.bin`) | Not covered by the repository's GPL; kept by the upstream owner's decision (`engine-source/docs/asset-policy.md`) | In the repository; the engine embeds it at build time |
| Rust crates in `engine-source/Cargo.lock` | Their own licenses (mostly MIT / Apache-2.0) | Fetched by cargo |
