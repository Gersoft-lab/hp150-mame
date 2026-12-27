# HP 150 for MAME — frequently asked questions

Questions asked by users of the [guide](README.md) and of the
[ready-to-run packages](https://archive.org/details/hp150-emulator-complete).

## Running the emulator

**Is the HP 150 in official MAME?**
The `hp150` driver is merged into MAME's source and ships in the next official release. Until then, the easiest way is a
ready-to-run package from [archive.org](https://archive.org/details/hp150-emulator-complete), for Windows or Linux, with
the emulator, the firmware and four hard disc images. You can also build MAME from `master`, or download MAME's own CI
build (see the [guide](README.md)).

**How do I open MAME's menu while the HP 150 is running?**
Press **Scroll Lock**, then **Tab**. Once the HP 150 is running, the keyboard goes to the HP 150, so Tab alone is
sent to the machine. Press Scroll Lock again to give the keyboard back to the HP 150.

**MAME's menu needs the Scroll Lock key, but my laptop has none. What do I press?**
Scroll Lock is then an Fn combination that depends on the brand (Fn+K on a ThinkPad, for example): see your computer's
manual.

**How do I restart the emulated HP 150?**
Scroll Lock, F3, Scroll Lock (MAME's reset). See *Restarting the machine* in the guide for the HP 150's own keys.

**Can I change the size of the emulator's window?**
Yes, drag its edges or corners. On a slow PC, add `-resolution 768x576` after `-window` for a smaller window; it can
then no longer be enlarged.

**I started the emulator with `run_touch` and the mouse pointer cannot leave its window. How do I quit?**
Press Alt+Tab to release the pointer, then close the window.

## Keyboard

**My PC keyboard is not a US one. How do I get the right characters on the HP 150?**
The keyboard is positional: the HP 150 firmware picks the character from the language set in its configuration. The
[`nvram/`](nvram/) folder holds the configuration memory of a real HP 150 set to each of 15 languages; install the one
that matches your keyboard as described in the guide (*Keyboard language*). In a ready-to-run package, the folder to put
it in is `nv\hp150\` instead of `nvram\hp150\`. The HP 150 layouts do not always match today's PC layouts: with the
German file, for example, `@` is AltGr + 2.

**My laptop has no Pause/Break key. How do I send the HP 150's Reset/Break?**
Reassign it: Scroll Lock, Tab, Input Settings, Input Assignments (this system), then pick another key for
**Reset/Break**. Any HP 150 key can be reassigned the same way.

## Serial ports and terminal mode

**How do I connect the emulated HP 150's serial ports to something?**
Both ports are emulated, but nothing is plugged into them by default, as on the real machine. Attach a device on the
command line with `-port1 <device>` (datacomm) or `-port2 <device>` (peripherals); `mame hp150 -listslots` lists the
devices. To connect Port 1 to a program on your PC over TCP:

```
mame hp150 -ieee0 hp9133xv -hard disk.chd -port1 null_modem -bitb socket.127.0.0.1:1234
```

1234 is an example: use any free TCP port. MAME connects as a client, so start the program listening on that port
first. Set the null modem's speed to match the HP 150 (Scroll Lock, Tab, Machine Configuration, TX Baud / RX Baud); the
HP 150 factory setting for Port 1 is 2400 baud. This was tested in terminal mode in both directions, including the
HP 150's ENQ/ACK handshake. A file name instead of `socket.…` writes what the HP 150 sends to that file.

To use the HP 150 only as a terminal, take a terminal package from
[archive.org](https://archive.org/details/hp150-emulator-complete): it asks for the host and is already set up.

**The emulated HP 150 is in terminal mode, without a connection, and nothing I type appears on its screen. Why?**
The HP 150 sends what you type to Port 1, and nothing comes back without a host that echoes it. To type on the screen,
press F4 to turn REMOTE MODE off (the asterisk on the key label goes out). Press F4 again to turn it back on.

## Disc images

**How do I copy files between my PC and an HP 150 hard disc image?**
Use the [`hp150_disk`](hp150_disk/) tool, which works directly on a 9133 CHD image:

```
.\hp150_disk.ps1 -Image disk.chd -List
.\hp150_disk.ps1 -Image disk.chd -Put C:\src\LOTUS.EXE -To LOTUS/LOTUS.EXE
.\hp150_disk.ps1 -Image disk.chd -Get COMMAND.COM -OutFile COMMAND.COM
```

It lists, adds, extracts and deletes files, keeps a backup of the image and checks the file system before and after
every change. It needs `chdman` (see *Where do I get the `chdman` tool?*). Details and limits are in its
[README](hp150_disk/README.md). Work on a copy of your image.

**Can I edit an HP 150 hard disc image with standard tools instead of `hp150_disk`?**
Yes, with mtools. On Windows, download `mtools-4.0.49-1-x86_64-windows.exe.zst` from the
[unpins/mtools releases](https://github.com/unpins/mtools/releases), extract it with 7-Zip and rename the extracted
file to `mtools.exe`, for example in `C:\mtools\`. Then, in a command prompt opened in the folder of your image,
convert the CHD to a raw image, work on it, and convert it back:

```
chdman extracthd -i disk.chd -o disk.img
set MTOOLS_SKIP_CHECK=1
C:\mtools\mtools.exe -c mdir -i disk.img ::
C:\mtools\mtools.exe -c mcopy -i disk.img LOTUS.EXE ::LOTUS/LOTUS.EXE
C:\mtools\mtools.exe -c mcopy -i disk.img ::AUTOEXEC.BAT AUTOEXEC.BAT
C:\mtools\mtools.exe -c mmd -i disk.img ::NEWDIR
C:\mtools\mtools.exe -c mdel -i disk.img ::OLD.TXT
C:\mtools\mtools.exe -c mdeltree -i disk.img ::OLDDIR
chdman createhd -i disk.img -o disk_new.chd -chs 306,6,31 -ss 256 -c none
```

`MTOOLS_SKIP_CHECK=1` is needed because the HP 150 FORMAT writes a FAT that mtools otherwise rejects. Give PC files
relative paths: mtools reads `D:\...` as a DOS drive. Keep the name `mtools.exe`: the `-c` form only works under that
name. The `-chs` values are those of the 9133XV.

**Can I use MAME's imgtool to edit an HP 150 hard disc image?**
Probably not: its `pc_chd` module expects a PC hard disc (512-byte sectors, partition table), while a 9133 image has
256-byte sectors and the MS-DOS boot sector in sector 0, with no partition table.

**Where do I get the `chdman` tool?**
It ships with MAME: `chdman.exe` is next to `mame.exe` in the official Windows package from
[mamedev.org](https://www.mamedev.org/release.html). On Ubuntu, install the `mame-tools` package. It is not in the
ready-to-run packages.

**Can the emulated HP 150 use TD0 (TeleDisk) floppy images?**
Yes, MAME reads them directly: add `-flop disk.td0` to the command line. MAME cannot write TD0, though: the HP 150 can
write to such a floppy, but the changes are not saved to the file. To keep changes, use a `.mfi` image.

**How do I make a blank floppy image for the emulated HP 150?**
In MAME's menu (Scroll Lock, then Tab), open **Media Control**, select the floppy drive (`floppydisk`), choose
**[create]**, go to the folder where you want the file, give it a name ending in `.mfi`, choose **Create**, then
**MAME floppy image**. On the HP 150, the floppy drive of a factory-set 9133XV is at HP-IB address 2 and has no drive
letter: give it one in DEVCONFG (for example B: = HP-IB 2, Drive 0, Save Config), then `FORMAT B:`. With MS-DOS 2.01,
FORMAT is a full-screen program: choose the drive, then press Select (End on the PC keyboard). MAME writes the image
when you unmount it or quit. Use `.mfi`: MAME cannot save an HP 150 formatted disc as `.imd` (track 0 mixes two sector
sizes).

**How do I start the emulated HP 150 from a floppy instead of the hard disc?**
The HP 150 boots from the drive at HP-IB address 0, which on a factory-set 9133XV is the Winchester. Swap the two
addresses: either in MAME's menu, as described in the guide (*Disc drives*), or in `cfg\hp150.cfg`, inside
`<system name="hp150"><input>` … `</input></system>`:

```
<port tag=":ieee0:hp9133xv:fdd:fdd:ADDRESS" type="CONFIG" mask="7" defvalue="2" value="0" />
<port tag=":ieee0:hp9133xv:hdd:hdd:ADDRESS" type="CONFIG" mask="7" defvalue="0" value="2" />
```

Then attach the floppy with `-flop disk.mfi` (or `.td0`).

**How do I connect more than one disc drive to the emulated HP 150?**
Each 9133XV answers at two HP-IB addresses, 0 (Winchester) and 2 (floppy), so a second one collides with the first
and the HP 150 reports `Load Op Sys failed, Op Sys device not found`. Move each additional drive to free addresses,
but not 1: the factory configuration puts the printer there. With several drives the media options are
numbered (`-hard1`, `-hard2`, `-flop1`, `-flop2`…). Two 9133XV:

```
mame hp150 -ieee0 hp9133xv -ieee1 hp9133xv -hard1 150Loaded.chd -hard2 disk_15MB.chd -ram 640k
```

and in `cfg\hp150.cfg`, inside `<system name="hp150"><input>` … `</input></system>`:

```
<port tag=":ieee1:hp9133xv:hdd:hdd:ADDRESS" type="CONFIG" mask="7" defvalue="0" value="3" />
<port tag=":ieee1:hp9133xv:fdd:fdd:ADDRESS" type="CONFIG" mask="7" defvalue="2" value="4" />
```

The `hp9134xv` is the same Winchester without the floppy board, at a single address. Three drives, one floppy:

```
mame hp150 -ieee0 hp9133xv -ieee1 hp9134xv -ieee2 hp9134xv -hard1 150Loaded.chd -hard2 disk2.chd -hard3 disk3.chd -ram 640k
```

```
<port tag=":ieee1:hp9134xv:hdd:hdd:ADDRESS" type="CONFIG" mask="7" defvalue="0" value="3" />
<port tag=":ieee2:hp9134xv:hdd:hdd:ADDRESS" type="CONFIG" mask="7" defvalue="0" value="4" />
```

In a ready-to-run package, type `.\hp150.exe hp150 -rompath roms` (Windows) or `./hp150 hp150 -rompath roms` (Linux)
instead of `mame hp150`.

Then give each disc a letter in DEVCONFG (Disc Drives table): B: = HP-IB 3, drive 0; C: = HP-IB 4, drive 0; Save
Config. The 9133XV floppy drive (HP-IB 2) has no letter in the factory configuration either: give it one the same way.

**How do I copy a whole HP 150 hard disc to a new one and keep its P.A.M. menu?**
Attach both drives (see *How do I connect more than one disc drive to the emulated HP 150?*) and run `FORMAT B: /S`. Then
copy everything from A: to B: with [Gersoft Commander](https://github.com/Gersoft-lab/gersoft-utilities): mark all files
and directories, press F5, and answer `y` when it asks to overwrite the files that FORMAT put there.

`XCOPY A:\*.* B:\ /S /E` works too, but the P.A.M. menu of the new disc is then empty: P.A.M. keeps its list of
applications in a hidden file, `PAM2.VOL`, and XCOPY does not copy hidden files. FORMAT puts a read-only `PAM.BAT` on the
new disc, so run `ATTRIB -R B:*.*` before copying the old one over the new one.

**How do I hide or unhide a file or directory on an HP 150 disc?**
[Gersoft Commander](https://github.com/Gersoft-lab/gersoft-utilities) can do it: start it (`GC`), select the file or
directory, press F9, then Files, File attributes, and set or clear Hidden.
