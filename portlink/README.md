# portlink

portlink (`portlink.exe` on Windows) connects a serial port emulated by [MAME](https://www.mamedev.org) to a Telnet
host or to a serial port of your PC. It was written for the terminal mode of the emulated HP 150.

MAME can connect an emulated serial port to a TCP host, but it does not speak Telnet: the Telnet commands of the host
then reach the screen as stray characters, and the host may never send the echo. portlink sits between the two, answers
these commands and removes them.

## Usage

Start portlink first, then MAME. On Windows, in two command windows:

```
.\portlink.exe -p 5000 myhost.example.org
```

```
.\mame.exe hp150 -port1 null_modem -bitb socket.127.0.0.1:5000
```

On Linux, use `./portlink` and `./mame` with the same options.

The null modem runs at 9600 baud by default: set **Scroll Lock, Tab → Machine Configuration → TX Baud / RX Baud** to the
speed configured for Port 1 on the HP 150 (factory setting: 2400).

| Target | Connects to |
|---|---|
| `myhost.example.org` | a Telnet host, port 23 |
| `myhost.example.org:2323` | a Telnet host on another port |
| `tcp:myhost.example.org:4000` | a host that does not use Telnet; nothing is changed or removed |
| `COM3` or `COM3:9600` | a serial port, 2400 baud if not given (Linux: `/dev/ttyUSB0:9600`) |

| Option | Effect |
|---|---|
| `-p port` | listen on this port; without it, portlink takes a free port and prints its number |
| `-r file` | write the port number to this file once ready, or `error`; for scripts |
| `-w seconds` | stop if MAME has not connected after this time (default 60) |
| `-t name` | terminal type given to the Telnet host (default `HP2623A`) |
| `-l file` | write a trace of the data exchanged with the host, including any password sent to it |

portlink only accepts connections from the same PC. It ends when the host closes the connection, or shortly after MAME
is closed.

## Building

One C file, `portlink.c`, and no library to install. `make_portlink.sh` builds `portlink` for Linux and `portlink.exe`
for Windows, 32-bit and 64-bit, on Linux with gcc and MinGW-w64.

## Limits

- Telnet is not encrypted: passwords travel in clear text.
- Serial ports are opened with 8 data bits, no parity. Break and the modem signals are not passed on.
- After a hard reset of the emulated machine, MAME does not reconnect: close MAME, then start portlink and MAME again.
- Not tested yet with a real serial port.

## License

BSD-3-Clause, see [LICENSE](LICENSE).
