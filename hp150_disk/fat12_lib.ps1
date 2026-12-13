# FAT12 image reader/writer for HP-150 hard-disk images (256-byte sectors).
# SPDX-License-Identifier: MIT -- provided "as is", without warranty; work on a copy of your image. See LICENSE.
# Dot-source it:  . .\fat12_lib.ps1
#   $img = [Fat12Image]::new('disk.bin')
#   $img.PutFile('C:\src\NC.EXE', 'NC/NC.EXE')      # creates NC\ if missing, overwrites NC.EXE
#   $bytes = $img.GetFile('NC/NC.EXE')
#   $img.Remove('NC/NC.EXE', $false)
#   $img.Save()
# Names must already be 8.3: no mangling is done, a longer name throws.

class Fat12Image {
    [string] $Path
    [byte[]] $Data
    [int] $Bps; [int] $Spc; [int] $Res; [int] $NFats; [int] $RootEntries; [int] $Spf
    [int] $ClusterSize; [int] $FatOff; [int] $RootOff; [int] $DataStart; [int] $MaxCluster
    hidden [int] $NextFree = 2

    Fat12Image([string] $path) {
        $this.Path = (Resolve-Path -LiteralPath $path).Path
        $this.Data = [System.IO.File]::ReadAllBytes($this.Path)
        $d = $this.Data
        if ($d.Length -lt 512) { throw 'Image too small' }
        $this.Bps = [BitConverter]::ToUInt16($d, 11)
        $this.Spc = $d[13]
        $this.Res = [BitConverter]::ToUInt16($d, 14)
        $this.NFats = $d[16]
        $this.RootEntries = [BitConverter]::ToUInt16($d, 17)
        $this.Spf = [BitConverter]::ToUInt16($d, 22)
        $total = [BitConverter]::ToUInt16($d, 19)
        if ($total -eq 0) { $total = [BitConverter]::ToUInt32($d, 32) }
        if ($this.Bps -ne 256) { throw "Unexpected sector size $($this.Bps) (HP-150 images use 256)" }
        if ($this.Spc -eq 0 -or $this.NFats -eq 0 -or $this.Spf -eq 0) { throw 'Invalid BIOS parameter block' }
        $this.ClusterSize = $this.Spc * $this.Bps
        $this.FatOff = $this.Res * $this.Bps
        $this.RootOff = ($this.Res + $this.NFats * $this.Spf) * $this.Bps
        $rootSecs = [Math]::Ceiling($this.RootEntries * 32 / $this.Bps)
        $this.DataStart = $this.RootOff + $rootSecs * $this.Bps
        $dataSecs = $total - ($this.Res + $this.NFats * $this.Spf) - $rootSecs
        $dataClusters = [Math]::Floor($dataSecs / $this.Spc)
        if ($dataClusters -lt 1 -or $dataClusters -gt 4084) { throw "Not a FAT12 volume ($dataClusters data clusters)" }
        if ($this.Data.Length -lt $total * $this.Bps) { throw 'Image is shorter than its BPB total sector count' }
        $this.MaxCluster = $dataClusters + 1
    }

    [int] GetFat([int] $c) {
        $o = $this.FatOff + [Math]::Floor($c * 3 / 2)
        $w = [int]$this.Data[$o] -bor ([int]$this.Data[$o + 1] -shl 8)    # [int]: -shl on a [byte] stays a byte
        if ($c -band 1) { return ($w -shr 4) -band 0xFFF }
        return $w -band 0xFFF
    }

    [void] SetFat([int] $c, [int] $v) {
        $v = $v -band 0xFFF
        for ($f = 0; $f -lt $this.NFats; $f++) {
            $o = $this.FatOff + $f * $this.Spf * $this.Bps + [Math]::Floor($c * 3 / 2)
            if ($c -band 1) {
                $this.Data[$o] = ($this.Data[$o] -band 0x0F) -bor (($v -band 0x0F) -shl 4)
                $this.Data[$o + 1] = ($v -shr 4) -band 0xFF
            } else {
                $this.Data[$o] = $v -band 0xFF
                $this.Data[$o + 1] = ($this.Data[$o + 1] -band 0xF0) -bor (($v -shr 8) -band 0x0F)
            }
        }
    }

    [int[]] Chain([int] $start) {
        $out = [System.Collections.Generic.List[int]]::new()
        $c = $start
        while ($c -ge 2 -and $c -le $this.MaxCluster -and -not $out.Contains($c)) {
            $out.Add($c)
            $c = $this.GetFat($c)
        }
        return $out.ToArray()
    }

    [int] ClusterOffset([int] $c) { return $this.DataStart + ($c - 2) * $this.ClusterSize }

    # Lowest free clusters first; freed clusters are reused.
    [int[]] Allocate([int] $n) {
        $out = [System.Collections.Generic.List[int]]::new()
        for ($c = $this.NextFree; $c -le $this.MaxCluster -and $out.Count -lt $n; $c++) {
            if ($this.GetFat($c) -eq 0) { $out.Add($c) }
        }
        if ($out.Count -lt $n) { throw "Image full: need $n clusters, found $($out.Count)" }
        for ($i = 0; $i -lt $n; $i++) {
            $this.SetFat($out[$i], $(if ($i -lt $n - 1) { $out[$i + 1] } else { 0xFFF }))
            [Array]::Clear($this.Data, $this.ClusterOffset($out[$i]), $this.ClusterSize)
        }
        $this.NextFree = $out[$n - 1] + 1
        return $out.ToArray()
    }

    hidden [void] Release([int] $start) {
        foreach ($c in $this.Chain($start)) { $this.SetFat($c, 0); if ($c -lt $this.NextFree) { $this.NextFree = $c } }
    }

    # Absolute offsets of every 32-byte slot of a directory (cluster 0 = fixed-size root).
    [int[]] Slots([int] $dirCluster) {
        $out = [System.Collections.Generic.List[int]]::new()
        if ($dirCluster -eq 0) {
            for ($i = 0; $i -lt $this.RootEntries; $i++) { $out.Add($this.RootOff + $i * 32) }
        } else {
            foreach ($c in $this.Chain($dirCluster)) {
                $base = $this.ClusterOffset($c)
                for ($i = 0; $i -lt $this.ClusterSize; $i += 32) { $out.Add($base + $i) }
            }
        }
        return $out.ToArray()
    }

    static [byte[]] Name83([string] $name) {
        $name = $name.ToUpperInvariant()
        $dot = $name.LastIndexOf('.')
        if ($dot -lt 0) { $base = $name; $ext = '' } else { $base = $name.Substring(0, $dot); $ext = $name.Substring($dot + 1) }
        if ($base.Length -lt 1 -or $base.Length -gt 8 -or $ext.Length -gt 3 -or $base.Contains('.')) {
            throw "Not an 8.3 name: '$name'"
        }
        if (($base + $ext) -cmatch '[^A-Z0-9_$~!#%&''()@^{}`\-]') { throw "Invalid character in 8.3 name: '$name'" }
        if ($base -cmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') { throw "Reserved DOS device name: '$name'" }
        return [System.Text.Encoding]::ASCII.GetBytes($base.PadRight(8) + $ext.PadRight(3))
    }

    # Slot offset of the file or directory named $name in $dirCluster, or -1; volume labels never match.
    [int] FindEntry([int] $dirCluster, [string] $name) {
        $want = [Fat12Image]::Name83($name)
        foreach ($s in $this.Slots($dirCluster)) {
            $first = $this.Data[$s]
            if ($first -eq 0) { break }
            if ($first -eq 0xE5 -or ($this.Data[$s + 11] -band 0x08)) { continue }
            $match = $true
            for ($k = 0; $k -lt 11; $k++) { if ($this.Data[$s + $k] -ne $want[$k]) { $match = $false; break } }
            if ($match) { return $s }
        }
        return -1
    }

    # Slot offset of the entry at DOS path 'A/B/NAME.EXT'; throws if any component is missing.
    hidden [int] Locate([string] $dosPath) {
        $parts = @($dosPath -split '[\\/]' | Where-Object { $_ })
        if ($parts.Count -eq 0) { throw 'Empty DOS path' }
        if ($parts -contains '.' -or $parts -contains '..') { throw "Path must not contain '.' or '..'" }
        $dir = 0
        $slot = -1
        for ($p = 0; $p -lt $parts.Count; $p++) {
            $slot = $this.FindEntry($dir, $parts[$p])
            if ($slot -lt 0) { throw "Not found: $($parts[$p]) (in $dosPath)" }
            if ($p -lt $parts.Count - 1) {
                if (-not ($this.Data[$slot + 11] -band 0x10)) { throw "'$($parts[$p])' is not a directory" }
                $dir = [BitConverter]::ToUInt16($this.Data, $slot + 26)
                if ($dir -lt 2) { throw "Corrupt directory entry: $($parts[$p])" }
            }
        }
        return $slot
    }

    # First free slot; a full subdirectory grows by one cluster, a full root throws.
    hidden [int] FreeSlot([int] $dirCluster) {
        foreach ($s in $this.Slots($dirCluster)) { if ($this.Data[$s] -eq 0 -or $this.Data[$s] -eq 0xE5) { return $s } }
        if ($dirCluster -eq 0) { throw 'Root directory full' }
        $last = $this.Chain($dirCluster)[-1]
        $new = $this.Allocate(1)[0]
        $this.SetFat($last, $new)
        return $this.ClusterOffset($new)
    }

    # FAT timestamps span 1980..2107.
    static [datetime] ClampDate([datetime] $when) {
        if ($when.Year -lt 1980) { return [datetime]::new(1980, 1, 1) }
        if ($when.Year -gt 2107) { return [datetime]::new(2107, 12, 31, 23, 59, 58) }
        return $when
    }

    hidden [void] WriteEntry([int] $slot, [byte[]] $name83, [int] $attr, [int] $cluster, [uint32] $size, [datetime] $when) {
        $when = [Fat12Image]::ClampDate($when)
        [Array]::Clear($this.Data, $slot, 32)
        [Array]::Copy($name83, 0, $this.Data, $slot, 11)
        $this.Data[$slot + 11] = $attr
        $time = ($when.Hour -shl 11) -bor ($when.Minute -shl 5) -bor [Math]::Floor($when.Second / 2)
        $date = (($when.Year - 1980) -shl 9) -bor ($when.Month -shl 5) -bor $when.Day
        [BitConverter]::GetBytes([uint16]$time).CopyTo($this.Data, $slot + 22)
        [BitConverter]::GetBytes([uint16]$date).CopyTo($this.Data, $slot + 24)
        [BitConverter]::GetBytes([uint16]$cluster).CopyTo($this.Data, $slot + 26)
        [BitConverter]::GetBytes($size).CopyTo($this.Data, $slot + 28)
    }

    # Cluster of DOS path 'A/B' (0 = root); missing components are created, dated now.
    [int] MakeDir([string] $path) {
        $cur = 0
        foreach ($part in @($path -split '[\\/]' | Where-Object { $_ })) {
            $slot = $this.FindEntry($cur, $part)
            if ($slot -ge 0) {
                if (-not ($this.Data[$slot + 11] -band 0x10)) { throw "'$part' exists and is not a directory" }
                $cur = [BitConverter]::ToUInt16($this.Data, $slot + 26)
                continue
            }
            $now = Get-Date
            $cl = $this.Allocate(1)[0]
            $base = $this.ClusterOffset($cl)
            $this.WriteEntry($base, [System.Text.Encoding]::ASCII.GetBytes('.          '), 0x10, $cl, 0, $now)
            $this.WriteEntry($base + 32, [System.Text.Encoding]::ASCII.GetBytes('..         '), 0x10, $cur, 0, $now)
            $this.WriteEntry($this.FreeSlot($cur), [Fat12Image]::Name83($part), 0x10, $cl, 0, $now)
            $cur = $cl
        }
        return $cur
    }

    # Copy a host file to DOS path 'DIR/NAME.EXT' (or 'NAME.EXT' for root), replacing any existing file.
    [void] PutFile([string] $hostFile, [string] $dosPath) { $this.PutFile($hostFile, $dosPath, $false) }

    # A read-only, hidden or system target is replaced only with $override, which keeps its attributes.
    [void] PutFile([string] $hostFile, [string] $dosPath, [bool] $override) {
        $item = Get-Item -LiteralPath $hostFile
        if ($item.PSIsContainer) { throw "'$hostFile' is a directory" }
        $parts = @($dosPath -split '[\\/]' | Where-Object { $_ })    # @(): one component would otherwise be a string
        if ($parts.Count -eq 0) { throw 'Empty DOS path' }
        $name = $parts[-1]
        [void][Fat12Image]::Name83($name)
        $dir = if ($parts.Count -gt 1) { $this.MakeDir(($parts[0..($parts.Count - 2)] -join '/')) } else { 0 }
        $attr = 0x20
        $old = $this.FindEntry($dir, $name)
        if ($old -ge 0) {
            $oldAttr = $this.Data[$old + 11]
            if ($oldAttr -band 0x10) { throw "'$dosPath' is a directory" }
            if (($oldAttr -band 0x07) -and -not $override) {
                throw ("'{0}' is read-only, hidden or system (attr 0x{1:X2}); use -Force to replace it" -f $dosPath, $oldAttr)
            }
            $attr = $oldAttr
            $oc = [BitConverter]::ToUInt16($this.Data, $old + 26)
            if ($oc -ge 2) { $this.Release($oc) }
            $this.Data[$old] = 0xE5
        }
        $payload = [System.IO.File]::ReadAllBytes($item.FullName)
        $first = 0
        if ($payload.Length -gt 0) {
            $clusters = $this.Allocate([Math]::Ceiling($payload.Length / $this.ClusterSize))
            $first = $clusters[0]
            for ($i = 0; $i -lt $clusters.Count; $i++) {
                $n = [Math]::Min($this.ClusterSize, $payload.Length - $i * $this.ClusterSize)
                [Array]::Copy($payload, $i * $this.ClusterSize, $this.Data, $this.ClusterOffset($clusters[$i]), $n)
            }
        }
        $this.WriteEntry($this.FreeSlot($dir), [Fat12Image]::Name83($name), $attr, $first, [uint32]$payload.Length, $item.LastWriteTime)
    }

    # Contents of the file at DOS path 'DIR/NAME.EXT'.
    [byte[]] GetFile([string] $dosPath) {
        $slot = $this.Locate($dosPath)
        if ($this.Data[$slot + 11] -band 0x10) { throw "'$dosPath' is a directory" }
        $size64 = [long][BitConverter]::ToUInt32($this.Data, $slot + 28)
        if ($size64 -gt $this.Data.Length) { throw "Entry of '$dosPath' claims $size64 bytes, more than the image holds" }
        $size = [int]$size64
        $out = New-Object byte[] $size
        if ($size -eq 0) { return $out }
        $clusters = $this.Chain([BitConverter]::ToUInt16($this.Data, $slot + 26))
        if ($clusters.Count * $this.ClusterSize -lt $size) { throw "Chain of '$dosPath' holds fewer bytes than its entry size $size" }
        for ($i = 0; $i -lt $clusters.Count; $i++) {
            $n = [Math]::Min($this.ClusterSize, $size - $i * $this.ClusterSize)
            if ($n -le 0) { break }
            [Array]::Copy($this.Data, $this.ClusterOffset($clusters[$i]), $out, $i * $this.ClusterSize, $n)
        }
        return $out
    }

    # Delete a file or an empty directory; returns the number of clusters freed.
    # A read-only, hidden or system entry is removed only with $override.
    [int] Remove([string] $dosPath, [bool] $override) {
        $slot = $this.Locate($dosPath)
        $attr = $this.Data[$slot + 11]
        if (($attr -band 0x07) -and -not $override) {
            throw ("'{0}' is read-only, hidden or system (attr 0x{1:X2}); use -Force to delete it" -f $dosPath, $attr)
        }
        $start = [BitConverter]::ToUInt16($this.Data, $slot + 26)
        if ($attr -band 0x10) {
            if ($start -lt 2) { throw "Corrupt directory entry: $dosPath" }
            foreach ($s in $this.Slots($start)) {
                $first = $this.Data[$s]
                if ($first -eq 0) { break }
                if ($first -eq 0xE5 -or $first -eq 0x2E) { continue }
                throw "Directory '$dosPath' is not empty"
            }
        }
        $freed = 0
        if ($start -ge 2) {
            $used = $this.Chain($start)
            foreach ($c in $used) { [Array]::Clear($this.Data, $this.ClusterOffset($c), $this.ClusterSize) }
            $this.Release($start)
            $freed = $used.Count
        }
        $this.Data[$slot] = 0xE5
        return $freed
    }

    [void] Save() { [System.IO.File]::WriteAllBytes($this.Path, $this.Data) }
}
