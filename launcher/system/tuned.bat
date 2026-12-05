rem Settings of the new build (eikkapine/victory-amd source, built here), for 12 GB card + 32 GB RAM + 12 threads.
set "VICTORY_PORT_CONSTANTS=1"
set "VICTORY_PORT_ALL=1"
set "VICTORY_CARD_BUFFERS_MIN_MB=1"
set "VICTORY_WINDOW_KB=512"
set "VICTORY_PORT_CBV=1"
set "VICTORY_FILL_TITLE=2"
set "MIMALLOC_PURGE_DELAY=0"
set "MIMALLOC_ARENA_EAGER_COMMIT=0"
set "VICTORY_WINDOWS_BAR_MB=1024"
set "VICTORY_PORT_DESCRIPTORS=1"
set "VICTORY_VIEW_HEAP_BITS=22"
set "VICTORY_TEXTURE_MAX=1024"
set "VICTORY_TEXTURE_ROOM_PERCENT=75"
set "VICTORY_TEXTURE_KEEP_PERCENT=60"
set "VICTORY_CARD_BUFFERS_MB=1024"
set "VICTORY_CARD_WINDOWS_MB=768"
set "VICTORY_CARD_WINDOWS_PERCENT=70"
set "VICTORY_CARD_ROOM_FOR_TARGETS_MB=2560"
set "VICTORY_FILE_PHYSICAL=0"
set "VICTORY_STAGING_MAX_MB=96"
set "VICTORY_STAGING_IDLE_MS=1000"
set "VICTORY_WINDOW_IDLE_MS=2000"
set "VICTORY_CARD_WINDOW_IDLE_MS=30000"
set "VICTORY_READ_KEEP_MB=8"
set "VICTORY_SEND_SPARE_MB=128"
set "VICTORY_SCRATCH_SPARE_MB=128"
set "VICTORY_PIPELINE_WORKERS=3"
set "VICTORY_THIN_THREADS=6"
set "VICTORY_COMPUTE_LATE_WAIT_MS=400"
set "VICTORY_TEXTURE_LOOK_MS=350"
set "VICTORY_TEXTURE_AWAY_MS=10000"
set "VICTORY_WAIT_RESIDENT=textures"
set "VICTORY_SEGMENT_TIGHT=92"
set "VICTORY_WC_KEEP_STORES=1"
rem 2026-12-01: keep 1024 idle command lists (start.bat sets 128): stops ~150 new lists/s and their buffer creation. Measured +8-10% fps standing, fewer hitches.
set "VICTORY_LIST_IDLE_MOST=1024"
rem 2026-12-01: texture overflow fix (patch 02): fill free gaps in card blocks, settle the targets reserve, keep the old texture view instead of blank. Measured standing 19.4/18.5 vs 15.4/17.4 fps, frames over 100 ms 6/5 vs 76/44, blank textures 0 vs 40k.
set "VICTORY_PC_HOLES=1"
set "VICTORY_CARD_ROOM_FOR_TARGETS_SETTLE_MS=20000"
set "VICTORY_SHOWN_WHEN_FULL=1"
rem 2026-12-01 17:55: patch 06: catch AMD shader-compiler crashes at any address; Big C title on F3 panel
set "VICTORY_COMPILER_GUARD_WIDE=1"
set "VICTORY_PANEL_BRAND=BIG C"
rem 2026-12-01 18:45: patch 07: native 1:1 mouse camera hook + Big C neon fps panel
set "VICTORY_NATIVE_MOUSE=0"
set "VICTORY_PANEL_STYLE=vice"
set "VICTORY_PANEL_GLASS=1"
set "VICTORY_PANEL_SENSORS=2"
set "VICTORY_MOUSE_SENS=0.8"
rem 2026-12-01 19:45: user plays controller -> native mouse + keys OFF (no extra ms)
rem 2026-12-01 19:10: patch 08: keys go to the game's own actions (Shift = sprint etc.)
set "VICTORY_NATIVE_KEYS=0"
rem 2026-12-01 22:15: patch 09: AMD descriptor crash fix (sampler record in a views heap) + copy guard
set "VICTORY_VIEW_KIND_CHECK=1"
set "VICTORY_DESC_GUARD=1"
rem 2026-12-02 05:15: patch 12: game memory in 16 MB sections (+15% fps moving, smaller dips)
set "VICTORY_SECTION_MB=16"
rem 2026-12-02 05:15: patch 10: game's own hang watchdog off (stops crash #5)
set "VICTORY_HANG_WATCHDOG_OFF=1"
rem 2026-12-02: car fixes always on (stop cars going invisible after a crash; 4 soaks of 25-30 min moving, 0 crashes)
set "VICTORY_KEEP_SHOWN=1"
set "VICTORY_SHOWN_WHEN_FULL=0"
set "VICTORY_WC_NO_BACK_MIN_KB=256"
rem 2026-12-02 23:55 patch 19: the card pre-copies the copy-back ranges, so the copy-back crash fix (MIN_KB=256) costs ~nothing.
rem Bench: GPU 6.9 vs 12-14 ms, copy-back 5 vs 14-16 ms, frame p50 48.5 vs 54 ms; 35 min soak clean. Remove this line to go back to the slow way.
set "VICTORY_CB_PREFETCH=1"
rem 2026-12-05: fps panel size for the new glass look (engine default 65 was too big at 1080p/1440p)
set "VICTORY_PANEL_SCALE=55"
rem 2026-12-05 final update (= RECOMMENDED): the new fixes. All are OFF in the engine unless set here.
rem Tested 12-05 all on: tattoos and shirt prints back, tree blinking fixed, fps a bit lower. The launcher's PERFORMANCE profile turns the picture fixes off.
rem picture fixes: trees/props blink and pop-in, trees by camera angle (RX 6000), tattoos/prints, their paint shaders, streaming textures
set "VICTORY_RAW_MOVE_PROBE=1"
set "VICTORY_PLACED_BY_VIEW=1"
set "VICTORY_PLACED_COPIED=1"
set "VICTORY_BAKE_BY_NAME=1"
set "VICTORY_PARTIAL_WRITTEN=1"
rem reuse memory windows (aims at hitches, gain not measured)
set "VICTORY_WINDOW_SPARE_MB=256"
rem safety guards: culling crash (+0x4e9b5xx), rare endless wait, AMD shader cache start crash
set "VICTORY_CULL_FLOOR_MB=16"
set "VICTORY_RELAY_IDLE_GIVEUP=1"
set "VICTORY_LIBRARY_PAGE_SAFE=1"
