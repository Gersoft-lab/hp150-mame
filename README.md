# HP 150 for MAME — user guide

The HP 150 ("Touchscreen", Hewlett-Packard, 1983) is an Intel 8088 desktop with HP's own firmware, its own OEM
MS-DOS and an HP-IB disc bus. It is **not** an IBM PC compatible. This guide covers the MAME driver `hp150`.

The `hp150` driver is merged into MAME
([pull request #16499](https://github.com/mamedev/mame/pull/16499)) and will ship in the next official release. Until
then, build MAME from `master`, download MAME's own Windows build of the merge commit from
[GitHub Actions](https://github.com/mamedev/mame/actions/runs/48342937066) (artifact `mame-windows-gcc-x64-…`; a
GitHub account is required), or use a ready-to-run package (see *Quick start*).

Questions already asked by users are answered in the [FAQ](FAQ.md).

## Quick start

The easiest way to try the HP 150 is a ready-to-run package from archive.org:
**https://archive.org/details/hp150-emulator-complete**

- **Complete packages** (Windows XP to 11, or Linux): the emulator, the firmware and four hard disc images with MS-DOS
  3.20, two of them with Windows 1.03. Unpack, then double-click `run.cmd`, or start `./run.sh` on Linux.
- **Terminal packages** (Windows or Linux): the HP 150 as a terminal, without any disc, with Port 1 connected over TCP to
  a host of your choice.

"Accepted" packages use the driver as merged into MAME. "Beta" ones add cursor, keyboard and touchscreen fixes that are
[submitted](https://github.com/mamedev/mame/pull/17173) but not yet accepted. These are unofficial builds, not made or
supported by the MAME team.

The rest of this guide is for running the HP 150 in your own copy of MAME.

## ROMs

The `hp150` ROM set:

| BIOS | Files | Size |
|---|---|---|
| `revd` (default) | `1818-3324.u64`, `1818-3437.u63`, `1818-3436.u62`, `1818-3435.u61`, `1818-3325.u65` | 5 × 32K |
| `150ii` | `1818-3952.u64`, `1818-3953.u63`, `1818-3954.u62`, `1818-3955.u61`, `1818-3951.u65` | 5 × 32K |
| both | `1818-3328.u513` (character generator) | 16K |
| both | `hp150_nvram.bin` (default configuration memory) | 256 bytes |

Put the ROM files in `roms/hp150/` (or `roms/hp150.zip`). The 8041A keyboard/touchscreen controller (`8041a.u510`)
has not been dumped; MAME lists it as missing and simulates it.

`revd` is the HP 150's own firmware. `150ii` is a later HP 150 II firmware set, which also boots on the emulated
HP 150; it is optional. The Rev. D chips and the character generator match the public dump `HP-150_2419` on bitsavers
(`pdf/hp/hp150/firmware/`). The HP 150 II set is the one published by the HP Computer Museum.

`hp150_nvram.bin` is in this repository, [`roms/hp150_nvram.bin`](roms/hp150_nvram.bin): the configuration memory
of a physical HP 150 after a factory reset (batteries removed), the default values saved from the configuration
screens, and one boot. It holds settings only, no HP code.

## Disc drives

The machine has no internal drive: everything is on the HP-IB bus. The slots `-ieee0` to `-ieee7` are **empty by
default** (the base model shipped without a drive), so add at least one drive.

| Option | Drive | Media |
|---|---|---|
| `hp9133xv` | HP 9133XV: 14.5M Winchester + 3.5" floppy | `-hard disk.chd`, `-flop disk.td0` |
| `hp9133v` | 4.8M Winchester + floppy | `-hard disk.chd`, `-flop disk.td0` |
| `hp9133v004` | 4.6M Winchester as four volumes + floppy | `-hard disk.chd`, `-flop disk.td0` |
| `hp9133xv010` | 10M Winchester (option 010) + floppy | `-hard disk.chd`, `-flop disk.td0` |
| `hp9134xv` | 14.5M Winchester, no floppy | `-hard disk.chd` |
| `hp9133` | HP9133 Floppy/Fixed disk drive (MAME's existing device) | `-hard disk.chd`, `-flop disk.td0` |
| `hp9122c` | HP9122C dual floppy drive (MAME's existing device) | `-flop1 disk.td0`, `-flop2 disk.td0` |
| `hp9895` | HP9895 floppy drive (MAME's existing device) | `-flop1 disk.td0`, `-flop2 disk.td0` |
| `remote488` | IEEE-488 remotizer (MAME's existing device) | `-bitb <target>` |

Hard disc images: `.chd`. Floppy images: `.td0`, `.mfm`, `.imd`, `.mfi` and the other formats MAME's floppy drives
accept.

The 9133XV comes with its Winchester at HP-IB address 0 and its floppy drive at 2, so the HP 150 boots from the hard
disc. To boot from a floppy, open MAME's menu (**Scroll Lock**, then **Tab**; see *Keyboard*) → **Machine Configuration** and set **HPIB address** to 0 under
*HP9133XV disc drive (floppy board)* and to 2 under *HP9133XV disc drive (Winchester board)*.

A raw 9133XV hard disc image (`.hpi` from HPDrive/HPDir, 14,570,496 bytes) is converted with:

```
chdman createhd -i disc.hpi -o disc.chd -chs 306,6,31 -ss 256 -c none
```

A blank hard disc image for the 9133 family is made with `chdman`:

```
chdman createhd -o blank.chd -chs 306,6,31 -ss 256 -c none     (hp9133xv, hp9134xv)
chdman createhd -o blank.chd -chs 306,2,31 -ss 256 -c none     (hp9133v)
chdman createhd -o blank.chd -chs 306,2,30 -ss 256 -c none     (hp9133v004)
chdman createhd -o blank.chd -chs 306,4,31 -ss 256 -c none     (hp9133xv010)
```

Then format it from MS-DOS on the emulated machine (`FORMAT`), booted from a floppy.

## Command lines

```
mame hp150 -ieee0 hp9133xv -hard disk.chd
mame hp150 -ieee0 hp9133xv -hard disk.chd -flop disk.td0
mame hp150 -ieee0 hp9133xv -flop sysmasta
```

A floppy image file is given by its path, with its extension: `-flop disk.td0` (or `.imd`, `.mfm`…).

`sysmasta` is not a file name but the short name of an entry in MAME's `hp150_flop` software list: the HP 150 System
Master Disc (A.01.04, MS-DOS 2.01). MAME loads `sysmasta.td0` from `roms/hp150_flop/sysmasta/` (or `sysmasta.zip`).
It boots to the P.A.M. menu once the floppy board is set to HP-IB address 0 (see above).

| Option | Effect |
|---|---|
| `-bios revd` / `-bios 150ii` | firmware set (default `revd`) |
| `-ram 256k` / `384k` / `512k` / `640k` | RAM (default `256k`) |
| `-lightgun` | the host mouse becomes the finger on the touchscreen. On Windows, add `-lightgunprovider win32`. MAME keeps the pointer in its window; Alt+Tab releases it |
| `-tpm 2674a` | fits the integral thermal printer; printed bytes go to a `-prin` file |
| `-port1 <device>` | Port 1, the datacomm serial port (RS-232/422). Empty by default. Example: `-port1 null_modem -bitb port1.bin` writes what the HP 150 sends on Port 1 to a file |
| `-port2 <device>` | Port 2, the serial port for peripherals (RS-232). Empty by default. Example: `-port2 microsoft_mouse`, the serial mouse used by HP's Windows |

Both ports take any device from MAME's standard RS-232 list (`mame hp150 -listslots`), plus `microsoft_mouse`.

Capturing the serial output of Port 1 to a file:

```
mame hp150 -ieee0 hp9133xv -hard disk.chd -flop disk.td0 -port1 null_modem -bitb port1.bin
```

Everything the HP 150 sends on Port 1 is written to `port1.bin`. The null modem runs at 9600 baud by default: set
**Scroll Lock, Tab → Machine Configuration → TX Baud / RX Baud** to the speed configured for Port 1 on the HP 150.

## Keyboard

The keyboard is **positional**: a key on your PC sends the HP 150 key at the same place, and the HP 150 firmware
picks the character from the country set in its configuration. Use MAME's own menu (**Scroll Lock, Tab → Input**) to see or
change any assignment.

**Keyboard language.** The default configuration memory is set to US. The [`nvram/`](nvram/) folder holds the
configuration memory of a real HP 150 set to each of the other 15 keyboard languages (factory defaults, only the
language changed; settings only, no HP code):

| File | Language | File | Language |
|---|---|---|---|
| `hp150_nvram_se.bin` | Swedish | `hp150_nvram_es-419.bin` | Spanish (Latin America) |
| `hp150_nvram_fi.bin` | Finnish | `hp150_nvram_nl.bin` | Dutch |
| `hp150_nvram_dk.bin` | Danish | `hp150_nvram_de-ch.bin` | Swiss German |
| `hp150_nvram_no.bin` | Norwegian | `hp150_nvram_fr-ch.bin` | Swiss French |
| `hp150_nvram_de.bin` | German | `hp150_nvram_fr-ca.bin` | Canadian French |
| `hp150_nvram_uk.bin` | United Kingdom | `hp150_nvram_fr.bin` | French |
| `hp150_nvram_es.bin` | Spanish (Europe) | `hp150_nvram_it.bin` | Italian |
| | | `hp150_nvram_nl-be.bin` | Flemish |

Copy the one you want, renamed `nvram`, to `nvram\hp150\` in your MAME folder (create the folders), before starting
the machine; if that file already exists, replace it. MAME saves the configuration memory there on exit, so the
choice stays. Set your PC to the same keyboard layout. The language can also be changed on the machine itself, in
its configuration screens.

Keys with no PC counterpart:

| HP 150 key | PC key |
|---|---|
| Clear line / Clear display | F9 / F10 |
| Menu | F11 |
| User/System | F12 |
| Stop | Num Lock |
| Reset/Break | Pause |
| Extend (left / right) | Left Alt / AltGr |
| Prev / Next | Page Up / Page Down |
| Select | End |
| Insert line / Delete line | Home / Right Ctrl |
| Insert char / Delete char | Insert / Delete |
| Print | Print Screen |
| Keypad Send / Keypad `,` | keypad `=` / keypad `,` (if your keyboard has neither, reassign them in Scroll Lock, Tab → Input) |

The "beta" ready-to-run packages already use the keyboard assignments submitted to MAME: Print/Enter is on Right Ctrl, and
Insert line and Delete line have no PC key until you assign one.

**Esc** is sent to the HP 150; it does not quit MAME. Quit with MAME's UI or by closing the window.

**Scroll Lock** gives the keyboard to MAME's own controls and back. Once the HP 150 is running, the keyboard goes to
the HP 150: press Scroll Lock before **Tab** to open MAME's menu. While MAME has the keyboard, F1-F12 also trigger MAME
functions (F3 = reset, F12 = snapshot) as well as the HP 150 keys; press Scroll Lock again to return.

**Restarting the machine.** The simplest way is MAME's **F3**: Scroll Lock, F3, Scroll Lock. On the HP 150 itself,
**Shift + Reset/Break** is a soft reset and **Ctrl + Shift + Reset/Break** restarts the machine. On Windows, holding Ctrl
turns Pause into another key (Break), so Ctrl + Shift + Pause never reaches the HP 150. To use it, add Ctrl + Pause to
Reset/Break: Scroll Lock, Tab → Input Settings → Input Assignments (this system), highlight **Reset/Break**, press **→** so that the
prompt offers to append (**or**), press Enter, press **Ctrl + Pause**, and wait one second.

## Configuration and first boot

The configuration memory defaults to the values of HP's configuration screens, with **Op Sys Dev = HP-IB 0**.
With nothing at that address the firmware reports `Load Op Sys failed, Op Sys device not found`; with a drive
there but no media, `Load Op Sys fail`. Change `Op Sys Dev` in the machine's own configuration screens.

## Known limitations

- **Save states are partial.** A state saved at rest or during a hard disc transfer restores; one saved during a
  floppy transfer may not.
- The keyboard and touchscreen controller is simulated (no dump of the 8041A).

## License

This guide and the files in this repository are provided under the [MIT License](LICENSE), "as is", without warranty
of any kind. MAME and the HP ROMs are not part of this repository and keep their own terms.
