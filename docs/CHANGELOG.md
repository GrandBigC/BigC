# Big C patches 00-19

The patches sit on top of eikkapine/victory-amd `5d91fde`. Each patch includes the ones before it.
Every new switch is an environment variable and is **off by default in the engine**; the
"Launcher" column says whether the launcher's `launcher/system/tuned.bat` turns it on.

Numbers come from the test machine (RX 6700 XT 12 GB, i5-12400F, DDR4-3600, Windows 11), at
one fixed spot, Series S mode, before frame generation. Each test was a 100 s run, standing or
scripted walking ("moving"). Moving numbers vary by about ±1.5 fps between runs, so every
verdict uses at least 2 rounds.

| # | Name | What it does | Switches (`VICTORY_*`) | Launcher | Measured / verdict |
|---|---|---|---|---|---|
| 00 | counters | Cheap always-on counters in the 5-second log line | none | always | Logging only |
| 01 | buffer-reuse | Buffer pool for 3 hot buffer-creation sites | `BUFFER_POOL` | off | Shelved. The real fix was the existing `LIST_IDLE_MOST=1024` setting (+8-10 % standing, fewer hitches), which the launcher sets. |
| 02 | texture-overflow | Texture overflow handling: holes in card memory blocks, a settling targets reserve, the old texture view kept instead of a blank one | `PC_HOLES`, `ROOM_REAL`, `TEXTURES_IN_PC`, `TEXTURES_BACK`, `SHOWN_WHEN_FULL`, `CARD_ROOM_FOR_TARGETS_SETTLE_MS` | `PC_HOLES=1` on | Standing 19.4 / 18.5 fps vs 15.4 / 17.4. Frames over 100 ms: 6 / 5 vs 76 / 44. Blank textures: 0 vs 40k. **Kept.** |
| 03 | direct-cbv-tables | Constant-buffer tables written directly | `DIRECT_CBV_TABLES` | off | Shelved (no gain) |
| 04 | submit-split | Split or asynchronous submission | `SUBMIT_SPLIT`, `ASYNC_SUBMIT` | off | Shelved. Standing is GPU-bound. |
| 05 | refresh | Refresh memo and ready-once checks for host copies | `RANGE_MEMO`, `READY_ONCE`, `NOTE_BLOCKS` | off | Shelved (noise) |
| 06 | kbm | Keyboard and mouse layer with a key map file; wide shader-compiler crash guard | `KBM_PC`, `KEYMAP`, `MOUSE_*`, `COMPILER_GUARD_WIDE` | `COMPILER_GUARD_WIDE=1` on | The guard is harmless and kept. KBM is optional. |
| 07 | native-mouse | Native 1:1 mouse camera hook | `NATIVE_MOUSE` | off | Optional (controller players leave it off) |
| 08 | native-keys | Keys mapped to the title's own actions | `NATIVE_KEYS`, `NATIVE_KEYS_FILE` | off | Optional |
| 09 | desc-guard | **AMD descriptor crash fix.** Probes the driver's CPU descriptor layout (views are 32-byte records, samplers are direct). Refuses a sampler record in a views heap and guards copies. | `VIEW_KIND_CHECK`, `DESC_GUARD` | **on** | Fixed the `amdxc64.dll` `CopyDescriptorsSimple` crash. 0 crashes in about 60 launches and 2 h of soaks afterwards. **Kept.** |
| 10 | watchdog-fg | Turns off the title's own hang watchdog (300 s without a heartbeat, or 30 s without start-up progress, makes it kill itself). Also frame-generation pacing and a texture stage-play cap. | `HANG_WATCHDOG_OFF`, `FG_PACING`, `FG_SAFETY_MS`, `FG_VARIANCE`, `TEXTURE_STAGE_PLAY_MS`, `TEXTURE_STAGE_PLAY_AFTER_S` | `HANG_WATCHDOG_OFF=1` on | The watchdog switch stops the self-kill crash. A real hang now freezes instead. The pacing switches gave no gain. |
| 11 | cpu-ports | Fence waits, relay each, held maps, multi-copy | `FENCE_WAIT`, `RELAY_EACH`, `MAP_HELD`, `COPY_MULTI` | off | All within noise. `COPY_MULTI` made standing worse. **Never use `MAP_HELD=1`** (one run stalled). |
| 12 | moving | The title's physical page pool is made of sections of at most N MiB instead of one huge section, so each map/unmap walks less. Allocations of 1 GiB or less stay whole. Also a "join leftover placeholders" fallback. | `SECTION_MB` | **`SECTION_MB=16` on** | Moving 14.4 / 14.6 fps vs 11.9 / 13.2 (**about +15 %**). The worst 5 s dip went from about 8 to 11-13 fps. Frames over 100 ms in play: 5.0 % vs 9.6 %. **Kept.** |
| 13 | warm-progress | `victory warm` (shader pre-heat) prints a progress line at most every 2 s | none | always | Output only |
| 14 | card-copy-inplace | Title buffer copies into in-place memory done on the GPU | `CARD_COPY_INPLACE` | off | Never fires on the tested title. Off. |
| 15 | cpu-locks | A flight's texture read-backs tiled side by side on a small thread pool | `PAR_READBACK`, `PAR_READBACK_THREADS` | off | No gain. Off. |
| 16 | lane-submit | Finer write-watch journal; heap pass waited at submission instead of at list close | `JOURNAL_FINE`, `COMING_AT_SUBMIT` | off | Both fire, no fps change. Off. |
| 17 | copy-stats | **Diagnostic.** An extra 5 s log line that breaks down the per-frame host copies (by size, kind, reason, top buffers, unchanged bytes) | `COPY_STATS` (`=1` with byte compare, `=2` without) | off | Measured about 40-45 MB/frame of title memory copied while moving, and 92 % of those bytes unchanged. Useful for future work. |
| 18 | place-holes | Title memory windows with unmapped pages ("holes") placed in place, piece by piece, instead of being copied every frame | `PLACE_HOLES` | off | Works (about 223 MB placed), but copies and fps did not change. Off. |
| 19 | cb-prefetch | **Makes the copy-back crash fix cheap.** With `WC_NO_BACK_MIN_KB=256`, the 128-256 KiB ranges that shaders write in copies in the card's memory were fetched back after each submission landed, with about 2 blocking waits for the card per frame; the submitting thread then waited for that landing (it showed as doubled "GPU" time). Now each declared range of 1 MiB or less is copied to PC memory by the card right behind the submission's own lists, and the landing merges the flagged pieces from there without a wait, in the order the submissions were sent. Ranges it cannot pre-copy are fetched as before. `CB_STATS=1` adds a 5 s copy-back line by range size. | `CB_PREFETCH`, `CB_STATS` | **`CB_PREFETCH=1` on** | Moving, crash fix on (`MIN_KB=256`) in both arms, 2 rounds: GPU 6.9 vs 13 ms, copy-back 5 vs 15 ms, frame time p50 48.5 vs 54 ms, fetch waits 0 vs about 2.3 per frame. That matches the old cost without the crash fix (`MIN_KB=64`: GPU 6.6, copy-back 6, p50 49 ms). 35 minute moving soak: no crash, no device removal. **Kept.** |

## Launcher updates (no engine change)

### 2026-12-04

Same engine exe as 2026-12-03 (patches 00-19), so the shader cache stays warm.

- **Display tab: output resolution** (`VICTORY_OUTPUT`). Only the title's own 5 modes. Tested
  on the test machine: Series S at 1280x720 (render 853x480), 1664x936 (render 1109x624) and
  1920x1080 all start and play; Series S at 2560x1440 **crashes at start** (the title's back
  buffer allocation fails), so the launcher does not write 1440p/4K on Series S. Series X at
  1920x1080 and 2560x1440 works.
- **Display tab: upscaler version** (`VICTORY_FSR_VERSION=3` = FSR 3.1 instead of FSR 4).
- **Frame generation on Series X.** Console = Series X now also writes `VICTORY_UPSCALER=7`
  (the title's upscaler picker returns AMD FidelityFX), unless the "Series X upscaler" row says
  otherwise. Tested: FSR 4.1.2 context render 1920x1080 = output 1920x1080 (Series X runs
  FidelityFX at scale 1.0, no upscale), FSR 3.1.6 frame generation active, about 11-12 real /
  25-27 shown fps while moving (Series S: about 14-16 real). At 2560x1440: about 10 real fps,
  GPU 64 ms per frame.
- **Game mode removed** (`Play (game mode).bat`). It closed programs players still needed
  (browsers, Discord, Steam, Explorer) and stopped services. `game-mode.ps1` stays but nothing
  calls it.

## Notes

- Never use `VICTORY_SCALAR_SPLITS=1`, or `VICTORY_INPLACE=2` together with the late compute wait.
- Keep `VICTORY_SKIP_PIPELINES` as set in `launcher/system/start.bat`.
- What is still open after patch 19: per frame, about 40 ms of CPU prepare time while moving. Most
  of it is copies of unchanged bytes and asking the write-watch and guards. On this machine,
  memory bandwidth (DDR4-3600) is a large part of the gap to faster PCs.
- The launcher's car-visibility settings (`KEEP_SHOWN=1`, `SHOWN_WHEN_FULL=0`,
  `WC_NO_BACK_MIN_KB=256`) passed four 25-30 minute moving soaks with 0 crashes.
  `WC_NO_BACK_MIN_KB=256` is needed. One crash happened in a session with it off.
- Before patch 19, `WC_NO_BACK_MIN_KB=256` cost about 6 ms of GPU wait and 10 ms of copy-back per
  frame (frame time p50 54 vs 49 ms). With `CB_PREFETCH=1` (patch 19, on in the launcher) it costs
  about nothing. To go back to the slow way, remove the `CB_PREFETCH` line from `tuned.bat`; keep
  `WC_NO_BACK_MIN_KB=256` either way.
