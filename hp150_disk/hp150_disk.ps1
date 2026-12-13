<#
.SYNOPSIS
List, add, extract and delete files in an HP-150 hard-disk image (MS-DOS, FAT12, 256-byte sectors).

.DESCRIPTION
-Image is a raw image or a .chd (needs chdman). -List and -Get read the image without
modifying it. -Put and -Delete keep <Image>.bak (created once) and verify the image before
and after the change; on any problem the original is left untouched.
A rewritten CHD is uncompressed and keeps only the geometry of the original.
Read-only, hidden and system files are replaced or deleted only with -Force.

.PARAMETER Image
Raw image or .chd file.

.PARAMETER List
Print one "md5  size  path" line per file, then the consistency check result.

.PARAMETER Put
Host file to copy into the image; missing directories are created, an existing file is replaced.

.PARAMETER To
DOS path of the copy, 'DIR/NAME.EXT'. Defaults to the source file name in the root directory.

.PARAMETER Get
DOS path of the file to extract.

.PARAMETER OutFile
Host file that receives the extracted file.

.PARAMETER Delete
DOS path of a file or an empty directory to delete.

.PARAMETER Force
Allow -Put to replace, or -Delete to remove, a read-only, hidden or system entry (-Put keeps its attributes).

.PARAMETER Chdman
Path of chdman; only valid with a .chd image. Default: next to this script, then PATH.

.EXAMPLE
.\hp150_disk.ps1 -Image disk.chd -List

.EXAMPLE
.\hp150_disk.ps1 -Image disk.chd -Put C:\src\NC.EXE -To NC/NC.EXE

.EXAMPLE
.\hp150_disk.ps1 -Image disk.chd -Get NC/NC.EXE -OutFile NC.EXE

.EXAMPLE
.\hp150_disk.ps1 -Image disk.chd -Delete NC/NC.EXE

.NOTES
SPDX-License-Identifier: MIT -- provided "as is", without warranty; work on a copy of your image. See LICENSE.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $Image,
    [Parameter(ParameterSetName = 'List', Mandatory = $true)][switch] $List,
    [Parameter(ParameterSetName = 'Put', Mandatory = $true)][string] $Put,
    [Parameter(ParameterSetName = 'Put')][string] $To,
    [Parameter(ParameterSetName = 'Get', Mandatory = $true)][string] $Get,
    [Parameter(ParameterSetName = 'Get', Mandatory = $true)][string] $OutFile,
    [Parameter(ParameterSetName = 'Delete', Mandatory = $true)][string] $Delete,
    [Parameter(ParameterSetName = 'Put')][Parameter(ParameterSetName = 'Delete')][switch] $Force,
    [string] $Chdman
)
$ErrorActionPreference = 'Stop'

$imgPath = (Resolve-Path -LiteralPath $Image).Path
$isChd = [IO.Path]::GetExtension($imgPath) -ieq '.chd'
if ($Chdman -and -not $isChd) { throw '-Chdman is only valid with a .chd image' }
$mode = $PSCmdlet.ParameterSetName
$isWrite = ($mode -eq 'Put') -or ($mode -eq 'Delete')
$verifyScript = Join-Path $PSScriptRoot 'fat12_verify.ps1'
$tag = [guid]::NewGuid().ToString('N')
$workPath = Join-Path ([IO.Path]::GetTempPath()) "hp150_disk_$tag.bin"
$stagePath = "$imgPath.$tag.new"
$created = [System.Collections.Generic.List[string]]::new()    # files this run made; the only ones removed

function Find-Chdman {
    if ($Chdman) {
        if (-not (Test-Path -LiteralPath $Chdman -PathType Leaf)) { throw "chdman not found: $Chdman" }
        return (Resolve-Path -LiteralPath $Chdman).Path
    }
    $beside = Join-Path $PSScriptRoot 'chdman.exe'
    if (Test-Path -LiteralPath $beside -PathType Leaf) { return $beside }
    $cmd = Get-Command chdman -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw 'chdman not found: use -Chdman, put chdman.exe next to this script, or add it to PATH'
}

function Invoke-Chdman([string[]] $chdArgs) {
    # chdman prints its progress on stderr; Windows PowerShell 5.1 turns that into a terminating error under 'Stop'.
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $text = & $chdmanExe @chdArgs 2>&1 | ForEach-Object { "$_" } | Out-String }
    finally { $ErrorActionPreference = $saved }
    if ($LASTEXITCODE -ne 0) { throw "chdman $($chdArgs[0]) failed (exit $LASTEXITCODE): $text" }
    return $text
}

# Runs the verifier; returns its output lines, throws if it reports any problem.
function Assert-Verified([string] $path, [string] $when) {
    $lines = @(& $verifyScript -ImagePath $path)
    if ($LASTEXITCODE -ne 0) {
        $lines | Where-Object { $_ -like 'PROBLEM:*' } | ForEach-Object { Write-Error $_ -ErrorAction Continue }
        throw "Image verification failed $when ($LASTEXITCODE problem(s))"
    }
    return $lines
}

# Sector 0 must hold a BPB of 256-byte sectors whose volume fits in the image.
function Assert-VolumeHeader([string] $path) {
    $head = New-Object byte[] 40
    $fs = [IO.File]::OpenRead($path)
    try { $len = $fs.Length; [void]$fs.Read($head, 0, 40) } finally { $fs.Dispose() }
    $volBps = [BitConverter]::ToUInt16($head, 11)
    $volTotal = [BitConverter]::ToUInt16($head, 19)
    if ($volTotal -eq 0) { $volTotal = [BitConverter]::ToUInt32($head, 32) }
    if ($volBps -ne 256) { throw "No valid BPB in sector 0 (bytes per sector $volBps)" }
    if ($volTotal -eq 0 -or $volTotal * $volBps -gt $len) { throw "BPB total of $volTotal sectors does not fit the image" }
}

$chdmanExe = $null
try {
    if ($isChd) {
        $chdmanExe = Find-Chdman
        $info = Invoke-Chdman @('info', '-i', $imgPath)
        if ($info -notmatch 'CYLS:(\d+),HEADS:(\d+),SECS:(\d+),BPS:(\d+)') { throw 'No hard-disk geometry found in the CHD' }
        if ([int]$Matches[4] -ne 256) { throw "Unsupported CHD sector size $($Matches[4]) (HP-150 images use 256)" }
        $chsArg = "$($Matches[1]),$($Matches[2]),$($Matches[3])"
        if ($chsArg -eq '306,2,30') { throw 'multi-volume images (hp9133v004) are not supported' }
        $ssArg = $Matches[4]
    }

    if ($isChd) {
        $created.Add($workPath)
        [void](Invoke-Chdman @('extracthd', '-i', $imgPath, '-o', $workPath))
    } elseif ($isWrite) {
        $created.Add($workPath)
        Copy-Item -LiteralPath $imgPath -Destination $workPath
    } else {
        $workPath = $imgPath
    }

    Assert-VolumeHeader $workPath

    if ($mode -eq 'List') {
        Assert-Verified $workPath 'before listing'
        return
    }

    if ($mode -eq 'Get') {
        . (Join-Path $PSScriptRoot 'fat12_lib.ps1')
        $bytes = [Fat12Image]::new($workPath).GetFile($Get)
        if ($null -eq $bytes) { $bytes = New-Object byte[] 0 }
        $target = if ([IO.Path]::IsPathRooted($OutFile)) { $OutFile } else { Join-Path (Get-Location).ProviderPath $OutFile }
        [IO.File]::WriteAllBytes($target, $bytes)
        return
    }

    [void](Assert-Verified $workPath 'before writing')
    $bakPath = "$imgPath.bak"
    if (-not (Test-Path -LiteralPath $bakPath)) { Copy-Item -LiteralPath $imgPath -Destination $bakPath }

    . (Join-Path $PSScriptRoot 'fat12_lib.ps1')
    $vol = [Fat12Image]::new($workPath)
    $summary = ''
    if ($mode -eq 'Put') {
        $dosPath = if ($To) { $To } else { Split-Path -Leaf $Put }
        $vol.PutFile($Put, $dosPath, $Force.IsPresent)
    } else {
        $freed = $vol.Remove($Delete, $Force.IsPresent)
        $summary = "DELETED: $Delete ($freed clusters freed)"
    }
    $vol.Save()
    [void](Assert-Verified $workPath 'after writing')

    $created.Add($stagePath)
    if ($isChd) {
        [void](Invoke-Chdman @('createhd', '-i', $workPath, '-o', $stagePath, '-chs', $chsArg, '-ss', $ssArg, '-c', 'none'))
    } else {
        Copy-Item -LiteralPath $workPath -Destination $stagePath
    }
    Move-Item -LiteralPath $stagePath -Destination $imgPath -Force
    if ($summary) { Write-Output $summary }
    Write-Output "OK: $imgPath updated (backup: $bakPath)"
}
finally {
    foreach ($tmp in $created) {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue }
    }
}
