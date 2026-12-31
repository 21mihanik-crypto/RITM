[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [switch]$Installer
)
$ErrorActionPreference = 'Stop'
$fullPath = (Resolve-Path -LiteralPath $Path).Path
$stream = [IO.File]::OpenRead($fullPath)
$reader = [IO.BinaryReader]::new($stream)
try {
    if ($stream.Length -lt 512 -or $reader.ReadUInt16() -ne 0x5A4D) {
        throw "Not a Windows DOS/PE executable: $fullPath"
    }
    $stream.Position = 0x3C
    $peOffset = $reader.ReadUInt32()
    if ($peOffset -lt 64 -or $peOffset + 26 -ge $stream.Length) {
        throw "Invalid PE header: $fullPath"
    }
    $stream.Position = $peOffset
    if ($reader.ReadUInt32() -ne 0x00004550) { throw "Missing PE signature: $fullPath" }
    $machine = $reader.ReadUInt16()
    $stream.Position = $peOffset + 24
    $magic = $reader.ReadUInt16()
    if ($Installer) {
        # NSIS may use a 32-bit bootstrapper while containing only the x64 app payload.
        if (-not (($machine -eq 0x014C -and $magic -eq 0x010B) -or ($machine -eq 0x8664 -and $magic -eq 0x020B))) {
            throw "Installer is not valid Intel PE32/PE32+: $fullPath"
        }
    } elseif ($machine -ne 0x8664 -or $magic -ne 0x020B) {
        throw ("Expected an AMD64 PE32+ application, got Machine=0x{0:X4}, magic=0x{1:X4}" -f $machine, $magic)
    }
    Write-Host ("Verified PE: {0} (Machine=0x{1:X4}, magic=0x{2:X4}, {3} bytes)" -f [IO.Path]::GetFileName($fullPath), $machine, $magic, $stream.Length)
} finally {
    $reader.Dispose()
}
