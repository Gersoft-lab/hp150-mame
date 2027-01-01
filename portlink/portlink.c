// license:BSD-3-Clause
// copyright-holders:Pascal Gervaix
/*
    portlink - connects a serial port emulated by MAME to a Telnet host or a serial port

    MAME's bitbanger device opens a plain TCP socket.  This program accepts that socket on the
    loopback interface, and speaks Telnet or drives a serial port on the other side.
    Start it first, then MAME with "-bitb socket.127.0.0.1:<port>".  It ends when the host closes the
    connection, or shortly after MAME is closed.

    portlink [options] target
      target    host[:port]          Telnet, port 23 by default
                tcp:host:port        plain TCP
                COM3[:speed]         serial port, 2400 baud by default (/dev/ttyUSB0[:speed] on Linux)
      -p port   listen on this port (default: any free port)
      -r file   once ready, write the port number to this file; "error" if something failed
      -w secs   end if MAME has not connected after this time (default: 60)
      -t name   Telnet terminal type (default: HP2623A)
      -l file   write a trace of the data exchanged with the host, including any password sent to it
*/

#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0501
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
typedef SOCKET socket_t;
#define close_socket closesocket
#else
#include <arpa/inet.h>
#include <asm/termbits.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>
typedef int socket_t;
#define INVALID_SOCKET (-1)
#define close_socket close
#endif

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { TARGET_TELNET, TARGET_TCP, TARGET_SERIAL };

struct target
{
	int kind;
	char name[256];     // host name or serial device
	unsigned number;    // TCP port or serial speed
};

struct buffer
{
	unsigned char data[4096];
	size_t len;
};

static FILE *trace_file;
static const char *report_name;


// the file appears complete, so that a script can wait for it
static void report(unsigned port)
{
	char name[1024];
	FILE *file;

	if (!report_name)
		return;
	snprintf(name, sizeof(name), "%s.new", report_name);
	file = fopen(name, "w");
	if (!file)
		return;
	if (port)
		fprintf(file, "%u\n", port);
	else
		fputs("error\n", file);
	fclose(file);
	remove(report_name);    // on Windows, rename does not replace a file
	rename(name, report_name);
}

static void die(const char *format, ...)
{
	va_list args;
	va_start(args, format);
	fputs("portlink: ", stderr);
	vfprintf(stderr, format, args);
	fputc('\n', stderr);
	va_end(args);
	report(0);
	exit(1);
}

static void say(const char *format, ...)
{
	va_list args;
	va_start(args, format);
	fputs("portlink: ", stdout);
	vprintf(format, args);
	putchar('\n');
	fflush(stdout);
	va_end(args);
}

// for intervals only: the value wraps around
static unsigned milliseconds(void)
{
#ifdef _WIN32
	return GetTickCount();
#else
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	return (unsigned)now.tv_sec * 1000 + (unsigned)(now.tv_nsec / 1000000);
#endif
}

static void trace(const char *direction, const unsigned char *data, size_t len)
{
	if (!trace_file)
		return;
	for (size_t pos = 0; pos < len; pos += 16)
	{
		const size_t count = (len - pos < 16) ? len - pos : 16;
		const time_t now = time(NULL);
		char stamp[16];
		strftime(stamp, sizeof(stamp), "%H:%M:%S", localtime(&now));
		fprintf(trace_file, "%s %s ", stamp, direction);
		for (size_t i = 0; i < 16; i++)
		{
			if (i < count)
				fprintf(trace_file, " %02X", data[pos + i]);
			else
				fputs("   ", trace_file);
		}
		fputs("  ", trace_file);
		for (size_t i = 0; i < count; i++)
			fputc((data[pos + i] >= 0x20 && data[pos + i] < 0x7f) ? data[pos + i] : '.', trace_file);
		fputc('\n', trace_file);
	}
	fflush(trace_file);
}

static void put(struct buffer *b, unsigned char byte)
{
	if (b->len < sizeof(b->data))
		b->data[b->len++] = byte;
}

static size_t room(const struct buffer *b)
{
	return sizeof(b->data) - b->len;
}

static void consume(struct buffer *b, size_t count)
{
	b->len -= count;
	memmove(b->data, b->data + count, b->len);
}


/***************************************************************************
    TELNET (RFC 854, 855; options: 856 binary, 857 echo, 858 suppress go ahead,
    1091 terminal type, 1073 window size)
***************************************************************************/

enum { SE = 240, SB = 250, WILL = 251, WONT = 252, DO = 253, DONT = 254, IAC = 255 };
enum { OPT_BINARY = 0, OPT_ECHO = 1, OPT_SGA = 3, OPT_TTYPE = 24, OPT_NAWS = 31 };
enum { TTYPE_IS = 0, TTYPE_SEND = 1 };
enum { CR_DELAY = 50 };             // ms to wait for the LF of a CR LF

struct telnet
{
	enum { ST_DATA, ST_IAC, ST_OPTION, ST_SB, ST_SB_IAC } state;
	unsigned char verb;
	unsigned char us[256], them[256];   // options in effect
	unsigned char asked[256];           // DO sent, answer pending
	int active;                         // the host has sent at least one Telnet command
	int after_cr;
	int cr_sent;                        // CR sent, LF or NUL to follow
	unsigned cr_time;
	unsigned char sb[64];
	size_t sb_len;
	const char *terminal;
};

static void send_option(struct buffer *host, unsigned char verb, unsigned char option)
{
	put(host, IAC);
	put(host, verb);
	put(host, option);
}

static void ask_option(struct telnet *t, struct buffer *host, unsigned char option)
{
	if (!t->them[option] && !t->asked[option])
	{
		t->asked[option] = 1;
		send_option(host, DO, option);
	}
}

static void telnet_option(struct telnet *t, struct buffer *host, unsigned char verb, unsigned char option)
{
	switch (verb)
	{
	case WILL:
		if (option == OPT_BINARY || option == OPT_ECHO || option == OPT_SGA)
		{
			if (!t->them[option] && !t->asked[option])
				send_option(host, DO, option);
			t->them[option] = 1;
		}
		else
			send_option(host, DONT, option);
		t->asked[option] = 0;
		break;

	case WONT:
		if (t->them[option])
			send_option(host, DONT, option);
		t->them[option] = 0;
		t->asked[option] = 0;
		break;

	case DO:
		if (option == OPT_BINARY || option == OPT_SGA || option == OPT_TTYPE || option == OPT_NAWS)
		{
			if (!t->us[option])
			{
				t->us[option] = 1;
				send_option(host, WILL, option);
				if (option == OPT_NAWS)
				{
					static const unsigned char size[] = { IAC, SB, OPT_NAWS, 0, 80, 0, 24, IAC, SE };
					for (size_t i = 0; i < sizeof(size); i++)
						put(host, size[i]);
				}
			}
		}
		else
			send_option(host, WONT, option);
		break;

	case DONT:
		if (t->us[option])
			send_option(host, WONT, option);
		t->us[option] = 0;
		break;
	}
}

static void telnet_subnegotiation(struct telnet *t, struct buffer *host)
{
	if (t->sb_len == 2 && t->sb[0] == OPT_TTYPE && t->sb[1] == TTYPE_SEND && t->us[OPT_TTYPE])
	{
		put(host, IAC);
		put(host, SB);
		put(host, OPT_TTYPE);
		put(host, TTYPE_IS);
		for (const char *p = t->terminal; *p; p++)
			put(host, (unsigned char)*p);
		put(host, IAC);
		put(host, SE);
	}
}

// one byte from the host: data goes to the terminal, replies go back to the host
static void telnet_receive(struct telnet *t, unsigned char byte, struct buffer *terminal, struct buffer *host)
{
	switch (t->state)
	{
	case ST_DATA:
		if (byte == IAC)
			t->state = ST_IAC;
		else
		{
			// CR NUL stands for a bare CR unless the host sends binary
			if (byte || !t->after_cr || t->them[OPT_BINARY])
				put(terminal, byte);
			t->after_cr = (byte == '\r');
		}
		break;

	case ST_IAC:
		t->state = ST_DATA;
		if (byte == IAC)
		{
			put(terminal, IAC);
			t->after_cr = 0;
			break;
		}
		if (byte >= WILL)
		{
			t->verb = byte;
			t->state = ST_OPTION;
		}
		else if (byte == SB)
		{
			t->sb_len = 0;
			t->state = ST_SB;
		}
		else if (!t->active)
		{
			// a command such as Go Ahead shows that the host speaks Telnet
			t->active = 1;
			ask_option(t, host, OPT_SGA);
			ask_option(t, host, OPT_ECHO);
		}
		break;

	case ST_OPTION:
		t->state = ST_DATA;
		telnet_option(t, host, t->verb, byte);
		if (!t->active)
		{
			t->active = 1;
			ask_option(t, host, OPT_SGA);
			ask_option(t, host, OPT_ECHO);
		}
		break;

	case ST_SB:
		if (byte == IAC)
			t->state = ST_SB_IAC;
		else if (t->sb_len < sizeof(t->sb))
			t->sb[t->sb_len++] = byte;
		break;

	case ST_SB_IAC:
		t->state = ST_SB;
		if (byte == SE)
		{
			t->state = ST_DATA;
			telnet_subnegotiation(t, host);
		}
		else if (byte == IAC && t->sb_len < sizeof(t->sb))
			t->sb[t->sb_len++] = byte;
		break;
	}
}

// a CR is followed by LF or NUL, unless the terminal side sends binary
static void telnet_end_cr(struct telnet *t, struct buffer *host)
{
	if (t->cr_sent && !t->us[OPT_BINARY])
		put(host, 0);
	t->cr_sent = 0;
}

// one byte from the terminal: up to three bytes to the host
static void telnet_transmit(struct telnet *t, unsigned char byte, struct buffer *host)
{
	if (byte == '\n')
		t->cr_sent = 0;
	telnet_end_cr(t, host);
	put(host, byte);
	if (byte == IAC)
		put(host, IAC);
	else if (byte == '\r')
	{
		t->cr_sent = 1;
		t->cr_time = milliseconds();
	}
}


/***************************************************************************
    SOCKETS
***************************************************************************/

static int would_block(void)
{
#ifdef _WIN32
	return WSAGetLastError() == WSAEWOULDBLOCK;
#else
	return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR;
#endif
}

static void prepare_socket(socket_t s)
{
	const int on = 1;
	setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&on, sizeof(on));
	// keeps the Telnet data mark in sequence with the data
	setsockopt(s, SOL_SOCKET, SO_OOBINLINE, (const char *)&on, sizeof(on));
	setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, (const char *)&on, sizeof(on));
#ifdef _WIN32
	u_long nonblocking = 1;
	ioctlsocket(s, FIONBIO, &nonblocking);
#else
	fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
#endif
}

static socket_t connect_host(const struct target *target)
{
	struct addrinfo hints, *list, *entry;
	char service[16];
	socket_t s = INVALID_SOCKET;

	memset(&hints, 0, sizeof(hints));
	hints.ai_family = AF_UNSPEC;
	hints.ai_socktype = SOCK_STREAM;
	snprintf(service, sizeof(service), "%u", target->number);
	if (getaddrinfo(target->name, service, &hints, &list))
		die("unknown host '%s'", target->name);
	for (entry = list; entry; entry = entry->ai_next)
	{
		s = socket(entry->ai_family, entry->ai_socktype, entry->ai_protocol);
		if (s == INVALID_SOCKET)
			continue;
		if (!connect(s, entry->ai_addr, (int)entry->ai_addrlen))
			break;
		close_socket(s);
		s = INVALID_SOCKET;
	}
	freeaddrinfo(list);
	if (s == INVALID_SOCKET)
		die("no answer from %s, port %u", target->name, target->number);
	prepare_socket(s);
	return s;
}

static socket_t listen_loopback(unsigned *port)
{
	struct sockaddr_in address;
	socklen_t len = sizeof(address);
	const socket_t s = socket(AF_INET, SOCK_STREAM, 0);

	memset(&address, 0, sizeof(address));
	address.sin_family = AF_INET;
	address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	address.sin_port = htons((unsigned short)*port);
	if (s == INVALID_SOCKET || bind(s, (struct sockaddr *)&address, sizeof(address)) || listen(s, 1)
			|| getsockname(s, (struct sockaddr *)&address, &len))
		die("cannot listen on 127.0.0.1, port %u", *port);
	*port = ntohs(address.sin_port);
	prepare_socket(s);
	return s;
}

// returns the number of bytes, 0 if there is nothing to do now, -1 when the connection is over
static int socket_read(socket_t s, unsigned char *data, size_t size)
{
	const int count = (int)recv(s, (char *)data, (int)size, 0);
	if (count > 0)
		return count;
	return (count < 0 && would_block()) ? 0 : -1;
}

static int socket_write(socket_t s, const unsigned char *data, size_t size)
{
	const int count = (int)send(s, (const char *)data, (int)size, 0);
	if (count >= 0)
		return count;
	return would_block() ? 0 : -1;
}


/***************************************************************************
    SERIAL PORT

    Always 8 data bits without parity: the default format of MAME's null modem,
    so the parity bit of the HP 150 is already part of each byte.
***************************************************************************/

#ifdef _WIN32

static HANDLE serial = INVALID_HANDLE_VALUE;

static void serial_open(const struct target *target)
{
	char path[300];
	DCB dcb;
	COMMTIMEOUTS timeouts;

	snprintf(path, sizeof(path), "\\\\.\\%s", target->name);
	serial = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
	if (serial == INVALID_HANDLE_VALUE)
		die(GetLastError() == ERROR_ACCESS_DENIED ? "%s is already in use" : "%s not found", target->name);

	memset(&dcb, 0, sizeof(dcb));
	dcb.DCBlength = sizeof(dcb);
	if (!GetCommState(serial, &dcb))
		die("%s is not a serial port", target->name);
	dcb.BaudRate = target->number;
	dcb.ByteSize = 8;
	dcb.Parity = NOPARITY;
	dcb.StopBits = ONESTOPBIT;
	dcb.fBinary = TRUE;
	dcb.fParity = FALSE;
	dcb.fOutxCtsFlow = FALSE;
	dcb.fOutxDsrFlow = FALSE;
	dcb.fDsrSensitivity = FALSE;
	dcb.fDtrControl = DTR_CONTROL_ENABLE;
	dcb.fRtsControl = RTS_CONTROL_ENABLE;
	dcb.fOutX = FALSE;
	dcb.fInX = FALSE;
	dcb.fErrorChar = FALSE;
	dcb.fNull = FALSE;
	dcb.fAbortOnError = FALSE;
	if (!SetCommState(serial, &dcb))
		die("%s does not accept %u baud", target->name, target->number);

	// reads return at once with what is there, writes wait 20 ms at most
	memset(&timeouts, 0, sizeof(timeouts));
	timeouts.ReadIntervalTimeout = MAXDWORD;
	timeouts.WriteTotalTimeoutConstant = 20;
	if (!SetCommTimeouts(serial, &timeouts))
		die("cannot configure %s", target->name);
	PurgeComm(serial, PURGE_RXCLEAR | PURGE_TXCLEAR);
}

static int serial_read(unsigned char *data, size_t size)
{
	DWORD count = 0;
	return ReadFile(serial, data, (DWORD)size, &count, NULL) ? (int)count : -1;
}

static int serial_write(const unsigned char *data, size_t size)
{
	DWORD count = 0;
	return WriteFile(serial, data, (DWORD)size, &count, NULL) ? (int)count : -1;
}

#else

static int serial = -1;

static void serial_open(const struct target *target)
{
	// the kernel interface takes any speed, and does not depend on the glibc version
	struct termios2 settings;

	serial = open(target->name, O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (serial < 0)
		die("%s: %s", target->name, strerror(errno));
	if (ioctl(serial, TCGETS2, &settings))
		die("%s is not a serial port", target->name);
	settings.c_iflag = 0;
	settings.c_oflag = 0;
	settings.c_lflag = 0;
	settings.c_cflag = CS8 | CLOCAL | CREAD | BOTHER | (BOTHER << IBSHIFT);
	settings.c_cc[VMIN] = 1;
	settings.c_cc[VTIME] = 0;
	settings.c_ispeed = target->number;
	settings.c_ospeed = target->number;
	if (ioctl(serial, TCSETS2, &settings))
		die("%s does not accept %u baud", target->name, target->number);
	ioctl(serial, TCFLSH, TCIOFLUSH);
}

static int serial_read(unsigned char *data, size_t size)
{
	const ssize_t count = read(serial, data, size);
	if (count > 0)
		return (int)count;
	return (count < 0 && would_block()) ? 0 : -1;
}

static int serial_write(const unsigned char *data, size_t size)
{
	const ssize_t count = write(serial, data, size);
	if (count >= 0)
		return (int)count;
	return would_block() ? 0 : -1;
}

#endif


/***************************************************************************
    MAIN LOOP
***************************************************************************/

static int parse_number(const char *text, unsigned max, unsigned *value)
{
	unsigned result = 0;
	if (!*text)
		return 0;
	for (; *text; text++)
	{
		if (!isdigit((unsigned char)*text))
			return 0;
		result = result * 10 + (unsigned)(*text - '0');
		if (result > max)
			return 0;
	}
	*value = result;
	return result != 0;
}

static int has_prefix(const char *text, const char *prefix)
{
	for (; *prefix; text++, prefix++)
		if (tolower((unsigned char)*text) != *prefix)
			return 0;
	return 1;
}

static void parse_target(const char *text, struct target *target)
{
	const char *const full = text;
	char *colon;

	target->kind = TARGET_TELNET;
	target->number = 23;
	if (has_prefix(text, "tcp:"))
	{
		target->kind = TARGET_TCP;
		target->number = 0;
		text += 4;
	}
#ifdef _WIN32
	else if (has_prefix(text, "com") && isdigit((unsigned char)text[3]) && !strchr(text, '.'))
#else
	else if (has_prefix(text, "/dev/"))
#endif
	{
		target->kind = TARGET_SERIAL;
		target->number = 2400;
	}

	if (strlen(text) >= sizeof(target->name))
		die("target too long");
	strcpy(target->name, text);
	colon = strrchr(target->name, ':');
	if (colon)
	{
		*colon = 0;
		if (!parse_number(colon + 1, target->kind == TARGET_SERIAL ? 4000000 : 65535, &target->number))
			die("'%s': '%s' is not a valid %s", full, colon + 1, target->kind == TARGET_SERIAL ? "speed" : "port");
	}
	if (!target->name[0] || !target->number)
		die("'%s': expected host, host:port, tcp:host:port or a serial port", full);
}

static void usage(void)
{
	fputs("usage: portlink [-p port] [-r file] [-w seconds] [-t terminal] [-l file] target\n"
			"  target: host[:port]  tcp:host:port  "
#ifdef _WIN32
			"COM3[:speed]\n",
#else
			"/dev/ttyUSB0[:speed]\n",
#endif
			stderr);
	report(0);
	exit(2);
}

int main(int argc, char **argv)
{
	static struct buffer from_host, to_host, from_mame, to_mame;
	static struct telnet telnet;
	struct target target;
	unsigned port = 0, wait_seconds = 60;
	int arg = 1, host_open = 1, mame_seen = 0;
	time_t deadline;
	socket_t host = INVALID_SOCKET, mame = INVALID_SOCKET, listener;

	telnet.terminal = "HP2623A";
	for (; arg < argc && argv[arg][0] == '-'; arg += 2)
	{
		if (arg + 1 >= argc || !argv[arg][1] || argv[arg][2])
			usage();
		switch (argv[arg][1])
		{
		case 'p':
			if (!parse_number(argv[arg + 1], 65535, &port))
				usage();
			break;
		case 't':
			if (strlen(argv[arg + 1]) > 40)
				usage();
			telnet.terminal = argv[arg + 1];
			break;
		case 'r':
			report_name = argv[arg + 1];
			remove(report_name);    // left by an earlier run
			break;
		case 'w':
			if (!parse_number(argv[arg + 1], 86400, &wait_seconds))
				usage();
			break;
		case 'l':
			trace_file = fopen(argv[arg + 1], "a");
			if (!trace_file)
				die("cannot write %s", argv[arg + 1]);
			break;
		default:
			usage();
		}
	}
	if (arg + 1 != argc)
		usage();
	parse_target(argv[arg], &target);

#ifdef _WIN32
	WSADATA wsa;
	if (WSAStartup(MAKEWORD(2, 2), &wsa))
		die("no network support");
#else
	signal(SIGPIPE, SIG_IGN);
#endif

	if (target.kind == TARGET_SERIAL)
	{
		serial_open(&target);
		say("%s open at %u baud", target.name, target.number);
	}
	else
	{
		say("connecting to %s, port %u", target.name, target.number);
		host = connect_host(&target);
		say("connected");
	}

	listener = listen_loopback(&port);
	say("waiting for MAME on 127.0.0.1, port %u", port);
	report(port);
	deadline = time(NULL) + (time_t)wait_seconds;

	for (;;)
	{
		fd_set readable, writable;
		struct timeval timeout = { 0, (target.kind == TARGET_SERIAL) ? 5000 : 100000 };
		socket_t highest = listener;
		int count, mame_lost = 0;

		if (mame == INVALID_SOCKET && time(NULL) > deadline)
		{
			say(mame_seen ? "MAME has disconnected" : "MAME has not connected");
			break;
		}
		if (telnet.cr_sent)
			timeout.tv_usec = CR_DELAY * 1000;

		FD_ZERO(&readable);
		FD_ZERO(&writable);
		if (mame == INVALID_SOCKET)
			FD_SET(listener, &readable);
		else
		{
			if (room(&from_mame))
				FD_SET(mame, &readable);
			if (to_mame.len)
				FD_SET(mame, &writable);
			if (mame > highest)
				highest = mame;
		}
		if (host != INVALID_SOCKET)
		{
			if (room(&from_host))
				FD_SET(host, &readable);
			if (to_host.len)
				FD_SET(host, &writable);
			if (host > highest)
				highest = host;
		}
#ifdef _WIN32
		// select refuses empty sets; a serial port that accepts nothing leads here
		if (!readable.fd_count && !writable.fd_count)
			Sleep((DWORD)timeout.tv_usec / 1000);
		else
#endif
		if (select((int)highest + 1, &readable, &writable, NULL, &timeout) < 0)
		{
			if (would_block())
				continue;
			die("network error");
		}

		if (mame == INVALID_SOCKET && FD_ISSET(listener, &readable))
		{
			mame = accept(listener, NULL, NULL);
			if (mame != INVALID_SOCKET)
			{
				prepare_socket(mame);
				mame_seen = 1;
			}
		}
		else if (mame != INVALID_SOCKET && FD_ISSET(mame, &readable))
		{
			count = socket_read(mame, from_mame.data + from_mame.len, room(&from_mame));
			if (count < 0)
				mame_lost = 1;
			else
				from_mame.len += (size_t)count;
		}

		// input from the host or the serial port
		count = 0;
		if (host != INVALID_SOCKET && FD_ISSET(host, &readable))
			count = socket_read(host, from_host.data + from_host.len, room(&from_host));
		else if (target.kind == TARGET_SERIAL && host_open && room(&from_host))
			count = serial_read(from_host.data + from_host.len, room(&from_host));
		if (count > 0)
		{
			trace("host ->", from_host.data + from_host.len, (size_t)count);
			from_host.len += (size_t)count;
		}
		else if (count < 0)
			host_open = 0;

		// conversion; the largest reply to one host byte is the terminal type
		size_t used = 0;
		if (target.kind == TARGET_TELNET)
			for (; used < from_host.len && room(&to_mame) && room(&to_host) >= 64; used++)
				telnet_receive(&telnet, from_host.data[used], &to_mame, &to_host);
		else
			for (; used < from_host.len && room(&to_mame); used++)
				put(&to_mame, from_host.data[used]);
		consume(&from_host, used);

		for (used = 0; used < from_mame.len && room(&to_host) >= 3; used++)
		{
			if (target.kind == TARGET_TELNET)
				telnet_transmit(&telnet, from_mame.data[used], &to_host);
			else
				put(&to_host, from_mame.data[used]);
		}
		consume(&from_mame, used);
		if (telnet.cr_sent && milliseconds() - telnet.cr_time >= CR_DELAY && room(&to_host))
			telnet_end_cr(&telnet, &to_host);

		// output
		if (mame != INVALID_SOCKET && to_mame.len)
		{
			count = socket_write(mame, to_mame.data, to_mame.len);
			if (count > 0)
				consume(&to_mame, (size_t)count);
			else if (count < 0)
				mame_lost = 1;
		}
		if (mame_lost)
		{
			close_socket(mame);
			mame = INVALID_SOCKET;
			// time for the last characters typed to reach the host
			deadline = time(NULL) + 2;
		}
		if (host_open && to_host.len)
		{
			count = (target.kind == TARGET_SERIAL) ? serial_write(to_host.data, to_host.len)
					: socket_write(host, to_host.data, to_host.len);
			if (count > 0)
			{
				trace("<- term", to_host.data, (size_t)count);
				consume(&to_host, (size_t)count);
			}
			else if (count < 0)
				host_open = 0;
		}

		if (!host_open)
		{
			if (host != INVALID_SOCKET || target.kind == TARGET_SERIAL)
			{
				if (host != INVALID_SOCKET)
					close_socket(host);
				host = INVALID_SOCKET;
				if (target.kind == TARGET_SERIAL)
					target.kind = TARGET_TCP;
				say("connection closed by %s", target.name);
			}
			to_host.len = 0;
			if (mame != INVALID_SOCKET && !from_host.len && !to_mame.len)
				break;
		}
	}

	if (trace_file)
		fclose(trace_file);
	return 0;
}
