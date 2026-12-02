// SNESNext: read-only look at the Next's configuration flash.
//
// Finds the FPGA bitstreams (cores) stored in the flash (their sync words,
// wherever they are: the whole flash is read), works out which one
// is SNESNext by comparing it with /machines/snes/core3.bit on the SD card,
// and measures how much erased (0xFF) space follows it before the next core.
//
// READ ONLY: the only flash commands ever sent are 0x9F (read ID) and 0x13
// (read data, 4-byte address).  Nothing here can write or erase the flash.
//
// The flash shares the SD card's SPI engine: SPI_CTRL bit 2 routes the clock
// (through STARTUPE2 to CCLK), the chip select (FCS_B) and MISO (D01) to it.
//
// Working space is the shared scratch buffer (no other job runs meanwhile);
// the result lines stay in its top end, clear of the save RAM writer, which
// only uses the first 256 bytes.
#include "lib.h"
#include "hw.h"
#include "flash.h"
#include "fatfs/ff.h"

#define FL_DIV     1u              // 42.9 MHz / 4 = 10.7 MHz
#define PROBE      256
#define MAX_CORES  32

#define fbuf  (scratch + 1024)                         // 256: flash data
#define gbuf  (scratch + 1280)                         // 512: core3.bit data
#define start   ((uint32_t *)(scratch + 1792))         // MAX_CORES words each
#define sync_at ((uint32_t *)(scratch + 1920))
char (*const flash_lines)[FLASH_COLS] = (char (*)[FLASH_COLS])(scratch + 3072 - FLASH_LINES * FLASH_COLS);
int  flash_nlines;

static inline uint8_t xfer(uint8_t b)
{
	while (SPI_DATA & 0x100) ;
	SPI_DATA = b;
	while (SPI_DATA & 0x100) ;
	return (uint8_t)SPI_DATA;
}

static void fcs(int sel) { SPI_CTRL = (FL_DIV << 8) | 4u | (sel ? 0u : 1u); }

static void fl_start(uint32_t a)
{
	fcs(1);
	xfer(0x13);
	xfer(a >> 24); xfer(a >> 16); xfer(a >> 8); xfer(a);
}

// PROBE bytes from address a
static void fl_read(uint32_t a)
{
	fl_start(a);
	SPI_BURST = PROBE;
	uint32_t *w = (uint32_t *)fbuf;
	for (int i = 0; i < PROBE / 4; i++) w[i] = SPI_BURST;
	fcs(0);
}

static void say(const char *fmt, ...)
{
	if (flash_nlines >= FLASH_LINES) return;
	va_list ap; va_start(ap, fmt);
	vsnprintf_(flash_lines[flash_nlines++], FLASH_COLS, fmt, ap);
	va_end(ap);
}

// the sync word AA995566 a bitstream starts with (in a .bit file)
static int find_sync(const uint8_t *b, int n)
{
	for (int i = 0; i + 4 <= n; i++)
		if (b[i] == 0xAA && b[i + 1] == 0x99 && b[i + 2] == 0x55 && b[i + 3] == 0x66) return i;
	return -1;
}

static uint32_t gcd(uint32_t a, uint32_t b) { while (b) { uint32_t t = a % b; a = b; b = t; } return a; }

void flash_test(void (*progress)(const char *))
{
	int nc = 0, me = -1;
	uint32_t size = 32u << 20;
	FIL f; UINT n;
	flash_nlines = 0;

	// STARTUPE2 swallows the first three CCLK edges after configuration
	fcs(0); xfer(0xFF);

	fcs(1); xfer(0x9F);
	uint8_t m = xfer(0xFF), t = xfer(0xFF), c = xfer(0xFF);
	fcs(0);
	say("Flash ID: %02X %02X %02X", m, t, c);
	if ((m == 0xFF && t == 0xFF) || (m == 0 && t == 0)) { say("No reply from the flash"); goto done; }
	if (c >= 0x10 && c <= 0x19) size = 1u << c;
	else if (c >= 0x20 && c <= 0x22) size = 1u << (c - 6);
	say("Size: %u MB", (unsigned)(size >> 20));

	// what the flash starts with (the boot core: FF.. 000000BB 11220044 FF.. AA995566)
	fl_read(0);
	say("At 20: %02X%02X%02X%02X %02X%02X%02X%02X", fbuf[32], fbuf[33], fbuf[34], fbuf[35], fbuf[36], fbuf[37], fbuf[38], fbuf[39]);
	say("At 30: %02X%02X%02X%02X %02X%02X%02X%02X", fbuf[48], fbuf[49], fbuf[50], fbuf[51], fbuf[52], fbuf[53], fbuf[54], fbuf[55]);

	// every core: a sync word, anywhere.  The whole flash in one long read,
	// a word at a time (first byte in bits 7:0, so the sync reads 665599AA)
	fl_start(0);
	uint32_t prev = 0;
	for (uint32_t a = 0; a < size; ) {
		if (!(a & 0xFFFFF)) { snprintf_((char *)gbuf, 32, "Scanning %u of %u MB", (unsigned)(a >> 20), (unsigned)(size >> 20)); progress((char *)gbuf); }
		SPI_BURST = 1020;
		for (int i = 0; i < 255 && a < size; i++, a += 4) {
			uint32_t w = SPI_BURST, x = prev ^ 0xAAAAAAAAu;
			if ((x - 0x01010101u) & ~x & 0x80808080u)        // an AA byte in prev
				for (int k = 0; k < 4; k++) {
					uint32_t v = k ? (prev >> (8 * k)) | (w << (32 - 8 * k)) : prev;
					if (v == 0x665599AAu && nc < MAX_CORES) { sync_at[nc] = a - 4 + k; start[nc] = sync_at[nc] & ~0xFFFu; nc++; }
				}
			prev = w;
		}
		// (a burst of fewer bytes than asked for is not left half read)
	}
	SPI_BURST = 0;                  // (stops a burst cut short at the end of the flash)
	fcs(0);
	uint32_t slot = 0;
	for (int i = 1; i < nc; i++) slot = gcd(slot, start[i] - start[0]);
	say("Cores: %d, spacing %u KB", nc, (unsigned)(slot >> 10));

	// which is SNESNext: compare with core3.bit, 256 KB past the sync word
	if (f_open(&f, "/machines/snes/core3.bit", FA_READ) != FR_OK) { say("No /machines/snes/core3.bit"); goto done; }
	f_read(&f, gbuf, 512, &n);
	int fs_off = find_sync(gbuf, n);
	uint32_t blen = f_size(&f) - fs_off;
	if (fs_off >= 0 && blen > 0x41000) { f_lseek(&f, fs_off + 0x40000); f_read(&f, gbuf, PROBE, &n); }
	f_close(&f);
	if (fs_off < 0 || blen <= 0x41000) { say("core3.bit: no bitstream"); goto done; }
	for (int i = 0; i < nc && me < 0; i++) {
		fl_read(sync_at[i] + 0x40000);
		if (!memcmp(fbuf, gbuf, PROBE)) me = i;
	}
	if (me < 0) { say("SNESNext not found in flash:"); say("core3.bit differs from the"); say("installed copy?"); goto done; }

	uint32_t end = sync_at[me] + blen, next = me + 1 < nc ? start[me + 1] : size;
	say("SNESNext: %08X", (unsigned)start[me]);
	say("  core %d of %d", me + 1, nc);
	say("  ends %08X (%u KB)", (unsigned)end, (unsigned)(blen >> 10));
	say("Next core at %08X", (unsigned)next);

	// erased space after it, in 4 KB sectors (the smallest erase)
	progress("Checking free space...");
	uint32_t from = (end + 0xFFFu) & ~0xFFFu, a = from;
	uint32_t stop = next - from > 0x400000u ? from + 0x400000u : next;   // 4 MB is plenty
	for (int dirty = 0; a < stop && !dirty; a += dirty ? 0 : 0x1000)
		for (uint32_t o = 0; o < 0x1000 && !dirty; o += PROBE) {
			fl_read(a + o);
			for (int i = 0; i < PROBE; i++) if (fbuf[i] != 0xFF) { dirty = 1; break; }
		}
	uint32_t room = a - from;
	say("Free after it: %s%u KB", a == stop && stop < next ? "over " : "", (unsigned)(room >> 10));
	say(room >= 0x240000 ? "Room for 4 MB and 6 MB games" : room >= 0x40000 ? "Room for 4 MB games" : "Not enough for 4 MB games");

done:
	SPI_CTRL = 1;                   // everything deselected; the SD driver sets its own
	if (f_open(&f, "/snes/flashtest.txt", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK) {
		for (int i = 0; i < flash_nlines; i++) { f_write(&f, flash_lines[i], strlen(flash_lines[i]), &n); f_write(&f, "\r\n", 2, &n); }
		for (int i = 0; i < nc; i++) { snprintf_((char *)gbuf, 32, "sync at %08X\r\n", (unsigned)sync_at[i]); f_write(&f, gbuf, strlen((char *)gbuf), &n); }
		f_close(&f);
	}
}
