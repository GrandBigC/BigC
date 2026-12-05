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
#  Look at the window without opening it (PNG of every page and tab):
#    powershell -NoProfile -ExecutionPolicy Bypass -STA -File BigC.ps1 -Snapshot C:\some\folder
# ============================================================================
param(
    [switch]$DryRun,
    [string]$OutDir = '',
    [string[]]$Set = @(),
    [switch]$SelfTest,    # builds the real window and controls, drives the handlers, never shows it, never launches anything
    [string]$Snapshot = ''   # folder: renders the real window (every page and tab) to PNG files there, never shows it, never launches anything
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

    # ---- Fixes (2026-12-05 final update: all OFF in the engine unless set; tuned.bat turns them on = RECOMMENDED) ----
    @{ Tab='Fixes'; Group='Picture fixes (cost some fps)'; Env='VICTORY_RAW_MOVE_PROBE'; Label='Tree & prop blink fix'; Type='bool'; On='1'; Off=''; Default='1'; Proven=$true
       Tip='Stops trees, bushes, fences and props blinking or popping in (their position data is no longer dropped). Costs some CPU. Tested 2026-12-05: tree blinking gone.' }
    @{ Tab='Fixes'; Group='Picture fixes (cost some fps)'; Env='VICTORY_PLACED_BY_VIEW'; Label='Tree flicker fix (camera angle)'; Type='bool'; On='1'; Off=''; Default='1'
       Tip='For RX 6000 cards: trees and props that vanish or flicker depending on the camera angle.' }
    @{ Tab='Fixes'; Group='Picture fixes (cost some fps)'; Env='VICTORY_PLACED_COPIED'; Label='Tattoos & shirt prints'; Type='bool'; On='1'; Off=''; Default='1'; Proven=$true
       Tip='Shows tattoos, T-shirt prints, logos and jersey numbers. Makes extra copies on the graphics card. Tested 2026-12-05: tattoos and prints are back.' }
    @{ Tab='Fixes'; Group='Picture fixes (cost some fps)'; Env='VICTORY_BAKE_BY_NAME'; Label='Tattoo/print paint shaders'; Type='bool'; On='1'; Off=''; Default='1'; Proven=$true
       Tip='Lets every decal paint shader get its textures. Goes with "Tattoos & shirt prints".' }
    @{ Tab='Fixes'; Group='Picture fixes (cost some fps)'; Env='VICTORY_PARTIAL_WRITTEN'; Label='Streaming texture refresh'; Type='bool'; On='1'; Off=''; Default='1'
       Tip='Fixes blurry or black textures while the world streams in. Costs a bit more CPU.' }
    @{ Tab='Fixes'; Group='Safety guards (cheap, keep on)'; Env='VICTORY_CULL_FLOOR_MB'; Label='Crash guard (culling)'; Type='choice'; Default='16'
       Values=@('|off','16|16 MB (recommended)')
       Tip='Guards against a known crash (at +0x4e9b5xx). 16 is the recommended value; a much higher value may hide props.' }
    @{ Tab='Fixes'; Group='Safety guards (cheap, keep on)'; Env='VICTORY_RELAY_IDLE_GIVEUP'; Label='Freeze guard'; Type='bool'; On='1'; Off=''; Default='1'
       Tip='Stops a rare endless wait (the game freezes and never comes back).' }
    @{ Tab='Fixes'; Group='Safety guards (cheap, keep on)'; Env='VICTORY_LIBRARY_PAGE_SAFE'; Label='Shader cache start guard'; Type='bool'; On='1'; Off=''; Default='1'
       Tip='Avoids an AMD driver crash at start that happens with some shader cache sizes.' }
    @{ Tab='Fixes'; Group='Smoothness (untested gain)'; Env='VICTORY_WINDOW_SPARE_MB'; Label='Reuse memory windows'; Type='choice'; Default='256'
       Values=@('|off','256|256 MB (recommended)','512|512 MB','1024|1024 MB')
       Tip='Reuses memory buffers instead of making new ones. Aims at hitches. The gain is not measured yet.' }

    # ---- Display ----
    @{ Tab='Display'; Env='VICTORY_OUTPUT'; Label='Output resolution'; Type='choice'; Default=''
       Values=@('|game setting (normal)','1280x720|1280x720 (fastest, blurry)','1664x936|1664x936 (faster)','1920x1080|1920x1080','2560x1440|2560x1440 (Series X only, heavy)','3840x2160|3840x2160 (Series X only, heaviest)')
       Tip='The size of the picture the game makes (VICTORY_OUTPUT). Only these 5 sizes exist in the game. Series S draws the world at 2/3 of this and FSR upscales it (1080p = 1280x720 drawn). Series S crashes at start above 1080p (its back buffer memory is too small), so the launcher leaves 1440p/4K out on Series S. Series X draws at the full size (1440p tested 2026-12-04: works, about 10 real fps on an RX 6700 XT). Lower = more fps where the graphics card is the limit (standing, indoors); little change while driving (the CPU is the limit there).' }
    @{ Tab='Display'; Env='VICTORY_FSR_VERSION'; Label='Upscaler version'; Type='choice'; Default=''
       Values=@('|FSR 4 when the card offers it (normal)','3|FSR 3.1 (lighter, a bit softer)')
       Tip='Which AMD upscaler sharpens the picture. FSR 4 looks best; FSR 3.1 costs less on RX 6000 cards.' }
    @{ Tab='Display'; Env='VICTORY_UPSCALER'; Label='Series X upscaler'; Type='choice'; Default=''
       Values=@('|automatic (Series X: AMD FSR, so frame gen works)','6|game''s own upscaler (Series X: no frame gen)','7|AMD FSR always')
       Tip='Series X normally uses the game''s own upscaler, and frame gen cannot hook into that. Automatic writes VICTORY_UPSCALER=7 when Console is Series X (tested 2026-12-04: frame gen on, about 12 real / 25 shown fps), with 1080p output when no size is picked; at 4K it keeps the game''s own upscaler (AMD FSR at native 4K crashes). On Series X AMD FSR draws at the full output size (no upscale), so it is heavier than Series S. Series S is not changed.' }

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
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL'; Label='Fps panel (F3)'; Type='bool'; On='1'; Off='0'; Default='1'
       Tip='Small fps and memory box in the corner. F3 in game turns it on and off.' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_POS'; Label='Panel corner'; Type='choice'; Default='top-right'
       Values=@('top-left|top left','top-right|top right','bottom-left|bottom left','bottom-right|bottom right')
       Tip='Corner for the fps box.' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_STYLE'; Label='Fps box style'; Type='choice'; Default='vice'
       Values=@('|classic','bigc|Big C (neon)','vice|new glass look (normal)')
       Tip='Look of the fps box. Big C = dark purple, pink border, big pink fps number, teal labels. New glass look = wider box with smooth text; the sliders below set its size and see-through.' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_GLASS'; Label='See-through panel'; Type='bool'; On='1'; Off=''; Default='1'
       Tip='The game shows through the fps box (new glass look only).' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_SCALE'; Label='Panel size (%)'; Type='slider'; Min=40; Max=150; Step=5; Format='0'; Default='55'
       Tip='Size of the fps box in percent (new glass look only). 55 = normal here; the engine uses 65 when not set.' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_ALPHA'; Label='Panel see-through (%)'; Type='slider'; Min=0; Max=100; Step=5; Format='0'; Default='40'
       Tip='How solid the glass is: 0 = fully clear, 100 = solid. The text stays solid. 40 = normal.' }
    @{ Tab='Display'; Group='Fps panel (F3)'; Env='VICTORY_PANEL_SENSORS'; Label='Panel clocks and temps'; Type='choice'; Default='2'
       Values=@('|off','1|CPU clock','2|CPU clock + AMD GPU temp and clocks (normal)')
       Tip='Extra rows in the fps box (new glass look only). The GPU part needs an AMD card; on other cards it stays empty.' }
    @{ Tab='Graphics & Lighting'; Group='Ray tracing (software, leave off)'; Env='VICTORY_BVH_BUILDER'; Label='Ray tracing (software, leave off)'; Type='bool'; On='1'; Off=''; Default=''
       Apply=@{ VICTORY_MEMORY_CARD_MB='1024'; VICTORY_AMBIENT_RT='1.5'; VICTORY_TEXTURE_MAX='512'; VICTORY_CARD_BUFFERS_MB='768'; VICTORY_WINDOWS_BAR_MB='512'; VICTORY_BVH_QUARANTINE='1'; VICTORY_TEXTURE_KEEP='0' }
       Tip='Software ray tracing (no hardware RT yet). On RX 6000 it costs a lot of FPS for little visible change. Leave off. Ticking it also sets the memory-saving RT settings; unticking puts them back.' }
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
       Values=@('0|0 = none on the card (8 GB cards)','512|512','768|768 (normal)','1024|1024')
       Tip='Video memory for other game data. 768 = normal.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_CARD_WINDOWS_PERCENT'; Label='Card windows (% cap)'; Type='slider'; Min=50; Max=90; Step=5; Format='0'; Default='70'
       Tip='Limit for that data in percent. Keep 70; higher ran out of memory.' }
    @{ Tab='Textures / VRAM'; Env='VICTORY_WINDOWS_BAR_MB'; Label='BAR windows (MB)'; Type='choice'; Default='1024'
       Values=@('256|256 (8 GB cards)','512|512 (for ray tracing)','768|768','1024|1024 (normal)')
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
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_VRAM_MODE'; Label='Graphics card size'; Type='choice'; Default=''
       Values=@('|automatic (normal)','8|8 GB card','12|12 GB card','16|16 GB card','24|24 GB card')
       Tip='Forces the engine''s memory plan for this card size. Automatic reads the card. 8 = also sets the hidden 8 GB values no other switch can set.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_CARD_BUFFERS_MIN_KB'; Label='Smallest card copy (KB)'; Type='choice'; Default='256'
       Values=@('256|256 (normal)','512|512 (8 GB cards)')
       Tip='Game data smaller than this stays in RAM instead of getting a copy on the card.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_WINDOWS_BAR_PERCENT'; Label='BAR windows (% cap)'; Type='choice'; Default=''
       Values=@('|code default (normal)','72|72 (8 GB cards)')
       Tip='Upper limit for the fast BAR window memory, in % of the card.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_ROOM_REAL'; Label='Strict texture room'; Type='bool'; On='1'; Off=''; Default=''
       Tip='Near the memory limit, gaps alone do not count as room for new textures. Keeps a small card from overfilling. Turn off if textures stay blurry or black.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_RAM_TIGHT_WINDOWS'; Label='Tight RAM mode'; Type='bool'; On='1'; Off=''; Default=''
       Tip='For PCs with 24 GB RAM or less only. Puts memory windows on the card first when RAM is short. On 32 GB PCs it hurts textures: keep off there.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_SEGMENT_TIGHT'; Label='Shared memory trim point (%)'; Type='choice'; Default='92'
       Values=@('85|85 (16 GB PCs)','92|92 (normal)')
       Tip='When shared (system) memory used by the card passes this %, idle work buffers are freed.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_SEND_SPARE_MB'; Label='Spare upload memory (MB)'; Type='choice'; Default='128'
       Values=@('24|24 (16 GB PCs)','128|128 (normal)')
       Tip='Upload memory kept ready for reuse. Less = less RAM used.' }
    @{ Tab='Textures / VRAM'; Group='Low-end memory (8 GB card or 16 GB RAM, untested)'; Env='VICTORY_SCRATCH_SPARE_MB'; Label='Spare scratch memory (MB)'; Type='choice'; Default='128'
       Values=@('16|16 (16 GB PCs)','128|128 (normal)')
       Tip='Scratch memory kept ready for reuse. Less = less RAM used.' }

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
    'VICTORY_PANEL_STYLE' = 'Look of the fps counter. New glass look = the new see-through box.'
    'VICTORY_PANEL_GLASS' = 'The game shows through the fps box.'
    'VICTORY_PANEL_SCALE' = 'How big the fps box is.'
    'VICTORY_PANEL_ALPHA' = 'How see-through the fps box is. Lower = clearer.'
    'VICTORY_PANEL_SENSORS' = 'Adds CPU clock, and on AMD cards the GPU temperature and clocks, to the fps box.'
    'VICTORY_RAW_MOVE_PROBE' = 'Stops trees, bushes, fences and props blinking or popping in. Costs some CPU.'
    'VICTORY_PLACED_BY_VIEW' = 'RX 6000 cards: stops trees and props vanishing at some camera angles.'
    'VICTORY_PLACED_COPIED' = 'Shows tattoos, T-shirt prints, logos and jersey numbers. Uses a bit more graphics card work.'
    'VICTORY_BAKE_BY_NAME' = 'Lets all tattoo and print shaders get their textures. Goes with the one above.'
    'VICTORY_PARTIAL_WRITTEN' = 'Fixes blurry or black textures while the world loads in. A bit more CPU.'
    'VICTORY_CULL_FLOOR_MB' = 'Guards against a known crash. 16 = recommended. Much higher may hide props.'
    'VICTORY_RELAY_IDLE_GIVEUP' = 'Stops a rare freeze where the game waits forever.'
    'VICTORY_LIBRARY_PAGE_SAFE' = 'Avoids an AMD driver crash at start with some shader cache sizes.'
    'VICTORY_WINDOW_SPARE_MB' = 'Reuses memory instead of making new memory. Aims at hitches; the gain is not measured yet.'
    'VICTORY_VRAM_MODE' = 'Tell the engine your graphics card size. Automatic is right for most cards.'
    'VICTORY_CARD_BUFFERS_MIN_KB' = 'Small game data stays in RAM. 512 saves card memory on 8 GB cards.'
    'VICTORY_WINDOWS_BAR_PERCENT' = 'Limit for the fast shared memory lane. 72 for 8 GB cards.'
    'VICTORY_ROOM_REAL' = 'Stops a small card from overfilling with textures. Off if textures stay blurry.'
    'VICTORY_RAM_TIGHT_WINDOWS' = 'Only for 16-24 GB RAM PCs. Keep off with 32 GB.'
    'VICTORY_SEGMENT_TIGHT' = 'When to free idle buffers in shared memory. 85 for 16 GB PCs.'
    'VICTORY_SEND_SPARE_MB' = 'Spare upload memory. 24 saves RAM on 16 GB PCs.'
    'VICTORY_SCRATCH_SPARE_MB' = 'Spare scratch memory. 16 saves RAM on 16 GB PCs.'
    'VICTORY_NATIVE_MOUSE' = 'Mouse moves the camera directly. Best mouse feel.'
    'VICTORY_NATIVE_KEYS' = 'Standard PC keys (Shift sprint, Q cover...).'
    'VICTORY_BVH_BUILDER' = 'Software ray tracing (no hardware RT yet). On RX 6000 it costs a lot of FPS for little visible change. Leave off.'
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
    # VICTORY_UPSCALER is not read back: the 2026-12-04 launcher wrote its automatic Series X value as a plain line.
    foreach ($k in $prev.Keys) { if ($script:OptByEnv.ContainsKey($k) -and $k -ne 'VICTORY_UPSCALER') { $script:State[$k] = $prev[$k] } }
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
    # AMD FSR on Series X draws at the full output size, and the Series X output is 4K unless set: native 4K crashed
    # 3 s in (2026-12-04, title+0x2219650). So automatic means 1080p when no size is picked, and the title's own upscaler at 4K.
    # Written as `if ... set` lines: Read-SetLines skips those, so the next launch does not read them back as the player's own choice.
    if ($script:Console -eq 'series-x' -and [string]$script:State['VICTORY_UPSCALER'] -eq '') {
        $out = [string]$script:State['VICTORY_OUTPUT']
        if ($out -eq '') { $lines += 'if "%XEN_BIGC%"=="1" set "VICTORY_OUTPUT=1920x1080"'; $lines += 'if "%XEN_BIGC%"=="1" set "VICTORY_UPSCALER=7"' }
        elseif ($out -ne '3840x2160') { $lines += 'if "%XEN_BIGC%"=="1" set "VICTORY_UPSCALER=7"' }
    }
    elseif ($script:Console -eq 'series-x' -and [string]$script:State['VICTORY_UPSCALER'] -eq '7' -and [string]$script:State['VICTORY_OUTPUT'] -eq '') {
        $lines += 'if "%XEN_BIGC%"=="1" set "VICTORY_OUTPUT=1920x1080"'
    }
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
    if ($SelfTest -or $Snapshot -ne '') { throw 'Run -SelfTest / -Snapshot with powershell -STA (they never relaunch the real window).' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $MyInvocation.MyCommand.Path)
    exit 0
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

if (-not (Test-Path -LiteralPath $Sys)) {
    [Windows.MessageBox]::Show("system folder not found:`n$Sys", "Big C's Build", 'OK', 'Error') | Out-Null
    exit 1
}
New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null

# Self-test and snapshots never write ui-mode.txt (they only look).
$script:NoPersist = ($SelfTest -or $Snapshot -ne '')
$FluxerUrl = 'https://fluxer.gg/GvltmZvo'

# ---------------------------------------------------------------------------
#  Header art: vector palms and skyline (path data made here, dropped into the XAML below)
# ---------------------------------------------------------------------------
function Format-Pt([double]$x, [double]$y) { return ('{0},{1}' -f $x.ToString('0.#', $Inv), $y.ToString('0.#', $Inv)) }

function New-PalmData([double]$bx, [double]$by, [double]$cx, [double]$cy, [double]$bend, [object[]]$fronds) {
    $sb = New-Object Text.StringBuilder
    $qx = ($bx + $cx) / 2 + $bend; $qy = ($by + $cy) / 2
    [void]$sb.Append(('M {0} Q {1} {2} L {3} Q {4} {5} Z ' -f (Format-Pt ($bx - 6) $by), (Format-Pt ($qx - 4) $qy), (Format-Pt ($cx - 2.5) $cy), (Format-Pt ($cx + 2.5) $cy), (Format-Pt ($qx + 4) $qy), (Format-Pt ($bx + 6) $by)))
    foreach ($fr in $fronds) {
        $a = [double]$fr[0] * [math]::PI / 180; $len = [double]$fr[1]; $droop = [double]$fr[2]
        $dx = [math]::Cos($a); $dy = [math]::Sin($a)
        $tx = $cx + $dx * $len; $ty = $cy + $dy * $len + $droop
        $kx = $cx + $dx * $len * 0.55; $ky = $cy + $dy * $len * 0.55 - $droop * 0.45
        $left = @(); $right = @()
        for ($i = 0; $i -le 12; $i++) {
            $t = $i / 12.0
            $px = (1 - $t) * (1 - $t) * $cx + 2 * (1 - $t) * $t * $kx + $t * $t * $tx
            $py = (1 - $t) * (1 - $t) * $cy + 2 * (1 - $t) * $t * $ky + $t * $t * $ty
            $ddx = 2 * (1 - $t) * ($kx - $cx) + 2 * $t * ($tx - $kx); $ddy = 2 * (1 - $t) * ($ky - $cy) + 2 * $t * ($ty - $ky)
            $dl = [math]::Sqrt($ddx * $ddx + $ddy * $ddy); if ($dl -lt 1e-6) { $dl = 1 }
            $ux = $ddx / $dl; $uy = $ddy / $dl; $nx = -$uy; $ny = $ux
            $w = 1.6 * (1 - $t) + 0.3
            $left += (Format-Pt ($px + $nx * $w) ($py + $ny * $w)); $right = @((Format-Pt ($px - $nx * $w) ($py - $ny * $w))) + $right
            if ($i -ge 1 -and $i -le 11) {
                $L = $len * (0.30 - 0.17 * $t); $wb = $len * 0.03 * (1 - 0.5 * $t)
                foreach ($side in @(-1, 1)) {
                    $lx = $px + $nx * $side * $L * 0.8 + $ux * $L * 0.5; $ly = $py + $ny * $side * $L * 0.8 + $uy * $L * 0.5 + $L * 0.45
                    [void]$sb.Append(('M {0} L {1} L {2} Z ' -f (Format-Pt ($px - $ux * $wb) ($py - $uy * $wb)), (Format-Pt $lx $ly), (Format-Pt ($px + $ux * $wb) ($py + $uy * $wb))))
                }
            }
        }
        [void]$sb.Append('M ' + (($left + $right) -join ' L ') + ' Z ')
    }
    foreach ($o in @(@(-4, 4), @(3, 5), @(0, 8))) {
        $ox = $cx + $o[0]; $oy = $cy + $o[1]
        [void]$sb.Append(('M {0} a 3.2,3.2 0 1 0 6.4,0 a 3.2,3.2 0 1 0 -6.4,0 Z ' -f (Format-Pt ($ox - 3.2) $oy)))
    }
    return 'F1 ' + $sb.ToString().Trim()
}

function New-CityData([object[]]$blocks, [double]$horizon) {
    $parts = @()
    foreach ($b in $blocks) {
        $x = [double]$b[0]; $w = [double]$b[1]; $h = [double]$b[2]
        $parts += ('M {0} V {1} H {2} V {3} Z' -f (Format-Pt $x $horizon), ($horizon - $h).ToString('0.#', $Inv), ($x + $w).ToString('0.#', $Inv), $horizon.ToString('0.#', $Inv))
        if ($b.Count -gt 3) { $parts += ('M {0} V {1} H {2} V {3} Z' -f (Format-Pt ($x + $w / 2 - 1) ($horizon - $h)), ($horizon - $h - [double]$b[3]).ToString('0.#', $Inv), ($x + $w / 2 + 1).ToString('0.#', $Inv), ($horizon - $h).ToString('0.#', $Inv)) }
    }
    return ($parts -join ' ')
}

function New-CityLights([object[]]$blocks, [double]$horizon) {
    $rnd = New-Object Random 7
    $parts = @()
    foreach ($b in $blocks) {
        $x = [double]$b[0]; $w = [double]$b[1]; $h = [double]$b[2]
        for ($yy = $horizon - $h + 6; $yy -lt $horizon - 4; $yy += 6) {
            for ($xx = $x + 3; $xx -lt $x + $w - 3; $xx += 5) {
                if ($rnd.NextDouble() -lt 0.22) { $parts += ('M {0} h 2 v 2.5 h -2 Z' -f (Format-Pt $xx $yy)) }
            }
        }
    }
    return ($parts -join ' ')
}

$Horizon = 170
$CityFar  = @(@(220, 18, 34), @(240, 14, 52), @(328, 22, 30), @(470, 18, 44), @(556, 18, 66), @(620, 24, 50), @(664, 16, 74), @(688, 12, 40))
$CityNear = @(@(262, 14, 40), @(278, 12, 58), @(292, 18, 70), @(312, 10, 46), @(324, 16, 54), @(372, 14, 24), @(388, 10, 16), @(440, 12, 20), @(456, 16, 28),
              @(488, 12, 60), @(502, 20, 112, 14), @(524, 14, 82), @(540, 24, 132, 12), @(566, 10, 70), @(578, 18, 96), @(598, 12, 58),
              @(612, 26, 120, 10), @(640, 14, 84), @(656, 20, 66), @(678, 12, 50), @(692, 8, 40))
$PalmL = New-PalmData 40 200 118 38 -30 @(@(-170, 118, 44), @(-142, 96, 28), @(-110, 72, 14), @(-72, 78, 18), @(-38, 108, 32), @(-6, 118, 50), @(26, 92, 52), @(152, 92, 50), @(180, 106, 56))
$PalmR = New-PalmData 712 200 640 46 26 @(@(-178, 116, 46), @(-148, 94, 28), @(-114, 74, 14), @(-76, 80, 20), @(-40, 104, 32), @(-8, 112, 48), @(28, 86, 50), @(150, 92, 52))

$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Big C's Build" Width="1120" Height="825" MinWidth="730" MinHeight="540"
        WindowStyle="None" ResizeMode="CanResize" Background="#0D0B1E"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="13" Foreground="#EEE9FF">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="46" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <LinearGradientBrush x:Key="HotGrad" StartPoint="0,0" EndPoint="1,0.4">
      <GradientStop Color="#FF2BD6" Offset="0"/><GradientStop Color="#C42BE8" Offset="0.55"/><GradientStop Color="#8A3BFF" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ToggleOn" StartPoint="0,0" EndPoint="1,0">
      <GradientStop Color="#6A3BFF" Offset="0"/><GradientStop Color="#A63DFF" Offset="1"/>
    </LinearGradientBrush>

    <!-- tooltips -->
    <Style TargetType="ToolTip">
      <Setter Property="MaxWidth" Value="480"/><Setter Property="Background" Value="#1A1433"/><Setter Property="Foreground" Value="#EEE9FF"/>
      <Setter Property="BorderBrush" Value="#A63DFF"/><Setter Property="Padding" Value="10,8"/>
      <Setter Property="ContentTemplate"><Setter.Value><DataTemplate><TextBlock Text="{Binding}" TextWrapping="Wrap" MaxWidth="460"/></DataTemplate></Setter.Value></Setter>
    </Style>

    <!-- slim scrollbars -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="7"/><Setter Property="MinWidth" Value="7"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Border CornerRadius="4" Background="#12FFFFFF">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="#6F58C9"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </Border>
        </ControlTemplate>
      </Setter.Value></Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="7"/><Setter Property="MinHeight" Value="7"/>
          <Setter Property="Template"><Setter.Value>
            <ControlTemplate TargetType="ScrollBar">
              <Border CornerRadius="4" Background="#12FFFFFF">
                <Track x:Name="PART_Track" IsDirectionReversed="False">
                  <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="#6F58C9"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
                </Track>
              </Border>
            </ControlTemplate>
          </Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <!-- dropdowns -->
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#E8E2FF"/><Setter Property="FontSize" Value="14"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ComboBoxItem">
          <Border x:Name="Bd" CornerRadius="6" Padding="12,7" Margin="4,1" Background="Transparent">
            <ContentPresenter/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="#FF7BEA"/></Trigger>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#3A2A70"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#F4F0FF"/><Setter Property="Background" Value="#1C1638"/><Setter Property="BorderBrush" Value="#3A3166"/>
      <Setter Property="FontSize" Value="14"/><Setter Property="Height" Value="38"/><Setter Property="MaxDropDownHeight" Value="360"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ComboBox">
          <Grid>
            <ToggleButton Focusable="False" ClickMode="Press" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
              <ToggleButton.Template>
                <ControlTemplate TargetType="ToggleButton">
                  <Border x:Name="Bd" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">
                    <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE70D;" FontSize="12" Foreground="#D9D2F5" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,14,0"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#8A6CFF"/></Trigger>
                    <Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#A63DFF"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </ToggleButton.Template>
            </ToggleButton>
            <ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" Margin="16,0,38,0" VerticalAlignment="Center" HorizontalAlignment="Left">
              <ContentPresenter.ContentTemplate><DataTemplate><TextBlock Text="{Binding}" TextTrimming="CharacterEllipsis"/></DataTemplate></ContentPresenter.ContentTemplate>
            </ContentPresenter>
            <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
              <Border MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}"
                      Background="#1A1433" BorderBrush="#4A3C80" BorderThickness="1" CornerRadius="9" Margin="0,4,0,0" Padding="0,4">
                <ScrollViewer><ItemsPresenter/></ScrollViewer>
              </Border>
            </Popup>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- text boxes -->
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#1C1638"/><Setter Property="Foreground" Value="#F4F0FF"/><Setter Property="BorderBrush" Value="#3A3166"/>
      <Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="10,0"/><Setter Property="FontSize" Value="14"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="CaretBrush" Value="#FF7BEA"/><Setter Property="SelectionBrush" Value="#A63DFF"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="Bd" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#8A6CFF"/></Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#A63DFF"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- sliders -->
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton">
        <Border Height="6" CornerRadius="3"><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#6A3BFF" Offset="0"/><GradientStop Color="#E23DDF" Offset="1"/></LinearGradientBrush></Border.Background></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlRest" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="6" Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Slider">
          <Grid Height="26" Background="Transparent">
            <Border Height="6" CornerRadius="3" Background="#2A2448" VerticalAlignment="Center"/>
            <Track x:Name="PART_Track">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource SlRest}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
              <Track.Thumb><Thumb Width="18" Height="18"><Thumb.Template><ControlTemplate TargetType="Thumb">
                <Ellipse Fill="#F1ECFF" Stroke="#A63DFF" StrokeThickness="2"/>
              </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
            </Track>
          </Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- on/off pill switch (every option checkbox) -->
    <Style TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Grid Width="54" Height="30">
              <Border x:Name="Track" CornerRadius="15" Background="#2A2448" BorderBrush="#4A3F75" BorderThickness="1"/>
              <Ellipse x:Name="Knob" Width="22" Height="22" Margin="4,0" HorizontalAlignment="Left" Fill="#9C93C0"/>
            </Grid>
            <TextBlock x:Name="Lbl" Text="Off" Margin="12,0,0,0" VerticalAlignment="Center" FontSize="14" Foreground="#A49CC0" MinWidth="28"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="BorderBrush" Value="#8A6CFF"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Track" Property="Background" Value="{StaticResource ToggleOn}"/>
              <Setter TargetName="Track" Property="BorderBrush" Value="#9A6BFF"/>
              <Setter TargetName="Track" Property="Effect"><Setter.Value><DropShadowEffect Color="#8A3BFF" BlurRadius="12" ShadowDepth="0" Opacity="0.55"/></Setter.Value></Setter>
              <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
              <Setter TargetName="Knob" Property="Fill" Value="#F1ECFF"/>
              <Setter TargetName="Lbl" Property="Text" Value="On"/>
              <Setter TargetName="Lbl" Property="Foreground" Value="#F4F0FF"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <!-- small switch that shows its own text (second pass) -->
    <Style x:Key="CheckText" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Foreground" Value="#A49CC0"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Grid Width="32" Height="18">
              <Border x:Name="Track" CornerRadius="9" Background="#2A2448" BorderBrush="#4A3F75" BorderThickness="1"/>
              <Ellipse x:Name="Knob" Width="12" Height="12" Margin="3,0" HorizontalAlignment="Left" Fill="#9C93C0"/>
            </Grid>
            <ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Track" Property="Background" Value="{StaticResource ToggleOn}"/>
              <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
              <Setter TargetName="Knob" Property="Fill" Value="#F1ECFF"/>
              <Setter Property="Foreground" Value="#F4F0FF"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- tabs -->
    <Style TargetType="TabControl">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="TabControl">
          <Grid>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Border BorderBrush="#2A2350" BorderThickness="0,0,0,1" Margin="14,6,14,0">
              <StackPanel Orientation="Horizontal" IsItemsHost="True"/>
            </Border>
            <Border Grid.Row="1" Margin="14,12,14,14" CornerRadius="12" Background="#5C090616" BorderBrush="#2A2350" BorderThickness="1">
              <Grid>
                <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <ContentPresenter x:Name="PART_SelectedContentHost" ContentSource="SelectedContent" Margin="10,4,6,0"/>
                <StackPanel Grid.Row="1" Orientation="Horizontal" Margin="26,6,0,12">
                  <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE946;" FontSize="16" Foreground="#8F86B0" VerticalAlignment="Center"/>
                  <TextBlock Text="These settings are for advanced users. Adjust at your own risk." Foreground="#8F86B0" FontSize="13" Margin="12,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
              </Grid>
            </Border>
          </Grid>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#D6D0EE"/><Setter Property="FontSize" Value="14.5"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="TabItem">
          <Grid Background="Transparent">
            <Border x:Name="Hover" CornerRadius="8,8,0,0" Background="Transparent"/>
            <ContentPresenter ContentSource="Header" Margin="14,13,14,13" VerticalAlignment="Center"/>
            <Border x:Name="Line" Height="3" CornerRadius="2" VerticalAlignment="Bottom" Margin="6,0,6,-1" Background="Transparent"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Hover" Property="Background" Value="#14FFFFFF"/></Trigger>
            <Trigger Property="IsSelected" Value="True">
              <Setter Property="Foreground" Value="#FF4FDF"/>
              <Setter TargetName="Line" Property="Background" Value="{StaticResource HotGrad}"/>
              <Setter TargetName="Line" Property="Effect"><Setter.Value><DropShadowEffect Color="#FF2BD6" BlurRadius="10" ShadowDepth="0" Opacity="0.8"/></Setter.Value></Setter>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <!-- buttons -->
    <Style x:Key="CardBtn" TargetType="Button">
      <Setter Property="Background" Value="#1A1536"/><Setter Property="BorderBrush" Value="#342C62"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Foreground" Value="#EEE9FF"/><Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="20,0"/><Setter Property="Height" Value="60"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" CornerRadius="16" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#8A6CFF"/><Setter TargetName="Bd" Property="Background" Value="#241C4A"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="#30255E"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="InnerBtn" TargetType="Button" BasedOn="{StaticResource CardBtn}">
      <Setter Property="Background" Value="#2A2150"/><Setter Property="Height" Value="40"/><Setter Property="Padding" Value="16,0"/>
    </Style>
    <Style x:Key="OutlineBtn" TargetType="Button" BasedOn="{StaticResource CardBtn}">
      <Setter Property="Background" Value="#1D0F36"/><Setter Property="BorderBrush" Value="#E63FE0"/><Setter Property="BorderThickness" Value="2"/><Setter Property="Foreground" Value="#FF8CF0"/>
      <Setter Property="Effect"><Setter.Value><DropShadowEffect Color="#E63FE0" BlurRadius="16" ShadowDepth="0" Opacity="0.35"/></Setter.Value></Setter>
    </Style>
    <Style x:Key="PreheatBtn" TargetType="Button" BasedOn="{StaticResource CardBtn}">
      <Setter Property="Height" Value="86"/><Setter Property="FontSize" Value="17"/><Setter Property="FontWeight" Value="Bold"/><Setter Property="BorderBrush" Value="#6F5CE0"/><Setter Property="Padding" Value="10,0"/>
      <Setter Property="Background"><Setter.Value><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#2E2366" Offset="0"/><GradientStop Color="#221A4E" Offset="1"/></LinearGradientBrush></Setter.Value></Setter>
      <Setter Property="Effect"><Setter.Value><DropShadowEffect Color="#7B5CFF" BlurRadius="18" ShadowDepth="0" Opacity="0.45"/></Setter.Value></Setter>
    </Style>
    <Style x:Key="GlowBtn" TargetType="Button">
      <Setter Property="Foreground" Value="White"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Background" Value="{StaticResource HotGrad}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="Root">
            <Border x:Name="Glow" CornerRadius="16" Background="{TemplateBinding Background}">
              <Border.Effect><DropShadowEffect Color="#FF2BD6" BlurRadius="22" ShadowDepth="0" Opacity="0.55"/></Border.Effect>
            </Border>
            <Border CornerRadius="16">
              <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#40FFFFFF" Offset="0"/><GradientStop Color="#08FFFFFF" Offset="0.5"/><GradientStop Color="#22000000" Offset="1"/></LinearGradientBrush></Border.Background>
            </Border>
            <Border CornerRadius="16" BorderThickness="1">
              <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#AAFFFFFF" Offset="0"/><GradientStop Color="#10FFFFFF" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
            </Border>
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Glow" Property="Effect"><Setter.Value><DropShadowEffect Color="#FF2BD6" BlurRadius="36" ShadowDepth="0" Opacity="0.9"/></Setter.Value></Setter>
            </Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Root" Property="Opacity" Value="0.85"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Root" Property="Opacity" Value="0.35"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="CapBtn" TargetType="Button">
      <Setter Property="Width" Value="48"/><Setter Property="Height" Value="38"/><Setter Property="Foreground" Value="#D6D0EE"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/><Setter Property="FontSize" Value="12"/><Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" Background="Transparent" CornerRadius="6"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#22FFFFFF"/></Trigger>
            <MultiTrigger>
              <MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="close"/></MultiTrigger.Conditions>
              <Setter TargetName="Bd" Property="Background" Value="#E81123"/>
            </MultiTrigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="NavBtn" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#D8D2F0"/><Setter Property="FontSize" Value="15"/><Setter Property="Cursor" Value="Hand"/><Setter Property="GroupName" Value="Nav"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="Bd" CornerRadius="14" Height="64" Margin="0,3" Padding="18,0" Background="Transparent" BorderThickness="1" BorderBrush="Transparent">
            <ContentPresenter VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#16FFFFFF"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="SemiBold"/>
              <Setter TargetName="Bd" Property="BorderBrush" Value="#55FF7BEA"/>
              <Setter TargetName="Bd" Property="Background"><Setter.Value>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#B42BD8" Offset="0"/><GradientStop Color="#6A2AAE" Offset="0.55"/><GradientStop Color="#3A2470" Offset="1"/></LinearGradientBrush>
              </Setter.Value></Setter>
              <Setter TargetName="Bd" Property="Effect"><Setter.Value><DropShadowEffect Color="#C42BE8" BlurRadius="20" ShadowDepth="0" Opacity="0.45"/></Setter.Value></Setter>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="LinkNavBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#FF8CF0"/><Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" CornerRadius="14" Height="56" Margin="0,3" Padding="20,0" Background="#1D0F36" BorderThickness="1.5" BorderBrush="#E63FE0">
            <Border.Effect><DropShadowEffect Color="#E63FE0" BlurRadius="14" ShadowDepth="0" Opacity="0.3"/></Border.Effect>
            <ContentPresenter VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2E1550"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="ModePill" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border CornerRadius="17" Background="#1A1536" BorderBrush="#3A3070" BorderThickness="1" Padding="3">
            <StackPanel Orientation="Horizontal">
              <Border x:Name="SegS" CornerRadius="14" Padding="16,6"><TextBlock x:Name="TxS" Text="SIMPLE" FontWeight="Bold" FontSize="12.5" Foreground="#A49CC0"/></Border>
              <Border x:Name="SegA" CornerRadius="14" Padding="16,6"><TextBlock x:Name="TxA" Text="ADVANCED" FontWeight="Bold" FontSize="12.5" Foreground="#A49CC0"/></Border>
            </StackPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="Tag" Value="simple">
              <Setter TargetName="SegS" Property="Background" Value="{StaticResource HotGrad}"/><Setter TargetName="TxS" Property="Foreground" Value="White"/>
              <Setter TargetName="SegS" Property="Effect"><Setter.Value><DropShadowEffect Color="#FF2BD6" BlurRadius="12" ShadowDepth="0" Opacity="0.6"/></Setter.Value></Setter>
            </Trigger>
            <Trigger Property="Tag" Value="advanced">
              <Setter TargetName="SegA" Property="Background" Value="{StaticResource HotGrad}"/><Setter TargetName="TxA" Property="Foreground" Value="White"/>
              <Setter TargetName="SegA" Property="Effect"><Setter.Value><DropShadowEffect Color="#FF2BD6" BlurRadius="12" ShadowDepth="0" Opacity="0.6"/></Setter.Value></Setter>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#E0130F2B"/><Setter Property="BorderBrush" Value="#2E2756"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="16"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe UI Black"/><Setter Property="FontStyle" Value="Italic"/><Setter Property="FontSize" Value="26"/><Setter Property="Foreground" Value="White"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="Bold"/><Setter Property="FontSize" Value="15"/><Setter Property="Foreground" Value="#FF4FDF"/><Setter Property="Margin" Value="0,22,0,8"/>
    </Style>
    <Style x:Key="Body" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13.5"/><Setter Property="Foreground" Value="#CFC8E8"/><Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>

  <Border x:Name="RootBorder" BorderBrush="#2E2654" BorderThickness="1">
    <Border.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0.3,1">
        <GradientStop Color="#0D0B1E" Offset="0"/><GradientStop Color="#120D28" Offset="0.55"/><GradientStop Color="#1A1033" Offset="1"/>
      </LinearGradientBrush>
    </Border.Background>
    <Grid>
      <!-- soft neon glow, bottom right -->
      <Ellipse Width="1100" Height="360" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-420,-190" IsHitTestVisible="False">
        <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#55B02BD6" Offset="0"/><GradientStop Color="#00B02BD6" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
      </Ellipse>
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="46"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- title bar (drag area = WindowChrome caption) -->
        <Grid Grid.Row="0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <StackPanel Orientation="Horizontal" Margin="22,0,0,0" VerticalAlignment="Center">
            <Border Width="34" Height="34" CornerRadius="9" BorderThickness="1.5" BorderBrush="#C42BE8">
              <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#2A1046" Offset="0"/><GradientStop Color="#0E0820" Offset="1"/></LinearGradientBrush></Border.Background>
              <Border.Effect><DropShadowEffect Color="#FF2BD6" BlurRadius="12" ShadowDepth="0" Opacity="0.6"/></Border.Effect>
              <TextBlock Text="C" FontFamily="Segoe UI Black" FontSize="24" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-3,0,0" Foreground="{StaticResource HotGrad}"/>
            </Border>
            <TextBlock Text="Big C's Build" FontSize="17" FontWeight="SemiBold" Foreground="#F4F0FF" Margin="14,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Top" Margin="0,4,8,0">
            <Button x:Name="BtnMin" Style="{StaticResource CapBtn}" Content="&#xE921;" ToolTip="Minimize"/>
            <Button x:Name="BtnMax" Style="{StaticResource CapBtn}" Content="&#xE922;" ToolTip="Maximize / restore"/>
            <Button x:Name="BtnClose" Style="{StaticResource CapBtn}" Content="&#xE8BB;" Tag="close" ToolTip="Close"/>
          </StackPanel>
        </Grid>

        <!-- sidebar + content -->
        <Grid Grid.Row="1">
          <Grid.ColumnDefinitions><ColumnDefinition Width="176"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Grid.Column="0" Background="#99100C24" BorderBrush="#221C40" BorderThickness="0,1,1,1" CornerRadius="0,18,18,0">
            <StackPanel Margin="10,40,10,0">
              <RadioButton x:Name="NavHome" Style="{StaticResource NavBtn}" IsChecked="True">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE80F;" FontSize="20" VerticalAlignment="Center"/><TextBlock Text="Home" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="NavSettings" Style="{StaticResource NavBtn}">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE713;" FontSize="20" VerticalAlignment="Center"/><TextBlock Text="Settings" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="NavAbout" Style="{StaticResource NavBtn}">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE946;" FontSize="20" VerticalAlignment="Center"/><TextBlock Text="About" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </RadioButton>
              <RadioButton x:Name="NavChangelog" Style="{StaticResource NavBtn}">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE8A5;" FontSize="20" VerticalAlignment="Center"/><TextBlock Text="Changelog" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </RadioButton>
              <Rectangle Height="1" Fill="#2A2350" Margin="10,16,10,14"/>
              <Button x:Name="BtnFluxer" Style="{StaticResource LinkNavBtn}" ToolTip="Opens the Big C community on Fluxer (https://fluxer.gg/GvltmZvo) in your web browser.">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE8F2;" FontSize="19" VerticalAlignment="Center"/><TextBlock Text="Join Fluxer" Margin="12,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </Button>
            </StackPanel>
          </Border>

          <Grid Grid.Column="1">
            <Grid.RowDefinitions><RowDefinition Height="196"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <!-- header banner -->
            <Grid Grid.Row="0" ClipToBounds="True">
              <Canvas Width="780" Height="196" HorizontalAlignment="Right" VerticalAlignment="Top" IsHitTestVisible="False">
                <Rectangle Width="780" Height="170">
                  <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                    <GradientStop Color="#1C1040" Offset="0"/><GradientStop Color="#36135E" Offset="0.3"/><GradientStop Color="#76207C" Offset="0.62"/><GradientStop Color="#C62A7E" Offset="0.86"/><GradientStop Color="#F2588A" Offset="1"/>
                  </LinearGradientBrush></Rectangle.Fill>
                </Rectangle>
                <Canvas Canvas.Left="80">
                <Ellipse Canvas.Left="150" Canvas.Top="-30" Width="560" Height="300">
                  <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#70FF3D9A" Offset="0"/><GradientStop Color="#20FF3D9A" Offset="0.5"/><GradientStop Color="#00FF3D9A" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
                </Ellipse>
                <Ellipse Canvas.Left="296" Canvas.Top="22" Width="2" Height="2" Fill="#AAFFFFFF"/>
                <Ellipse Canvas.Left="260" Canvas.Top="58" Width="1.5" Height="1.5" Fill="#88FFFFFF"/>
                <Ellipse Canvas.Left="548" Canvas.Top="14" Width="2" Height="2" Fill="#99FFFFFF"/>
                <Ellipse Canvas.Left="612" Canvas.Top="40" Width="1.5" Height="1.5" Fill="#77FFFFFF"/>
                <Ellipse Canvas.Left="210" Canvas.Top="30" Width="1.5" Height="1.5" Fill="#66FFFFFF"/>
                <Ellipse Canvas.Left="310" Canvas.Top="-18" Width="230" Height="230">
                  <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#B0FF6A9A" Offset="0.55"/><GradientStop Color="#40FF4FA0" Offset="0.72"/><GradientStop Color="#00FF4FA0" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
                </Ellipse>
                <Ellipse Canvas.Left="350" Canvas.Top="22" Width="150" Height="150">
                  <Ellipse.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                    <GradientStop Color="#FFE04A" Offset="0"/><GradientStop Color="#FF9A3D" Offset="0.42"/><GradientStop Color="#FF4D7D" Offset="0.75"/><GradientStop Color="#E0249A" Offset="1"/>
                  </LinearGradientBrush></Ellipse.Fill>
                  <Ellipse.Clip>
                    <CombinedGeometry GeometryCombineMode="Exclude">
                      <CombinedGeometry.Geometry1><RectangleGeometry Rect="0,0,150,150"/></CombinedGeometry.Geometry1>
                      <CombinedGeometry.Geometry2>
                        <GeometryGroup>
                          <RectangleGeometry Rect="0,84,150,2.5"/><RectangleGeometry Rect="0,95,150,3.5"/><RectangleGeometry Rect="0,106,150,4.5"/>
                          <RectangleGeometry Rect="0,118,150,5.5"/><RectangleGeometry Rect="0,130,150,6.5"/><RectangleGeometry Rect="0,142,150,8"/>
                        </GeometryGroup>
                      </CombinedGeometry.Geometry2>
                    </CombinedGeometry>
                  </Ellipse.Clip>
                </Ellipse>
                <Path Fill="#3A1656" Data="__CITY_FAR__"/>
                <Path Data="__CITY_NEAR__">
                  <Path.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#2A0F48" Offset="0"/><GradientStop Color="#160828" Offset="1"/></LinearGradientBrush></Path.Fill>
                </Path>
                <Path Fill="#B0FF7AD9" Data="__CITY_LIGHTS__"/>
                <Rectangle Canvas.Left="-80" Canvas.Top="170" Width="780" Height="26">
                  <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#40164E" Offset="0"/><GradientStop Color="#120A24" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
                </Rectangle>
                <Path Data="__CITY_NEAR__" Opacity="0.35" Fill="#5A1C70">
                  <Path.RenderTransform><ScaleTransform ScaleY="-0.3" CenterY="170"/></Path.RenderTransform>
                </Path>
                <Rectangle Canvas.Left="-80" Canvas.Top="167" Width="780" Height="5">
                  <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#00FF5FA8" Offset="0.15"/><GradientStop Color="#CCFF6FA8" Offset="0.6"/><GradientStop Color="#00FF5FA8" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
                </Rectangle>
                <Rectangle Canvas.Left="356" Canvas.Top="175" Width="138" Height="2.5" RadiusX="1" RadiusY="1" Fill="#D0FF8A5A"/>
                <Rectangle Canvas.Left="370" Canvas.Top="180" Width="110" Height="2" RadiusX="1" RadiusY="1" Fill="#B0FF6A7A"/>
                <Rectangle Canvas.Left="386" Canvas.Top="185" Width="78" Height="2" RadiusX="1" RadiusY="1" Fill="#90FF4D9A"/>
                <Rectangle Canvas.Left="400" Canvas.Top="190" Width="50" Height="1.5" RadiusX="1" RadiusY="1" Fill="#70E0249A"/>
                <Path Fill="#07040F" Data="__PALM_L__"/>
                <Path Fill="#07040F" Data="__PALM_R__"/>
                </Canvas>
                <Rectangle Width="250" Height="196">
                  <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#FF0F0C23" Offset="0"/><GradientStop Color="#C00F0C23" Offset="0.35"/><GradientStop Color="#000F0C23" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
                </Rectangle>
                <Rectangle Canvas.Top="176" Width="780" Height="20">
                  <Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#000F0C23" Offset="0"/><GradientStop Color="#B0110D27" Offset="1"/></LinearGradientBrush></Rectangle.Fill>
                </Rectangle>
              </Canvas>
              <StackPanel Margin="44,0,0,6" VerticalAlignment="Center" HorizontalAlignment="Left">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="BIG C'S" FontFamily="Segoe UI" FontWeight="Black" FontStyle="Italic" FontSize="68" Foreground="White">
                    <TextBlock.Effect><DropShadowEffect Color="#000000" BlurRadius="14" ShadowDepth="2" Opacity="0.6"/></TextBlock.Effect>
                  </TextBlock>
                  <TextBlock Text="BUILD" FontFamily="Segoe UI" FontWeight="Black" FontStyle="Italic" FontSize="68" Foreground="#FF2BD6" Margin="20,0,0,0">
                    <TextBlock.Effect><DropShadowEffect Color="#FF2BD6" BlurRadius="24" ShadowDepth="0" Opacity="0.7"/></TextBlock.Effect>
                  </TextBlock>
                </StackPanel>
                <TextBlock Text="Xbox Series titles on PC  &#x2022;  tuned launcher" FontSize="24" FontWeight="SemiBold" Foreground="#E2DCF5" Margin="4,-4,0,0"/>
              </StackPanel>
            </Grid>

            <Grid Grid.Row="1" Margin="22,4,22,0">
              <!-- HOME -->
              <Grid x:Name="HomePage">
                <Border x:Name="AdvPanel" Style="{StaticResource Card}">
                  <TabControl x:Name="Tabs" Background="Transparent" BorderThickness="0"/>
                </Border>
                <Border x:Name="SimplePanel" Style="{StaticResource Card}" Padding="32,26">
                  <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <StackPanel>
                      <TextBlock Text="PICK A PRESET, THEN PRESS PLAY" Style="{StaticResource H1}"/>
                      <TextBlock Text="One click sets every option. Nothing is written until you press PLAY." Style="{StaticResource Body}" Margin="2,4,0,22"/>
                      <UniformGrid Columns="3">
                        <StackPanel Margin="0,0,14,0">
                          <Button x:Name="BtnPresetNormal" Style="{StaticResource GlowBtn}" Height="96">
                            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE735;" FontSize="24" VerticalAlignment="Center"/><TextBlock Text="NORMAL" FontFamily="Segoe UI Black" FontSize="24" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
                          </Button>
                          <TextBlock Text="Smooth, with all the fixes on (trees, tattoos, crash guards). Recommended." Style="{StaticResource Body}" Margin="6,12,6,0"/>
                        </StackPanel>
                        <StackPanel Margin="7,0,7,0">
                          <Button x:Name="BtnPresetSteady" Style="{StaticResource GlowBtn}" Height="96">
                            <Button.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.4"><GradientStop Color="#7B5CFF" Offset="0"/><GradientStop Color="#3E3BD8" Offset="1"/></LinearGradientBrush></Button.Background>
                            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE823;" FontSize="24" VerticalAlignment="Center"/><TextBlock Text="STEADY 30" FontFamily="Segoe UI Black" FontSize="24" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
                          </Button>
                          <TextBlock Text="Locks the game at 30 fps. Less jumpy when the city gets heavy." Style="{StaticResource Body}" Margin="6,12,6,0"/>
                        </StackPanel>
                        <StackPanel Margin="14,0,0,0">
                          <Button x:Name="BtnPresetRt" Style="{StaticResource GlowBtn}" Height="96">
                            <Button.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0.4"><GradientStop Color="#FF9A3D" Offset="0"/><GradientStop Color="#FF2B8A" Offset="1"/></LinearGradientBrush></Button.Background>
                            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE706;" FontSize="24" VerticalAlignment="Center"/><TextBlock Text="RAY TRACING" FontFamily="Segoe UI Black" FontSize="24" Margin="14,0,0,0" VerticalAlignment="Center"/></StackPanel>
                          </Button>
                          <TextBlock Text="Software ray tracing (no hardware RT yet). On RX 6000 it costs a lot of FPS for little visible change. Leave off." Style="{StaticResource Body}" Margin="6,12,6,0"/>
                        </StackPanel>
                      </UniformGrid>
                      <TextBlock x:Name="TxPreset" Text="" FontFamily="Segoe UI Black" FontSize="17" Foreground="#FFD23F" Margin="4,26,0,0"/>
                      <StackPanel Orientation="Horizontal" Margin="4,14,0,0">
                        <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE946;" FontSize="16" Foreground="#8F86B0" VerticalAlignment="Top" Margin="0,1,0,0"/>
                        <TextBlock Text="Your keyboard / mouse settings are kept when you switch presets. Want to tweak everything? Press ADVANCED (bottom right corner)." Style="{StaticResource Body}" Foreground="#A49CC0" Margin="12,0,0,0" MaxWidth="900"/>
                      </StackPanel>
                    </StackPanel>
                  </ScrollViewer>
                </Border>
              </Grid>

              <!-- SETTINGS -->
              <Border x:Name="PageSettings" Style="{StaticResource Card}" Padding="32,24" Visibility="Collapsed">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel>
                    <TextBlock Text="SETTINGS" Style="{StaticResource H1}"/>
                    <TextBlock Text="Launcher settings. The game options themselves are on Home." Style="{StaticResource Body}" Margin="2,4,0,0"/>
                    <TextBlock Text="Window mode" Style="{StaticResource H2}"/>
                    <TextBlock Text="Simple = three presets and PLAY. Advanced = every option, the profiles row and the Preview tab. Remembered in system\ui-mode.txt." Style="{StaticResource Body}"/>
                    <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                      <Button x:Name="BtnSetSimple" Style="{StaticResource InnerBtn}" Content="Simple" Width="150"/>
                      <Button x:Name="BtnSetAdvanced" Style="{StaticResource InnerBtn}" Content="Advanced" Width="150" Margin="12,0,0,0"/>
                    </StackPanel>
                    <TextBlock Text="Folders and files" Style="{StaticResource H2}"/>
                    <Grid x:Name="GridPaths">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="210"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    </Grid>
                    <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
                      <Button x:Name="BtnLogs" Style="{StaticResource InnerBtn}" ToolTip="Opens system\logs (one .log, .info and .csv per session).">
                        <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE838;" FontSize="16" VerticalAlignment="Center"/><TextBlock Text="Open logs folder" Margin="10,0,0,0" VerticalAlignment="Center"/></StackPanel>
                      </Button>
                    </StackPanel>
                    <TextBlock Text="How the launcher fits in" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Body}" Text="PLAY and PRE-HEAT write system\bigc-env.bat with only the values that differ from the .bat files, then start the normal chain: start.bat -> settings.bat -> tuned.bat -> bigc-env.bat (last, wins). settings.bat only calls it when XEN_BIGC=1, which only this launcher sets, so the plain .bat files keep working unchanged."/>
                  </StackPanel>
                </ScrollViewer>
              </Border>

              <!-- ABOUT -->
              <Border x:Name="PageAbout" Style="{StaticResource Card}" Padding="32,24" Visibility="Collapsed">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                  <StackPanel x:Name="SpAbout">
                    <TextBlock Text="ABOUT" Style="{StaticResource H1}"/>
                  </StackPanel>
                </ScrollViewer>
              </Border>

              <!-- CHANGELOG -->
              <Border x:Name="PageChangelog" Style="{StaticResource Card}" Padding="32,24" Visibility="Collapsed">
                <Grid>
                  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                  <TextBlock Text="CHANGELOG" Style="{StaticResource H1}"/>
                  <TextBlock x:Name="TxChangelogPath" Grid.Row="1" Style="{StaticResource Body}" Foreground="#8F86B0" Margin="2,4,0,14"/>
                  <Border Grid.Row="2" CornerRadius="12" Background="#5C090616" BorderBrush="#2A2350" BorderThickness="1" Padding="18,14,8,14">
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                      <TextBlock x:Name="TxChangelog" FontFamily="Consolas" FontSize="13" Foreground="#D6D0EE" TextWrapping="Wrap" Margin="0,0,12,0"/>
                    </ScrollViewer>
                  </Border>
                </Grid>
              </Border>
            </Grid>
          </Grid>
        </Grid>

        <!-- action bar -->
        <Grid Grid.Row="2" Margin="26,18,26,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="0.95*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="1.25*"/><ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Button x:Name="BtnPlay" Grid.Column="0" Style="{StaticResource GlowBtn}" Height="86" ToolTip="Writes bigc-env.bat with your changes and starts the normal chain: start.bat -> start.bat -> settings.bat -> tuned.bat -> bigc-env.bat. Refuses if the game is already running.">
            <StackPanel Orientation="Horizontal">
              <Path Data="M 0,0 L 20,12 L 0,24 Z" Fill="White" VerticalAlignment="Center"/>
              <TextBlock Text="PLAY" FontFamily="Segoe UI Black" FontSize="30" Margin="20,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Border Grid.Column="1" Style="{StaticResource Card}" Margin="16,0,0,0" Padding="18,10">
            <StackPanel VerticalAlignment="Center">
              <StackPanel Orientation="Horizontal">
                <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE7F4;" FontSize="17" Foreground="#CFC6EE" VerticalAlignment="Center"/>
                <TextBlock Text="Console" FontSize="15" FontWeight="SemiBold" Margin="12,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
              <ComboBox x:Name="CbConsole" Margin="0,8,0,0" Background="#221B44" ToolTip="Which console the title thinks it runs on. It is a command-line word in start.bat (run --console series-s). Series X needs a derived copy of start.bat in %TEMP%\BigC with only that word changed; untested here."/>
            </StackPanel>
          </Border>
          <Button x:Name="BtnPreheat" Grid.Column="2" Style="{StaticResource PreheatBtn}" Margin="16,0,0,0" ToolTip="Close the game first. Builds shaders/pipelines ahead with the SAME env as PLAY (the fingerprint includes PORT_CBV etc.) in a visible window. Quick = warm --used (only what earlier runs drew with: minutes). Full = shaders + warm (everything the game knows: hours the first time, once; closing the window is safe, it resumes where it stopped).">
            <StackPanel Orientation="Horizontal">
              <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE771;" FontSize="22" Foreground="#E98CFF" VerticalAlignment="Center"/>
              <TextBlock Text="PRE-HEAT SHADERS" Margin="12,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Border Grid.Column="3" Style="{StaticResource Card}" Margin="16,0,0,0" Padding="18,10">
            <StackPanel VerticalAlignment="Center">
              <Grid>
                <StackPanel Orientation="Horizontal">
                  <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE945;" FontSize="17" Foreground="#CFC6EE" VerticalAlignment="Center"/>
                  <TextBlock Text="Mode" FontSize="15" FontWeight="SemiBold" Margin="12,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <CheckBox x:Name="CkAgain" Style="{StaticResource CheckText}" HorizontalAlignment="Right" Content="second pass (--again)" ToolTip="Re-checks every pipeline already made. Only needed after a graphics driver update."/>
              </Grid>
              <ComboBox x:Name="CbMode" Margin="0,8,0,0" Background="#221B44" ToolTip="Quick: BigC-Engine.exe warm --used --jobs N = only the pipelines earlier runs drew with (what start.bat does before every start, but with your overrides in the env). Full: shaders --jobs N then warm --jobs N = every shader and pipeline the game knows; hours the first time, then only new ones. Close the game first; closing the pre-heat window is safe, it resumes."/>
            </StackPanel>
          </Border>
          <Border Grid.Column="4" Style="{StaticResource Card}" Margin="16,0,0,0" Padding="16,10" Width="176">
            <StackPanel VerticalAlignment="Center">
              <StackPanel Orientation="Horizontal">
                <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE950;" FontSize="17" Foreground="#CFC6EE" VerticalAlignment="Center"/>
                <TextBlock Text="Cores" FontSize="15" FontWeight="SemiBold" Margin="10,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
              <ComboBox x:Name="CbJobs" Margin="0,8,0,0" Background="#221B44" ToolTip="Processes used by shaders/warm. Each one is about one core at idle priority."/>
            </StackPanel>
          </Border>
        </Grid>

        <!-- profiles row -->
        <Grid x:Name="ProfRow" Grid.Row="3" Margin="26,14,26,0">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="1.35*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Border Grid.Column="0" Style="{StaticResource Card}" Height="60" Padding="18,0,10,0">
            <Grid VerticalAlignment="Center">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <TextBlock FontFamily="{StaticResource Icons}" Text="&#xE81E;" FontSize="20" Foreground="#CFC6EE" VerticalAlignment="Center"/>
              <TextBlock Grid.Column="1" Text="Profiles" FontSize="15" FontWeight="SemiBold" Margin="12,0,16,0" VerticalAlignment="Center"/>
              <ComboBox x:Name="CbProfiles" Grid.Column="2" Background="#221B44" ToolTip="Saved setting sets (system\profiles\*.txt). Pick one, then Load. Hover a profile to see who it is for."/>
            </Grid>
          </Border>
          <Button x:Name="BtnLoad" Grid.Column="1" Style="{StaticResource CardBtn}" Margin="14,0,0,0" Width="140" ToolTip="Loads every option from the chosen profile.">
            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE838;" FontSize="18" VerticalAlignment="Center"/><TextBlock Text="Load" Margin="12,0,0,0" VerticalAlignment="Center"/></StackPanel>
          </Button>
          <Border Grid.Column="2" Style="{StaticResource Card}" Height="60" Margin="14,0,0,0" Padding="10,0">
            <Grid VerticalAlignment="Center">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <TextBox x:Name="TbProfileName" Height="40" Background="#221B44" ToolTip="Name for a new profile (saved as profiles\name.txt)."/>
              <TextBlock x:Name="TxNameHint" Text="new profile name" Foreground="#7F769F" FontSize="13.5" Margin="12,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              <Button x:Name="BtnSave" Grid.Column="1" Style="{StaticResource InnerBtn}" Margin="10,0,0,0" ToolTip="Saves every option as KEY=VALUE text in profiles\.">
                <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE74E;" FontSize="17" VerticalAlignment="Center"/><TextBlock Text="Save" Margin="10,0,0,0" VerticalAlignment="Center"/></StackPanel>
              </Button>
            </Grid>
          </Border>
          <Button x:Name="BtnReset" Grid.Column="3" Style="{StaticResource OutlineBtn}" Margin="14,0,0,0" ToolTip="Every option back to today's proven values (the Default column of the table at the top of BigC.ps1).">
            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE72C;" FontSize="18" VerticalAlignment="Center"/><TextBlock Text="Reset to proven defaults" Margin="12,0,0,0" VerticalAlignment="Center"/></StackPanel>
          </Button>
          <Button x:Name="BtnChain" Grid.Column="4" Style="{StaticResource CardBtn}" Margin="14,0,0,0" ToolTip="Every option back to what the .bat chain gives right now = no overrides at all.">
            <StackPanel Orientation="Horizontal"><TextBlock FontFamily="{StaticResource Icons}" Text="&#xE71B;" FontSize="18" VerticalAlignment="Center"/><TextBlock Text="Follow the .bat files" Margin="12,0,0,0" VerticalAlignment="Center"/></StackPanel>
          </Button>
          <TextBlock x:Name="TxProfileDesc" Grid.Row="1" Grid.ColumnSpan="5" Foreground="#A49CC0" FontSize="13" TextWrapping="Wrap" Margin="20,8,0,0" Text=""/>
        </Grid>

        <!-- status bar -->
        <Grid Grid.Row="4" Margin="30,14,22,14">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Ellipse x:Name="StatusDot" Width="11" Height="11" Fill="#8B5CFF" VerticalAlignment="Center">
            <Ellipse.Effect><DropShadowEffect Color="#8B5CFF" BlurRadius="10" ShadowDepth="0" Opacity="0.9"/></Ellipse.Effect>
          </Ellipse>
          <TextBlock x:Name="TxStatus" Grid.Column="1" Foreground="#CFC8E8" FontSize="13.5" TextWrapping="Wrap" Text="" Margin="16,0,16,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="TxGame" Grid.Column="2" Foreground="#8F86B0" FontSize="13" Text="Game: checking..." Margin="0,0,16,0" VerticalAlignment="Center"/>
          <Button x:Name="BtnModeToggle" Grid.Column="3" Style="{StaticResource ModePill}" Tag="advanced" ToolTip="Switch between Simple (presets) and Advanced (every option)."/>
        </Grid>
      </Grid>
    </Grid>
  </Border>
</Window>
'@
$Xaml = $Xaml.Replace('__CITY_FAR__', (New-CityData $CityFar $Horizon)).Replace('__CITY_NEAR__', (New-CityData $CityNear $Horizon)).Replace('__CITY_LIGHTS__', (New-CityLights $CityNear $Horizon))
$Xaml = $Xaml.Replace('__PALM_L__', $PalmL).Replace('__PALM_R__', $PalmR)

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
$RootBorder = $win.FindName('RootBorder')
$StatusDot  = $win.FindName('StatusDot')
$TxPreview  = $null
$script:Ctl['_CONSOLE'] = $CbConsole
$script:Ctl['_JOBS']    = $CbJobs
$script:Ctl['_MODE']    = $CbMode
$script:Ctl['_AGAIN']   = $CkAgain

# The window fits the screen it opens on (the design size is 1460 x 1075).
$wa = [Windows.SystemParameters]::WorkArea
if ($win.Width -gt $wa.Width - 20)   { $win.Width  = [math]::Max($win.MinWidth,  $wa.Width - 20) }
if ($win.Height -gt $wa.Height - 20) { $win.Height = [math]::Max($win.MinHeight, $wa.Height - 20) }

# Whole window scales with its size (design size 1460 x 1075): a smaller window shrinks
# everything evenly instead of cutting it off or adding scroll bars.
$script:UiScale = New-Object Windows.Media.ScaleTransform(1, 1)
$RootBorder.Child.LayoutTransform = $script:UiScale
$win.Add_SizeChanged({
    $s = [math]::Min($win.ActualWidth / 1460, $win.ActualHeight / 1075)
    $s = [math]::Max(0.5, [math]::Min(1.0, $s))
    $script:UiScale.ScaleX = $s; $script:UiScale.ScaleY = $s
})

# Own title bar: drag and resize come from WindowChrome; these are the three caption buttons.
$BtnMax = $win.FindName('BtnMax')
$win.FindName('BtnMin').Add_Click({ $win.WindowState = 'Minimized' })
$BtnMax.Add_Click({ if ($win.WindowState -eq 'Maximized') { $win.WindowState = 'Normal' } else { $win.WindowState = 'Maximized' } })
$win.FindName('BtnClose').Add_Click({ $win.Close() })
$win.Add_StateChanged({
    if ($win.WindowState -eq 'Maximized') { $RootBorder.Margin = '7'; $BtnMax.Content = [string][char]0xE923 }
    else { $RootBorder.Margin = '0'; $BtnMax.Content = [string][char]0xE922 }
})

$IconFont = New-Object Windows.Media.FontFamily('Segoe Fluent Icons, Segoe MDL2 Assets')
$TabGlyph = @{ 'Performance' = 'EC4A'; 'Fixes' = 'EA18'; 'Display' = 'E7F4'; 'Graphics & Lighting' = 'E790'; 'Textures / VRAM' = 'E81E'; 'Input' = 'E7FC'; 'Experimental' = 'F196'; 'Debug' = 'E90F'; 'Preview' = 'E890' }
$RowGlyph = @{
    'VICTORY_FRAME_INTERVAL_MS' = 'E823'; 'VICTORY_FRAMEGEN_HUDLESS' = 'E7F4'; 'VICTORY_FRAMEGEN_AHEAD' = 'E799'; 'VICTORY_VSYNC' = 'E9D9'
    'VICTORY_LIST_IDLE_MOST' = 'E8C8'; 'VICTORY_PIPELINE_WORKERS' = 'E950'; 'VICTORY_THIN_THREADS' = 'E950'; 'VICTORY_SKIP_INTRO' = 'E714'
    'VICTORY_OUTPUT' = 'E7F4'; 'VICTORY_FSR_VERSION' = 'F4A5'; 'VICTORY_UPSCALER' = 'F4A5'
    'VICTORY_AMBIENT' = 'E706'; 'VICTORY_AMBIENT_SHADE' = 'E706'; 'VICTORY_AMBIENT_AIR' = 'E706'; 'VICTORY_AMBIENT_REFLECT' = 'E706'; 'VICTORY_AMBIENT_RT' = 'E706'
    'VICTORY_KEEP_SHOWN' = 'E81E'; 'VICTORY_PANEL' = 'E9D9'; 'VICTORY_PANEL_POS' = 'E799'; 'VICTORY_PANEL_STYLE' = 'E790'
    'VICTORY_BVH_BUILDER' = 'EA80'; 'VICTORY_ASK_SPREAD' = 'E9F5'; 'VICTORY_ASK_NORESET' = 'E9F5'; 'VICTORY_MEMORY_CARD_MB' = 'E964'; 'VICTORY_BVH_QUARANTINE' = 'E7EF'
    'VICTORY_CARD_ROOM_FOR_TARGETS_MB' = 'E964'; 'VICTORY_CARD_BUFFERS_MB' = 'E964'; 'VICTORY_CARD_WINDOWS_MB' = 'E964'; 'VICTORY_CARD_WINDOWS_PERCENT' = 'E964'; 'VICTORY_WINDOWS_BAR_MB' = 'E964'
    'VICTORY_KBM_PC' = 'E765'; 'VICTORY_NATIVE_KEYS' = 'E765'; 'VICTORY_KEYMAP' = 'E8A5'
    'VICTORY_MOUSE_SENS' = 'E962'; 'VICTORY_MOUSE_INVERT_Y' = 'E962'; 'VICTORY_NATIVE_MOUSE' = 'E962'; 'VICTORY_MOUSE_RAW' = 'E962'; 'VICTORY_MOUSE_SENS_Y' = 'E962'; 'VICTORY_MOUSE_DEADZONE' = 'E962'
    'BIGC_CAR_CRASH_TEST' = 'E7EF'; 'VICTORY_WC_NO_BACK_MIN_KB' = 'E7EF'; 'VICTORY_LOG' = 'E9D9'; 'VICTORY_FRAME_TIMES_FILE' = 'E9D9'
    'VICTORY_RAW_MOVE_PROBE' = 'E80F'; 'VICTORY_PLACED_BY_VIEW' = 'E722'; 'VICTORY_PLACED_COPIED' = 'E77B'; 'VICTORY_BAKE_BY_NAME' = 'E790'; 'VICTORY_PARTIAL_WRITTEN' = 'E81E'
    'VICTORY_CULL_FLOOR_MB' = 'EA18'; 'VICTORY_RELAY_IDLE_GIVEUP' = 'EA18'; 'VICTORY_LIBRARY_PAGE_SAFE' = 'EA18'; 'VICTORY_WINDOW_SPARE_MB' = 'E8C8'
    'VICTORY_PANEL_GLASS' = 'E790'; 'VICTORY_PANEL_SCALE' = 'E740'; 'VICTORY_PANEL_ALPHA' = 'E790'; 'VICTORY_PANEL_SENSORS' = 'E9D9'
    'VICTORY_VRAM_MODE' = 'E964'; 'VICTORY_CARD_BUFFERS_MIN_KB' = 'E964'; 'VICTORY_WINDOWS_BAR_PERCENT' = 'E964'; 'VICTORY_ROOM_REAL' = 'E964'
    'VICTORY_RAM_TIGHT_WINDOWS' = 'E950'; 'VICTORY_SEGMENT_TIGHT' = 'E950'; 'VICTORY_SEND_SPARE_MB' = 'E950'; 'VICTORY_SCRATCH_SPARE_MB' = 'E950'
}

function New-Glyph([string]$code, [double]$size, [string]$color = '') {
    $t = New-Object Windows.Controls.TextBlock
    $t.FontFamily = $IconFont; $t.Text = [string][char][Convert]::ToInt32($code, 16); $t.FontSize = $size
    if ($color -ne '') { $t.Foreground = $color }
    $t.VerticalAlignment = 'Center'; $t.HorizontalAlignment = 'Center'
    return $t
}

function Get-RowGlyph($opt) {
    if ($RowGlyph.ContainsKey($opt.Env)) { return $RowGlyph[$opt.Env] }
    if (Get-Field $opt 'Proven' $false) { return 'E734' }
    if ($TabGlyph.ContainsKey($opt.Tab)) { return $TabGlyph[$opt.Tab] }
    return 'E713'
}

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

# One option row: icon | bold name (+ star) over a grey plain-words line | control on the right. Thin line under it.
function New-OptionRow($opt) {
    $isBool = ($opt.Type -eq 'bool' -or $opt.Type -eq 'preset')
    $bd = New-Object Windows.Controls.Border
    $bd.BorderThickness = '0,0,0,1'; $bd.BorderBrush = '#1CFFFFFF'; $bd.Padding = '4,13,10,13'
    $row = New-Object Windows.Controls.Grid
    $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = New-Object Windows.GridLength(54)
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = New-Object Windows.GridLength(1, 'Star')
    $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = [Windows.GridLength]::Auto
    $row.ColumnDefinitions.Add($c0); $row.ColumnDefinitions.Add($c1); $row.ColumnDefinitions.Add($c2)
    $r0 = New-Object Windows.Controls.RowDefinition; $r0.Height = 'Auto'; $r1 = New-Object Windows.Controls.RowDefinition; $r1.Height = 'Auto'
    $row.RowDefinitions.Add($r0); $row.RowDefinitions.Add($r1)
    $bd.Child = $row
    $tip = New-ToolTipText $opt

    $ico = New-Glyph (Get-RowGlyph $opt) 20 '#CFC6EE'
    $ico.HorizontalAlignment = 'Left'; $ico.Margin = '10,0,0,0'
    [Windows.Controls.Grid]::SetRowSpan($ico, 2); $row.Children.Add($ico) | Out-Null

    $lab = New-Object Windows.Controls.TextBlock
    $lab.Text = $opt.Label + $(if (Get-Field $opt 'Proven' $false) { " $Star" } else { '' })
    $lab.VerticalAlignment = 'Center'; $lab.ToolTip = $tip; $lab.Foreground = '#F4F0FF'
    $lab.FontSize = 15.5; $lab.FontWeight = 'SemiBold'; $lab.TextWrapping = 'Wrap'
    if ($opt.Env -eq 'VICTORY_BVH_BUILDER') { $lab.Foreground = '#FF4FDF'; $lab.FontWeight = 'Bold'; $ico.Foreground = '#FF4FDF' }
    [Windows.Controls.Grid]::SetColumn($lab, 1); $row.Children.Add($lab) | Out-Null

    $desc = if ($Plain.ContainsKey($opt.Env)) { $Plain[$opt.Env] } else { [string]$opt.Tip }
    $pl = New-Object Windows.Controls.TextBlock
    $pl.Text = $desc; $pl.Foreground = '#A49CC0'; $pl.FontSize = 12.5; $pl.TextWrapping = 'Wrap'; $pl.Margin = '0,4,0,0'; $pl.ToolTip = $tip
    [Windows.Controls.Grid]::SetRow($pl, 1); [Windows.Controls.Grid]::SetColumn($pl, 1)
    if (-not $isBool) { [Windows.Controls.Grid]::SetColumnSpan($pl, 2) }
    $row.Children.Add($pl) | Out-Null

    $ctl = $null
    switch ($opt.Type) {
        { $_ -eq 'bool' -or $_ -eq 'preset' } {
            $ctl = New-Object Windows.Controls.CheckBox
            $ctl.Content = 'On'
            $ctl.Add_Checked({ param($s, $e) On-ControlChanged $s.Tag })
            $ctl.Add_Unchecked({ param($s, $e) On-ControlChanged $s.Tag })
        }
        'choice' {
            $ctl = New-Object Windows.Controls.ComboBox
            $ctl.Width = 470
            Add-ComboChoices $ctl $opt.Values
            $ctl.Add_SelectionChanged({ param($s, $e) On-ControlChanged $s.Tag })
        }
        'slider' {
            $ctl = New-Object Windows.Controls.Slider
            $ctl.Width = 380; $ctl.Minimum = [double]$opt.Min; $ctl.Maximum = [double]$opt.Max
            $ctl.TickFrequency = [double]$opt.Step; $ctl.IsSnapToTickEnabled = $true
            $ctl.SmallChange = [double]$opt.Step; $ctl.LargeChange = [double]$opt.Step * 5
            $ctl.VerticalAlignment = 'Center'
        }
        'text' {
            $ctl = New-Object Windows.Controls.TextBox
            $ctl.Width = 470; $ctl.Height = 38
            $ctl.Add_TextChanged({ param($s, $e) On-ControlChanged $s.Tag })
        }
    }
    $ctl.Tag = $opt; $ctl.ToolTip = $tip
    $script:Ctl[$opt.Env] = $ctl

    $host2 = $ctl
    if ($opt.Type -eq 'slider') {
        $panel = New-Object Windows.Controls.StackPanel; $panel.Orientation = 'Horizontal'
        $val = New-Object Windows.Controls.TextBlock
        $val.Margin = '16,0,0,0'; $val.VerticalAlignment = 'Center'; $val.Foreground = '#FF7BEA'; $val.FontWeight = 'Bold'; $val.FontSize = 15; $val.MinWidth = 74
        $val.Text = Format-Number $opt $script:State[$opt.Env]
        $ctl.Tag = @{ Opt = $opt; Val = $val }
        $ctl.Add_ValueChanged({ param($s, $e)
            $s.Tag.Val.Text = Format-Number $s.Tag.Opt $s.Value
            On-ControlChanged $s.Tag.Opt
        })
        $panel.Children.Add($ctl) | Out-Null; $panel.Children.Add($val) | Out-Null
        $host2 = $panel
    }
    $host2.Margin = '18,0,0,0'; $host2.VerticalAlignment = 'Center'
    [Windows.Controls.Grid]::SetColumn($host2, 2)
    if ($isBool) { [Windows.Controls.Grid]::SetRowSpan($host2, 2); $host2.Margin = '18,0,14,0' }
    $row.Children.Add($host2) | Out-Null
    return $bd
}

function New-TabHeader([string]$name) {
    $sp = New-Object Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
    $g = if ($TabGlyph.ContainsKey($name)) { $TabGlyph[$name] } else { 'E713' }
    $sp.Children.Add((New-Glyph $g 18)) | Out-Null
    $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $name; $tb.Margin = '10,0,0,0'; $tb.VerticalAlignment = 'Center'
    $sp.Children.Add($tb) | Out-Null
    return $sp
}

# Build the tabs from the table.
$tabOrder = @(); $tabPanels = @{}
foreach ($o in $Options) {
    if (-not $tabPanels.ContainsKey($o.Tab)) {
        $tabOrder += $o.Tab
        $sv = New-Object Windows.Controls.ScrollViewer; $sv.VerticalScrollBarVisibility = 'Auto'
        $sp = New-Object Windows.Controls.StackPanel; $sp.Margin = '4,0,14,8'
        $sv.Content = $sp
        $ti = New-Object Windows.Controls.TabItem; $ti.Header = (New-TabHeader $o.Tab); $ti.Content = $sv
        $Tabs.Items.Add($ti) | Out-Null
        $tabPanels[$o.Tab] = @{ Panel = $sp; Group = '' }
    }
    $tp = $tabPanels[$o.Tab]
    $g = [string](Get-Field $o 'Group' '')
    if ($g -ne '' -and $g -ne $tp.Group) {
        $h = New-Object Windows.Controls.TextBlock
        $h.Text = $g; $h.FontWeight = 'Bold'; $h.FontSize = 14; $h.Foreground = '#FF4FDF'; $h.Margin = '14,18,0,2'
        $tp.Panel.Children.Add($h) | Out-Null
        $tp.Group = $g
    }
    $tp.Panel.Children.Add((New-OptionRow $o)) | Out-Null
}
# Preview tab: the file that PLAY / PRE-HEAT will write.
$tiP = New-Object Windows.Controls.TabItem; $tiP.Header = (New-TabHeader 'Preview')
$spP = New-Object Windows.Controls.StackPanel; $spP.Margin = '14,12,14,8'
$lbP = New-Object Windows.Controls.TextBlock
$lbP.Text = "This is system\bigc-env.bat as PLAY or PRE-HEAT will write it: only what differs from start.bat + settings.bat + tuned.bat. settings.bat calls it last (when XEN_BIGC=1), so these lines win."
$lbP.TextWrapping = 'Wrap'; $lbP.Margin = '0,0,0,12'; $lbP.Foreground = '#CFC8E8'; $lbP.FontSize = 13.5
$TxPreview = New-Object Windows.Controls.TextBox
$TxPreview.IsReadOnly = $true; $TxPreview.FontFamily = 'Consolas'; $TxPreview.FontSize = 13
$TxPreview.Background = '#140F2A'; $TxPreview.Foreground = '#8FE9E0'; $TxPreview.BorderBrush = '#2E2756'
$TxPreview.Padding = '14,10'; $TxPreview.VerticalContentAlignment = 'Top'
$TxPreview.MinHeight = 380; $TxPreview.AcceptsReturn = $true; $TxPreview.VerticalScrollBarVisibility = 'Auto'
$spP.Children.Add($lbP) | Out-Null; $spP.Children.Add($TxPreview) | Out-Null
$svP = New-Object Windows.Controls.ScrollViewer; $svP.VerticalScrollBarVisibility = 'Auto'; $svP.Content = $spP
$tiP.Content = $svP
$Tabs.Items.Add($tiP) | Out-Null
$Tabs.SelectedIndex = 0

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
# A profile's description = its first line: "# Big C launcher profile: <text>" (Import-Profile skips # lines, so older launchers ignore it).
function Get-ProfileDescription([string]$path) {
    try {
        $all = [IO.File]::ReadAllLines($path); $first = if ($all.Count -gt 0) { $all[0] } else { '' }
        if (-not $first -or -not $first.StartsWith('#')) { return '' }
        $d = $first.TrimStart('#').Trim()
        $d = $d -replace '^(?i)Big C launcher profile:?\s*', ''
        $d = $d -replace '\s*KEY=VALUE, one per line\. Empty value = not set\.\s*$', ''
        return $d.Trim()
    } catch { return '' }
}
# The release profiles come first, in this order; the rest by name.
$ProfileOrder = @('RECOMMENDED', 'HIGH-END', 'PERFORMANCE', 'LOW-END', '16 GB RAM')
function Get-ProfileRank([string]$name) {
    for ($i = 0; $i -lt $ProfileOrder.Count; $i++) { if ($name.StartsWith($ProfileOrder[$i])) { return $i } }
    return 99
}
function Update-ProfileTip {
    $it = $CbProfiles.SelectedItem
    $CbProfiles.ToolTip = if ($it -and [string]$it.ToolTip -ne '') { [string]$it.ToolTip } else { 'Saved setting sets (system\profiles\*.txt). Pick one, then Load.' }
    $tx = $win.FindName('TxProfileDesc')
    if ($tx) { $tx.Text = if ($it -and [string]$it.ToolTip -ne '') { "$([char]0x2192) " + [string]$it.ToolTip } else { '' } }
}
function Update-ProfileList {
    $CbProfiles.Items.Clear()
    foreach ($f in (Get-ChildItem -LiteralPath $ProfileDir -Filter '*.txt' -File | Sort-Object @{ Expression = { Get-ProfileRank $_.BaseName } }, Name)) {
        $item = New-Object Windows.Controls.ComboBoxItem; $item.Content = $f.BaseName; $item.Tag = $f.FullName
        $d = Get-ProfileDescription $f.FullName
        if ($d -ne '') { $item.ToolTip = $d }
        $CbProfiles.Items.Add($item) | Out-Null
    }
    if ($CbProfiles.Items.Count -gt 0) { $CbProfiles.SelectedIndex = 0 }
    # The recommended profile is picked first when it is there.
    foreach ($item in $CbProfiles.Items) { if ([string]$item.Content -like 'RECOMMENDED*') { $CbProfiles.SelectedItem = $item; break } }
    Update-ProfileTip
}
Update-ProfileList
$CbProfiles.Add_SelectionChanged({
    Update-ProfileTip
    $it = $CbProfiles.SelectedItem
    if ($it -and [string]$it.ToolTip -ne '') { Set-Status ("{0}: {1}  Press Load to use it." -f $it.Content, $it.ToolTip) }
})

# "new profile name" hint inside the empty name box
$TxNameHint = $win.FindName('TxNameHint')
$TbProfileName.Add_TextChanged({ $TxNameHint.Visibility = if ($TbProfileName.Text -eq '') { 'Visible' } else { 'Collapsed' } })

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
$win.FindName('BtnFluxer').Add_Click({
    try { Start-Process $FluxerUrl } catch { Set-Status "Could not open the browser: $($_.Exception.Message)" }
})

# ---------------------------------------------------------------------------
#  Sidebar pages: Home (options), Settings, About, Changelog
# ---------------------------------------------------------------------------
function Get-FirstFile([string[]]$paths) {
    foreach ($p in $paths) { if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p } }
    return $null
}
$ProjectParent = Split-Path -Parent $Project

function New-BodyText([string]$text, [string]$color = '#CFC8E8', [string]$font = '') {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $text; $t.TextWrapping = 'Wrap'; $t.Foreground = $color; $t.FontSize = 13.5; $t.Margin = '0,2,0,0'
    if ($font -ne '') { $t.FontFamily = $font; $t.FontSize = 12.5 }
    return $t
}
function New-H2([string]$text) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $text; $t.FontWeight = 'Bold'; $t.FontSize = 15; $t.Foreground = '#FF4FDF'; $t.Margin = '0,22,0,8'
    return $t
}

function Update-SettingsPage {
    $grid = $win.FindName('GridPaths')
    $grid.Children.Clear(); $grid.RowDefinitions.Clear()
    $hook = if ([IO.File]::ReadAllText((Join-Path $Sys 'settings.bat')).Contains($HookLine)) { 'present (settings.bat calls bigc-env.bat last)' } else { 'not yet: added at the first PLAY / PRE-HEAT (backup settings.bat.prev-bigc)' }
    $rows = @(
        @('Project folder', $Project), @('System folder', $Sys), @('Profiles', $ProfileDir), @('Logs', (Join-Path $Sys 'logs')),
        @('Launcher overrides', (Join-Path $Sys 'bigc-env.bat')), @('Window mode file', $UiModeFile), @('Hook in settings.bat', $hook)
    )
    $i = 0
    foreach ($r in $rows) {
        $rd = New-Object Windows.Controls.RowDefinition; $rd.Height = 'Auto'; $grid.RowDefinitions.Add($rd)
        $a = New-BodyText $r[0] '#A49CC0'; $a.Margin = '0,5,0,5'
        $b = New-BodyText $r[1] '#F4F0FF'; $b.Margin = '0,5,0,5'
        [Windows.Controls.Grid]::SetRow($a, $i); [Windows.Controls.Grid]::SetRow($b, $i); [Windows.Controls.Grid]::SetColumn($b, 1)
        $grid.Children.Add($a) | Out-Null; $grid.Children.Add($b) | Out-Null
        $i++
    }
}

$script:AboutBuilt = $false
function Update-AboutPage {
    if ($script:AboutBuilt) { return }
    $sp = $win.FindName('SpAbout')
    $sp.Children.Add((New-BodyText "Big C's Build: the launcher window for the Big C tuned engine build. PowerShell 5.1 + WPF; it downloads nothing and installs nothing." '#CFC8E8')) | Out-Null
    $sp.Children.Add((New-H2 'Version')) | Out-Null
    $lf = Join-Path $Here 'BigC.ps1'
    if (Test-Path -LiteralPath $lf) { $sp.Children.Add((New-BodyText ('Launcher  system\BigC.ps1, last changed {0}' -f (Get-Item -LiteralPath $lf).LastWriteTime.ToString('yyyy-MM-dd HH:mm', $Inv)) '#F4F0FF')) | Out-Null }
    $ef = Join-Path $Sys $NewExeName
    if (Test-Path -LiteralPath $ef) { $sp.Children.Add((New-BodyText ('Engine    system\{0}, built {1}' -f $NewExeName, (Get-Item -LiteralPath $ef).LastWriteTime.ToString('yyyy-MM-dd HH:mm', $Inv)) '#F4F0FF')) | Out-Null }
    else { $sp.Children.Add((New-BodyText "Engine    system\$NewExeName not found yet" '#F4F0FF')) | Out-Null }
    $sp.Children.Add((New-H2 'Credits')) | Out-Null
    $sp.Children.Add((New-BodyText 'Engine: VIctory (eikkapine/victory-amd build) with the Big C patches, GPL-3.0. Upscaling and frame generation: AMD FidelityFX SDK (MIT). DirectX 12 Agility SDK runtime: Microsoft. Launcher and tuning: Big C.' '#CFC8E8')) | Out-Null
    $readme  = Get-FirstFile @((Join-Path $Project 'README.txt'), (Join-Path $Project 'README.md'))
    $credits = @()
    foreach ($p in @((Join-Path $Project 'CREDITS.md'), (Join-Path $Project 'THIRD-PARTY.md'))) { if (Test-Path -LiteralPath $p -PathType Leaf) { $credits += $p } }
    if ((Test-Path -LiteralPath (Join-Path $ProjectParent 'launcher')) -and (Test-Path -LiteralPath (Join-Path $ProjectParent 'CREDITS.md'))) { $credits += (Join-Path $ProjectParent 'CREDITS.md') }
    foreach ($p in @($readme) + $credits) {
        if (-not $p) { continue }
        try {
            $sp.Children.Add((New-H2 (Split-Path -Leaf $p))) | Out-Null
            $box = New-Object Windows.Controls.Border; $box.CornerRadius = '12'; $box.Background = '#5C090616'; $box.BorderBrush = '#2A2350'; $box.BorderThickness = '1'; $box.Padding = '18,14'
            $box.Child = (New-BodyText ([IO.File]::ReadAllText($p).TrimEnd()) '#D6D0EE' 'Consolas')
            $sp.Children.Add($box) | Out-Null
        } catch { }
    }
    $script:AboutBuilt = $true
}

function Update-ChangelogPage {
    $cl = Get-FirstFile @((Join-Path $Project 'docs\CHANGELOG.md'), (Join-Path $Project 'CHANGELOG.md'), (Join-Path $ProjectParent 'docs\CHANGELOG.md'), (Join-Path $ProjectParent 'repo-bigc\docs\CHANGELOG.md'))
    if ($cl) {
        $win.FindName('TxChangelogPath').Text = "Read from $cl"
        try { $win.FindName('TxChangelog').Text = [IO.File]::ReadAllText($cl).TrimEnd() } catch { $win.FindName('TxChangelog').Text = "Could not read it: $($_.Exception.Message)" }
    } else {
        $win.FindName('TxChangelogPath').Text = 'No CHANGELOG.md found (looked in docs\ next to the launcher folder).'
        $win.FindName('TxChangelog').Text = ''
    }
}

function Show-Page([string]$page) {
    $win.FindName('HomePage').Visibility      = if ($page -eq 'home')      { 'Visible' } else { 'Collapsed' }
    $win.FindName('PageSettings').Visibility  = if ($page -eq 'settings')  { 'Visible' } else { 'Collapsed' }
    $win.FindName('PageAbout').Visibility     = if ($page -eq 'about')     { 'Visible' } else { 'Collapsed' }
    $win.FindName('PageChangelog').Visibility = if ($page -eq 'changelog') { 'Visible' } else { 'Collapsed' }
    switch ($page) {
        'settings'  { try { Update-SettingsPage } catch { Set-Status "Settings page: $($_.Exception.Message)" } }
        'about'     { try { Update-AboutPage } catch { Set-Status "About page: $($_.Exception.Message)" } }
        'changelog' { Update-ChangelogPage }
    }
}
$win.FindName('NavHome').Add_Checked({      Show-Page 'home' })
$win.FindName('NavSettings').Add_Checked({  Show-Page 'settings' })
$win.FindName('NavAbout').Add_Checked({     Show-Page 'about' })
$win.FindName('NavChangelog').Add_Checked({ Show-Page 'changelog' })

# Simple / Advanced mode. Presets keep the Input tab (mouse, keys) as the user set it.
$UiModeFile = Join-Path $Here 'ui-mode.txt'
function Set-UiMode([string]$m) {
    $adv = ($m -eq 'advanced')
    $win.FindName('AdvPanel').Visibility    = if ($adv) { 'Visible' } else { 'Collapsed' }
    $win.FindName('ProfRow').Visibility     = if ($adv) { 'Visible' } else { 'Collapsed' }
    $win.FindName('SimplePanel').Visibility = if ($adv) { 'Collapsed' } else { 'Visible' }
    $win.FindName('BtnModeToggle').Tag      = if ($adv) { 'advanced' } else { 'simple' }
    $script:UiMode = $m
    if (-not $script:NoPersist) { try { Write-AsciiFile $UiModeFile $m } catch { } }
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
$win.FindName('BtnSetSimple').Add_Click({   Set-UiMode 'simple';   $win.FindName('NavHome').IsChecked = $true })
$win.FindName('BtnSetAdvanced').Add_Click({ Set-UiMode 'advanced'; $win.FindName('NavHome').IsChecked = $true })
$startMode = 'simple'
try { if ((Test-Path -LiteralPath $UiModeFile) -and ([IO.File]::ReadAllText($UiModeFile).Trim() -eq 'advanced')) { $startMode = 'advanced' } } catch { }
Set-UiMode $startMode

# Status line: is the game running?
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)
function Update-GameState {
    $p = Test-GameRunning
    if ($p) {
        $game = @($p | Where-Object { $_.ProcessName -notlike '*.new' })
        if ($game.Count -gt 0) { $TxGame.Text = "Game: RUNNING (pid $($game[0].Id))" }
        else                   { $TxGame.Text = "Pre-heat running ($($p[0].ProcessName), pid $($p[0].Id)) - game not running" }
        $TxGame.Foreground = '#FF4FDF'; $StatusDot.Fill = '#FF2BD6'
        $BtnPlay.IsEnabled = $false; $BtnPreheat.IsEnabled = $false
    } else {
        $TxGame.Text = 'Game: not running'; $TxGame.Foreground = '#8F86B0'; $StatusDot.Fill = '#8B5CFF'
        $BtnPlay.IsEnabled = $true; $BtnPreheat.IsEnabled = $true
    }
}
$timer.Add_Tick({ Update-GameState })
if ($Snapshot -eq '') { Update-GameState }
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
    # No shipped profile turns ray tracing on (2026-12-05: software RT, costs a lot of fps for little visible change).
    $rtOn = @(); foreach ($f in (Get-ChildItem -LiteralPath $ProfileDir -Filter '*.txt' -File)) { if ([IO.File]::ReadAllText($f.FullName) -match '(?m)^VICTORY_BVH_BUILDER=1\s*$') { $rtOn += $f.Name } }
    Assert ($rtOn.Count -eq 0) "no profile turns ray tracing on ($($rtOn -join ', '))"
    $low = @(Get-ChildItem -LiteralPath $ProfileDir -Filter 'LOW-END*.txt' -File)
    if ($low.Count -gt 0) {
        $script:Ctl['VICTORY_AMBIENT'].Value = 1.0
        Import-Profile $low[0].FullName; Update-Preview
        Assert ($script:State['VICTORY_TEXTURE_MAX'] -eq '512' -and $script:State['VICTORY_VRAM_MODE'] -eq '8') 'LOW-END profile loads (textures 512, 8 GB card)'
        Assert ($script:Ctl['VICTORY_ROOM_REAL'].IsChecked -eq $true -and $script:Ctl['VICTORY_BVH_BUILDER'].IsChecked -eq $false) 'LOW-END: strict room ticked, RT off'
        Assert ($script:State['VICTORY_AMBIENT'] -eq '0.75') 'profile load resets ambient to 0.75'
    }
    # 6b. release profiles (2026-12-05): RECOMMENDED first, fixes from tuned.bat; PERFORMANCE clears the picture fixes, keeps the guards
    Assert ([string]$CbProfiles.Items[0].Content -like 'RECOMMENDED*') "RECOMMENDED is first in the list ($($CbProfiles.Items[0].Content))"
    Assert ([string]$CbProfiles.SelectedItem.Content -like 'RECOMMENDED*') 'RECOMMENDED is picked at start'
    Assert ([string]$CbProfiles.SelectedItem.ToolTip -ne '') 'RECOMMENDED has a description'
    $rec = @(Get-ChildItem -LiteralPath $ProfileDir -Filter 'RECOMMENDED*.txt' -File)
    if ($rec.Count -gt 0) {
        Import-Profile $rec[0].FullName; Update-Preview
        Assert (-not ($TxPreview.Text).Contains('VICTORY_RAW_MOVE_PROBE') -and -not ($TxPreview.Text).Contains('VICTORY_CULL_FLOOR_MB')) 'RECOMMENDED: fixes = tuned.bat, no fix lines'
        Assert (($TxPreview.Text).Contains('set "VICTORY_KEEP_SHOWN=2"')) 'RECOMMENDED: SMOOTH MAX car fix values'
    }
    $perf = @(Get-ChildItem -LiteralPath $ProfileDir -Filter 'PERFORMANCE*.txt' -File)
    if ($perf.Count -gt 0) {
        Import-Profile $perf[0].FullName; Update-Preview
        Assert (($TxPreview.Text).Contains('set "VICTORY_RAW_MOVE_PROBE="') -and ($TxPreview.Text).Contains('set "VICTORY_PLACED_COPIED="')) 'PERFORMANCE: picture fixes cleared'
        Assert (-not ($TxPreview.Text).Contains('VICTORY_CULL_FLOOR_MB') -and -not ($TxPreview.Text).Contains('VICTORY_RELAY_IDLE_GIVEUP')) 'PERFORMANCE: guards stay on (chain)'
        Assert ($script:Ctl['VICTORY_RAW_MOVE_PROBE'].IsChecked -eq $false) 'PERFORMANCE: blink fix checkbox unticked'
    }
    $script:Ctl['VICTORY_PLACED_COPIED'].IsChecked = $true; $script:Ctl['VICTORY_PLACED_COPIED'].IsChecked = $false
    Assert (($TxPreview.Text).Contains('set "VICTORY_PLACED_COPIED="')) 'Fixes tab checkbox off -> clears the switch'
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

# ---------------------------------------------------------------------------
#  Snapshots: the real window rendered to PNG files (never shown, nothing launched or written except the PNGs).
#    powershell -NoProfile -ExecutionPolicy Bypass -STA -File BigC.ps1 -Snapshot C:\some\folder
# ---------------------------------------------------------------------------
if ($Snapshot -ne '') {
    $timer.Stop()
    New-Item -ItemType Directory -Force -Path $Snapshot | Out-Null
    function Invoke-Pump {
        $frame = New-Object Windows.Threading.DispatcherFrame
        [Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; return $null }, $frame) | Out-Null
        [Windows.Threading.Dispatcher]::PushFrame($frame)
    }
    function Save-Snap([string]$name, [int]$w, [int]$h) {
        $root = $win.Content
        for ($k = 0; $k -lt 2; $k++) {
            $root.Measure((New-Object Windows.Size($w, $h))); $root.Arrange((New-Object Windows.Rect(0, 0, $w, $h))); $root.UpdateLayout(); Invoke-Pump
        }
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($root)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $path = Join-Path $Snapshot "$name.png"
        $fs = [IO.File]::Create($path); try { $enc.Save($fs) } finally { $fs.Close() }
        Write-Host "snapshot $path"
    }
    Set-UiMode 'advanced'
    # The profile picked at start (RECOMMENDED) is loaded first, as a player would (nothing is written).
    if ($CbProfiles.SelectedItem) { Import-Profile ([string]$CbProfiles.SelectedItem.Tag); Update-Preview }
    Save-Snap 'home-advanced-1460x1075' 1460 1075
    Save-Snap 'home-advanced-1280x900' 1280 900
    for ($i = 0; $i -lt $Tabs.Items.Count; $i++) {
        $Tabs.SelectedIndex = $i
        $n = (($tabOrder + @('Preview'))[$i] -replace '[^A-Za-z0-9]+', '-').Trim('-').ToLower()
        Save-Snap ('tab-{0}-{1}' -f $i, $n) 1460 1075
    }
    $Tabs.SelectedIndex = 0
    Set-UiMode 'simple'
    Save-Snap 'home-simple-1460x1075' 1460 1075
    Save-Snap 'home-simple-1280x900' 1280 900
    Set-UiMode 'advanced'
    foreach ($pg in @('Settings', 'About', 'Changelog')) {
        $win.FindName("Nav$pg").IsChecked = $true
        Save-Snap ('page-' + $pg.ToLower()) 1460 1075
    }
    $win.Close()
    exit 0
}

$win.ShowDialog() | Out-Null
