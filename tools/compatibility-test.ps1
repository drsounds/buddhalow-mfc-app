# Draws a rectangle in the MFC application, saves the document, and opens the file in the .NET port.
param(
    [Parameter(Mandatory)] [string] $MfcExecutable,
    [Parameter(Mandatory)] [string] $PortExecutable,
    [Parameter(Mandatory)] [string] $Output
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Native -Name User32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr window, int x, int y, int width, int height, bool repaint);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll")] public static extern void mouse_event(uint flags, int x, int y, uint data, UIntPtr extra);
'@

$Output = (New-Item -ItemType Directory -Force $Output).FullName

function Start-Application($path) {
    $process = Start-Process (Resolve-Path $path) -PassThru
    for ($i = 0; $i -lt 60 -and $process.MainWindowHandle -eq 0; $i++) { Start-Sleep -Milliseconds 500; $process.Refresh() }
    if ($process.HasExited -or $process.MainWindowHandle -eq 0) { throw "$path did not show a window." }
    [void][Native.User32]::MoveWindow($process.MainWindowHandle, 0, 0, 900, 600, $true)
    [void][Native.User32]::SetForegroundWindow($process.MainWindowHandle)
    Start-Sleep 1
    $process
}

function Save-Screenshot($name) {
    $bitmap = [System.Drawing.Bitmap]::new(900, 600)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen(0, 0, 0, 0, $bitmap.Size)
    $bitmap.Save("$Output/$name.png")
}

# The same numbers in both applications: ID_FILE_OPEN and so on of afxres.h, and those of resource.h.
function Send-Command($process, $id) {
    [void][Native.User32]::PostMessage($process.MainWindowHandle, 0x0111, [IntPtr]$id, [IntPtr]::Zero)
    Start-Sleep 1
}

function Wait-Title($process, $pattern) {
    for ($i = 0; $i -lt 20; $i++) {
        $process.Refresh()
        if ($process.HasExited) { throw "The application stopped with exit code $($process.ExitCode)." }
        if ($process.MainWindowTitle -like $pattern) { return }
        Start-Sleep -Milliseconds 500
    }
    throw "Expected the window title $pattern, but it is $($process.MainWindowTitle)."
}

$file = "$Output/saved-by-mfc.buddhalow"
$mfc = $port = $null
try {
    # Like every MFC application, it starts with a new document.
    $mfc = Start-Application $MfcExecutable
    Wait-Title $mfc '*Buddhalow1*'
    Send-Command $mfc 32784 # ID_TOOL_RECTANGLE
    foreach ($step in @(120, 180, 2), @(200, 240, 0), @(280, 300, 4)) {
        [System.Windows.Forms.Cursor]::Position = [System.Drawing.Point]::new($step[0], $step[1])
        Start-Sleep -Milliseconds 200
        if ($step[2]) { [Native.User32]::mouse_event($step[2], 0, 0, 0, [UIntPtr]::Zero) }
        Start-Sleep -Milliseconds 200
    }
    Save-Screenshot 'mfc'

    Send-Command $mfc 0xE103 # ID_FILE_SAVE
    Start-Sleep 1
    [System.Windows.Forms.SendKeys]::SendWait($file.Replace('/', '\') + '{ENTER}')
    for ($i = 0; $i -lt 20 -and -not (Test-Path $file); $i++) { Start-Sleep -Milliseconds 500 }
    Save-Screenshot 'mfc-saved'
    if (-not (Test-Path $file)) { throw 'The MFC application did not save the document.' }
    Wait-Title $mfc '*saved-by-mfc*'
    $mfc.Kill()

    $size = (Get-Item $file).Length
    Write-Host "The MFC application saved $size bytes."
    if ($size -eq 0) {
        Write-Host '::warning::The MFC application saves empty files, because CBuddhalowDoc::Serialize is empty. This test cannot compare the content.'
    }

    $port = Start-Application $PortExecutable
    [System.Windows.Forms.SendKeys]::SendWait('^o')
    Start-Sleep 2
    [System.Windows.Forms.SendKeys]::SendWait($file.Replace('/', '\') + '{ENTER}')
    Start-Sleep 2
    Save-Screenshot 'port'
    Wait-Title $port 'saved-by-mfc - Buddhalow'
    Write-Host 'The port opened the file.'
}
finally {
    foreach ($process in $mfc, $port) { if ($process -and -not $process.HasExited) { $process.Kill() } }
    # TEMPORARY: show the screenshots in the log.
    foreach ($image in Get-ChildItem "$Output/*.png") { Write-Host "IMG $($image.Name) $([Convert]::ToBase64String([IO.File]::ReadAllBytes($image)))" }
}
