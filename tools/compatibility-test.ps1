# Does the same things in the MFC application and the .NET port, and fails if the results differ. The document that the
# port opens was saved by the MFC application.
param(
    [Parameter(Mandatory)] [string] $MfcExecutable,
    [Parameter(Mandatory)] [string] $PortExecutable,
    [Parameter(Mandatory)] [string] $Output
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class Native
{
    public struct Point { public int X, Y; }
    public struct Rect { public int Left, Top, Right, Bottom; }
    private delegate bool EnumCallback(IntPtr window, IntPtr data);

    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumCallback callback, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int size);

    public static string Text(IntPtr window)
    {
        var text = new StringBuilder(500);
        GetWindowText(window, text, text.Capacity);
        return text.ToString();
    }

    /// <summary>Gets the active document window of an MDI application, or zero.</summary>
    public static IntPtr ActiveChild(IntPtr frame)
    {
        IntPtr client = IntPtr.Zero;
        EnumChildWindows(frame, (window, data) =>
        {
            var name = new StringBuilder(200);
            GetClassName(window, name, name.Capacity);
            if (name.ToString().IndexOf("MDICLIENT", StringComparison.OrdinalIgnoreCase) < 0)
                return true;
            client = window;
            return false;
        }, IntPtr.Zero);
        return client == IntPtr.Zero ? client : GetWindow(client, 5); // GW_CHILD
    }
}
'@

$Output = (New-Item -ItemType Directory -Force $Output).FullName
$file = (Join-Path $Output 'saved-by-mfc.buddhalow').Replace('/', '\')
# The names in the titles depend on this setting of Explorer.
Set-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced HideFileExt 0

function Send-Keys($keys, $seconds = 1) { [System.Windows.Forms.SendKeys]::SendWait($keys); Start-Sleep $seconds }

function Invoke-Mouse($points) {
    # Presses the button at the first point and releases it at the last one.
    for ($i = 0; $i -lt $points.Count; $i++) {
        [System.Windows.Forms.Cursor]::Position = [System.Drawing.Point]::new($points[$i][0], $points[$i][1])
        Start-Sleep -Milliseconds 150
        if ($i -eq 0) { [Native]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 100 }
    }
    [Native]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 300
}

function Get-Screen($x, $y, $width, $height, $name) {
    $bitmap = [System.Drawing.Bitmap]::new($width, $height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($x, $y, 0, 0, $bitmap.Size)
    $bitmap.Save((Join-Path $Output "$name.png"))
    $bitmap
}

function Add-State($result, $process, $step) {
    $process.Refresh()
    if ($process.HasExited) { throw "The application stopped with exit code $($process.ExitCode)." }
    $child = [Native]::ActiveChild($process.MainWindowHandle)
    $result["$step`: title bar"] = [Native]::Text($process.MainWindowHandle)
    $result["$step`: document window"] = if ($child -eq 0) { '(none)' } else { [Native]::Text($child) }
}

function Test-Application($path, $name) {
    $result = [ordered]@{}
    $process = Start-Process (Resolve-Path $path) -PassThru
    try {
        for ($i = 0; $i -lt 60 -and $process.MainWindowHandle -eq 0; $i++) { Start-Sleep -Milliseconds 500; $process.Refresh() }
        if ($process.HasExited -or $process.MainWindowHandle -eq 0) { throw "$path did not show a window." }
        $frame = $process.MainWindowHandle
        [void][Native]::MoveWindow($frame, 0, 0, 900, 600, $true)
        [void][Native]::SetForegroundWindow($frame)
        Start-Sleep 1
        Add-State $result $process 'Start'

        Send-Keys '^n'
        $process.Refresh()
        # The New dialog of WFC is the main window of the process while it is open.
        $owned = [Native]::GetWindow($frame, 6) # GW_ENABLEDPOPUP
        $result['New: asks for the document type'] = $owned -ne 0 -and $owned -ne $frame
        if ($result['New: asks for the document type']) { Send-Keys '{TAB}{DOWN}{ENTER}' }
        Add-State $result $process 'New'
        $child = [Native]::ActiveChild($frame)
        if ($child -eq 0) { throw "$name did not create a document." }
        $rect = [Native+Rect]::new()
        [void][Native]::GetWindowRect($child, [ref]$rect)
        $result['New: size of the document window'] = "$($rect.Right - $rect.Left) x $($rect.Bottom - $rect.Top)"

        # Two rectangles, and then a click on the second one with the pointer. The tools have the same place in both.
        $origin = [Native+Point]::new()
        [void][Native]::ClientToScreen([Native]::GetWindow($child, 5), [ref]$origin)
        $x = $origin.X; $y = $origin.Y
        $drawings = [ordered]@{}
        Invoke-Mouse @(, @(20, 124))
        Invoke-Mouse @(@(($x + 30), ($y + 30)), @(($x + 60), ($y + 60)), @(($x + 130), ($y + 110)))
        Invoke-Mouse @(@(($x + 90), ($y + 70)), @(($x + 100), ($y + 90)), @(($x + 200), ($y + 170)))
        $drawings['Two rectangles'] = Get-Screen $x $y 240 200 "$name-drawn"
        [void](Get-Screen 0 0 900 600 "$name-window")
        Invoke-Mouse @(, @(20, 101))
        Invoke-Mouse @(@(($x + 150), ($y + 120)), @(($x + 160), ($y + 125)))
        $drawings['A moved rectangle'] = Get-Screen $x $y 240 200 "$name-moved"

        if ($name -eq 'mfc') {
            Send-Keys '^s' 2
            Send-Keys "$file{ENTER}" 2
            if (-not (Test-Path $file)) { throw 'The MFC application did not save the document.' }
        }
        # Both applications open the file again, and must show the same objects.
        Send-Keys '^{F4}'
        Send-Keys '^o' 2
        Send-Keys "$file{ENTER}" 2
        [void](Get-Screen 0 0 900 600 "$name-file")
        $child = [Native]::ActiveChild($frame)
        if ($child -eq 0) { throw "$name did not open the file." }
        $origin = [Native+Point]::new()
        [void][Native]::ClientToScreen([Native]::GetWindow($child, 5), [ref]$origin)
        $drawings['The opened file'] = Get-Screen $origin.X $origin.Y 240 200 "$name-opened"
        Add-State $result $process 'File'
    }
    finally {
        [void](Get-Screen 0 0 900 600 "$name-last")
        if (-not $process.HasExited) { $process.Kill() }
    }
    @{ State = $result; Drawings = $drawings }
}

function Compare-Bitmap($first, $second) {
    $count = 0
    for ($i = 0; $i -lt $first.Width; $i++) {
        for ($j = 0; $j -lt $first.Height; $j++) {
            if ($first.GetPixel($i, $j).ToArgb() -ne $second.GetPixel($i, $j).ToArgb()) { $count++ }
        }
    }
    $count
}

trap { Write-Host "HEX $([Convert]::ToHexString([IO.File]::ReadAllBytes($file)))" # TEMPORARY
foreach ($image in Get-ChildItem "$Output/*.png") { Write-Host "IMG $($image.Name) $([Convert]::ToBase64String([IO.File]::ReadAllBytes($image)))" }; break } # TEMPORARY
$mfc = Test-Application $MfcExecutable 'mfc'
$port = Test-Application $PortExecutable 'port'

$rows = @()
foreach ($key in $mfc.State.Keys) {
    $rows += [pscustomobject]@{ Check = $key; MFC = $mfc.State[$key]; Port = $port.State[$key]; Same = "$($mfc.State[$key])" -ceq "$($port.State[$key])" }
}
foreach ($key in $mfc.Drawings.Keys) {
    $count = Compare-Bitmap $mfc.Drawings[$key] $port.Drawings[$key]
    $rows += [pscustomobject]@{ Check = "Drawing: $key"; MFC = 'reference'; Port = "$count pixels differ"; Same = $count -eq 0 }
}

$table = @('| Check | MFC | Port | |', '| --- | --- | --- | --- |')
$table += $rows | ForEach-Object { "| $($_.Check) | $($_.MFC) | $($_.Port) | $(if ($_.Same) { 'Same' } else { '**Different**' }) |" }
$table | Write-Host
if ($env:GITHUB_STEP_SUMMARY) { $table | Add-Content $env:GITHUB_STEP_SUMMARY }

$different = @($rows | Where-Object { -not $_.Same })
foreach ($row in $different) { Write-Host "::error::$($row.Check): MFC has '$($row.MFC)', the port has '$($row.Port)'." }
Write-Host "HEX $([Convert]::ToHexString([IO.File]::ReadAllBytes($file)))" # TEMPORARY
foreach ($image in Get-ChildItem "$Output/*.png") { Write-Host "IMG $($image.Name) $([Convert]::ToBase64String([IO.File]::ReadAllBytes($image)))" } # TEMPORARY
if ($different.Count -gt 0) {
    Write-Host "The port differs from the MFC application in $($different.Count) of $($rows.Count) checks."
    exit 1
}
