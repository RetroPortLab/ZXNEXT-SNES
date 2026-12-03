// SNESNext: read-only tests of the Next's configuration flash.
//
// The continuous-read test: the flash's shortest random read (no command,
// 16 clocks at 83 MHz to the first byte), which is what running a game's
// ROM from it needs.  128 addresses are read slowly over plain SPI (known
// to work); then the flash is put in continuous mode, the same addresses
// are read with next/flash_qread.v and compared, and the mode is ended
// again and checked to have ended.  The quad read samples the data pins on
// both clock edges for 8 clocks; the bytes are looked for at each edge, 0
// to 2 clocks late.
//
// While the flash is in continuous mode it cannot take commands: the FPGA
// could not be reloaded from it.  The mode lasts a few milliseconds here,
// and switching the Next off and on always ends it.
//
// READ ONLY: the flash commands sent are 9F (ID), 05 and 15 (status and
// configuration registers), 13 (read), FF (end continuous mode) and, by
// flash_qread.v, EC (quad read).  Nothing here can write or erase the flash.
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
#define TEST_READS 128
#define expect     (scratch + 1024)        // 3 bytes a read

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

// one quad read: mode 1 with the command, 5 the same and enter continuous
// mode, 7 a continuous read, 3 a continuous read that ends the mode
static void qread(uint32_t a, int mode, uint32_t *s)
{
	AK_CS = mode;
	AK_DATA = a >> 16; AK_DATA = a & 0xFFFF;
	while (AK_STATUS & 1) ;
	for (int k = 0; k < 2; k++) { uint32_t hi = AK_DATA & 0xFFFF; s[k] = (hi << 16) | (AK_DATA & 0xFFFF); }
}

static void slow3(uint32_t a, uint8_t *e)
{
	fcs(1);
	xfer(0x13); xfer(a >> 24); xfer(a >> 16); xfer(a >> 8); xfer(a);
	e[0] = xfer(0xFF); e[1] = xfer(0xFF); e[2] = xfer(0xFF);
	fcs(0);
}

static uint8_t id_sum(void)
{
	fcs(1); xfer(0x9F);
	uint8_t v = xfer(0xFF); v += xfer(0xFF); v += xfer(0xFF);
	fcs(0);
	return v;
}

void flash_test(void (*progress)(const char *))
{
	FIL f; UINT n;
	flash_nlines = 0;
	AK_CS = 0;

	// STARTUPE2 swallows the first three CCLK edges after configuration
	fcs(0); xfer(0xFF);

	uint8_t id = id_sum(), sr = reg8(0x05);
	say("Flash ID sum %02X, status %02X", id, sr);
	if (id != (uint8_t)(0xC2 + 0x20 + 0x19)) { say("Not the flash this was"); say("written for: no test"); goto done; }
	if (!(sr & 0x40)) { say("Quad mode is off: no test"); goto done; }

	progress("Continuous reads at 83 MHz...");
	for (int i = 0; i < TEST_READS; i++) slow3(TEST_BASE + i * TEST_STEP, expect + 3 * i);
	SPI_CTRL = (FL_DIV << 8) | 1u;                       // plain SPI off the pins

	// bad[edge][clocks late]: reads whose 3 bytes were not found there
	uint16_t bad[2][3] = { { 0, 0, 0 }, { 0, 0, 0 } };
	int reads = 0;
	uint32_t s[2];
	qread(TEST_BASE, 5, s);                              // into continuous mode
	for (int i = 0; i < TEST_READS; i++) {
		const uint8_t *e = expect + 3 * i;
		qread(TEST_BASE + i * TEST_STEP, i == TEST_READS - 1 ? 3 : 7, s);    // (the last one ends the mode)
		if (e[0] == e[1] && e[1] == e[2]) continue;      // (tells nothing about timing)
		for (int k = 0; k < 2; k++)
			for (int o = 0; o < 3; o++) {
				uint32_t got = (s[k] << (4 * o)) >> 8;   // 3 bytes, o nibbles in
				if (got != (((uint32_t)e[0] << 16) | (e[1] << 8) | e[2])) bad[k][o]++;
			}
		reads++;
	}
	AK_CS = 0;
	// make sure of the end of the mode (FF as an address and enhance bits
	// ends it; as a command it does nothing), then see that commands work
	fcs(1); xfer(0xFF); xfer(0xFF); fcs(0);
	uint8_t e3[3];
	slow3(TEST_BASE, e3);
	int back = id_sum() == id && !memcmp(e3, expect, 3);

	say("%d continuous reads. Wrong:", reads);
	say(" rise +0 %u  +1 %u  +2 %u", bad[0][0], bad[0][1], bad[0][2]);
	say(" fall +0 %u  +1 %u  +2 %u", bad[1][0], bad[1][1], bad[1][2]);
	int best = -1;
	for (int h = 0; h < 6 && best < 0; h++) if (!bad[h & 1][h >> 1]) best = h;
	if (reads < 32) say("No data there to test with");
	else if (best < 0) say("No setting reads right");
	else say("Works: %s +%d, 193 ns a read", (best & 1) ? "fall" : "rise", best >> 1);
	if (back) say("Back to normal after: yes");
	else { say("FLASH STILL IN CONTINUOUS MODE"); say("Switch the Next off and on"); }

done:
	AK_CS = 0;
	SPI_CTRL = 1;                   // everything deselected; the SD driver sets its own
	if (f_open(&f, "/snes/flashtest.txt", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK) {
		for (int i = 0; i < flash_nlines; i++) { f_write(&f, flash_lines[i], strlen(flash_lines[i]), &n); f_write(&f, "\r\n", 2, &n); }
		f_close(&f);
	}
}
