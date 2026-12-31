[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ExePath,
    [ValidateRange(15,180)][int]$TimeoutSeconds = 75
)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'The real Electron runtime smoke test must run on Windows.' }
if ($env:GITHUB_ACTIONS -ne 'true' -and $env:RITM_ALLOW_DISPOSABLE_SMOKE -ne 'true') {
    throw 'Run on an ephemeral GitHub Actions runner or explicitly opt into disposable smoke mode.'
}
$binary = (Resolve-Path -LiteralPath $ExePath).Path
if (-not (Test-Path -LiteralPath $binary -PathType Leaf) -or [IO.Path]::GetExtension($binary) -ne '.exe') { throw 'Missing packaged Windows executable.' }
$stream = [IO.File]::OpenRead($binary)
try { if ($stream.ReadByte() -ne 0x4D -or $stream.ReadByte() -ne 0x5A) { throw 'App is not a Windows PE executable.' } } finally { $stream.Dispose() }
$work = Join-Path ([IO.Path]::GetTempPath()) ('ritm-windows-runtime-qa-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$marker = Join-Path $work 'result.log'
$stdout = Join-Path $work 'stdout.log'
$stderr = Join-Path $work 'stderr.log'
$oldMode = $env:RITM_SMOKE_TEST
$oldMarker = $env:RITM_SMOKE_LOG
$oldData = $env:RITM_SMOKE_USER_DATA
$p = $null
try {
    # Both explicit flag and environment guard are required by the packaged app.
    $env:RITM_SMOKE_TEST = '1'
    $env:RITM_SMOKE_LOG = $marker
    $env:RITM_SMOKE_USER_DATA = Join-Path $work 'userData'
    $p = Start-Process -FilePath $binary -ArgumentList '--ritm-smoke-test' -WorkingDirectory ([IO.Path]::GetDirectoryName($binary)) -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
        throw "Packaged RITM.exe did not complete its real UI and data smoke test within $TimeoutSeconds seconds."
    }
    $p.Refresh()
    if ($p.ExitCode -ne 0) { throw "Packaged RITM.exe smoke process exited $($p.ExitCode)." }
    if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { throw 'Windows runtime quit without a smoke result marker.' }
    $result = Get-Content -LiteralPath $marker -Raw
    $passed = $false
    try {
        $record = $result | ConvertFrom-Json -ErrorAction Stop
        $passed = ($record.ok -eq $true -and $record.marker -ceq 'RITM_WINDOWS_SMOKE_OK')
    } catch {
        # Permit the legacy text marker only when it is an explicit success line.
        $passed = ($result -match '(?m)^RITM_WINDOWS_SMOKE_OK(?:\s|$)' -and $result -notmatch 'RITM_WINDOWS_SMOKE_(FAIL|ERROR)')
    }
    if (-not $passed) {
        throw "Windows runtime did not confirm rendered interface and durable isolated journal: $result"
    }
    Write-Host $result
    Write-Host 'Verified the exact packaged Windows executable, UI startup and isolated habit persistence.'
} finally {
    if ($p -and -not $p.HasExited) {
        # Stop only the process tree owned by this disposable test invocation.
        & "$env:SystemRoot\System32\taskkill.exe" /PID $p.Id /T /F 2>$null | Out-Null
    }
    foreach ($log in @($marker,$stdout,$stderr)) {
        if (Test-Path -LiteralPath $log -PathType Leaf) {
            Write-Host ('--- '+[IO.Path]::GetFileName($log)+' ---')
            Get-Content -LiteralPath $log
        }
    }
    $env:RITM_SMOKE_TEST = $oldMode
    $env:RITM_SMOKE_LOG = $oldMarker
    $env:RITM_SMOKE_USER_DATA = $oldData
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
