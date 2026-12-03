# Writes CPU, RAM and graphics card memory every 5 s to a CSV while BigC-Engine is open.
# Uses the WMI performance classes, which have the same names in any Windows language.
param([Parameter(Mandatory)][string]$Out, [int]$Interval = 5)

# waits for the emulator to open (pipeline building comes first)
$limit = (Get-Date).AddMinutes(15)
while (-not (Get-Process BigC-Engine -ErrorAction SilentlyContinue) -and (Get-Date) -lt $limit) { Start-Sleep -Seconds 2 }
if (-not (Get-Process BigC-Engine -ErrorAction SilentlyContinue)) { exit 0 }

$head = '"time","cpu_total_percent","ram_free_mb","commit_percent","commit_bytes","page_reads_per_s","engine_cpu_percent","engine_private_working_set","engine_private_bytes","vram_dedicated","vram_shared"'
Set-Content -LiteralPath $Out -Value $head -Encoding ASCII

while (Get-Process BigC-Engine -ErrorAction SilentlyContinue) {
    try {
        $cpu = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
        $mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
        $pro = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -Filter "Name='BigC-Engine'" | Select-Object -First 1
        $gpu = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction SilentlyContinue)
        $ded = ($gpu | Measure-Object DedicatedUsage -Sum).Sum
        $sha = ($gpu | Measure-Object SharedUsage -Sum).Sum
        $line = '"{0}","{1}","{2}","{3}","{4}","{5}","{6}","{7}","{8}","{9}","{10}"' -f (Get-Date -Format 'MM/dd/yyyy HH:mm:ss.fff'),
            $cpu, $mem.AvailableMBytes, $mem.PercentCommittedBytesInUse, $mem.CommittedBytes, $mem.PageReadsPersec,
            $pro.PercentProcessorTime, $pro.WorkingSetPrivate, $pro.PrivateBytes, $ded, $sha
        Add-Content -LiteralPath $Out -Value $line -Encoding ASCII
    } catch {}
    Start-Sleep -Seconds $Interval
}
