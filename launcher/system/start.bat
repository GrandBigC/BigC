@echo off
setlocal
REM ============================================================================
REM  Big C - start script (everything else calls this one)
REM  Emulator: VIctory (eikkapine/victory-amd build + Big C patches), tuned for
REM  an RX 6700 XT 12 GB. See README.md in the folder above.
REM
REM  Play.bat               -> plays
REM  Play (game mode).bat   -> closes useless programs and services first,
REM                            and reopens Explorer when the game closes
REM ============================================================================

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "XEN_EXE=%ROOT%\BigC-Engine.exe"

rem --- game folder (config.bat); the first time it asks for the game's exe ---
if exist "%ROOT%\config.bat" call "%ROOT%\config.bat"
if not exist "%GAME_EXE%" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\pick-game.ps1" -Config "%ROOT%\config.bat"
    if exist "%ROOT%\config.bat" call "%ROOT%\config.bat"
)
if not exist "%GAME_EXE%" (
    echo  [!] Game exe not found. Edit system\config.bat ^(GAME_DIR and GAME_EXE^).
    pause
    exit /b 1
)

if not exist "%ROOT%\cache" mkdir "%ROOT%\cache"
if not exist "%ROOT%\data" mkdir "%ROOT%\data"
if not exist "%ROOT%\logs" mkdir "%ROOT%\logs"

rem --- no settings left over from another session ---
for /f "delims==" %%V in ('set VICTORY_ 2^>nul') do set "%%V="

set "VICTORY_GAME_DIR=%GAME_DIR%"
set "VICTORY_CACHE_DIR=%ROOT%\cache"
set "VICTORY_DATA_DIR=%ROOT%\data"
set "VICTORY_FIDELITYFX_DIR=%ROOT%\fidelityfx"
set "VICTORY_LOG=info"

rem === Image: FSR 4 on PC, FSR frame generation (HUDless), ambient light ===
set "VICTORY_FSR_PC=1"
set "VICTORY_FIDELITYFX_FRAMEGEN=1"
set "VICTORY_FRAMEGEN_AHEAD=1"
set "VICTORY_FRAMEGEN_HUDLESS=1"
set "VICTORY_AMBIENT=0.75"
set "VICTORY_AMBIENT_AIR=1.5"
set "VICTORY_AMBIENT_REFLECT=1.0"
set "VICTORY_SCALAR_SPLITS=0"
set "VICTORY_ALLOW_TEARING=0"
set "VICTORY_VSYNC=1"
set "VICTORY_FRAME_INTERVAL_MS=16.667"

rem === CPU (6 cores / 12 threads) ===
set "VICTORY_THIN=1"
set "VICTORY_THIN_THREADS=4"
set "VICTORY_LAND_THREADS=3"
set "VICTORY_LAND_SKIP=1"
set "VICTORY_HELPER_PRIORITY=0"
set "VICTORY_WIDE_BACK=1"
set "VICTORY_WIDE_SPIN=100"
set "VICTORY_MAP_THREADS=1"
set "VICTORY_JOIN_PARTS=12"
set "VICTORY_JOIN_COPIES=1"
set "VICTORY_JOIN_BARRIERS=1"
set "VICTORY_SUBMIT_FRAMES=1"
set "VICTORY_RELAY=2"
set "VICTORY_RELAY_COPY=1"
set "VICTORY_UPLOAD_AHEAD=1"
set "VICTORY_UP_QUEUE=1"
set "VICTORY_CARD_STEPS=2"
set "VICTORY_CARD_AWAKE=1"
set "VICTORY_CARD_REHASH_RUNS=1"
set "VICTORY_PLACED_ORDER=1"
set "VICTORY_FETCH_CHECK=1"
set "VICTORY_INDIRECT_WINDOW=0"
set "VICTORY_INDIRECT_BATCH=1"
set "VICTORY_HOLES_ONCE=30"
set "VICTORY_FILE_CACHE=1"
set "VICTORY_WC_NO_BACK=1"
set "VICTORY_CLOSED_PLAN=1"
set "VICTORY_PORT_JOURNAL=1"
set "VICTORY_PORT_GUARD=1"
set "VICTORY_PORT_DESCRIPTORS=0"
set "VICTORY_SWEEP_ASYNC=1"

rem === Textures ===
set "VICTORY_TEXTURE_NO_WAIT=1"
set "VICTORY_TEXTURE_LOOK_MS=350"
set "VICTORY_TEXTURE_AWAY_MS=10000"
set "VICTORY_TEXTURE_KEEP_PERCENT=40"
set "VICTORY_TEXTURE_STAGE_MB=64"
set "VICTORY_SHOW_AFTER=1"
set "VICTORY_KEEP_SHOWN=2"

rem === Shaders and pipelines (library in cache\, built before the game) ===
set "VICTORY_LIBRARY=1"
set "VICTORY_LIBRARY_STORE_LATER=1"
set "VICTORY_LIBRARY_SAVE_S=60"
set "VICTORY_PIPELINE_BOOK=1"
set "VICTORY_PIPELINE_WORKERS=2"
set "VICTORY_COMPUTE_WAIT_MS=5000"
set "VICTORY_COMPUTE_LATE_WAIT_MS=60"
set "VICTORY_SKIP_PIPELINES=240cb516c1af0bc3"

rem === Memory: 12 GB VRAM + 16 GB RAM without "out of memory" ===
set "VICTORY_RESIDENCY=1"
set "VICTORY_SEGMENT_TIGHT=85"
set "VICTORY_WAIT_RESIDENT=textures"
set "VICTORY_SOFT_TRIM_MIB=1280"
set "VICTORY_FILE_PHYSICAL=1"
set "VICTORY_STAGING_BAR=0"
set "VICTORY_SEND_BAR=0"
set "VICTORY_STAGING_MAX_MB=96"
set "VICTORY_STAGING_IDLE_MS=1000"
set "VICTORY_WINDOW_BUDGET_MB=96"
set "VICTORY_WINDOW_IDLE_MS=2000"
set "VICTORY_SEND_SPARE_MB=24"
set "VICTORY_SCRATCH_SPARE_MB=16"
set "VICTORY_READ_KEEP_MB=16"
set "VICTORY_CARD_BUFFERS_MIN_KB=256"
set "VICTORY_CARD_BUFFERS_MB=1280"
set "VICTORY_CARD_ROOM_FOR_TARGETS_MB=1536"
set "VICTORY_KEEP_FREED=0"
set "VICTORY_LIST_IDLE_MOST=128"
set "VICTORY_LIST_IDLE_TRIM_S=30"
set "VICTORY_LATE_WAIT_LISTS=128"
set "VICTORY_BURY_LAG=4"
set "VICTORY_SNAPSHOT_POOL=24"
set "VICTORY_MEMORY_MAP=0"

rem === Controls, panel and conveniences ===
rem DualSense / DualShock 4 read directly (USB or Bluetooth, with rumble), no DSX or Steam needed
set "VICTORY_PS_PADS=auto"
rem skips the intro videos until the world loads
set "VICTORY_SKIP_INTRO=1"
rem keyboard and mouse (F2 or ~ = mouse-look), fps panel (F3)
set "VICTORY_KBM_PC=1"
set "VICTORY_PANEL=1"
set "VICTORY_PANEL_POS=top-right"

rem === This PC's settings: settings.bat -> tuned.bat -> bigc-env.bat (later wins) ===
if exist "%ROOT%\settings.bat" call "%ROOT%\settings.bat"

echo ============================================================================
echo  Big C  ^|  Series S 1080p  ^|  frame generation on
echo  F2 or ~ = mouse-look  ^|  F3 = fps panel
echo ============================================================================

rem --- builds the pipelines the game asked for in earlier sessions (only the missing ones) ---
echo  Building missing pipelines (nothing the first time; later only the new ones)...
pushd "%ROOT%"
"%XEN_EXE%" warm --used --jobs 10
popd

rem --- game mode (optional): closes useless programs and services; reopens Explorer at the end ---
if "%XEN_GAME_MODE%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\game-mode.ps1"

rem --- session record in logs\ : emulator log + CPU/RAM/VRAM every 5 s ---
for /f %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm-ss"') do set "XEN_TS=%%t"
set "XEN_LOG=%ROOT%\logs\%XEN_TS%"
> "%XEN_LOG%.info" echo profile=bigc
>> "%XEN_LOG%.info" set VICTORY_
set "NO_COLOR=1"
echo  Recording the session to system\logs\%XEN_TS%.log (this window stays quiet while you play)
start "" /MIN powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%ROOT%\collect-stats.ps1" -Out "%XEN_LOG%.csv"

rem --- borderless fullscreen and hidden cursor ---
start "" /MIN powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%ROOT%\fullscreen.ps1"

pushd "%ROOT%"
start "" /WAIT /B "%XEN_EXE%" run --console series-s "%GAME_EXE%" --execute >"%XEN_LOG%.log" 2>&1
popd

if "%XEN_GAME_MODE%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%\game-mode.ps1" -Restore
rem keeps the 40 newest sessions
powershell -NoProfile -Command "Get-ChildItem -LiteralPath '%ROOT%\logs' -File | Where-Object { $_.Extension -in '.log','.csv','.info' } | Sort-Object LastWriteTime -Descending | Select-Object -Skip 120 | Remove-Item"
echo  Session recorded: system\logs\%XEN_TS%.log
pause
