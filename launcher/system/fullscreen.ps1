# Borderless fullscreen + hidden cursor for the game window.
# - The emulator makes the game window with a border and has no fullscreen option for it
#   (VICTORY_WINDOW_MODE only applies to the emulator's own fallback window). Here the window
#   becomes a popup the size of the monitor; the image is stretched (the swap chain only follows the game's size).
# - Windows does not let another process remove the cursor from the game window (SetClassLongPtr gives
#   "access denied"), and the emulator only hides the cursor in mouse-look (F2/~). So when the cursor
#   sits still and visible over the game in the foreground, it is parked in the bottom-right corner:
#   the arrow is drawn off screen and at most 1 pixel is left.
#   An invisible cursor (mouse-look on) is never moved, so the camera does not jump.
# Runs hidden from start.bat and ends when the game closes.
param(
    [string]$ProcessName = 'BigC-Engine',
    [int]$WaitSec = 180,     # longest wait for the game window to appear
    [int]$WatchSec = 120,    # re-applies fullscreen if the game moves the window during this time
    [int]$StillSec = 2       # seconds the cursor must sit still before it is parked in the corner
)

Add-Type -Namespace BigCScreen -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtrW(IntPtr h, int i);
[DllImport("user32.dll")] public static extern IntPtr SetWindowLongPtrW(IntPtr h, int i, IntPtr v);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint f);
[DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
[DllImport("user32.dll")] public static extern bool GetMonitorInfoW(IntPtr m, ref MONITORINFO i);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool GetCursorInfo(ref CURSORINFO c);
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("kernel32.dll")] public static extern bool SetProcessWorkingSetSize(IntPtr p, IntPtr min, IntPtr max);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
[StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
[StructLayout(LayoutKind.Sequential)] public struct CURSORINFO { public int cbSize; public int flags; public IntPtr hCursor; public POINT pt; }
[StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public int dwFlags; }
'@

[BigCScreen.Win]::SetProcessDPIAware() | Out-Null
$GWL_STYLE = -16
$WS_POPUP = 0x80000000L; $WS_VISIBLE = 0x10000000L
$WS_BORDER_BITS = 0x00C00000L -bor 0x00040000L -bor 0x00020000L -bor 0x00010000L  # caption, thickframe, min, max
$SWP = 0x0020 -bor 0x0040  # FRAMECHANGED | SHOWWINDOW

function Get-GameWindow {
    foreach ($p in Get-Process -Name $ProcessName -ErrorAction SilentlyContinue) {
        $h = $p.MainWindowHandle
        if ($h -ne [IntPtr]::Zero -and [BigCScreen.Win]::IsWindowVisible($h)) { return $h }
    }
    [IntPtr]::Zero
}

function Get-Monitor([IntPtr]$h) {
    $mi = New-Object BigCScreen.Win+MONITORINFO
    $mi.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($mi)
    [BigCScreen.Win]::GetMonitorInfoW([BigCScreen.Win]::MonitorFromWindow($h, 2), [ref]$mi) | Out-Null
    $mi.rcMonitor
}

function Set-Fullscreen([IntPtr]$h) {
    $m = Get-Monitor $h
    $style = [BigCScreen.Win]::GetWindowLongPtrW($h, $GWL_STYLE).ToInt64()
    $r = New-Object BigCScreen.Win+RECT
    [BigCScreen.Win]::GetWindowRect($h, [ref]$r) | Out-Null
    $already = (($style -band $WS_BORDER_BITS) -eq 0) -and $r.L -eq $m.L -and $r.T -eq $m.T -and $r.R -eq $m.R -and $r.B -eq $m.B
    if ($already) { return }
    $new = ($style -band (-bnot $WS_BORDER_BITS)) -bor $WS_POPUP -bor $WS_VISIBLE
    [BigCScreen.Win]::SetWindowLongPtrW($h, $GWL_STYLE, [IntPtr]$new) | Out-Null
    [BigCScreen.Win]::SetWindowPos($h, [IntPtr]::Zero, $m.L, $m.T, $m.R - $m.L, $m.B - $m.T, $SWP) | Out-Null
}

function Get-Cursor {
    $ci = New-Object BigCScreen.Win+CURSORINFO
    $ci.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($ci)
    if (-not [BigCScreen.Win]::GetCursorInfo([ref]$ci)) { return $null }
    $ci
}

# 1) wait for the game window
$h = [IntPtr]::Zero
for ($i = 0; $i -lt $WaitSec * 2 -and $h -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 500
    $h = Get-GameWindow
}
if ($h -eq [IntPtr]::Zero) { exit 1 }

# 2) fullscreen (re-applied the first minutes) + cursor parked while the game is open
$t = 0; $last = $null; $stillSince = 0; $trimmed = $false
while ([BigCScreen.Win]::IsWindow($h)) {
    if ($t -lt $WatchSec * 2) { Set-Fullscreen $h }
    elseif (-not $trimmed) {
        # after the watch phase, give PowerShell's memory back (the game needs the RAM)
        [GC]::Collect()
        [BigCScreen.Win]::SetProcessWorkingSetSize((Get-Process -Id $PID).Handle, [IntPtr](-1), [IntPtr](-1)) | Out-Null
        $trimmed = $true
    }
    $c = Get-Cursor
    if ($c -and $c.hCursor -ne [IntPtr]::Zero -and ($c.flags -band 1) -and [BigCScreen.Win]::GetForegroundWindow() -eq $h) {
        $m = Get-Monitor $h
        $corner = @(($m.R - 1), ($m.B - 1))
        $pos = "$($c.pt.X),$($c.pt.Y)"
        if ($pos -ne $last) { $last = $pos; $stillSince = $t }
        elseif (($t - $stillSince) -ge $StillSec * 2 -and $c.pt.X -ne $corner[0] -and
                $c.pt.X -ge $m.L -and $c.pt.X -lt $m.R -and $c.pt.Y -ge $m.T -and $c.pt.Y -lt $m.B) {
            [BigCScreen.Win]::SetCursorPos($corner[0], $corner[1]) | Out-Null
            $last = "$($corner[0]),$($corner[1])"
        }
    } else { $last = $null }
    Start-Sleep -Milliseconds 500
    $t++
}
