@echo off
rem Same as Play.bat, but first closes programs and services the game does not need
rem (Explorer too) and, when the game closes, reopens Explorer and restarts the services.
rem Windows asks for administrator to stop the services; if you say no, the game starts anyway.
set "XEN_GAME_MODE=1"
call "%~dp0system\start.bat"
