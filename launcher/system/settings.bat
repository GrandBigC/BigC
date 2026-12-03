@echo off
rem This PC's settings on top of start.bat (RX 6700 XT 12 GB, 32 GB RAM). Called by start.bat.
rem Order: start.bat -> settings.bat -> tuned.bat -> bench-env.bat -> bigc-env.bat (later wins).
rem
rem vsync off + tearing allowed, so frame gen is not snapped to 60 Hz steps on a high-refresh screen.
set "VICTORY_VSYNC=0"
set "VICTORY_ALLOW_TEARING=1"
rem The tuned settings of the Big C build (all patches; see tuned.bat).
call "%~dp0tuned.bat"
rem Only set by an unattended benchmark: scripted key presses and extra settings for one run.
if defined XEN_KEYS set "VICTORY_KEYS=%XEN_KEYS%"
if defined XEN_BENCH if exist "%~dp0bench-env.bat" call "%~dp0bench-env.bat"
rem Only set by BigC.ps1 (GUI launcher): its chosen overrides, written at each launch; wins over everything above.
if defined XEN_BIGC if exist "%~dp0bigc-env.bat" call "%~dp0bigc-env.bat"
