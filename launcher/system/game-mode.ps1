# Game mode (no launcher uses it since 2026-12-04: it closed programs players still needed; inert unless XEN_GAME_MODE=1).
# Before the game: closes the programs in your Windows session that the game does not need (Explorer
# and the taskbar too) and asks services.ps1 (as administrator) to stop Windows services the game
# does not need. After the game (-Restore): reopens Explorer.
# Only touches processes in your session and never the ones in the PROTECTED list.
# -List: only shows what it would close, closes nothing.
param([switch]$Restore, [switch]$List)

if ($Restore) {
    # Explorer inherits this process's variables: drop the game's, or every program opened later
    # from the desktop would get them
    Get-ChildItem Env: | Where-Object { $_.Name -like 'XEN_*' -or $_.Name -like 'VICTORY_*' -or $_.Name -in 'NO_COLOR','GAME_DIR','GAME_EXE' } |
        ForEach-Object { Remove-Item -LiteralPath ('Env:' + $_.Name) }
    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    exit 0
}

# Windows, audio, graphics card and game/launcher essentials: never closed.
# Add the name (without .exe) of any program you want to keep open.
$PROTECTED = @(
    'System', 'Idle', 'Registry', 'Memory Compression', 'smss', 'csrss', 'wininit', 'winlogon', 'services',
    'lsass', 'LsaIso', 'svchost', 'fontdrvhost', 'dwm', 'audiodg', 'sihost', 'ctfmon', 'TextInputHost',
    'taskhostw', 'dllhost', 'RuntimeBroker', 'WmiPrvSE', 'conhost', 'OpenConsole', 'WindowsTerminal',
    'cmd', 'powershell', 'pwsh', 'BigC-Engine',
    'MsMpEng', 'NisSrv', 'SecurityHealthService', 'SgrmBroker', 'MpDefenderCoreService',
    'atieclxx', 'atiesrxx', 'amdfendrsr', 'amdfendr', 'AMDRSServ', 'AMDRSSrcExt', 'RadeonSoftware', 'amdow', 'cncmd',
    'RtkAudUService64', 'RtkAudioUniversalService', 'NahimicSvc64', 'GameInputSvc', 'GameInputRedistService',
    'SystemSettingsBroker', 'UserOOBEBroker', 'LockApp', 'LogonUI', 'userinit', 'unsecapp', 'spoolsv',
    'vlc', 'claude', 'node', 'Code', 'chrome', 'msedge', 'firefox', 'Discord', 'steam'
)

$session = (Get-Process -Id $PID).SessionId
$targets = Get-Process | Where-Object {
    $_.SessionId -eq $session -and $_.Id -ne $PID -and $PROTECTED -notcontains $_.ProcessName
}
if ($List) {
    $targets | Sort-Object ProcessName -Unique | ForEach-Object { '{0,-34} {1,7:N0} MB' -f $_.ProcessName, ($_.WorkingSet64 / 1MB) }
    '---- {0} processes, {1:N0} MB' -f @($targets).Count, (($targets | Measure-Object WorkingSet64 -Sum).Sum / 1MB)
    exit 0
}
# Windows services the game does not need: these need administrator (Windows asks).
# If you say no, the game starts anyway.
try { Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + (Join-Path $PSScriptRoot 'services.ps1') + '"') -ErrorAction Stop } catch {}

$freeBefore = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1KB
# Explorer killed by force comes back by itself (Windows restarts a shell that "crashed"). Asked to
# exit like "Exit Explorer" does (message 0x5B4 to the taskbar), it exits and stays closed.
Add-Type -Namespace BigCGameMode -Name W -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
'@
function Close-Shell {
    $tray = [BigCGameMode.W]::FindWindowW('Shell_TrayWnd', $null)
    if ($tray -eq [IntPtr]::Zero) { return }
    [BigCGameMode.W]::PostMessageW($tray, 0x5B4, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
    for ($i = 0; $i -lt 40 -and [BigCGameMode.W]::FindWindowW('Shell_TrayWnd', $null) -ne [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 100 }
}
Close-Shell
foreach ($p in $targets) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch {} }
# if Windows reopened Explorer anyway, close it again the right way (for ~6 s)
for ($i = 0; $i -lt 6; $i++) { Start-Sleep -Seconds 1; if (Get-Process explorer -ErrorAction SilentlyContinue) { Close-Shell; Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } }
Start-Sleep -Seconds 2
$freeAfter = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1KB
' Closed {0} processes: free RAM {1:N0} MB -> {2:N0} MB' -f @($targets).Count, $freeBefore, $freeAfter
