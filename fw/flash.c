// SNESNext: read-only tests of the Next's configuration flash.
//
// The speed test: can the flash be read fast enough, four bits at a time,
// for the SNES to run a game's ROM from it?  A few hundred addresses are
// read twice, slowly over plain SPI (known to work) and with the quad read
// in next/flash_qread.v at 83 MHz, and compared.  The quad read samples the
// data pins on both clock edges for 8 clocks; the bytes are looked for at
// each edge, 0 to 2 clocks late, which shows how long the data takes to
// come back.
//
// READ ONLY: the flash commands sent are 9F (ID), 05 and 15 (status and
// configuration registers), 13 (read) and, by flash_qread.v, EC (quad
// read).  Nothing here can write or erase the flash.
//
// The plain SPI side shares the SD card's SPI engine: SPI_CTRL bit 2 routes
// the clock (through STARTUPE2 to CCLK), the chip select and MISO to it.
//
// The result lines stay in the top end of the shared scratch buffer, clear
// of the save RAM writer, which only uses the first 256 bytes.
#include "lib.h"
#include "hw.h"
#include "flash.h"
#include "fatfs/ff.h"

#define FL_DIV     1u              // 42.9 MHz / 4 = 10.7 MHz
#define TEST_BASE  0x01120000u     // inside a core's bitstream: mixed data
#define TEST_STEP  0x1235u
#define TEST_READS 256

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

static uint8_t reg8(uint8_t c) { fcs(1); xfer(c); uint8_t v = xfer(0xFF); fcs(0); return v; }

static void say(const char *fmt, ...)
{
	if (flash_nlines >= FLASH_LINES) return;
	va_list ap; va_start(ap, fmt);
	vsnprintf_(flash_lines[flash_nlines++], FLASH_COLS, fmt, ap);
	va_end(ap);
}

void flash_test(void (*progress)(const char *))
{
	FIL f; UINT n;
	flash_nlines = 0;
	AK_CS = 0;

	// STARTUPE2 swallows the first three CCLK edges after configuration
	fcs(0); xfer(0xFF);

	fcs(1); xfer(0x9F);
	uint8_t m = xfer(0xFF), t = xfer(0xFF), c = xfer(0xFF);
	fcs(0);
	say("Flash ID: %02X %02X %02X", m, t, c);
	if ((m == 0xFF && t == 0xFF) || (m == 0 && t == 0)) { say("No reply from the flash"); goto done; }
	uint8_t sr = reg8(0x05), cr = reg8(0x15);
	say("Status %02X, configuration %02X", sr, cr);
	if (!(sr & 0x40)) { say("Quad mode is off: no test"); goto done; }

	progress("Quad reads at 83 MHz...");
	// bad[edge][clocks late]: reads whose 3 bytes were not found there
	uint16_t bad[2][3] = { { 0, 0, 0 }, { 0, 0, 0 } };
	int reads = 0;
	uint32_t a = TEST_BASE;
	for (int i = 0; i < 4 * TEST_READS && reads < TEST_READS; i++, a += TEST_STEP) {
		uint8_t e[3];
		fcs(1);
		xfer(0x13); xfer(a >> 24); xfer(a >> 16); xfer(a >> 8); xfer(a);
		e[0] = xfer(0xFF); e[1] = xfer(0xFF); e[2] = xfer(0xFF);
		fcs(0);
		if (e[0] == e[1] && e[1] == e[2]) continue;      // (tells nothing about timing)
		SPI_CTRL = (FL_DIV << 8) | 1u;                   // plain SPI off the pins
		AK_CS = 1;
		AK_DATA = a >> 16; AK_DATA = a & 0xFFFF;
		while (AK_STATUS & 1) ;
		uint32_t s[2];                                   // 8 nibbles each: rising edges, falling edges
		for (int k = 0; k < 2; k++) { uint32_t hi = AK_DATA & 0xFFFF; s[k] = (hi << 16) | (AK_DATA & 0xFFFF); }
		AK_CS = 0;
		for (int k = 0; k < 2; k++)
			for (int o = 0; o < 3; o++) {
				uint32_t got = (s[k] << (4 * o)) >> 8;   // 3 bytes, o nibbles in
				if (got != (((uint32_t)e[0] << 16) | (e[1] << 8) | e[2])) bad[k][o]++;
			}
		reads++;
	}
	if (reads < 64) { say("No data there to test with"); goto done; }
	say("%d reads compared. Wrong:", reads);
	say(" rise +0 %u  +1 %u  +2 %u", bad[0][0], bad[0][1], bad[0][2]);
	say(" fall +0 %u  +1 %u  +2 %u", bad[1][0], bad[1][1], bad[1][2]);
	// the earliest sample that was always right: rise +o is (o + 0.5) clocks
	// after the flash was clocked, fall +o is o + 1 (a clock is 12 ns)
	int best = -1;
	for (int h = 0; h < 6 && best < 0; h++) if (!bad[h & 1][h >> 1]) best = h;
	if (best < 0) say("No setting reads right");
	else {
		say("Quad read works: %s +%d", (best & 1) ? "fall" : "rise", best >> 1);
		say("Data back within %d ns", (best + 1) * 6);
		int also = 0;
		for (int h = best + 1; h < 6; h++) if (!bad[h & 1][h >> 1]) also++;
		say(also ? "and at %d later settings" : "but at no later setting", also);
	}

done:
	AK_CS = 0;
	SPI_CTRL = 1;                   // everything deselected; the SD driver sets its own
	if (f_open(&f, "/snes/flashtest.txt", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK) {
		for (int i = 0; i < flash_nlines; i++) { f_write(&f, flash_lines[i], strlen(flash_lines[i]), &n); f_write(&f, "\r\n", 2, &n); }
		f_close(&f);
	}
}
