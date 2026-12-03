# Runs as administrator (game-mode.ps1 asks): stops Windows services the game does not need,
# waits for the game to open and close, then starts again only the ones it stopped.
# Never touches: audio, network, Bluetooth, controllers, graphics card, antivirus/firewall, logs and the Windows core.
# -List: only shows which ones it would stop.
param([switch]$List)

$STOP = @(
    'WSearch', 'SysMain', 'DiagTrack', 'DoSvc', 'BITS', 'UsoSvc', 'wuauserv', 'InventorySvc', 'PcaSvc', 'DPS',
    'WdiSystemHost', 'WdiServiceHost', 'Spooler', 'TrkWks', 'lfsvc', 'PhoneSvc', 'SSDPSRV', 'WSAIFabricSvc',
    'whesvc', 'InstallService', 'WpnService', 'CDPSvc', 'DusmSvc', 'ShellHWDetection', 'wlidsvc', 'MapsBroker',
    'WerSvc', 'Fax', 'RemoteRegistry', 'edgeupdate', 'edgeupdatem', 'gupdate', 'gupdatem'
)

$running = @(Get-Service -Name $STOP -ErrorAction SilentlyContinue | Where-Object Status -eq 'Running')
if ($List) { $running | ForEach-Object { '{0,-32} {1}' -f $_.Name, $_.DisplayName }; exit 0 }

$stopped = @()
foreach ($s in $running) {
    try { Stop-Service -Name $s.Name -Force -NoWait -ErrorAction Stop; $stopped += $s.Name } catch {}
}

# waits for the game to open (up to 15 min: pipeline building comes first) and then close
$limit = (Get-Date).AddMinutes(15)
while (-not (Get-Process BigC-Engine -ErrorAction SilentlyContinue) -and (Get-Date) -lt $limit) { Start-Sleep -Seconds 5 }
while (Get-Process BigC-Engine -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 5 }

foreach ($n in $stopped) { Start-Service -Name $n -ErrorAction SilentlyContinue }
