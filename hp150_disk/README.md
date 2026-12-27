# HP 150 hard-disk image tools

> **Use at your own risk.** These scripts modify disk images. Always work on a copy and keep a backup of your original image. The software is provided "as is", without warranty of any kind; the author accepts no liability for lost or damaged data. See [LICENSE](LICENSE).

Add, extract, list and delete files in a hard-disk image of the HP 9133XV family
(HP 150, MS-DOS, FAT12, 256-byte sectors), without MAME or a real machine.

## Requirements

- Windows PowerShell 5.1 or PowerShell 7
- `chdman` from MAME (only for `.chd` images). It ships with MAME: `chdman.exe` is in the official Windows package
  from [mamedev.org](https://www.mamedev.org/release.html), next to `mame.exe`; on Linux it is usually in the
  `mame-tools` package

## Usage

Directly on a CHD (`chdman.exe` is looked up with `-Chdman`, then next to the
scripts, then in `PATH`; the CHD geometry is read and reused when rewriting).
`-Chdman` is refused with a raw image. `Get-Help .\hp150_disk.ps1 -Full` lists
all parameters.

```
.\hp150_disk.ps1 -Image disk.chd -List
.\hp150_disk.ps1 -Image disk.chd -Put C:\src\NC.EXE -To NC/NC.EXE
.\hp150_disk.ps1 -Image disk.chd -Get NC/NC.EXE -OutFile NC.EXE
.\hp150_disk.ps1 -Image disk.chd -Delete NC/NC.EXE
```

On a raw image, with `chdman` run by hand:

```
chdman extracthd -i disk.chd -o disk.bin
.\hp150_disk.ps1 -Image disk.bin -Put C:\src\NC.EXE -To NC/NC.EXE
chdman createhd -i disk.bin -o disk_new.chd -chs 306,6,31 -ss 256 -c none
```

`-Put` creates missing directories (dated now) and replaces an existing file.
`-To` defaults to the source file name in the root directory. A read-only,
hidden or system file (IO.SYS, MSDOS.SYS...) is replaced by `-Put`, or removed
by `-Delete`, only with `-Force`; `-Put -Force` keeps the attributes of the
entry it replaces.

`-List` and `-Get` never write next to the image, so a CHD in a read-only
folder works; a CHD is unpacked to a unique file in the temporary folder, which
is removed afterwards. A raw image is read in place.

Before a write, `<image>.bak` is created if absent. The image is verified
before and after the change; on any problem nothing is replaced.

`fat12_verify.ps1 -ImagePath disk.bin` prints one `md5  size  path` line per
file and exits with the number of problems found.

## Limits

- FAT12 only, 256 bytes per sector
- 8.3 names; no long file names; reserved DOS device names (CON, PRN, AUX,
  NUL, COM1-9, LPT1-9) are refused
- Single-volume images only. Tested with hp9133xv images (306x6x31); the same
  layout is expected for hp9134xv (306x6x31), hp9133xv010 (306x4x31) and
  hp9133v (306x2x31). Not supported: hp9133v004 (4 volumes)
- A rewritten CHD is uncompressed and keeps only the geometry of the original CHD
- Work on a copy of the image
