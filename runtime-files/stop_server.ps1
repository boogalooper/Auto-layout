param([Parameter(Mandatory=$true)][string]$Runtime)
$ErrorActionPreference = 'Stop'
$Runtime = [IO.Path]::GetFullPath($Runtime).TrimEnd('\')
$sharedPython = Join-Path (Split-Path -Parent $Runtime) 'SharedRuntime\python'
$serverPath = Join-Path $Runtime 'venv\auto-layout-api.pyw'
$legacyPath = Join-Path $Runtime 'auto-layout-api.pyw'
$serverArgument = '(?i)(?:^|\s)(?:"(?:' + [regex]::Escape($serverPath) + '|' + [regex]::Escape($legacyPath) + ')"|(?:' + [regex]::Escape($serverPath) + '|' + [regex]::Escape($legacyPath) + '))\s*$'

function Get-Ports {
    @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object { $_.Port -in 6341,6340 })
}
function Is-AutoLayout($process) {
    $process -and $process.Name -in 'python.exe','pythonw.exe' -and
    $process.ExecutablePath -and ($process.ExecutablePath.StartsWith($Runtime + '\', [StringComparison]::OrdinalIgnoreCase) -or
     $process.ExecutablePath.StartsWith($sharedPython + '\', [StringComparison]::OrdinalIgnoreCase)) -and
    $process.CommandLine -and $process.CommandLine -match $serverArgument
}
function Get-Owner {
    $listeners = @(Get-NetTCPConnection -State Listen | Where-Object { $_.LocalPort -eq 6341 })
    $owners = @($listeners | Select-Object -ExpandProperty OwningProcess -Unique)
    if ($owners.Count -ne 1 -or $listeners.Count -ne 1 -or $listeners[0].LocalAddress -ne '127.0.0.1') {
        throw 'Cannot identify the exclusive AutoLayout listener on 127.0.0.1:6341.'
    }
    $process = Get-CimInstance Win32_Process -Filter ('ProcessId = ' + $owners[0])
    if (-not (Is-AutoLayout $process)) { throw 'TCP port 6341 belongs to another or unverified process. It will not be stopped.' }
    return $process
}
function Confirm-Owner($original) {
    if (@(Get-Ports | Where-Object Port -eq 6340).Count) { throw 'TCP port 6340 is in use. Finish the Photoshop operation first.' }
    $current = Get-Owner
    if ($current.ProcessId -ne $original.ProcessId -or $current.CreationDate -ne $original.CreationDate) {
        throw 'The server process changed during the check. Run the installer again.'
    }
}
function Confirm-LegacyIdle {
    # The old JSX writes its busy flag before beginning layout and resets it
    # in finally. Ignore stale flags from a previous Photoshop process.
    $settings = Join-Path $Runtime 'venv\updates\settings.json'
    if (-not (Test-Path -LiteralPath $settings -PathType Leaf)) { return }
    try {
        $state = Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($state.busy -ne $true -or -not $state.updated) { return }
        $updated = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$state.updated).UtcDateTime
    } catch { return }
    $photoshop = @(Get-CimInstance Win32_Process -Filter "Name = 'Photoshop.exe'")
    foreach ($item in $photoshop) {
        if ($item.CreationDate -and $item.CreationDate.ToUniversalTime() -le $updated) {
            throw 'The previous AutoLayout version reports a Photoshop operation in progress. Finish it before updating.'
        }
    }
}
function Send-Command([string]$kind) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $client.Connect('127.0.0.1',6341)
        $client.ReceiveTimeout = 3000
        $client.SendTimeout = 3000
        $stream = $client.GetStream()
        $message = '{"type":"' + $kind + '","message":"AutoLayoutRuntime"}' + "`n"
        $bytes = [Text.Encoding]::UTF8.GetBytes($message)
        $stream.Write($bytes,0,$bytes.Length)
        $reader = [IO.StreamReader]::new($stream)
        try { return $reader.ReadLine() } finally { $reader.Dispose() }
    } finally { $client.Dispose() }
}
function Wait-Stopped($process) {
    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    while ([DateTime]::UtcNow -lt $deadline) {
        if ($process.HasExited -and @(Get-Ports).Count -eq 0) {
            Start-Sleep -Milliseconds 250
            if (@(Get-Ports).Count -eq 0) { return }
        }
        Start-Sleep -Milliseconds 200
    }
    throw 'The server did not exit or a TCP port remains in use. No runtime files were updated.'
}
try {
    $ports = @(Get-Ports)
    if (@($ports | Where-Object Port -eq 6340).Count) { throw 'TCP port 6340 is in use. Finish the Photoshop operation first.' }
    if (-not @($ports | Where-Object Port -eq 6341).Count) {
        # Also catch a private server which is still loading before bind().
        $starting = @(Get-CimInstance Win32_Process -Filter "Name = 'pythonw.exe' OR Name = 'python.exe'" | Where-Object { Is-AutoLayout $_ })
        if ($starting.Count) { throw 'AutoLayout server is starting or exiting. Finish the Photoshop operation and run the installer again.' }
        if (@(Get-Ports).Count) { throw 'A TCP port became occupied. Run the installer again.' }
        Write-Host 'AutoLayout server is not running.'
        exit 0
    }
    $owner = Get-Owner
    $process = [Diagnostics.Process]::GetProcessById([int]$owner.ProcessId)
    try {
        # Capture the handle so a recycled PID is not mistaken for this process.
        $null = $process.Handle
        Confirm-Owner $owner
        Write-Host 'Requesting AutoLayout server shutdown...'
        $line = Send-Command 'installer_shutdown'
        if ([string]::IsNullOrEmpty($line)) {
            # Older Auto Layout servers support the legacy shutdown command.
            # They cannot report busy state between photo-batch callbacks.
            # Recheck the callback listener and verified owner before stopping.
            if ($process.HasExited) { Wait-Stopped $process; exit 0 }
            Confirm-Owner $owner
            Confirm-LegacyIdle
            Confirm-Owner $owner
            Write-Host 'Stopping previous server (legacy protocol)...'
            $legacyLine = Send-Command 'shutdown'
            if ([string]::IsNullOrEmpty($legacyLine)) { throw 'Previous server did not acknowledge shutdown.' }
            $legacyReply = ConvertFrom-Json -InputObject $legacyLine
            if ($legacyReply.stopped -ne $true -or $legacyReply.server_id -notmatch '^auto-layout/[0-9]+(?:\.[0-9]+)+$') {
                throw 'Previous server refused shutdown or returned an unexpected reply.'
            }
        } else {
            $reply = ConvertFrom-Json -InputObject $line
            if ($reply.service -ne 'AutoLayoutRuntime') { throw 'Unexpected server reply. No process will be terminated.' }
            if ($reply.status -eq 'busy') { throw 'AutoLayout server is busy. Finish or cancel the operation and retry.' }
            if ($reply.status -ne 'stopping') { throw 'Server refused shutdown.' }
        }
        Wait-Stopped $process
        Write-Host 'Previous AutoLayout server stopped.'
    } finally { $process.Dispose() }
    exit 0
} catch {
    Write-Host ('[ERROR] ' + $_.Exception.Message)
    exit 1
}
