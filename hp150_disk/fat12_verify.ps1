# Read-only check of an HP-150 FAT12 hard-disk image: per-file md5 listing + CHKDSK-like consistency.
# SPDX-License-Identifier: MIT -- provided "as is", without warranty; work on a copy of your image. See LICENSE.
# Shares no code with fat12_lib.ps1, so it can judge it.
#   .\fat12_verify.ps1 -ImagePath x.bin [-ListFile x.lst]
# Output: one line per file "md5  size  /PATH", then the problems found; exit code = number of problems.
param(
    [Parameter(Mandatory = $true)][string] $ImagePath,
    [string] $ListFile
)
$ErrorActionPreference = 'Stop'
$b = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $ImagePath).Path)
if ($b.Length -lt 512) { throw 'Image too small' }
$bps = [BitConverter]::ToUInt16($b, 11); $spc = $b[13]; $res = [BitConverter]::ToUInt16($b, 14)
$nf = $b[16]; $re = [BitConverter]::ToUInt16($b, 17); $spf = [BitConverter]::ToUInt16($b, 22)
$tot = [BitConverter]::ToUInt16($b, 19); if ($tot -eq 0) { $tot = [BitConverter]::ToUInt32($b, 32) }
if ($bps -ne 256) { throw "Unexpected sector size $bps (HP-150 images use 256)" }
if ($spc -eq 0 -or $nf -eq 0 -or $spf -eq 0) { throw 'Invalid BIOS parameter block' }
$cs = $spc * $bps
$fat = $res * $bps
$root = ($res + $nf * $spf) * $bps
$rootSecs = [Math]::Ceiling($re * 32 / $bps)
$data = $root + $rootSecs * $bps
$nclusters = [Math]::Floor(($tot - ($res + $nf * $spf) - $rootSecs) / $spc)
if ($nclusters -lt 1 -or $nclusters -gt 4084) { throw "Not a FAT12 volume ($nclusters data clusters)" }
if ($b.Length -lt $tot * $bps) { throw 'Image is shorter than its BPB total sector count' }
$maxc = $nclusters + 1

function Get-FatValue([int] $c) {
    $o = $fat + [Math]::Floor($c * 3 / 2)
    $w = [int]$b[$o] -bor ([int]$b[$o + 1] -shl 8)    # [int]: -shl on a [byte] stays a byte and drops the high bits
    if ($c -band 1) { ($w -shr 4) -band 0xFFF } else { $w -band 0xFFF }
}

$problems = [System.Collections.Generic.List[string]]::new()
$owner = @{}                                        # cluster -> path that uses it
$md5 = [System.Security.Cryptography.MD5]::Create()
$lines = [System.Collections.Generic.List[string]]::new()

function Get-ClusterChain([int] $start, [string] $path) {
    $out = [System.Collections.Generic.List[int]]::new()
    $c = $start
    while ($true) {
        if ($c -lt 2 -or $c -gt $maxc) { $problems.Add("$path : cluster $c out of range in chain"); break }
        if ($owner.ContainsKey($c)) { $problems.Add("$path : cluster $c shared with $($owner[$c])"); break }
        $owner[$c] = $path; $out.Add($c)
        $n = Get-FatValue $c
        if ($n -ge 0xFF8) { break }
        if ($n -eq 0 -or ($n -ge 0xFF0 -and $n -le 0xFF7)) { $problems.Add("$path : broken chain after cluster $c (FAT=$n)"); break }
        $c = $n
    }
    return , $out.ToArray()
}

function Read-ClusterChain([int[]] $cl) {
    $buf = New-Object byte[] ($cl.Count * $cs)
    for ($i = 0; $i -lt $cl.Count; $i++) { [Array]::Copy($b, $data + ($cl[$i] - 2) * $cs, $buf, $i * $cs, $cs) }
    return , $buf
}

function Read-Directory([byte[]] $dir, [string] $prefix, [int] $depth) {
    if ($depth -gt 12) { $problems.Add("$prefix : depth > 12, loop?"); return }
    for ($i = 0; $i + 32 -le $dir.Length; $i += 32) {
        $f = $dir[$i]
        if ($f -eq 0) { break }
        if ($f -eq 0xE5 -or $dir[$i + 11] -eq 0x0F) { continue }
        $name = [Text.Encoding]::ASCII.GetString($dir, $i, 8).TrimEnd()
        $ext = [Text.Encoding]::ASCII.GetString($dir, $i + 8, 3).TrimEnd()
        if ($name -eq '.' -or $name -eq '..') { continue }
        $attr = $dir[$i + 11]
        if ($attr -band 0x08) { continue }               # volume label
        $full = if ($ext) { "$name.$ext" } else { $name }
        $path = "$prefix/$full"
        $c0 = [BitConverter]::ToUInt16($dir, $i + 26)
        $size = [BitConverter]::ToUInt32($dir, $i + 28)
        if ($attr -band 0x10) {
            $cl = Get-ClusterChain $c0 $path
            $sub = Read-ClusterChain $cl
            if ($sub.Length -lt 64 -or $sub[0] -ne 0x2E -or $sub[32] -ne 0x2E -or $sub[33] -ne 0x2E) { $problems.Add("$path : '.' / '..' missing") }
            Read-Directory $sub $path ($depth + 1)
            continue
        }
        if ($size -eq 0) {
            if ($c0 -ne 0) { $problems.Add("$path : size 0 but cluster $c0") }
            $lines.Add(('{0}  {1,8}  {2}' -f 'd41d8cd98f00b204e9800998ecf8427e', 0, $path)); continue
        }
        $cl = Get-ClusterChain $c0 $path
        $need = [Math]::Ceiling($size / $cs)
        if ($cl.Count -ne $need) { $problems.Add("$path : $($cl.Count) clusters for $size bytes (expected $need)") }
        $content = Read-ClusterChain $cl
        $n = [Math]::Min($size, $content.Length)
        $h = ($md5.ComputeHash($content, 0, $n) | ForEach-Object { $_.ToString('x2') }) -join ''
        $lines.Add(('{0}  {1,8}  {2}' -f $h, $size, $path))
    }
}

$rootBuf = New-Object byte[] ($re * 32)
[Array]::Copy($b, $root, $rootBuf, 0, $re * 32)
Read-Directory $rootBuf '' 0

for ($f = 1; $f -lt $nf; $f++) {
    for ($k = 0; $k -lt $spf * $bps; $k++) {
        if ($b[$fat + $k] -ne $b[$fat + $f * $spf * $bps + $k]) { $problems.Add("FAT$($f + 1) differs from FAT1 at byte $k"); break }
    }
}
$lost = 0
for ($c = 2; $c -le $maxc; $c++) {
    $v = Get-FatValue $c
    if ($v -ne 0 -and -not ($v -ge 0xFF0 -and $v -le 0xFF7) -and -not $owner.ContainsKey($c)) { $lost++ }
}
if ($lost) { $problems.Add("$lost cluster(s) allocated but unreferenced") }

$sorted = @($lines | Sort-Object { $_.Substring(44) })
$sorted | ForEach-Object { $_ }
if ($ListFile) { $sorted | Set-Content -Encoding ascii $ListFile }
Write-Output ('--- {0} files, {1} problem(s)' -f $lines.Count, $problems.Count)
$problems | ForEach-Object { "PROBLEM: $_" }
exit $problems.Count
