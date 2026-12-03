# First run: asks for the main exe of your copy of the game and writes config.bat next to start.bat.
param([Parameter(Mandatory)][string]$Config)

Add-Type -AssemblyName System.Windows.Forms
$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Title = 'Pick the main .exe of your copy of the game (Xbox Series build 1.0.2.1)'
$dlg.Filter = 'Programs (*.exe)|*.exe'
if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { exit 1 }

$exe = $dlg.FileName
$dir = Split-Path -Parent $exe
@(
    '@echo off'
    'rem Written by pick-game.ps1; you can edit it by hand.'
    ('set "GAME_DIR={0}"' -f $dir)
    ('set "GAME_EXE={0}"' -f $exe)
) | Set-Content -LiteralPath $Config -Encoding Default
