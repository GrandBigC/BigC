# ============================================================================
#  Big C's Build  -  GUI launcher for the VIctory AMD build (eikkapine base)
#  PowerShell 5.1 + WPF, no downloads, no extra dependencies.
#
#  Start it with "Big C.bat (one folder up)" (next to this file).
#
#  How it fits into the existing .bat chain (nothing there is replaced):
#    start.bat -> start.bat -> settings.bat -> tuned.bat -> bigc-env.bat (ours, last, wins)
#  The launcher writes system\bigc-env.bat at every PLAY / PRE-HEAT with ONLY the values
#  that differ from the .bat chain, then starts the chain. settings.bat calls it last, only when
#  XEN_BIGC=1, which only this launcher sets. The plain .bat files keep working unchanged.
#
#  Self-test without a window (never touches the system folder, never starts anything):
#    powershell -NoProfile -ExecutionPolicy Bypass -STA -File BigC.ps1 -DryRun -OutDir C:\some\folder [-Set "VICTORY_AMBIENT=1.0;RT=1;CONSOLE=series-x"]
# ============================================================================
param(
    [switch]$DryRun,
    [string]$OutDir = '',
    [string[]]$Set = @(),
    [switch]$SelfTest     # builds the real window and controls, drives the handlers, never shows it, never launches anything
)

$ErrorActionPreference = 'Stop'
$Inv = [Globalization.CultureInfo]::InvariantCulture
$Star = [string][char]0x2605

# ---------------------------------------------------------------------------
#  Paths (everything relative to this file; the project folder is the parent)
# ---------------------------------------------------------------------------
$Here       = Split-Path -Parent $MyInvocation.MyCommand.Path
$Project    = Split-Path -Parent $Here
$Sys      = $Here
$ProfileDir = Join-Path $Here 'profiles'
$TempDir    = Join-Path $env:TEMP 'BigC'
$PlayBatName = 'start.bat'
$NewExeName  = 'BigC-Engine.exe'
$HookLine    = 'if defined XEN_BIGC if exist "%~dp0bigc-env.bat" call "%~dp0bigc-env.bat"'
$HookComment = 'rem Only set by BigC.ps1 (GUI launcher): its chosen overrides, written at each launch; wins over everything above.'

# ---------------------------------------------------------------------------
#  OPTION TABLE  -  add a row here and it shows up in the window.
#  Tab     : which tab it goes on (tabs appear in first-seen order)
#  Group   : optional heading inside the tab
#  Env     : the environment variable (VICTORY_... read by the game layer)
#  Type    : bool | choice | slider | text
#  Default : today's proven value = what start.bat + settings.bat + tuned.bat give.
#            '' means "not set" (the exe uses its own code default).
#  bool    : On / Off = the value written when checked / unchecked ('' = not set)
#  choice  : Values = 'value|label' strings ('' value = not set)
#  slider  : Min / Max / Step / Format
#  Proven  : $true = measured or in daily use on this PC (star in the tooltip)
#  Apply   : (bool only) other options to set when checked; they go back to the .bat values when unchecked
# ---------------------------------------------------------------------------
$Options = @(
    # ---- Performance ----
    @{ Tab='Performance'; Env='VICTORY_FRAME_INTERVAL_MS'; Label='Frame clock'; Type='choice'; Default='16.667'; Proven=$true
       Values=@('16.667|60 fps speed (normal)','33.333|30 fps cap (steadier)','0|no cap')
       Tip='Game speed clock. 60 (normal) is what we always use. 30 locks the game at 30 fps: steadier, but slower.' }
    @{ Tab='Performance'; Env='VICTORY_FIDELITYFX_FRAMEGEN'; Label='Frame generation'; Type='choice'; Default='1'; Proven=$true
       Values=@('1|FSR 3 frame gen (normal, proven)','4|ML frame gen (not on RX 6000 cards: same as FSR 3)','0|off (no fake frames)')
       Tip='Makes extra in-between frames so the game looks about twice as smooth. Controls do not get faster. Below about 25 real fps it can smear. ML only works on RX 9000 cards; on your card it is the same as FSR 3.' }
    @{ Tab='Performance'; Env='VICTORY_FRAMEGEN_HUDLESS'; Label='Frame gen without the HUD'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Frame generation skips the HUD, so the map and text stay sharp. Leave on.' }
    @{ Tab='Performance'; Env='VICTORY_FRAMEGEN_AHEAD'; Label='Frame gen present ahead'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Sends the made-up frame out early. Always on here. Only turn off if you chase a crash.' }
    @{ Tab='Performance'; Env='VICTORY_VSYNC'; Label='V-sync'; Type='bool'; On='1'; Off='0'; Default='0'; Proven=$true
       Tip='Off since 2026-11-30: with it on, frame generation got stuck at 60 Hz steps on your 144 Hz screen.' }
    @{ Tab='Performance'; Env='VICTORY_ALLOW_TEARING'; Label='Allow tearing'; Type='bool'; On='1'; Off='0'; Default='1'; Proven=$true
       Tip='Shows frames as soon as they are ready. Good for FreeSync screens. Goes with V-sync off.' }
    @{ Tab='Performance'; Env='VICTORY_LIST_IDLE_MOST'; Label='Idle command lists kept'; Type='choice'; Default='1024'; Proven=$true
       Values=@('128|128 (old setting, more stutter)','512|512 (game default)','1024|1024 (measured best here)','2048|2048')
       Tip='Keeps graphics work buffers ready instead of making new ones. 1024 gave +9-16% fps and fewer stutters in our tests. No downside seen.' }
    @{ Tab='Performance'; Env='VICTORY_PIPELINE_WORKERS'; Label='Shader build threads in game'; Type='choice'; Default='3'
       Values=@('1|1','2|2','3|3 (normal)','4|4','6|6')
       Tip='CPU threads that build missing shaders while you play. More = fewer stutters in new places, but less CPU for the game. Better: use Pre-heat and keep this at 3.' }
    @{ Tab='Performance'; Env='VICTORY_THIN_THREADS'; Label='List translator threads'; Type='choice'; Default='6'
       Values=@('3|3','4|4','6|6 (normal)','8|8')
       Tip='CPU threads that turn console graphics into PC graphics. 6 fits your 6-core CPU. 8 was not tested.' }
    @{ Tab='Performance'; Env='VICTORY_SKIP_INTRO'; Label='Skip the intro videos'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Skips the intro videos.' }

    # ---- Display ----
    @{ Tab='Display'; Env='VICTORY_OUTPUT'; Label='Output resolution'; Type='choice'; Default=''
       Values=@('|game setting (normal)','1280x720|1280x720 (fastest, blurry)','1664x936|1664x936 (faster)','1920x1080|1920x1080','2560x1440|2560x1440 (Series X only, heavy)','3840x2160|3840x2160 (Series X only, heaviest)')
       Tip='The size of the picture the game makes (VICTORY_OUTPUT). Only these 5 sizes exist in the game. Series S draws the world at 2/3 of this and FSR upscales it (1080p = 1280x720 drawn). Series S crashes at start above 1080p (its back buffer memory is too small), so the launcher leaves 1440p/4K out on Series S. Series X draws at the full size (1440p tested 2026-12-04: works, about 10 real fps on an RX 6700 XT). Lower = more fps where the graphics card is the limit (standing, indoors); little change while driving (the CPU is the limit there).' }
    @{ Tab='Display'; Env='VICTORY_FSR_VERSION'; Label='Upscaler version'; Type='choice'; Default=''
       Values=@('|FSR 4 when the card offers it (normal)','3|FSR 3.1 (lighter, a bit softer)')
       Tip='Which AMD upscaler sharpens the picture. FSR 4 looks best; FSR 3.1 costs less on RX 6000 cards.' }
    @{ Tab='Display'; Env='VICTORY_UPSCALER'; Label='Series X upscaler'; Type='choice'; Default=''
       Values=@('|automatic (Series X: AMD FSR, so frame gen works)','6|game''s own upscaler (Series X: no frame gen)','7|AMD FSR always')
       Tip='Series X normally uses the game''s own upscaler, and frame gen cannot hook into that. Automatic writes VICTORY_UPSCALER=7 when Console is Series X (tested 2026-12-04: frame gen on, about 12 real / 25 shown fps). On Series X AMD FSR draws at the full output size (no upscale), so it is heavier than Series S. Series S is not changed.' }

    # ---- Graphics & Lighting ----
    @{ Tab='Graphics & Lighting'; Env='VICTORY_AMBIENT'; Label='Ambient light (indoors fill)'; Type='slider'; Min=0.5; Max=1.5; Step=0.05; Format='0.##'; Default='0.75'
       Tip='Fake light used while ray tracing is off. It is the only light inside buildings. 0.75 = normal. Rooms too dark? Try 1.0. Too high looks flat.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_AMBIENT_SHADE'; Label='Crease shading'; Type='choice'; Default=''
       Values=@('|code default (1.0 strength, 0.6 m)','0,0.6|off (test for the black blotches)','0.5,0.6|half strength')
       Tip='Darkens corners and the ground near objects. Half strength or off can remove black patches on walls and ground (being tested 2026-12-01).' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_AMBIENT_AIR'; Label='Lit-air haze cap'; Type='slider'; Min=0.5; Max=3; Step=0.1; Format='0.##'; Default='1.5'
       Tip='Limits the glowing haze inside rooms. 1.5 = normal.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_AMBIENT_REFLECT'; Label='Sky in missed reflections'; Type='slider'; Min=0.5; Max=2; Step=0.1; Format='0.##'; Default='1.0'
       Tip='Limits how much sky shows in reflections. 1.0 = normal.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_KEEP_SHOWN'; Label='Waiting texture slot shows'; Type='choice'; Default='1'
       Values=@('0|0 = nothing (black)','1|1 = the old texture (default: part of the car fix)','2|2 = any texture of the same size (may cause the invisible car bug)')
       Tip='What a surface shows while its real picture is still loading. 2 = normal, may show a wrong picture for a moment (suspect for invisible cars after a crash). 1 = only a close match.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_PANEL'; Label='Fps panel (F3)'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Small fps and memory box in the corner. F3 in game turns it on and off.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_PANEL_POS'; Label='Panel corner'; Type='choice'; Default='top-right'
       Values=@('top-left|top left','top-right|top right','bottom-left|bottom left','bottom-right|bottom right')
       Tip='Corner for the fps box.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_PANEL_STYLE'; Label='Fps box style'; Type='choice'; Default='bigc'
       Values=@('|classic','bigc|Big C (neon)')
       Tip='Look of the fps box. Big C = dark purple, pink border, big pink fps number, teal labels.' }
    @{ Tab='Graphics & Lighting'; Group='Ray tracing (experimental, never run on this PC yet)'; Env='VICTORY_BVH_BUILDER'; Label='Ray tracing (experimental)'; Type='bool'; On='1'; Off=''; Default=''
       Apply=@{ VICTORY_MEMORY_CARD_MB='1024'; VICTORY_AMBIENT_RT='1.5'; VICTORY_TEXTURE_MAX='512'; VICTORY_CARD_BUFFERS_MB='768'; VICTORY_WINDOWS_BAR_MB='512'; VICTORY_BVH_QUARANTINE='1'; VICTORY_TEXTURE_KEEP='0' }
       Tip='WARNING, test only. Turns on ray tracing (real light and reflections). Looks great but slower (about 10-14 fps standing) and can crash. Pre-heat first. Ticking it also sets the memory-saving RT settings; unticking puts them back. Stop if the game crashes or goes very slow.' }
    @{ Tab='Graphics & Lighting'; Group='Faster memory checks (test)'; Env='VICTORY_ASK_SPREAD'; Label='Spread the memory checks (test)'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Test switch: spreads out memory checks over the frame. Not tested yet. Watch fps and the picture.' }
    @{ Tab='Graphics & Lighting'; Group='Faster memory checks (test)'; Env='VICTORY_ASK_NORESET'; Label='Do not reset the memory checks (test)'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Test switch: keeps memory check results between frames. Not tested yet. Watch fps and the picture.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_MEMORY_CARD_MB'; Label='RT structures on the card (MB)'; Type='choice'; Default=''
       Values=@('|code default 4096','512|512','1024|1024 (for ray tracing)','2048|2048')
       Tip='Video memory for ray tracing. Only matters with ray tracing on. Try 512 if video memory runs out.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_AMBIENT_RT'; Label='Ambient floor with RT on'; Type='choice'; Default=''
       Values=@('|not set (base light off when RT is on)','1.0|1.0','1.5|1.5 (for ray tracing)')
       Tip='With ray tracing on: keeps the fake light as a floor so rooms are not pitch black. Empty = pure ray tracing.' }
    @{ Tab='Graphics & Lighting'; Env='VICTORY_BVH_QUARANTINE'; Label='RT quarantine (first run only)'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Safe first ray-tracing run: it cannot break the game, but the picture will not be right yet. Only for measuring. Turn off for the second run.' }

    # ---- Textures / VRAM ----
    @{ Tab='Textures / VRAM'; Env='VICTORY_TEXTURE_MAX'; Label='Biggest texture side'; Type='choice'; Default='1024'; Proven=$true
       Values=@('1024|1024 = sharp (normal for 12 GB)','512|512 = blurrier, saves VRAM (good for RT)','0|full size (16 GB cards only)')
       Tip='Texture sharpness. 1024 = sharp (normal for 12 GB cards). 512 = blurrier but saves video memory (used for ray tracing).' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_TEXTURE_ROOM_PERCENT'; Label='Texture room (% of VRAM)'; Type='slider'; Min=50; Max=97; Step=1; Format='0'; Default='75'; Proven=$true
       Tip='How full video memory may get with textures. 75 = right for 12 GB. Lower broke textures; do not go lower.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_TEXTURE_KEEP_PERCENT'; Label='Texture keep (% of VRAM)'; Type='slider'; Min=40; Max=95; Step=1; Format='0'; Default='60'; Proven=$true
       Tip='How far textures get cleared out when memory is full. 60 = right for 12 GB.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_ROOM_FOR_TARGETS_MB'; Label='VRAM kept for render targets (MB)'; Type='choice'; Default='2560'
       Values=@('1536|1536 (frees 1 GB)','2048|2048','2560|2560 (normal)','3072|3072')
       Tip='Video memory kept free for the screen picture. Lower gives textures more room. Not tested much.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_BUFFERS_MB'; Label='Card copies of title buffers (MB)'; Type='choice'; Default='1024'
       Values=@('512|512','768|768 (for ray tracing)','1024|1024 (normal)','1280|1280 (old setting)')
       Tip='Video memory for game data copies. 1024 = normal, 768 for ray tracing.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_WINDOWS_MB'; Label='Card windows (MB)'; Type='choice'; Default='768'
       Values=@('512|512','768|768 (normal)','1024|1024')
       Tip='Video memory for other game data. 768 = normal.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_WINDOWS_PERCENT'; Label='Card windows (% cap)'; Type='slider'; Min=50; Max=90; Step=5; Format='0'; Default='70'
       Tip='Limit for that data in percent. Keep 70; higher ran out of memory.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_WINDOWS_BAR_MB'; Label='BAR windows (MB)'; Type='choice'; Default='1024'
       Values=@('512|512 (for ray tracing)','768|768','1024|1024 (normal)')
       Tip='Fast video memory window. 1024 = normal, 512 for ray tracing.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_PC_HOLES'; Label='Texture overflow fix'; Type='bool'; On='1'; Off=''; Default='1'; Proven=$true
       Tip='Texture fix: fills empty gaps in video memory. Measured: more fps, far fewer stutters, no more blank textures. Keep on.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_ROOM_FOR_TARGETS_SETTLE_MS'; Label='Targets reserve settle time'; Type='choice'; Default='20000'; Proven=$true
       Values=@('|off','10000|10 s','20000|20 s (normal)','30000|30 s')
       Tip='Texture fix part: after 20 s it gives spare screen memory to textures.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_SHOWN_WHEN_FULL'; Label='Keep old texture view when card is full'; Type='bool'; On='1'; Off='0'; Default='0'; Proven=$true
       Tip='Texture fix part: shows the old picture instead of a blank one when video memory is full. Keep on.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_FILE_PHYSICAL'; Label='Title memory backing'; Type='choice'; Default='0'
       Values=@('0|RAM (normal)','1|file on disk (16 GB PCs)','auto|auto')
       Tip='Where the console memory lives. RAM (off) is fast. A disk file gave big stutters.' }

    # ---- Input ----
    @{ Tab='Input'; Env='VICTORY_KBM_PC'; Label='Keyboard + mouse (PC layout)'; Type='bool'; On='1'; Off='0'; Default='1'; Proven=$true
       Tip='Keyboard and mouse controls: WASD, mouse look, F = car mode. F2 or ~ frees the mouse, Esc or P unlock.' }
    @{ Tab='Input'; Env='VICTORY_MOUSE_SENS'; Label='Mouse sensitivity'; Type='slider'; Min=0.1; Max=5; Step=0.05; Format='0.##'; Default='2.0'
       Tip='Mouse speed. 2.0 = normal for the old stick mouse. With Native mouse camera on, start around 0.8 and adjust.' }
    @{ Tab='Input'; Env='VICTORY_MOUSE_INVERT_Y'; Label='Invert mouse Y'; Type='bool'; On='1'; Off='0'; Default='0'
       Tip='Mouse forward looks down.' }
    @{ Tab='Input'; Env='VICTORY_NATIVE_KEYS'; Label='Real PC keys (new)'; Type='bool'; On='1'; Off='0'; Default='0'
       Tip='New 2026-12-01. Keys go to the game actions like on PC: Shift sprint, Space jump, Ctrl crouch, Q cover, R reload, F car, E interact, Tab weapon wheel, mouse wheel = next weapon. The Key bindings file below is ignored while this is on. Untick if keys act strange or the game crashes.' }
    @{ Tab='Input'; Env='VICTORY_NATIVE_MOUSE'; Label='Native mouse camera (best, new)'; Type='bool'; On='1'; Off='0'; Default='0'
       Tip='New 2026-12-01. The mouse turns the game camera directly, 1:1, no stick braking. Mouse speed and up/down speed still apply. Weapon wheel still uses the mouse. Untick if the camera acts strange or the game crashes.' }
    @{ Tab='Input'; Env='VICTORY_MOUSE_RAW'; Label='Raw mouse (1:1, new)'; Type='bool'; On='1'; Off=''; Default=''
       Tip='New 2026-12-01. Reads the mouse directly: no Windows acceleration, same turn for the same hand move at any fps, fast flicks no longer hit a speed limit so early. Try it first. If small moves do nothing, set the dead zone below to 0.16.' }
    @{ Tab='Input'; Env='VICTORY_MOUSE_SENS_Y'; Label='Mouse up/down speed (x left/right)'; Type='slider'; Min=0.3; Max=2; Step=0.05; Format='0.##'; Default='1.0'
       Tip='Up/down speed compared to left/right. 1.0 = same. Lower if looking up and down feels too fast.' }
    @{ Tab='Input'; Env='VICTORY_MOUSE_DEADZONE'; Label='Raw mouse dead zone fix'; Type='choice'; Default=''
       Values=@('|off (normal)','0.1|0.10','0.16|0.16 (try this if tiny moves do nothing)','0.2|0.20')
       Tip='Only with raw mouse. Pushes tiny mouse moves past the game stick dead zone so slow aiming works.' }
    @{ Tab='Input'; Env='VICTORY_KEYMAP'; Label='Key bindings file'; Type='choice'; Default=''
       Values=@('|built-in keys (normal)',((Join-Path $Here 'keymap-default.txt') + '|my keymap file (keymap-default.txt)'))
       Tip='Pick the file to use your own keys. Edit system\keymap-default.txt in Notepad: one line per key, like SPACE=A. KEY=NONE removes a key. Starts as a copy of the normal keys.' }
    @{ Tab='Input'; Env='VICTORY_CAR_AIM'; Label='Right mouse button in a car'; Type='choice'; Default='RB'
       Values=@('LB|LB','RB|RB (default; same as Q handbrake)','LT|LT','RT|RT','A|A','B|B','X|X','Y|Y')
       Tip='Which controller button the right mouse button presses in a car (after F). RB is also the handbrake (Q).' }
    @{ Tab='Input'; Env='VICTORY_CAR_FIRE'; Label='Left mouse button in a car'; Type='choice'; Default='RT'
       Values=@('LB|LB','RB|RB','LT|LT','RT|RT (default)','A|A','B|B','X|X','Y|Y')
       Tip='Which controller button the left mouse button presses in a car, only while the right button is held.' }
    @{ Tab='Input'; Env='VICTORY_ONE_PAD'; Label='Merge keyboard, mouse and pads'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Keyboard, mouse and controllers act as one controller. Leave on.' }

    # ---- Experimental ----
    @{ Tab='Experimental'; Group='Car fixes (on by default)'; Env='BIGC_CAR_CRASH_TEST'; Label='Car crash fix'; Type='preset'; Default='1'
       Apply=@{ VICTORY_KEEP_SHOWN='1'; VICTORY_SHOWN_WHEN_FULL='0' }
       Tip='Stops cars turning invisible after a crash (shows the old texture while a new one loads). On by default since 2026-12-02: 4 long tests, 0 crashes.' }
    @{ Tab='Experimental'; Group='Car fixes (on by default)'; Env='VICTORY_WC_NO_BACK_MIN_KB'; Label='Copy-back fix'; Type='bool'; On='256'; Off=''; Default='256'
       Tip='Second fix for invisible cars. On by default since 2026-12-02 (0 crashes in tests); costs a little CPU, fps measured the same.' }
    @{ Tab='Experimental'; Group='Tests (one at a time, off by default)'; Env='VICTORY_TEXTURE_KEEP'; Label='Let idle host texture copies go'; Type='choice'; Default=''
       Values=@('|keep them (normal)','0|0 = free after about 5 s idle (frees memory for ray tracing)')
       Tip='Frees about 2.4 GB video memory, costs some fps while moving. Used for ray tracing.' }
    @{ Tab='Experimental'; Env='VICTORY_BAKE_TEXTURES_MS'; Label='Texture bake pass (ms)'; Type='choice'; Default=''
       Values=@('|1500 (normal)','100|100 (test, watch character textures)','500|500')
       Tip='How often early textures get prepared. 100 = test value from a research report. Not tested here.' }
    @{ Tab='Experimental'; Env='VICTORY_LATE_WAIT_LISTS'; Label='Lists in flight before settling'; Type='choice'; Default='128'
       Values=@('128|128 (normal)','256|256 (test)')
       Tip='How much graphics work may queue up before waiting. 256 = untested idea, low risk.' }
    @{ Tab='Experimental'; Env='VICTORY_WINDOW_IDLE_MS'; Label='Window copy idle time (ms)'; Type='choice'; Default='2000'
       Values=@('2000|2000 (normal)','10000|10000','30000|30000')
       Tip='How long unused game data copies are kept. Longer may cut driving stutter, uses more RAM. Not tested.' }
    @{ Tab='Experimental'; Env='VICTORY_TEXTURES_IN_PC'; Label='Texture overflow to RAM (arm B)'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Textures that do not fit go to PC RAM instead of being dropped. Slower. Not tested yet.' }
    @{ Tab='Experimental'; Env='VICTORY_TEXTURES_BACK'; Label='Bring overflowed textures back'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Goes with the one above: moves those textures back to video memory when room appears.' }

    # ---- Debug ----
    @{ Tab='Debug'; Env='VICTORY_LOG'; Label='Log level'; Type='choice'; Default='info'
       Values=@('info|info (normal)','warn|warn (quieter)','debug|debug (huge log)')
       Tip='How much the game writes to its log files.' }
    @{ Tab='Debug'; Env='VICTORY_DROP_LOG'; Label='Log dropped draws per reason'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Logs which shaders are missing. For bug hunting.' }
    @{ Tab='Debug'; Env='VICTORY_CARD_CENSUS'; Label='VRAM copies census'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Logs what fills video memory every 5 s. Costs a little speed. For bug hunting.' }
    @{ Tab='Debug'; Env='VICTORY_CARD_ACCOUNTING'; Label='Texture slot accounting when full'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Logs texture handling when video memory is full. For bug hunting.' }
    @{ Tab='Debug'; Env='VICTORY_WC_STATS'; Label='Write-combined traffic stats'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Logs memory copy traffic. For bug hunting.' }
    @{ Tab='Debug'; Env='VICTORY_PHASE2_PROFILE'; Label='Thread timing profile'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Logs detailed timing. Costs speed. For bug hunting.' }
    @{ Tab='Debug'; Env='VICTORY_FRAME_TIMES_FILE'; Label='Frame times to CSV (full path)'; Type='text'; Default=''
       Tip='File path to save every frame time to. Empty = off.' }
)

# Plain-words line shown under each option (Advanced mode). Hover still shows the full technical tip.
$Plain = @{
    'VICTORY_FRAME_INTERVAL_MS' = 'Frame cap. 60 = aim for 60 fps (normal). 30 = steadier but lower top speed.'
    'VICTORY_FIDELITYFX_FRAMEGEN' = 'Fake in-between frames: looks about twice as smooth, controls do not get faster. FSR 3 = proven. ML needs an RX 9000 card; on RX 6000/7000 the driver refuses it and FSR 3 runs instead (seen in the log 2026-12-01).'
    'VICTORY_FRAMEGEN_HUDLESS' = 'Keeps the map and HUD text sharp when frame gen is on. Leave on.'
    'VICTORY_FRAMEGEN_AHEAD' = 'Small frame gen timing tweak. Leave on.'
    'VICTORY_VSYNC' = 'Stops screen tearing lines but adds input lag and can cut fps. Off is normal here.'
    'VICTORY_ALLOW_TEARING' = 'Lets frames show the moment they are ready (less lag). Leave on.'
    'VICTORY_LIST_IDLE_MOST' = 'Keeps ready-made drawing work around to reuse instead of rebuilding it. Proven +1.5 fps. Leave at 1024.'
    'VICTORY_PIPELINE_WORKERS' = 'How many CPU cores build missing graphics effects while you play. More = shorter freezes when something new shows up, but less CPU left for the game.'
    'VICTORY_THIN_THREADS' = 'How many CPU cores turn the console graphics into PC graphics. 6 is right for your CPU.'
    'VICTORY_SKIP_INTRO' = 'Skips the logo videos at start.'
    'VICTORY_OUTPUT' = 'Picture size. Lower = more fps when the graphics card is the limit. 1080p is the sharp normal; 936p is a good fps step down.'
    'VICTORY_FSR_VERSION' = 'FSR 4 looks best. FSR 3.1 is lighter on RX 6000 cards.'
    'VICTORY_UPSCALER' = 'Leave on automatic: on Series X it switches to AMD FSR so frame gen works.'
    'VICTORY_AMBIENT' = 'How bright the base light is. Raise it if rooms and interiors look too dark.'
    'VICTORY_AMBIENT_SHADE' = 'Darkens corners and creases. Try OFF if you see black blotches on walls or ground.'
    'VICTORY_AMBIENT_AIR' = 'How bright glowing fog and haze can get. Lower = clearer, less foggy air.'
    'VICTORY_AMBIENT_REFLECT' = 'How much sky color shows up in shiny surfaces (cars, windows, water). Higher = shinier.'
    'VICTORY_KEEP_SHOWN' = 'What a surface shows while its picture is still loading: black, the old picture, or any picture of the same size. The last one may cause the invisible car bug.'
    'VICTORY_PANEL' = 'Shows the fps counter. Press F3 in game to hide or show it.'
    'VICTORY_PANEL_POS' = 'Which corner the fps counter sits in.'
    'VICTORY_PANEL_STYLE' = 'Look of the fps counter.'
    'VICTORY_NATIVE_MOUSE' = 'Mouse moves the camera directly. Best mouse feel.'
    'VICTORY_NATIVE_KEYS' = 'Standard PC keys (Shift sprint, Q cover...).'
    'VICTORY_BVH_BUILDER' = 'Ray tracing: real light, shadows and reflections. Gorgeous, lower fps, experimental, may crash.'
    'VICTORY_ASK_SPREAD' = 'Test idea for less stutter. Unproven, try it and see.'
    'VICTORY_ASK_NORESET' = 'Test idea for less stutter. Unproven, try it and see.'
    'VICTORY_MEMORY_CARD_MB' = 'Video memory set aside for ray tracing data. 1024 = the RT recipe.'
    'VICTORY_AMBIENT_RT' = 'With RT on: keeps a minimum base light so dark places are not pitch black. 1.5 = the RT recipe.'
    'VICTORY_BVH_QUARANTINE' = 'RT safety mode for the first try: less crash risk, the picture may be a bit off.'
    'VICTORY_TEXTURE_MAX' = 'Texture sharpness. 1024 = sharp (normal). 512 = blurrier but saves video memory (good for RT).'
    'VICTORY_TEXTURE_ROOM_PERCENT' = 'Your graphics card has 12 GB of memory. This is how full it can get with textures (pictures on things) before old ones are thrown out. 75 is right. Lower broke textures before.'
    'VICTORY_TEXTURE_KEEP_PERCENT' = 'When the card is full, old textures are thrown out until it is only this full. Works together with the slider above.'
    'VICTORY_CARD_ROOM_FOR_TARGETS_MB' = 'Graphics card memory saved for the image of each frame (the screen itself, shadows, lighting). Too low = glitches. Leave it unless testing.'
    'VICTORY_CARD_BUFFERS_MB' = 'Graphics card memory for game data like models and positions. Lower = more room for textures and ray tracing, but maybe slower.'
    'VICTORY_CARD_WINDOWS_MB' = 'Graphics card memory for copies of the game''s console memory. Leave it unless testing.'
    'VICTORY_CARD_WINDOWS_PERCENT' = 'Upper limit for the setting above, as % of graphics card memory. Leave it.'
    'VICTORY_WINDOWS_BAR_MB' = 'A fast lane where CPU and graphics card share memory. Lower = more room for ray tracing.'
    'VICTORY_PC_HOLES' = 'Proven fix: stops blank / missing textures when video memory is full. Leave on.'
    'VICTORY_CARD_ROOM_FOR_TARGETS_SETTLE_MS' = 'Part of the blank-texture fix. Waits 20 seconds after loading before deciding how memory is split. Leave it.'
    'VICTORY_SHOWN_WHEN_FULL' = 'Part of the texture fix: shows the old texture instead of a blank one when memory is full. Leave on.'
    'VICTORY_FILE_PHYSICAL' = 'Where the fake console memory lives. RAM = fast (you have 32 GB, keep this). Disk = only for weak PCs, causes big freezes.'
    'VICTORY_KBM_PC' = 'Keyboard and mouse with PC-style controls.'
    'VICTORY_MOUSE_SENS' = 'Mouse speed.'
    'VICTORY_MOUSE_INVERT_Y' = 'Flips mouse up / down.'
    'VICTORY_MOUSE_RAW' = 'Mouse reads 1:1, no Windows acceleration. Try this if aiming feels weird.'
    'VICTORY_MOUSE_SENS_Y' = 'Up/down mouse speed compared to left/right.'
    'VICTORY_MOUSE_DEADZONE' = 'Only with raw mouse: makes tiny mouse moves count.'
    'VICTORY_KEYMAP' = 'Use your own key bindings from a text file.'
    'VICTORY_CAR_AIM' = 'Which controller button right-click acts as while driving.'
    'VICTORY_CAR_FIRE' = 'Which controller button left-click acts as while driving.'
    'VICTORY_ONE_PAD' = 'Keyboard, mouse and controller all work at once as one player. Leave on.'
    'BIGC_CAR_CRASH_TEST' = 'Fix for cars going invisible after a crash. On by default. May show a few grey / black surfaces for a moment.'
    'VICTORY_WC_NO_BACK_MIN_KB' = 'Second fix for cars vanishing after a crash. On by default; fps measured the same.'
    'VICTORY_TEXTURE_KEEP' = 'Throws out spare copies of textures nobody is using. Frees about 2.4 GB of graphics memory, costs some fps. Ray tracing uses it.'
    'VICTORY_BAKE_TEXTURES_MS' = 'Test: how often skin and clothes textures get prepared. Lower might fix freezes when people appear.'
    'VICTORY_LATE_WAIT_LISTS' = 'Test: how much drawing work can pile up before the game waits. Untested idea.'
    'VICTORY_WINDOW_IDLE_MS' = 'Test: how long unused memory copies are kept around. Longer might mean less stutter while driving, uses more RAM.'
    'VICTORY_TEXTURES_IN_PC' = 'Test: when graphics memory is full, put extra textures in normal RAM. Did not help before.'
    'VICTORY_TEXTURES_BACK' = 'Test: brings those textures back to video memory later. Goes with the one above.'
    'VICTORY_LOG' = 'How much gets written to the log files. Only for finding bugs.'
    'VICTORY_DROP_LOG' = 'Bug hunting: logs why things did not get drawn.'
    'VICTORY_CARD_CENSUS' = 'Bug hunting: logs what fills video memory.'
    'VICTORY_CARD_ACCOUNTING' = 'Bug hunting: logs texture memory when it is full.'
    'VICTORY_WC_STATS' = 'Bug hunting: logs memory traffic.'
    'VICTORY_PHASE2_PROFILE' = 'Bug hunting: logs thread timings.'
    'VICTORY_FRAME_TIMES_FILE' = 'Saves every frame time to a file, for measuring.'
}

# The non-env choices that also live in profiles.
$ConsoleChoices = @('series-s|Series S (normal)', 'series-x|Series X (heavier; frame gen works with AMD FSR)')
$JobsChoices    = @('4|4 cores (background use)', '8|8 cores (PC stays usable)', '12|12 cores = all (game closed, fastest)')
$ModeChoices    = @('quick|Quick (minutes) - only shaders used before', 'full|Full (hours, once; resumes) - every shader')

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Get-Field($h, $name, $default) { if ($h.ContainsKey($name)) { $h[$name] } else { $default } }

function ConvertTo-Crlf([string[]]$lines) { ($lines -join "`r`n") + "`r`n" }

function Write-AsciiFile([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, [Text.Encoding]::ASCII)
}

function Test-SameValue($opt, $a, $b) {
    if ($opt.Type -eq 'slider') {
        $da = 0.0; $db = 0.0
        if ([double]::TryParse([string]$a, [Globalization.NumberStyles]::Float, $Inv, [ref]$da) -and
            [double]::TryParse([string]$b, [Globalization.NumberStyles]::Float, $Inv, [ref]$db)) {
            return ([math]::Abs($da - $db) -lt 1e-6)
        }
    }
    return ([string]$a -eq [string]$b)
}

function Format-Number($opt, $v) {
    $d = 0.0
    if (-not [double]::TryParse([string]$v, [Globalization.NumberStyles]::Float, $Inv, [ref]$d)) { $d = [double]$opt.Min }
    return $d.ToString($opt.Format, $Inv)
}

# Plain `set "NAME=value"` lines of a .bat (rem / if / for lines skipped; later lines win).
function Read-SetLines([string]$path) {
    $h = @{}
    if (-not (Test-Path -LiteralPath $path)) { return $h }
    foreach ($line in [IO.File]::ReadAllLines($path)) {
        $l = $line.Trim()
        if ($l -match '^(?i)(rem\b|::|if\b|for\b)') { continue }
        if ($l -match '^(?i)set\s+"?([A-Za-z0-9_]+)=([^"]*)"?\s*$') { $h[$matches[1].ToUpper()] = $matches[2] }
    }
    return $h
}

# What the .bat chain gives today, in its own order (later wins): start -> settings -> tuned.
function Get-ChainValues {
    $chain = @{}
    foreach ($f in @('start.bat', 'settings.bat', 'tuned.bat')) {
        $h = Read-SetLines (Join-Path $Sys $f)
        foreach ($k in $h.Keys) { $chain[$k] = $h[$k] }
    }
    return $chain
}

# ---------------------------------------------------------------------------
#  Model: Base = effective value today, State = what the window shows
# ---------------------------------------------------------------------------
$script:Base    = @{}
$script:State   = @{}
$script:Console = 'series-s'
$script:Jobs    = '8'
$script:Again   = '0'
$script:Mode    = 'quick'
$script:Ctl     = @{}      # env -> control
$script:Syncing = $false
$script:OptByEnv = @{}
foreach ($o in $Options) { $script:OptByEnv[$o.Env] = $o }

function Initialize-Model {
    $chain = Get-ChainValues
    foreach ($o in $Options) {
        if ($chain.ContainsKey($o.Env)) { $script:Base[$o.Env] = $chain[$o.Env] } else { $script:Base[$o.Env] = [string]$o.Default }
        $script:State[$o.Env] = $script:Base[$o.Env]
    }
    # Last-used overrides (written by the last PLAY / PRE-HEAT) come back.
    $prev = Read-SetLines (Join-Path $Sys 'bigc-env.bat')
    foreach ($k in $prev.Keys) { if ($script:OptByEnv.ContainsKey($k)) { $script:State[$k] = $prev[$k] } }
    # A preset checkbox (not an env itself) shows as ticked when all of its members hold its values.
    foreach ($o in $Options) {
        if ($o.Type -ne 'preset') { continue }
        $all = $true
        foreach ($k in $o.Apply.Keys) { if ([string]$script:State[$k] -ne [string]$o.Apply[$k]) { $all = $false } }
        $script:State[$o.Env] = $(if ($all) { '1' } else { '' })
    }
}

function Get-OverrideLines {
    $lines = @()
    foreach ($o in $Options) {
        if ($o.Type -eq 'preset') { continue }   # not an env: only its members are written
        $v = [string]$script:State[$o.Env]
        if (Test-SameValue $o $v $script:Base[$o.Env]) { continue }
        # Series S crashes at start above 1080p (back buffer pool too small, tested 2026-12-04): not written there.
        if ($o.Env -eq 'VICTORY_OUTPUT' -and $script:Console -ne 'series-x' -and $v -in @('2560x1440', '3840x2160')) { continue }
        $lines += ('set "{0}={1}"' -f $o.Env, $v)
    }
    # Series X: the title's own upscaler gives frame gen nothing to hook, so AMD FSR is picked unless the row says otherwise.
    if ($script:Console -eq 'series-x' -and [string]$script:State['VICTORY_UPSCALER'] -eq '') { $lines += 'set "VICTORY_UPSCALER=7"' }
    return $lines
}

function Format-BigcEnv {
    $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm', $Inv)
    $head = @(
        "rem Written by BigC.ps1 on $stamp. Called LAST by settings.bat, only when XEN_BIGC=1 (only the GUI launcher sets it).",
        'rem Only the values that differ from the .bat chain (start.bat + settings.bat + tuned.bat). Rewritten at every launch. Safe to delete.',
        "rem Console: $($script:Console)"
    )
    $lines = Get-OverrideLines
    if ($lines.Count -eq 0) { $head += 'rem (no overrides: the .bat chain values are used as they are)' }
    return (ConvertTo-Crlf ($head + $lines))
}

function Set-Value([string]$env, [string]$v) {
    $script:State[$env] = $v
    if ($script:Ctl.ContainsKey($env)) { Push-Control $script:OptByEnv[$env] $v }
}

# A row with Apply (the RT checkbox, the test presets): ticked = set its members, unticked = members back to the .bat values.
function Set-Preset($opt, [bool]$on) {
    foreach ($k in $opt.Apply.Keys) {
        if ($on) { Set-Value $k $opt.Apply[$k] } else { Set-Value $k $script:Base[$k] }
    }
}
function Set-RtPreset([bool]$on) { Set-Preset $script:OptByEnv['VICTORY_BVH_BUILDER'] $on }

function Reset-ToProven {
    foreach ($o in $Options) { Set-Value $o.Env ([string]$o.Default) }
    Set-Special 'CONSOLE' 'series-s'; Set-Special 'PREHEAT_JOBS' '8'; Set-Special 'PREHEAT_AGAIN' '0'; Set-Special 'PREHEAT_MODE' 'quick'
}

function Reset-ToChain {
    foreach ($o in $Options) { Set-Value $o.Env $script:Base[$o.Env] }
}

function Set-Special([string]$key, [string]$v) {
    switch ($key) {
        'CONSOLE'       { $script:Console = $v; if ($script:Ctl.ContainsKey('_CONSOLE')) { Select-ComboValue $script:Ctl['_CONSOLE'] $v } }
        'PREHEAT_JOBS'  { $script:Jobs = $v;    if ($script:Ctl.ContainsKey('_JOBS'))    { Select-ComboValue $script:Ctl['_JOBS'] $v } }
        'PREHEAT_MODE'  { if ($v -ne 'full') { $v = 'quick' }; $script:Mode = $v; if ($script:Ctl.ContainsKey('_MODE')) { Select-ComboValue $script:Ctl['_MODE'] $v } }
        'PREHEAT_AGAIN' { $script:Again = $v;   if ($script:Ctl.ContainsKey('_AGAIN'))   { $script:Syncing = $true; $script:Ctl['_AGAIN'].IsChecked = ($v -eq '1'); $script:Syncing = $false } }
    }
}

# ---------------------------------------------------------------------------
#  Profiles: KEY=VALUE text files in profiles\
# ---------------------------------------------------------------------------
function Format-Profile {
    $lines = @('# Big C launcher profile. KEY=VALUE, one per line. Empty value = not set.')
    foreach ($o in $Options) { $lines += ('{0}={1}' -f $o.Env, [string]$script:State[$o.Env]) }
    $lines += "CONSOLE=$($script:Console)"
    $lines += "PREHEAT_JOBS=$($script:Jobs)"
    $lines += "PREHEAT_AGAIN=$($script:Again)"
    $lines += "PREHEAT_MODE=$($script:Mode)"
    return (ConvertTo-Crlf $lines)
}

function Import-Profile([string]$path) {
    $vals = @{}
    foreach ($line in [IO.File]::ReadAllLines($path)) {
        $l = $line.Trim()
        if ($l -eq '' -or $l.StartsWith('#')) { continue }
        $i = $l.IndexOf('=')
        if ($i -lt 1) { continue }
        $vals[$l.Substring(0, $i).Trim().ToUpper()] = $l.Substring($i + 1).Trim()
    }
    foreach ($o in $Options) {
        if ($vals.ContainsKey($o.Env)) { Set-Value $o.Env $vals[$o.Env] } else { Set-Value $o.Env $script:Base[$o.Env] }
    }
    foreach ($k in @('CONSOLE', 'PREHEAT_JOBS', 'PREHEAT_AGAIN', 'PREHEAT_MODE')) { if ($vals.ContainsKey($k)) { Set-Special $k $vals[$k] } }
}

function Get-SafeFileName([string]$name) {
    $n = $name.Trim()
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $n = $n.Replace([string]$c, '_') }
    return $n
}

# ---------------------------------------------------------------------------
#  The three generated .bat texts (pure functions of the model + the live start.bat)
# ---------------------------------------------------------------------------
function Get-StartLines {
    $p = Join-Path $Sys 'start.bat'
    if (-not (Test-Path -LiteralPath $p)) { throw "start.bat not found in $Sys" }
    return [string[]][IO.File]::ReadAllLines($p)
}

# start.bat with ROOT pointing at the real folder (it is derived from the live file at every launch, so edits there flow through).
function Get-StartWithRoot([string[]]$lines) {
    $out = @(); $rootHits = 0; $dp0Hits = 0
    foreach ($l in $lines) {
        if ($l.Trim() -eq 'set "ROOT=%~dp0"') { $rootHits++; $out += ('set "ROOT={0}"' -f $Sys); continue }
        if ($l.Contains('%~dp0')) { $dp0Hits++ }
        $out += $l
    }
    if ($rootHits -ne 1) { throw "start.bat changed: expected exactly one 'set `"ROOT=%~dp0`"' line, found $rootHits." }
    if ($dp0Hits -ne 0)  { throw "start.bat changed: it uses %~dp0 outside the ROOT line ($dp0Hits lines); the launcher cannot derive from it safely." }
    return $out
}

# PLAY, Series S: exactly the user's chain, plus XEN_BIGC=1 so settings.bat calls bigc-env.bat.
function New-PlayTextS {
    return (ConvertTo-Crlf @(
        '@echo off',
        'rem Generated by BigC.ps1. Runs the normal chain; XEN_BIGC makes settings.bat call bigc-env.bat last.',
        'set "XEN_BIGC=1"',
        ('call "{0}"' -f (Join-Path $Sys $PlayBatName))
    ))
}

# PLAY, Series X: the live start.bat text with only the console word changed (it is hard-coded there), prefixed by what start.bat does.
function New-PlayTextX {
    $lines = Get-StartWithRoot (Get-StartLines)
    $out = @(); $hits = 0
    foreach ($l in $lines) {
        if ($l.Contains('--console series-s')) {
            if (-not ($l.Contains(' run ') -and $l.Contains('--execute'))) { throw "start.bat changed: the '--console series-s' line is not the run line." }
            $hits++; $out += $l.Replace('--console series-s', '--console series-x'); continue
        }
        $out += $l
    }
    if ($hits -ne 1) { throw "start.bat changed: expected exactly one '--console series-s', found $hits. Use Series S." }
    $pre = @(
        '@echo off',
        'rem Generated by BigC.ps1 from the live start.bat: same text, ROOT fixed, console Series X.',
        'set "XEN_BIGC=1"'
    )
    return (ConvertTo-Crlf ($pre + $out))
}

# PRE-HEAT: the env part of start.bat (cut right after the settings.bat call, so bigc-env.bat is in), then
#   quick = `warm --used --jobs N` (only the pipelines earlier runs drew with: minutes; what start.bat runs before every start)
#   full  = `shaders --jobs N` + `warm --jobs N` (every shader and pipeline the game knows: hours the first time; resumes)
# No run line can survive the cut.
function New-PreheatText([string]$jobs, [bool]$again, [string]$mode = 'quick') {
    $lines = Get-StartWithRoot (Get-StartLines)
    $cut = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq 'if exist "%ROOT%\settings.bat" call "%ROOT%\settings.bat"') { $cut = $i; break }
    }
    if ($cut -lt 0) { throw "start.bat changed: the 'call settings.bat' line was not found; cannot build the pre-heat env." }
    $envLines = $lines[0..$cut]
    foreach ($l in $envLines) {
        if ($l.Contains('--execute') -or ($l -match '(?i)\brun\b.*--console')) { throw 'Safety stop: a run line survived the cut; pre-heat not started.' }
    }
    $exe = Join-Path $Sys $NewExeName
    $pre = @(
        '@echo off',
        'rem Generated by BigC.ps1: the env part of the live start.bat (cut before anything that starts the game) + shaders + warm.',
        'set "XEN_BIGC=1"',
        'title Big C - pre-heat shaders'
    )
    $post = @(
        'echo ============================================================================',
        'echo  Fingerprint check: VICTORY_PORT_CBV=%VICTORY_PORT_CBV%  VICTORY_SCALAR_SPLITS=%VICTORY_SCALAR_SPLITS%',
        'pushd "%ROOT%"'
    )
    if ($mode -eq 'full') {
        $post = @(
            'echo ============================================================================',
            ('echo  Big C pre-heat FULL: {0} processes. Close the game first. The first run can take HOURS.' -f $jobs),
            'echo  Closing this window is safe: run it again later and it carries on where it stopped.'
        ) + $post + @(
            'echo  Step 1: translating every shader in the game files (a few minutes)...',
            ('"{0}" shaders --jobs {1}' -f $exe, $jobs),
            'echo  Step 2: building every pipeline the game ever asked for (long; resumes)...',
            ('"{0}" warm --jobs {1}' -f $exe, $jobs)
        )
    } else {
        $post = @(
            'echo ============================================================================',
            ('echo  Big C pre-heat QUICK: {0} processes, only the pipelines earlier runs drew with (minutes).' -f $jobs)
        ) + $post + @(
            ('"{0}" warm --used --jobs {1}' -f $exe, $jobs)
        )
    }
    if ($again) {
        $post += 'echo  Step 3: second pass (--again), only needed after a driver update...'
        $post += ('"{0}" warm --again --jobs {1}' -f $exe, $jobs)
    }
    $post += 'popd'
    $post += 'echo  Done.'
    $post += 'pause'
    return (ConvertTo-Crlf ($pre + $envLines + $post))
}

# ---------------------------------------------------------------------------
#  Launch plumbing (only called by the buttons; never in -DryRun)
# ---------------------------------------------------------------------------
function Test-GameRunning {
    $p = @(Get-Process -Name 'BigC-Engine*' -ErrorAction SilentlyContinue)
    if ($p.Count -gt 0) { return $p } else { return $null }
}

function Confirm-Hook {
    $p = Join-Path $Sys 'settings.bat'
    if (-not (Test-Path -LiteralPath $p)) { throw "settings.bat not found in $Sys (start.bat needs it to call tuned.bat and bigc-env.bat)." }
    $t = [IO.File]::ReadAllText($p)
    if ($t.Contains($HookLine)) { return $false }
    $bak = "$p.prev-bigc"
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $p -Destination $bak }
    if (-not $t.EndsWith("`r`n")) { $t += "`r`n" }
    $t += $HookComment + "`r`n" + $HookLine + "`r`n"
    Write-AsciiFile $p $t
    return $true
}

function Write-BigcEnv {
    $p = Join-Path $Sys 'bigc-env.bat'
    Write-AsciiFile $p (Format-BigcEnv)
    return $p
}

function Start-Bat([string]$path) {
    Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', ('"{0}"' -f $path) -WorkingDirectory $Sys | Out-Null
}

function Invoke-Play {
    $running = Test-GameRunning
    if ($running) { Set-Status ("Not started: the game is already running (pid {0})." -f $running[0].Id); return }
    if (-not (Test-Path -LiteralPath (Join-Path $Sys $PlayBatName))) { throw "$PlayBatName not found in $Sys" }
    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
    $added = Confirm-Hook
    if ($script:Console -eq 'series-x') { $text = New-PlayTextX; $bat = Join-Path $TempDir 'play-series-x.bat' }
    else                                { $text = New-PlayTextS; $bat = Join-Path $TempDir 'play.bat' }
    Write-AsciiFile $bat $text
    $envPath = Write-BigcEnv
    Start-Bat $bat
    $n = (Get-OverrideLines).Count
    $msg = "Started ($($script:Console)): $n override(s) written to bigc-env.bat."
    if ($added) { $msg += ' Hook line added to settings.bat (backup settings.bat.prev-bigc).' }
    Set-Status $msg
}

function Invoke-Preheat {
    $running = Test-GameRunning
    if ($running) { Set-Status ("Pre-heat refused: close the game first (pid {0})." -f $running[0].Id); return }
    if (-not (Test-Path -LiteralPath (Join-Path $Sys $NewExeName))) { throw "$NewExeName not found in $Sys" }
    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
    $added = Confirm-Hook
    $text = New-PreheatText $script:Jobs ($script:Again -eq '1') $script:Mode
    $bat = Join-Path $TempDir 'preheat.bat'
    Write-AsciiFile $bat $text
    Write-BigcEnv | Out-Null
    Start-Bat $bat
    $msg = "Pre-heat ($($script:Mode)) started with $($script:Jobs) processes in its own window (same env as PLAY)."
    if ($added) { $msg += ' Hook line added to settings.bat (backup settings.bat.prev-bigc).' }
    Set-Status $msg
}

# ---------------------------------------------------------------------------
#  Dry run: write the generated texts somewhere harmless and leave
# ---------------------------------------------------------------------------
Initialize-Model
if ($DryRun) {
    if ($OutDir -eq '') { throw 'DryRun needs -OutDir' }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    foreach ($s in @($Set -split ';')) {
        $i = $s.IndexOf('='); if ($i -lt 1) { continue }
        $k = $s.Substring(0, $i).ToUpper(); $v = $s.Substring($i + 1)
        if ($k -eq 'RT') { Set-Value 'VICTORY_BVH_BUILDER' $v; Set-RtPreset ($v -eq '1') }
        elseif ($k -eq 'CONSOLE') { Set-Special 'CONSOLE' $v }
        elseif ($k -eq 'JOBS') { Set-Special 'PREHEAT_JOBS' $v }
        elseif ($k -eq 'AGAIN') { Set-Special 'PREHEAT_AGAIN' $v }
        elseif ($k -eq 'MODE') { Set-Special 'PREHEAT_MODE' $v }
        elseif ($k -eq 'PROFILE') { Import-Profile $v }
        elseif ($script:OptByEnv.ContainsKey($k) -and $script:OptByEnv[$k].ContainsKey('Apply')) { Set-Value $k $v; Set-Preset $script:OptByEnv[$k] ($v -eq [string](Get-Field $script:OptByEnv[$k] 'On' '1')) }
        elseif ($script:OptByEnv.ContainsKey($k)) { Set-Value $k $v }
        else { Write-Warning "unknown -Set key $k" }
    }
    Write-AsciiFile (Join-Path $OutDir 'bigc-env.bat') (Format-BigcEnv)
    Write-AsciiFile (Join-Path $OutDir 'play.bat') (New-PlayTextS)
    Write-AsciiFile (Join-Path $OutDir 'play-series-x.bat') (New-PlayTextX)
    Write-AsciiFile (Join-Path $OutDir 'preheat.bat') (New-PreheatText $script:Jobs ($script:Again -eq '1') $script:Mode)
    Write-AsciiFile (Join-Path $OutDir 'profile.txt') (Format-Profile)
    $rows = @('ENV|BASE(chain)|STATE|DEFAULT(table)')
    foreach ($o in $Options) { $rows += ('{0}|{1}|{2}|{3}' -f $o.Env, $script:Base[$o.Env], $script:State[$o.Env], $o.Default) }
    Write-AsciiFile (Join-Path $OutDir 'state.txt') (ConvertTo-Crlf $rows)
    Write-Host "DryRun written to $OutDir"
    exit 0
}

# ---------------------------------------------------------------------------
#  GUI
# ---------------------------------------------------------------------------
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $MyInvocation.MyCommand.Path)
    exit 0
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

if (-not (Test-Path -LiteralPath $Sys)) {
    [Windows.MessageBox]::Show("system folder not found:`n$Sys", "Big C's Build", 'OK', 'Error') | Out-Null
    exit 1
}
New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null

$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Big C's Build" Width="1040" Height="760" MinWidth="900" MinHeight="620"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="13" Foreground="#F2F2F2">
  <Window.Background>
    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#0E0527" Offset="0"/>
      <GradientStop Color="#2A0A4E" Offset="0.45"/>
      <GradientStop Color="#7A1B5C" Offset="0.85"/>
      <GradientStop Color="#FF6A3D" Offset="1"/>
    </LinearGradientBrush>
  </Window.Background>
  <Window.Resources>
    <SolidColorBrush x:Key="Pink" Color="#FF2E88"/>
    <SolidColorBrush x:Key="Teal" Color="#00E5D4"/>
    <SolidColorBrush x:Key="Card" Color="#B80B0418"/>
    <Style x:Key="Neon" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI Black"/>
      <Setter Property="FontSize" Value="20"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#FF2E88"/>
      <Setter Property="Padding" Value="22,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="Root" RenderTransformOrigin="0.5,0.5">
              <Grid.RenderTransform><TransformGroup><ScaleTransform ScaleX="1" ScaleY="1"/><TranslateTransform Y="0"/></TransformGroup></Grid.RenderTransform>
              <Border x:Name="Glow" CornerRadius="12" Background="{TemplateBinding Background}">
                <Border.Effect><DropShadowEffect ShadowDepth="0" BlurRadius="16" Opacity="0.4" Color="{Binding Background.Color, RelativeSource={RelativeSource TemplatedParent}}"/></Border.Effect>
              </Border>
              <Border CornerRadius="12">
                <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#38FFFFFF" Offset="0"/><GradientStop Color="#06FFFFFF" Offset="0.5"/><GradientStop Color="#30000000" Offset="1"/></LinearGradientBrush></Border.Background>
              </Border>
              <Border CornerRadius="12" BorderThickness="1">
                <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#AAFFFFFF" Offset="0"/><GradientStop Color="#10FFFFFF" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
              </Border>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Root" Storyboard.TargetProperty="(UIElement.RenderTransform).(TransformGroup.Children)[1].(TranslateTransform.Y)" To="-2" Duration="0:0:0.15"/>
                  <DoubleAnimation Storyboard.TargetName="Glow" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.BlurRadius)" To="32" Duration="0:0:0.15"/>
                  <DoubleAnimation Storyboard.TargetName="Glow" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.Opacity)" To="0.9" Duration="0:0:0.15"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Root" Storyboard.TargetProperty="(UIElement.RenderTransform).(TransformGroup.Children)[1].(TranslateTransform.Y)" To="0" Duration="0:0:0.2"/>
                  <DoubleAnimation Storyboard.TargetName="Glow" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.BlurRadius)" To="16" Duration="0:0:0.2"/>
                  <DoubleAnimation Storyboard.TargetName="Glow" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.Opacity)" To="0.4" Duration="0:0:0.2"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Root" Property="RenderTransform"><Setter.Value><TransformGroup><ScaleTransform ScaleX="0.97" ScaleY="0.97"/><TranslateTransform Y="0"/></TransformGroup></Setter.Value></Setter>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Root" Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource Neon}">
      <Setter Property="FontFamily" Value="Segoe UI"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="10,4"/>
      <Setter Property="Background" Value="#00E5D4"/>
      <Setter Property="Foreground" Value="#0E0527"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#00E5D4"/>
      <Setter Property="FontFamily" Value="Segoe UI Black"/>
      <Setter Property="FontSize" Value="16"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="0,0,0,3" Padding="14,6" Margin="0,0,4,0">
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#FF2E88"/>
                <Setter Property="Foreground" Value="#FF2E88"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#22FFFFFF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#F2F2F2"/><Setter Property="VerticalAlignment" Value="Center"/></Style>
    <Style TargetType="ToolTip"><Setter Property="MaxWidth" Value="480"/><Setter Property="Background" Value="#0E0527"/><Setter Property="Foreground" Value="#F2F2F2"/><Setter Property="BorderBrush" Value="#00E5D4"/>
      <Setter Property="ContentTemplate"><Setter.Value><DataTemplate><TextBlock Text="{Binding}" TextWrapping="Wrap" MaxWidth="460"/></DataTemplate></Setter.Value></Setter></Style>
  </Window.Resources>
  <Grid Margin="16">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <!-- header -->
    <Grid Grid.Row="0" Margin="0,0,0,10">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Grid.Column="0" VerticalAlignment="Center">
        <TextBlock Text="BIG C'S BUILD" FontFamily="Segoe UI Black" FontSize="46" Foreground="#FF2E88" FontStyle="Italic">
          <TextBlock.Effect><DropShadowEffect Color="#FF2E88" BlurRadius="28" ShadowDepth="0" Opacity="0.9"/></TextBlock.Effect>
        </TextBlock>
        <TextBlock Text="Xbox Series titles on PC  -  tuned launcher" FontFamily="Segoe UI Black" FontSize="16" Foreground="#00E5D4" Margin="2,-4,0,0">
          <TextBlock.Effect><DropShadowEffect Color="#00E5D4" BlurRadius="14" ShadowDepth="0" Opacity="0.8"/></TextBlock.Effect>
        </TextBlock>
      </StackPanel>
      <Canvas Grid.Column="1" Width="260" Height="92" ClipToBounds="True">
        <Ellipse Canvas.Left="150" Canvas.Top="4" Width="84" Height="84">
          <Ellipse.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#FFE066" Offset="0"/><GradientStop Color="#FF8C42" Offset="0.5"/><GradientStop Color="#FF2E88" Offset="1"/></LinearGradientBrush></Ellipse.Fill>
          <Ellipse.Effect><DropShadowEffect Color="#FF8C42" BlurRadius="30" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
        </Ellipse>
        <Rectangle Canvas.Left="140" Canvas.Top="52" Width="110" Height="4" Fill="#0E0527"/>
        <Rectangle Canvas.Left="140" Canvas.Top="62" Width="110" Height="6" Fill="#0E0527"/>
        <Rectangle Canvas.Left="140" Canvas.Top="74" Width="110" Height="8" Fill="#0E0527"/>
        <Path Fill="#0E0527" Data="M 60,92 C 64,62 62,42 70,22 L 74,23 C 67,44 69,64 66,92 Z M 72,22 C 85,10 102,10 112,18 C 98,16 86,20 74,26 Z M 72,22 C 80,6 92,0 106,2 C 92,6 82,12 74,24 Z M 72,22 C 58,10 44,10 36,20 C 50,16 62,20 70,26 Z M 72,22 C 64,6 52,0 40,2 C 52,6 62,12 70,24 Z M 72,22 C 84,26 94,36 98,48 C 90,38 82,30 72,26 Z M 72,22 C 60,26 50,36 46,48 C 54,38 62,30 72,26 Z"/>
        <Path Fill="#0E0527" Data="M 10,92 C 13,70 12,56 18,42 L 21,43 C 16,58 17,72 15,92 Z M 20,42 C 30,33 42,33 50,39 C 40,37 31,40 22,45 Z M 20,42 C 10,33 0,33 -6,39 C 4,37 12,40 18,45 Z M 20,42 C 26,30 34,26 44,27 C 34,30 27,35 21,44 Z M 20,42 C 14,30 6,26 -4,27 C 6,30 13,35 19,44 Z"/>
      </Canvas>
    </Grid>
    <!-- tabs -->
    <Border x:Name="AdvPanel" Grid.Row="1" Background="{StaticResource Card}" CornerRadius="8" BorderBrush="#5500E5D4" BorderThickness="1" Padding="8">
      <TabControl x:Name="Tabs" Background="Transparent" BorderThickness="0" Padding="4"/>
    </Border>
    <!-- simple mode -->
    <Border x:Name="SimplePanel" Grid.Row="1" Background="{StaticResource Card}" CornerRadius="8" BorderBrush="#5500E5D4" BorderThickness="1" Padding="18">
      <StackPanel>
        <TextBlock Text="PICK A PRESET, THEN PRESS PLAY" FontFamily="Segoe UI Black" FontSize="20" Foreground="#00E5D4" Margin="0,0,0,14"/>
        <UniformGrid Columns="3">
          <StackPanel Margin="6">
            <Button x:Name="BtnPresetNormal" Style="{StaticResource Neon}" Content="NORMAL" Height="70"/>
            <TextBlock Text="Best fps. The proven settings you play now. Recommended." Foreground="#F2F2F2" TextWrapping="Wrap" Margin="4,8,4,0"/>
          </StackPanel>
          <StackPanel Margin="6">
            <Button x:Name="BtnPresetSteady" Style="{StaticResource Neon}" Content="STEADY 30" Height="70" Background="#00E5D4" Foreground="#0E0527"/>
            <TextBlock Text="Locks the game at 30 fps. Less jumpy when the city gets heavy." Foreground="#F2F2F2" TextWrapping="Wrap" Margin="4,8,4,0"/>
          </StackPanel>
          <StackPanel Margin="6">
            <Button x:Name="BtnPresetRt" Style="{StaticResource Neon}" Content="RAY TRACING" Height="70" Background="#FF8C42" Foreground="#0E0527"/>
            <TextBlock Text="Beautiful lighting. Lower fps, experimental, may crash." Foreground="#F2F2F2" TextWrapping="Wrap" Margin="4,8,4,0"/>
          </StackPanel>
        </UniformGrid>
        <TextBlock x:Name="TxPreset" Text="" FontFamily="Segoe UI Black" FontSize="16" Foreground="#FFE066" Margin="6,16,0,0"/>
        <TextBlock Text="Your keyboard / mouse settings are kept when you switch presets. Want to tweak everything? Press ADVANCED (bottom right corner)." Foreground="#00E5D4" TextWrapping="Wrap" Margin="6,8,0,0"/>
      </StackPanel>
    </Border>
    <!-- actions -->
    <Border Grid.Row="2" Background="{StaticResource Card}" CornerRadius="8" BorderBrush="#55FF2E88" BorderThickness="1" Padding="10" Margin="0,10,0,0">
      <StackPanel Orientation="Horizontal">
        <Button x:Name="BtnPlay" Style="{StaticResource Neon}" Content="PLAY" Width="150" ToolTip="Writes bigc-env.bat with your changes and starts the normal chain: start.bat -> start.bat -> settings.bat -> tuned.bat -> bigc-env.bat. Refuses if the game is already running."/>
        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="Console" Foreground="#00E5D4" FontWeight="Bold"/>
          <ComboBox x:Name="CbConsole" Width="220" ToolTip="Which console the title thinks it runs on. It is a command-line word in start.bat (run --console series-s). Series X needs a derived copy of start.bat in %TEMP%\BigC with only that word changed; untested here."/>
        </StackPanel>
        <Rectangle Width="1" Fill="#5500E5D4" Margin="18,0"/>
        <Button x:Name="BtnPreheat" Style="{StaticResource Neon}" Content="PRE-HEAT SHADERS" Background="#00E5D4" Foreground="#0E0527" FontSize="16" ToolTip="Close the game first. Builds shaders/pipelines ahead with the SAME env as PLAY (the fingerprint includes PORT_CBV etc.) in a visible window. Quick = warm --used (only what earlier runs drew with: minutes). Full = shaders + warm (everything the game knows: hours the first time, once; closing the window is safe, it resumes where it stopped)."/>
        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="Mode" Foreground="#00E5D4" FontWeight="Bold"/>
          <ComboBox x:Name="CbMode" Width="270" ToolTip="Quick: BigC-Engine.exe warm --used --jobs N = only the pipelines earlier runs drew with (what start.bat does before every start, but with your overrides in the env). Full: shaders --jobs N then warm --jobs N = every shader and pipeline the game knows; hours the first time, then only new ones."/>
        </StackPanel>
        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="Cores" Foreground="#00E5D4" FontWeight="Bold"/>
          <ComboBox x:Name="CbJobs" Width="190" ToolTip="Processes used by shaders/warm. Each one is about one core at idle priority."/>
        </StackPanel>
        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
          <CheckBox x:Name="CkAgain" Content="second pass (--again)" ToolTip="Re-checks every pipeline already made. Only needed after a graphics driver update."/>
          <TextBlock Text="Close the game first. Quick = minutes. Full = hours the first time; closing the window is safe, it resumes." Foreground="#00E5D4" FontSize="11" TextWrapping="Wrap" MaxWidth="230" Margin="0,4,0,0"/>
        </StackPanel>
        <Rectangle Width="1" Fill="#5500E5D4" Margin="18,0"/>
        <Button x:Name="BtnLogs" Style="{StaticResource Small}" Content="Open logs folder" VerticalAlignment="Center" ToolTip="Opens system\logs (one .log, .info and .csv per session)."/>      </StackPanel>
    </Border>
    <!-- profiles -->
    <Border x:Name="ProfRow" Grid.Row="3" Background="{StaticResource Card}" CornerRadius="8" BorderBrush="#5500E5D4" BorderThickness="1" Padding="10" Margin="0,8,0,0">
      <StackPanel Orientation="Horizontal">
        <TextBlock Text="PROFILES" FontFamily="Segoe UI Black" FontSize="16" Foreground="#00E5D4" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <ComboBox x:Name="CbProfiles" Width="220" VerticalAlignment="Center"/>
        <Button x:Name="BtnLoad" Style="{StaticResource Small}" Content="Load" Margin="6,0,0,0" ToolTip="Loads every option from the chosen profile."/>
        <TextBox x:Name="TbProfileName" Width="180" Margin="18,0,0,0" VerticalAlignment="Center" ToolTip="Name for a new profile (saved as profiles\name.txt)."/>
        <Button x:Name="BtnSave" Style="{StaticResource Small}" Content="Save" Margin="6,0,0,0" ToolTip="Saves every option as KEY=VALUE text in profiles\."/>
        <Button x:Name="BtnReset" Style="{StaticResource Small}" Content="Reset to proven defaults" Margin="18,0,0,0" Background="#FF2E88" Foreground="White" ToolTip="Every option back to today's proven values (the Default column of the table at the top of BigC.ps1)."/>
        <Button x:Name="BtnChain" Style="{StaticResource Small}" Content="Follow the .bat files" Margin="6,0,0,0" ToolTip="Every option back to what the .bat chain gives right now = no overrides at all."/>
      </StackPanel>
    </Border>
    <!-- status -->
    <Grid Grid.Row="4" Margin="2,8,2,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Button x:Name="BtnModeToggle" Grid.Column="2" Style="{StaticResource Small}" Content="ADVANCED" Margin="10,0,0,0" VerticalAlignment="Center" Background="#FF2E88" Foreground="White" ToolTip="Switch between Simple (presets) and Advanced (every option)."/>
      <TextBlock x:Name="TxGame" Grid.Column="0" FontWeight="Bold" Foreground="#00E5D4" Text="Game: checking..." Margin="0,0,16,0"/>
      <TextBlock x:Name="TxStatus" Grid.Column="1" Foreground="#F2F2F2" TextWrapping="Wrap" Text=""/>
    </Grid>
  </Grid>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Parse($Xaml)
$Tabs       = $win.FindName('Tabs')
$TxStatus   = $win.FindName('TxStatus')
$TxGame     = $win.FindName('TxGame')
$BtnPlay    = $win.FindName('BtnPlay')
$BtnPreheat = $win.FindName('BtnPreheat')
$CbConsole  = $win.FindName('CbConsole')
$CbJobs     = $win.FindName('CbJobs')
$CbMode     = $win.FindName('CbMode')
$CkAgain    = $win.FindName('CkAgain')
$CbProfiles = $win.FindName('CbProfiles')
$TbProfileName = $win.FindName('TbProfileName')
$TxPreview  = $null
$script:Ctl['_CONSOLE'] = $CbConsole
$script:Ctl['_JOBS']    = $CbJobs
$script:Ctl['_MODE']    = $CbMode
$script:Ctl['_AGAIN']   = $CkAgain

function Set-Status([string]$msg) { $TxStatus.Text = $msg }

function Add-ComboChoices($combo, [string[]]$choices) {
    $combo.Items.Clear()
    foreach ($c in $choices) {
        $i = $c.IndexOf('|')
        $val = $c.Substring(0, $i); $lab = $c.Substring($i + 1)
        $item = New-Object Windows.Controls.ComboBoxItem
        $item.Content = $lab; $item.Tag = [string]$val
        $combo.Items.Add($item) | Out-Null
    }
}

function Select-ComboValue($combo, [string]$v) {
    $script:Syncing = $true
    try {
        $found = $false
        foreach ($item in $combo.Items) { if ([string]$item.Tag -eq $v) { $combo.SelectedItem = $item; $found = $true; break } }
        if (-not $found) {
            $item = New-Object Windows.Controls.ComboBoxItem
            $lab = if ($v -eq '') { '(not set)' } else { "$v (from the .bat files)" }
            $item.Content = $lab; $item.Tag = $v
            $combo.Items.Add($item) | Out-Null
            $combo.SelectedItem = $item
        }
    } finally { $script:Syncing = $false }
}

function Push-Control($opt, [string]$v) {
    $c = $script:Ctl[$opt.Env]
    $script:Syncing = $true
    try {
        switch ($opt.Type) {
            'bool'   { $c.IsChecked = ([string]$v -eq [string]$opt.On) }
            'preset' { $c.IsChecked = ([string]$v -eq '1') }
            'choice' { $script:Syncing = $false; Select-ComboValue $c $v; $script:Syncing = $true }
            'slider' { $d = 0.0; if ([double]::TryParse($v, [Globalization.NumberStyles]::Float, $Inv, [ref]$d)) { $c.Value = [math]::Max([double]$opt.Min, [math]::Min([double]$opt.Max, $d)) } }
            'text'   { $c.Text = $v }
        }
    } finally { $script:Syncing = $false }
    Update-Preview
}

function Read-Control($opt) {
    $c = $script:Ctl[$opt.Env]
    switch ($opt.Type) {
        'bool'   { if ($c.IsChecked) { return [string]$opt.On } else { return [string]$opt.Off } }
        'preset' { if ($c.IsChecked) { return '1' } else { return '' } }
        'choice' { if ($c.SelectedItem) { return [string]$c.SelectedItem.Tag } else { return [string]$script:State[$opt.Env] } }
        'slider' { return (Format-Number $opt $c.Value) }
        'text'   { return $c.Text.Trim() }
    }
}

function Update-Preview {
    if ($TxPreview) { $TxPreview.Text = (Format-BigcEnv) }
}

# A control changed by hand: store it; the RT checkbox also applies / reverts its recipe.
function On-ControlChanged($opt) {
    if ($script:Syncing) { return }
    $script:State[$opt.Env] = Read-Control $opt
    if ($opt.ContainsKey('Apply')) { Set-Preset $opt ($script:State[$opt.Env] -eq [string](Get-Field $opt 'On' '1')) }
    Update-Preview
}

function New-ToolTipText($opt) {
    $t = [string]$opt.Tip
    if (Get-Field $opt 'Proven' $false) { $t += "`n$Star proven on this PC" }
    if ($opt.Type -eq 'preset') {
        $parts = @(); foreach ($k in $opt.Apply.Keys) { $parts += ('{0}={1}' -f $k, $opt.Apply[$k]) }
        $t += "`nSets: " + ($parts -join ', ')
        return $t
    }
    $b = [string]$script:Base[$opt.Env]; if ($b -eq '') { $b = '(not set)' }
    $d = [string]$opt.Default;          if ($d -eq '') { $d = '(not set)' }
    $t += "`n$($opt.Env)   .bat chain today: $b   proven default: $d"
    return $t
}

function New-OptionRow($opt) {
    $row = New-Object Windows.Controls.Grid
    $row.Margin = New-Object Windows.Thickness(0, 3, 0, 3)
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = New-Object Windows.GridLength(300)
    $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = New-Object Windows.GridLength(1, 'Star')
    $row.ColumnDefinitions.Add($c1); $row.ColumnDefinitions.Add($c2)
    $tip = New-ToolTipText $opt

    $lab = New-Object Windows.Controls.TextBlock
    $lab.Text = $opt.Label + $(if (Get-Field $opt 'Proven' $false) { " $Star" } else { '' })
    $lab.VerticalAlignment = 'Center'; $lab.ToolTip = $tip; $lab.Foreground = '#F2F2F2'
    if ($opt.Env -eq 'VICTORY_BVH_BUILDER') { $lab.Foreground = '#FF2E88'; $lab.FontWeight = 'Bold' }
    [Windows.Controls.Grid]::SetColumn($lab, 0); $row.Children.Add($lab) | Out-Null
    if ($Plain.ContainsKey($opt.Env)) {
        $r0 = New-Object Windows.Controls.RowDefinition; $r0.Height = 'Auto'; $r1 = New-Object Windows.Controls.RowDefinition; $r1.Height = 'Auto'
        $row.RowDefinitions.Add($r0); $row.RowDefinitions.Add($r1)
        $pl = New-Object Windows.Controls.TextBlock
        $pl.Text = $Plain[$opt.Env]; $pl.Foreground = '#8FE9E0'; $pl.FontSize = 12; $pl.TextWrapping = 'Wrap'; $pl.Margin = '0,1,0,4'
        [Windows.Controls.Grid]::SetRow($pl, 1); [Windows.Controls.Grid]::SetColumnSpan($pl, 2); $row.Children.Add($pl) | Out-Null
    }

    $ctl = $null
    switch ($opt.Type) {
        { $_ -eq 'bool' -or $_ -eq 'preset' } {
            $ctl = New-Object Windows.Controls.CheckBox
            $ctl.Content = 'On'
            $ctl.Foreground = '#9AA0B0'
            $ctl.Add_Checked({ param($s, $e) On-ControlChanged $s.Tag })
            $ctl.Add_Unchecked({ param($s, $e) On-ControlChanged $s.Tag })
        }
        'choice' {
            $ctl = New-Object Windows.Controls.ComboBox
            $ctl.Width = 330; $ctl.HorizontalAlignment = 'Left'
            Add-ComboChoices $ctl $opt.Values
            $ctl.Add_SelectionChanged({ param($s, $e) On-ControlChanged $s.Tag })
        }
        'slider' {
            $ctl = New-Object Windows.Controls.Slider
            $ctl.Width = 260; $ctl.Minimum = [double]$opt.Min; $ctl.Maximum = [double]$opt.Max
            $ctl.TickFrequency = [double]$opt.Step; $ctl.IsSnapToTickEnabled = $true
            $ctl.SmallChange = [double]$opt.Step; $ctl.LargeChange = [double]$opt.Step * 5
            $ctl.VerticalAlignment = 'Center'
        }
        'text' {
            $ctl = New-Object Windows.Controls.TextBox
            $ctl.Width = 420; $ctl.HorizontalAlignment = 'Left'
            $ctl.Add_TextChanged({ param($s, $e) On-ControlChanged $s.Tag })
        }
    }
    $ctl.Tag = $opt; $ctl.ToolTip = $tip
    $script:Ctl[$opt.Env] = $ctl

    if ($opt.Type -eq 'slider') {
        $panel = New-Object Windows.Controls.StackPanel; $panel.Orientation = 'Horizontal'
        $val = New-Object Windows.Controls.TextBlock
        $val.Margin = '10,0,0,0'; $val.VerticalAlignment = 'Center'; $val.Foreground = '#00E5D4'; $val.FontWeight = 'Bold'; $val.MinWidth = 40
        $val.Text = Format-Number $opt $script:State[$opt.Env]
        $envTxt = New-Object Windows.Controls.TextBlock
        $envTxt.Text = ''; $envTxt.Foreground = '#9AA0B0'; $envTxt.Margin = '14,0,0,0'; $envTxt.VerticalAlignment = 'Center'
        $ctl.Tag = @{ Opt = $opt; Val = $val }
        $ctl.Add_ValueChanged({ param($s, $e)
            $s.Tag.Val.Text = Format-Number $s.Tag.Opt $s.Value
            On-ControlChanged $s.Tag.Opt
        })
        $panel.Children.Add($ctl) | Out-Null; $panel.Children.Add($val) | Out-Null; $panel.Children.Add($envTxt) | Out-Null
        [Windows.Controls.Grid]::SetColumn($panel, 1); $row.Children.Add($panel) | Out-Null
    }
    elseif ($opt.Type -eq 'bool' -or $opt.Type -eq 'preset') {
        [Windows.Controls.Grid]::SetColumn($ctl, 1); $row.Children.Add($ctl) | Out-Null
    }
    else {
        $panel = New-Object Windows.Controls.StackPanel; $panel.Orientation = 'Horizontal'
        $envTxt = New-Object Windows.Controls.TextBlock
        $envTxt.Text = ''; $envTxt.Foreground = '#9AA0B0'; $envTxt.Margin = '14,0,0,0'; $envTxt.VerticalAlignment = 'Center'
        $panel.Children.Add($ctl) | Out-Null; $panel.Children.Add($envTxt) | Out-Null
        [Windows.Controls.Grid]::SetColumn($panel, 1); $row.Children.Add($panel) | Out-Null
    }
    return $row
}

# Build the tabs from the table.
$tabOrder = @(); $tabPanels = @{}
foreach ($o in $Options) {
    if (-not $tabPanels.ContainsKey($o.Tab)) {
        $tabOrder += $o.Tab
        $sv = New-Object Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'
        $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '10,8,10,8'
        $sv.Content = $sp
        $ti = New-Object Windows.Controls.TabItem; $ti.Header = $o.Tab; $ti.Content = $sv
        $Tabs.Items.Add($ti) | Out-Null
        $tabPanels[$o.Tab] = @{ Panel = $sp; Group = '' }
    }
    $tp = $tabPanels[$o.Tab]
    $g = [string](Get-Field $o 'Group' '')
    if ($g -ne '' -and $g -ne $tp.Group) {
        $h = New-Object Windows.Controls.TextBlock
        $h.Text = $g; $h.FontFamily = 'Segoe UI Black'; $h.FontSize = 15; $h.Foreground = '#FF2E88'; $h.Margin = '0,14,0,4'
        $tp.Panel.Children.Add($h) | Out-Null
        $tp.Group = $g
    }
    $tp.Panel.Children.Add((New-OptionRow $o)) | Out-Null
}
# Preview tab: the file that PLAY / PRE-HEAT will write.
$tiP = New-Object Windows.Controls.TabItem; $tiP.Header = 'Preview'
$spP = New-Object Windows.Controls.StackPanel; $spP.Margin = '10,8,10,8'
$lbP = New-Object Windows.Controls.TextBlock
$lbP.Text = "This is system\bigc-env.bat as PLAY or PRE-HEAT will write it: only what differs from start.bat + settings.bat + tuned.bat. settings.bat calls it last (when XEN_BIGC=1), so these lines win."
$lbP.TextWrapping = 'Wrap'; $lbP.Margin = '0,0,0,8'
$TxPreview = New-Object Windows.Controls.TextBox
$TxPreview.IsReadOnly = $true; $TxPreview.FontFamily = 'Consolas'; $TxPreview.FontSize = 12
$TxPreview.Background = '#1A0B2E'; $TxPreview.Foreground = '#00E5D4'; $TxPreview.BorderBrush = '#5500E5D4'
$TxPreview.MinHeight = 380; $TxPreview.AcceptsReturn = $true; $TxPreview.VerticalScrollBarVisibility = 'Auto'
$spP.Children.Add($lbP) | Out-Null; $spP.Children.Add($TxPreview) | Out-Null
$tiP.Content = $spP
$Tabs.Items.Add($tiP) | Out-Null

# Fill the controls from the model (State already holds chain + last overrides).
foreach ($o in $Options) { Push-Control $o ([string]$script:State[$o.Env]) }
Add-ComboChoices $CbConsole $ConsoleChoices; Select-ComboValue $CbConsole $script:Console
Add-ComboChoices $CbJobs $JobsChoices;       Select-ComboValue $CbJobs $script:Jobs
Add-ComboChoices $CbMode $ModeChoices;       Select-ComboValue $CbMode $script:Mode
$CkAgain.IsChecked = ($script:Again -eq '1')
$CbMode.Add_SelectionChanged({    if ($script:Syncing) { return }; if ($CbMode.SelectedItem)    { $script:Mode = [string]$CbMode.SelectedItem.Tag } })
$CbConsole.Add_SelectionChanged({ if ($script:Syncing) { return }; if ($CbConsole.SelectedItem) { $script:Console = [string]$CbConsole.SelectedItem.Tag; Update-Preview } })
$CbJobs.Add_SelectionChanged({    if ($script:Syncing) { return }; if ($CbJobs.SelectedItem)    { $script:Jobs = [string]$CbJobs.SelectedItem.Tag } })
$CkAgain.Add_Checked({   if (-not $script:Syncing) { $script:Again = '1' } })
$CkAgain.Add_Unchecked({ if (-not $script:Syncing) { $script:Again = '0' } })
Update-Preview

# Profiles list
function Update-ProfileList {
    $CbProfiles.Items.Clear()
    foreach ($f in (Get-ChildItem -LiteralPath $ProfileDir -Filter '*.txt' -File | Sort-Object Name)) {
        $item = New-Object Windows.Controls.ComboBoxItem; $item.Content = $f.BaseName; $item.Tag = $f.FullName
        $CbProfiles.Items.Add($item) | Out-Null
    }
    if ($CbProfiles.Items.Count -gt 0) { $CbProfiles.SelectedIndex = 0 }
    # The recommended profile is picked first when it is there.
    foreach ($item in $CbProfiles.Items) { if ([string]$item.Content -like "SMOOTH MAX*") { $CbProfiles.SelectedItem = $item; break } }
}
Update-ProfileList

# Buttons
$BtnPlay.Add_Click({    try { Invoke-Play }    catch { Set-Status "PLAY failed: $($_.Exception.Message)" } })
$BtnPreheat.Add_Click({ try { Invoke-Preheat } catch { Set-Status "Pre-heat failed: $($_.Exception.Message)" } })
$win.FindName('BtnLogs').Add_Click({
    $p = Join-Path $Sys 'logs'
    if (Test-Path -LiteralPath $p) { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $p) } else { Set-Status "No logs folder yet: $p" }
})
$win.FindName('BtnLoad').Add_Click({
    try {
        if (-not $CbProfiles.SelectedItem) { Set-Status 'No profile chosen.'; return }
        Import-Profile ([string]$CbProfiles.SelectedItem.Tag)
        Update-Preview
        Set-Status "Profile loaded: $($CbProfiles.SelectedItem.Content). Nothing is written until you press PLAY or PRE-HEAT."
    } catch { Set-Status "Load failed: $($_.Exception.Message)" }
})
$win.FindName('BtnSave').Add_Click({
    try {
        $name = Get-SafeFileName $TbProfileName.Text
        if ($name -eq '') { Set-Status 'Type a profile name first.'; return }
        $p = Join-Path $ProfileDir "$name.txt"
        Write-AsciiFile $p (Format-Profile)
        Update-ProfileList
        foreach ($item in $CbProfiles.Items) { if ([string]$item.Tag -eq $p) { $CbProfiles.SelectedItem = $item } }
        Set-Status "Profile saved: profiles\$name.txt"
    } catch { Set-Status "Save failed: $($_.Exception.Message)" }
})
$win.FindName('BtnReset').Add_Click({ Reset-ToProven; Update-Preview; Set-Status 'Every option is back to the proven defaults (table in BigC.ps1).' })
$win.FindName('BtnChain').Add_Click({ Reset-ToChain; Update-Preview; Set-Status 'Every option follows the .bat files now (no overrides).' })

# Simple / Advanced mode. Presets keep the Input tab (mouse, keys) as the user set it.
$UiModeFile = Join-Path $Here 'ui-mode.txt'
function Set-UiMode([string]$m) {
    $adv = ($m -eq 'advanced')
    $win.FindName('AdvPanel').Visibility    = if ($adv) { 'Visible' } else { 'Collapsed' }
    $win.FindName('ProfRow').Visibility     = if ($adv) { 'Visible' } else { 'Collapsed' }
    $win.FindName('SimplePanel').Visibility = if ($adv) { 'Collapsed' } else { 'Visible' }
    $win.FindName('BtnModeToggle').Content  = if ($adv) { 'SIMPLE' } else { 'ADVANCED' }
    $script:UiMode = $m
    try { Write-AsciiFile $UiModeFile $m } catch { }
}
function Use-SimplePreset([string]$name) {
    $keep = @{}
    foreach ($o in $Options) { if ($o.Tab -eq 'Input') { $keep[$o.Env] = [string]$script:State[$o.Env] } }
    Reset-ToProven
    switch ($name) {
        'steady' { Set-Value 'VICTORY_FRAME_INTERVAL_MS' '33.333' }
        # = the RT checkbox recipe (MEMORY_CARD_MB 1024, AMBIENT_RT 1.5, ...): what the user's first RT run used ("looks beautiful")
        'rt'     { Set-Value 'VICTORY_BVH_BUILDER' '1'; Set-RtPreset $true }
    }
    foreach ($k in $keep.Keys) { Set-Value $k $keep[$k] }
    Update-Preview
    $label = @{ normal = 'NORMAL'; steady = 'STEADY 30'; rt = 'RAY TRACING' }[$name]
    $win.FindName('TxPreset').Text = "Selected: $label  -  press PLAY"
    Set-Status "Preset $label chosen. Nothing is written until you press PLAY."
}
$win.FindName('BtnPresetNormal').Add_Click({ Use-SimplePreset 'normal' })
$win.FindName('BtnPresetSteady').Add_Click({ Use-SimplePreset 'steady' })
$win.FindName('BtnPresetRt').Add_Click({ Use-SimplePreset 'rt' })
$win.FindName('BtnModeToggle').Add_Click({ if ($script:UiMode -eq 'advanced') { Set-UiMode 'simple' } else { Set-UiMode 'advanced' } })
$startMode = 'simple'
try { if ((Test-Path -LiteralPath $UiModeFile) -and ([IO.File]::ReadAllText($UiModeFile).Trim() -eq 'advanced')) { $startMode = 'advanced' } } catch { }
Set-UiMode $startMode

# Status line: is the game running?
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
$timer.Add_Tick({
    $p = Test-GameRunning
    if ($p) {
        $game = @($p | Where-Object { $_.ProcessName -notlike '*.new' })
        if ($game.Count -gt 0) { $TxGame.Text = "Game: RUNNING (pid $($game[0].Id))" }
        else                   { $TxGame.Text = "Pre-heat running ($($p[0].ProcessName), pid $($p[0].Id)) - game not running" }
        $TxGame.Foreground = '#FF2E88'
        $BtnPlay.IsEnabled = $false; $BtnPreheat.IsEnabled = $false
    } else {
        $TxGame.Text = 'Game: not running'; $TxGame.Foreground = '#00E5D4'
        $BtnPlay.IsEnabled = $true; $BtnPreheat.IsEnabled = $true
    }
})
$timer.Start()
$win.Add_Closed({ $timer.Stop() })

$hookState = if ([IO.File]::ReadAllText((Join-Path $Sys 'settings.bat')).Contains($HookLine)) { 'hook present in settings.bat' } else { 'hook line will be added to settings.bat at the first PLAY / PRE-HEAT (backup settings.bat.prev-bigc)' }
Set-Status "Ready. Project: $Project  |  $hookState  |  hover any option for what it does."

# ---------------------------------------------------------------------------
#  Headless self-test: the real controls and handlers, no window shown, nothing launched or written.
# ---------------------------------------------------------------------------
if ($SelfTest) {
    $timer.Stop()
    $fails = @()
    function Assert([bool]$ok, [string]$what) { if ($ok) { Write-Host "  ok   $what" } else { Write-Host "  FAIL $what"; $script:fails += $what } }
    # 1. round trip: every control reads back what the model holds
    $bad = @(); foreach ($o in $Options) { $rc = Read-Control $o; if (-not (Test-SameValue $o $rc $script:State[$o.Env])) { $bad += "$($o.Env): control='$rc' state='$($script:State[$o.Env])' raw='$($script:Ctl[$o.Env].Value)'" } }
    Assert ($bad.Count -eq 0) "round trip Push/Read for all $($Options.Count) options (bad: $($bad -join ','))"
    Assert ((Get-OverrideLines).Count -eq 0) 'no overrides at start (chain = state)'
    # 2. RT cascade through the real CheckBox event
    $script:Ctl['VICTORY_BVH_BUILDER'].IsChecked = $true
    Assert ($script:State['VICTORY_TEXTURE_MAX'] -eq '512') 'RT on -> TEXTURE_MAX 512 via event'
    Assert (($TxPreview.Text).Contains('set "VICTORY_WINDOWS_BAR_MB=512"')) 'RT on -> preview shows WINDOWS_BAR_MB=512'
    Assert ($script:Ctl['VICTORY_BVH_QUARANTINE'].IsChecked -eq $true) 'RT on -> quarantine checkbox ticked'
    $script:Ctl['VICTORY_BVH_BUILDER'].IsChecked = $false
    Assert ($script:State['VICTORY_TEXTURE_MAX'] -eq $script:Base['VICTORY_TEXTURE_MAX']) 'RT off -> TEXTURE_MAX back to chain'
    Assert ((Get-OverrideLines).Count -eq 0) 'RT off -> no overrides left'
    # 2b. car fixes (on by default, also set by tuned.bat): on = no override, off = override, the preset key itself never written
    $script:Ctl['BIGC_CAR_CRASH_TEST'].IsChecked = $true
    Assert ($script:State['VICTORY_KEEP_SHOWN'] -eq '1' -and $script:State['VICTORY_SHOWN_WHEN_FULL'] -eq '0') 'car crash fix on -> KEEP_SHOWN=1, SHOWN_WHEN_FULL=0'
    Assert (-not ($TxPreview.Text).Contains('BIGC_') -and -not ($TxPreview.Text).Contains('VICTORY_SHOWN_WHEN_FULL')) 'car crash fix on = chain, no override, never its own key'
    Assert ($script:Ctl['VICTORY_SHOWN_WHEN_FULL'].IsChecked -eq $false) 'member checkbox follows the preset'
    $script:Ctl['VICTORY_WC_NO_BACK_MIN_KB'].IsChecked = $false
    Assert (($TxPreview.Text).Contains('set "VICTORY_WC_NO_BACK_MIN_KB="')) 'copy-back fix off -> override to empty'
    $script:Ctl['VICTORY_WC_NO_BACK_MIN_KB'].IsChecked = $true
    Assert (-not ($TxPreview.Text).Contains('VICTORY_WC_NO_BACK_MIN_KB')) 'copy-back fix on = chain, no override'
    # 3. slider through the event
    $script:Ctl['VICTORY_AMBIENT'].Value = 1.0
    Assert (($TxPreview.Text).Contains('set "VICTORY_AMBIENT=1"')) 'slider -> preview AMBIENT=1'
    Assert ($script:Ctl['VICTORY_AMBIENT'].Tag.Val.Text -eq '1') 'slider value label = 1'
    # 4. combo through the event
    $cb = $script:Ctl['VICTORY_AMBIENT_SHADE']; foreach ($it in $cb.Items) { if ([string]$it.Tag -eq '0,0.6') { $cb.SelectedItem = $it } }
    Assert (($TxPreview.Text).Contains('set "VICTORY_AMBIENT_SHADE=0,0.6"')) 'combo -> preview AMBIENT_SHADE=0,0.6'
    # 5. unknown value from the .bat files gets its own item
    $n0 = $script:Ctl['VICTORY_TEXTURE_MAX'].Items.Count
    Select-ComboValue $script:Ctl['VICTORY_TEXTURE_MAX'] '768'; $script:State['VICTORY_TEXTURE_MAX'] = '768'; Update-Preview
    Assert ($script:Ctl['VICTORY_TEXTURE_MAX'].Items.Count -eq $n0 + 1) 'foreign combo value adds an item'
    Assert (($TxPreview.Text).Contains('set "VICTORY_TEXTURE_MAX=768"')) 'foreign combo value in preview'
    # 6. profiles
    Assert ($CbProfiles.Items.Count -ge 2) "profile list has $($CbProfiles.Items.Count) entries"
    $rtp = Join-Path $ProfileDir 'RT smooth (Big C).txt'
    Import-Profile $rtp; Update-Preview
    Assert ($script:Ctl['VICTORY_BVH_BUILDER'].IsChecked -eq $true) 'RT profile loads (RT ticked)'
    Assert ($script:State['VICTORY_TEXTURE_KEEP'] -eq '0') 'RT profile has TEXTURE_KEEP=0'
    Assert ($script:State['VICTORY_AMBIENT'] -eq '0.75') 'RT profile resets ambient to 0.75'
    Reset-ToProven; Update-Preview
    Assert ((Get-OverrideLines).Count -eq 0) 'Reset to proven -> no overrides'
    Assert ($script:Ctl['VICTORY_BVH_BUILDER'].IsChecked -eq $false) 'Reset -> RT unticked'
    # 7. special controls
    Set-Special 'CONSOLE' 'series-x'; Assert ([string]$CbConsole.SelectedItem.Tag -eq 'series-x') 'console combo follows Set-Special'
    Set-Special 'PREHEAT_JOBS' '12'; Assert ([string]$CbJobs.SelectedItem.Tag -eq '12') 'jobs combo follows Set-Special'
    Set-Special 'PREHEAT_AGAIN' '1'; Assert ($CkAgain.IsChecked -eq $true -and $script:Again -eq '1') 'again checkbox follows Set-Special'
    Set-Special 'PREHEAT_MODE' 'full'; Assert ([string]$CbMode.SelectedItem.Tag -eq 'full') 'mode combo follows Set-Special'
    Set-Special 'PREHEAT_MODE' 'bogus'; Assert ($script:Mode -eq 'quick') 'unknown mode falls back to quick'
    # 8. texts still build from the live start.bat
    $t = New-PreheatText '8' $false 'quick'
    Assert (-not $t.Contains('--execute')) 'preheat text has no --execute'
    Assert ($t.Contains('" warm --used --jobs 8') -and -not $t.Contains(' shaders --jobs')) 'quick = warm --used only'
    $t = New-PreheatText '12' $true 'full'
    Assert ($t.Contains(' shaders --jobs 12') -and $t.Contains('" warm --jobs 12') -and $t.Contains('warm --again --jobs 12') -and -not $t.Contains('--used')) 'full = shaders + warm (+ again)'
    $t = New-PlayTextX;              Assert (([regex]::Matches($t, '--console series-x')).Count -eq 1) 'series-x text has one console word'
    Write-Host ("SelfTest: {0} failure(s)" -f $fails.Count)
    $win.Close()
    if ($fails.Count -gt 0) { exit 1 } else { exit 0 }
}

$win.ShowDialog() | Out-Null
