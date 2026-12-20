// SNESNext control firmware: loads SNES cartridges from the SD card into
// the SRAM, starts the SNES core, keeps the cartridge save RAM in a .srm
// file, and runs the OSD menu and the keyboard pad.
//
// GPL-3.0
#include "lib.h"
#include "hw.h"
#include "osd.h"
#include "icons.h"
#include "input.h"
#include "fatfs/ff.h"
#include "flash.h"
#include "version.h"     // CORE_VERSION, made by the Makefile from ../VERSION (0.39)

#define VERSION "NEXTSNES " CORE_VERSION
#define MACHINE "Super Nintendo"

#define CORE_CFG    REG(0x1C)
#define VID_DBG1    REG(0x1D)   // {SNES lines per frame [29:20], master clocks per frame [19:0]}
#define VID_DBG2    REG(0x1E)   // {output line at the frame lock [20:11], output lines per lock [10:0]}
#define KEY_PAD     REG(0x19)   // keyboard pad 1 (12 bits, MiSTer order)
#define SAVE_DIRTY  REG(0x28)   // [0] the console wrote save RAM since the last read
#define POS_CFG     REG(0x32)   // (0.39) the picture's position, 7 bits each (two's complement): HDMI x, y, RGB x, y
#define PAD_MAP     REG(0x29)   // 3 bits per SNES button (A B X Y L R Select Start): the pad button it takes
// core_cfg bits (see next/snesnext_core.v)
#define CC_RUN      (1u << 16)
#define CC_COLD     (1u << 17)
#define CC_PAL      (1u << 18)
#define CC_PADS_OFF (1u << 19)
#define CC_SWAP     (1u << 20)
#define CC_MDPAD    (1u << 21)
#define CC_BLEND    (1u << 22)
#define CC_NP2      (1u << 23)
#define CC_FXT      (1u << 30)   // Super FX turbo (cfg fx_turbo=1)
#define CC_SHORT    (1u << 29)   // NTSC: the real console's short line every second frame (cfg ntsc_short_line=1)

#define ROM_MAX     ROM_SRAM    // SRAM: ROM below, then save RAM, then work RAM (the end of a 4 MB ROM: the flash)
#define BSRAM_ADDR  0x3C0000u
#define WRAM_ADDR   0x3E0000u

static FATFS fs[2];
static int sd_mounted;
static int card_ok[2];
static int home_card;            // the card with /snes: the default drive

// ------------------------------------------------------------ settings
static char rom_path[PATH_LEN] = "";
static uint8_t pads_hold;        // pads kept from the console: menu just closed, or Start + Z, until every button is up
static uint8_t mdpad = 1;            // scan Mega Drive pads
static uint8_t joyswap;          // player 1 on the Next's left port
static uint8_t region;           // 0 as the cartridge says, 1 NTSC, 2 PAL
static uint8_t blend;            // hires colour blending
static uint8_t scanlines;
static uint8_t force256;         // hires shown as 256 pixels
static uint8_t aspect43 = 1;     // 720p: 4:3 (896 wide) instead of sharp (1024 wide)
static uint8_t hdmi_audio = 1;
static uint8_t vga_mode;         // VGA connector: 0 as the Next is set up, 1 31 kHz, 2 15 kHz RGB
static int8_t  next_rgb = -1;    // /machines/next/config.ini scandoubler=0: RGB (SCART)
static uint8_t hdmi720 = 1;      // (0.34: 720p on a new install) HDMI as 1280x720p 60 Hz instead of 720x480p (VGA then off)
static uint8_t autoload = 1;
static uint8_t fx_turbo;         // the Super FX at 21 MHz always, with no waits in its multiplier
static uint8_t ntsc_short;       // NTSC frames as a real console's (one line 4 clocks short every second frame)
static uint8_t lowpass;          // sound: 0 as it comes, 1 a 13 kHz low-pass, 2 a 6.7 kHz one
static uint8_t msu_level;        // an MSU-1 track at 100, 75, 50 or 25 % of the level the game sets
static uint8_t stereo;           // 0 stereo, 1 mono, 2 left and right swapped
static uint8_t autofire;         // 0 off, 1..6 SNES A B X Y L R fires by itself while held
// (0.39, as NEXT7800 / NEXTAtari800) the picture's position, -50..+50 each,
// kept as 0..100 (50: the middle): HDMI left-right, up-down, RGB left-right, up-down
static uint8_t pos[4] = { 50, 50, 50, 50 };
// the pad button each SNES button takes (both ports), in SNES order A B X Y
// L R Select Start; pad buttons 0 B (fire 1), 1 C (fire 2), 2 A, 3 X, 4 Y,
// 5 Z, 6 Start, 7 Mode
static const uint8_t btn_default[8] = { 1, 0, 2, 4, 3, 5, 7, 6 };
static uint8_t btn_src[8] = { 1, 0, 2, 4, 3, 5, 7, 6 };
static const char *const snes_btn_names[8] = { "SNES A", "SNES B", "SNES X", "SNES Y", "SNES L", "SNES R", "SNES Select", "SNES Start" };
static const char *const pad_btn_names[8] = { "B / fire 1", "C / fire 2", "A", "X", "Y", "Z", "Start", "Mode" };
static void pad_map_write(void)
{
	uint32_t m = 0;
	for (int i = 0; i < 8; i++) m |= (uint32_t)(btn_src[i] & 7) << (3 * i);
	PAD_MAP = m | ((uint32_t)autofire << 24);
}

// ------------------------------------------------------------ the on/off and
// pick-one settings: one table for the menu's lines, the settings file's
// keys and what has to be told when one changes (0.32; each used to have its
// own lines in four places)
enum { A_CORE = 1, A_VIDEO = 2, A_PADS = 4, A_RESTART = 8 };
typedef struct {
	const char *label, *key;       // menu line; settings key (0: one of the four kept as words, below)
	uint8_t *var;
	const char *const *names;      // the values' names (0: off / on)
	uint8_t n, act;
	const char *icon;
} opt_t;
static const char *const scan_names[4] = { "off", "light (25%)", "medium (50%)", "dark (75%)" };
static const char *const af_names[7] = { "off", "SNES A", "SNES B", "SNES X", "SNES Y", "SNES L", "SNES R" };
static const char *const aspect_names[2] = { "sharp, wider", "4:3" };
static const char *const dvi_names[2] = { "off (DVI)", "on" };
static const char *const lp_names[3] = { "off", "light", "strong" };
static const char *const vol_names[4] = { "100%", "75%", "50%", "25%" };
static const char *const st_names[3] = { "stereo", "mono", "swapped" };
static const char *const region_names[3] = { "", "NTSC 60 Hz", "PAL 50 Hz" };
static const char *const hd_names[2] = { "480p", "720p (VGA off)" };
static const char *const vga_names[3] = { "", "31 kHz", "15 kHz RGB" };
static const char *const yes_names[2] = { "no", "yes" };
enum { O_MDPAD, O_SWAP, O_AUTOFIRE, O_F256, O_ASPECT, O_BLEND, O_SCAN, O_HDMIA, O_LOWPASS, O_MSUVOL, O_STEREO,
       O_REGION, O_FXT, O_TIMING, O_VGA, O_AUTO, O_SHORT, O_HX, O_HY, O_RX, O_RY, N_OPT };
static const opt_t opts[N_OPT] = {
	{ "Mega Drive pads", "mdpads",          &mdpad,      0,            2, A_CORE,    IC_JOYSTICK },
	{ "Player 1",        "joyswap",         &joyswap,    0,            2, A_CORE,    IC_JOYSTICK },   // (drawn as a port)
	{ "Autofire",        "autofire",        &autofire,   af_names,     7, A_PADS,    IC_JOYSTICK },
	{ "Force 256px",     "force256",        &force256,   0,            2, A_VIDEO,   IC_VIDEO },
	{ "Aspect ratio",    0,                 &aspect43,   aspect_names, 2, A_VIDEO,   IC_VIDEO },
	{ "Hires blend",     "blend",           &blend,      0,            2, A_CORE,    IC_VIDEO },
	{ "Scanlines",       "scanlines",       &scanlines,  scan_names,   4, A_VIDEO,   IC_VIDEO },
	{ "HDMI audio",      "hdmi_audio",      &hdmi_audio, dvi_names,    2, A_VIDEO,   IC_AUDIO },
	{ "Low-pass filter", "lowpass",         &lowpass,    lp_names,     3, A_VIDEO,   IC_AUDIO },
	{ "MSU-1 volume",    "msu_volume",      &msu_level,  vol_names,    4, A_VIDEO,   IC_AUDIO },
	{ "Channels",        "stereo",          &stereo,     st_names,     3, A_VIDEO,   IC_AUDIO },
	{ "Video region",    0,                 &region,     region_names, 3, A_RESTART, IC_VIDEO },
	{ "Super FX turbo",  "fx_turbo",        &fx_turbo,   0,            2, A_CORE,    IC_KICK },
	{ "HDMI video",      0,                 &hdmi720,    hd_names,     2, A_VIDEO,   IC_VIDEO },
	{ "VGA",             0,                 &vga_mode,   vga_names,    3, A_VIDEO,   IC_VIDEO },
	{ "Start last game", "autoload",        &autoload,   yes_names,    2, 0,         IC_KICK },
	{ 0,                 "ntsc_short_line", &ntsc_short, 0,            2, A_CORE,    0 },             // (no menu line)
	// (0.39) the position: 101 steps, shown as -50..+50 (the same keys as NEXT7800 and NEXTAtari800)
	{ "HDMI left-right", "hdmi_left_right", &pos[0],    0,          101, A_VIDEO,   IC_VIDEO },
	{ "HDMI up-down",    "hdmi_up_down",    &pos[1],    0,          101, A_VIDEO,   IC_VIDEO },
	{ "RGB left-right",  "rgb_left_right",  &pos[2],    0,          101, A_VIDEO,   IC_VIDEO },
	{ "RGB up-down",     "rgb_up_down",     &pos[3],    0,          101, A_VIDEO,   IC_VIDEO },
};

static uint32_t cfg_shadow;      // core_cfg
static int rom_loaded;
static uint8_t rom_pal;          // the cartridge's region

static const char *cfg_name(void) { return "/snes/snesnext.cfg"; }
static int atoi_(const char *v) { int n = 0; while (*v >= '0' && *v <= '9') n = n * 10 + *v++ - '0'; return n; }

static void cfg_save(void)
{
	// the whole file is made in the shared scratch buffer's second half
	// (clear of the save RAM writer's first 256 bytes and the flash test's
	// result lines) and written in one go
	FIL f; UINT n; char *line = (char *)scratch + 2048;
	if (f_open(&f, cfg_name(), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return;
	snprintf_(line, 400, "rom=%s\nregion=%s\naspect=%s\nhdmi_video=%s\nvga=%s\n",
	          rom_path, region == 1 ? "ntsc" : region == 2 ? "pal" : "auto", aspect43 ? "4:3" : "sharp", hdmi720 ? "720p" : "480p",
	          vga_mode == 1 ? "31k" : vga_mode == 2 ? "15k" : "auto");
	for (unsigned i = 0; i < N_OPT; i++) if (opts[i].key) snprintf_(line + strlen(line), 40, "%s=%u\n", opts[i].key, *opts[i].var);
	strcpy(line + strlen(line), "buttons=");
	char *b = line + strlen(line);
	for (int i = 0; i < 8; i++) *b++ = '0' + btn_src[i];
	*b++ = '\n';
	f_write(&f, line, b - line, &n);
	f_close(&f);
}

// The Next's own video setting (NextZXOS keeps it): scandoubler=0 is 15 kHz
// RGB for SCART, 1 is 31 kHz VGA
static __attribute__((noinline)) void next_cfg_load(void)
{
	FIL f; UINT n;
	if (f_open(&f, "0:/machines/next/config.ini", FA_READ) != FR_OK &&
	    f_open(&f, "1:/machines/next/config.ini", FA_READ) != FR_OK) { printf_("next: no config.ini\n"); return; }
	char *data = (char *)scratch;
	f_read(&f, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&f);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *c = strchr(l, ';'); if (c) *c = 0;
		while (*l == ' ' || *l == '\t') l++;
		if (!memcmp(l, "scandoubler", 11)) {
			char *v = strchr(l, '=');
			if (v) { v++; while (*v == ' ') v++; next_rgb = *v == '0'; }
		}
		if (!e) break;
		l = e + 1;
	}
	printf_("next: config.ini %s\n", next_rgb < 0 ? "has no scandoubler line" : next_rgb ? "RGB 15 kHz" : "VGA/HDMI 31 kHz");
}

static __attribute__((noinline)) void cfg_load(void)
{
	FIL f; UINT n;
	if (f_open(&f, cfg_name(), FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&f, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&f);
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *r = strchr(l, '\r'); if (r) *r = 0;
		char *v = strchr(l, '=');
		if (v) {
			*v++ = 0;
			// (the keys with numbers, from the table)
			for (unsigned i = 0; i < N_OPT; i++) if (opts[i].key && !strcmp(l, opts[i].key)) { unsigned x = atoi_(v); if (x < opts[i].n) *opts[i].var = x; }
			if (!strcmp(l, "rom")) strlcpy_(rom_path, v, sizeof(rom_path));
			else if (!strcmp(l, "region")) region = !strcmp(v, "ntsc") ? 1 : !strcmp(v, "pal") ? 2 : 0;
			else if (!strcmp(l, "aspect")) aspect43 = v[0] == '4';
			else if (!strcmp(l, "hdmi_video")) hdmi720 = !strcmp(v, "720p");
			else if (!strcmp(l, "vga")) vga_mode = !strcmp(v, "31k") ? 1 : !strcmp(v, "15k") ? 2 : 0;
			else if (!strcmp(l, "buttons")) {
				for (int i = 0; i < 8 && v[i] >= '0' && v[i] <= '7'; i++) btn_src[i] = v[i] - '0';
			}
		}
		if (!e) break;
		l = e + 1;
	}
}

// ------------------------------------------------------------ core control
static int video_rgb(void) { return vga_mode == 2 || (vga_mode == 0 && next_rgb == 1); }
static void set_video(void)
{
	VIDEO = (scanlines & 3) | (force256 << 2) | (aspect43 << 3) | ((uint32_t)hdmi720 << 14);
	int rgb = video_rgb();
	MISC  = (hdmi_audio ? 0 : MISC_DVI) | (rgb ? MISC_RGB15K : 0);
	AUDIO_CFG = (msu_level << 2) | (stereo << 4) | (lowpass << 6);
	uint32_t p = 0;
	for (int i = 0; i < 4; i++) p |= (uint32_t)((pos[i] - 50) & 0x7F) << (i * 7);
	POS_CFG = p;
}

static void core_write(void)
{
	uint32_t c = cfg_shadow & ~(CC_MDPAD | CC_SWAP | CC_PADS_OFF | CC_BLEND | CC_PAL | CC_SHORT | CC_FXT);
	if (ntsc_short) c |= CC_SHORT;
	if (fx_turbo) c |= CC_FXT;
	if (mdpad)    c |= CC_MDPAD;
	if (joyswap)  c |= CC_SWAP;
	if (blend)    c |= CC_BLEND;
	if (region == 2 || (region == 0 && rom_pal)) c |= CC_PAL;
	if (osd_visible() || pads_hold) c |= CC_PADS_OFF;
	cfg_shadow = c;
	CORE_CFG = c;
	KEY_PAD = osd_visible() ? 0 : input_pad();
}

static void console_reset(void)
{
	if (!rom_loaded) return;
	cfg_shadow &= ~(CC_RUN | CC_COLD);
	core_write();
	delay_ms(2);
	cfg_shadow |= CC_RUN;
	core_write();
}

// SRAM port: byte address, one 16-bit word at a time
static inline void tst_wait(void) { while (TST_CTRL & 1) ; }
static void tst_wr(uint32_t a, uint16_t d) { TST_ADDR = a; TST_DATA = d; tst_wait(); }
static uint16_t tst_rd(uint32_t a) { TST_ADDR = a; TST_CTRL = 1; tst_wait(); return TST_DATA; }

static char status_msg[34];

// a game's path with its extension replaced (".srm", ".msu", "-3.pcm"), made
// in the end of the scratch buffer when it is wanted: no path buffers of
// their own (0.19: the firmware's 40 KB had under 1 KB left for the stack,
// and loading a game from the menu's list ran past it, into FatFs's data)
static const char *alt_path(const char *base, const char *suffix)
{
	char *p = (char *)scratch + 2560;
	strlcpy_(p, base, 448);
	char *d = strrchr(p, '.');
	if (!d || d < strrchr(p, '/')) d = p + strlen(p);
	strlcpy_(d, suffix, 32);
	return p;
}

// ------------------------------------------------------------ save RAM
// <game>.srm next to the ROM, as MiSTer's; written a while after the game
// stops changing it
static uint8_t sav_named;         // the game has a .srm (next to rom_path)
static uint32_t sav_size;

// up to size bytes of a file into the SRAM at base, through the scratch
// buffer: how many went
static uint32_t file_sram(FIL *f, uint32_t base, uint32_t size)
{
	uint32_t a = 0; UINT n;
	while (a < size) {
		UINT want = size - a > sizeof(scratch) ? sizeof(scratch) : size - a;
		if (f_read(f, scratch, want, &n) != FR_OK || !n) break;
		for (UINT i = 0; i + 1 < n; i += 2) tst_wr(base + a + i, scratch[i] | (scratch[i + 1] << 8));
		a += n;
	}
	return a;
}

static __attribute__((noinline)) void sav_load(const char *rom)
{
	FIL f;
	sav_named = rom != 0;
	uint32_t a = 0;
	if (rom && f_open(&f, alt_path(rom, ".srm"), FA_READ) == FR_OK) {
		a = file_sram(&f, BSRAM_ADDR, sav_size);
		f_close(&f);
	}
	for (; a < sav_size; a += 2) tst_wr(BSRAM_ADDR + a, 0xFFFF);
	(void)SAVE_DIRTY;
}

static void msu_audio(int max);
static void sav_save(void)
{
	FIL f; UINT n;
	if (!sav_size || !sav_named) return;
	if (f_open(&f, alt_path(rom_path, ".srm"), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return;
	for (uint32_t a = 0; a < sav_size; a += 256) {
		// (0.25: an MSU-1 track goes on being fed while the save is written;
		// its ring is 0.19 s of sound, and a card can take longer over this)
		msu_audio(32768);
		for (int i = 0; i < 256; i += 2) { uint16_t w = tst_rd(BSRAM_ADDR + a + i); scratch[i] = w; scratch[i + 1] = w >> 8; }
		f_write(&f, scratch, 256, &n);
	}
	f_close(&f);
}

static void sav_poll(void)
{
	static uint32_t next, last_write;
	static int pending;
	uint32_t now = millis();
	if (!sav_size || (int32_t)(now - next) < 0) return;
	next = now + 250;
	if (SAVE_DIRTY & 1) { pending = 1; last_write = now; }
	else if (pending && now - last_write > 1500) { pending = 0; sav_save(); }
}


// ------------------------------------------------------------ MSU-1
// <game>.msu (the data) and <game>-<n>.pcm (audio tracks) next to the ROM
// are streamed into two 32 KB rings in the SRAM, past a save RAM of 64 KB or
// less (snesnext_core.v, msu1.v): the data port reads from one, the audio
// player from the other.  Chunks go through the shared scratch buffer, so
// nothing streams while the file list has it (the menu's game list).
#define MSU_EV    REG(0x2A)   // R: [31] seek [30] track [29] play/stop (toggles) [25] repeat [24] playing [15:0] track
#define MSU_CMD   REG(0x2A)   // W: [0] MSU-1 on [1] data ready [2] audio ready [3] track missing [4] the big data ring
#define MSU_DP    REG(0x2B)   // R: the data port's offset in the .msu
#define MSU_AW    REG(0x2B)   // W: [12:0] samples written [16] the track ends there [17] start again at 0
#define MSU_AP    REG(0x2C)   // R: [12:0] the sample played next
#define MSU_DBUF  0x3D0000u
#define MSU_ABUF  0x3D8000u
#define MSU_DBIG  0x380000u    // 0.27: the data ring is the 256 KB here when the ROM leaves it free
static uint32_t msu_ring;      // the data ring's size: 0x8000 or 0x40000
#define MSU_BIG   (msu_ring > 0x8000u)
#define MSU_DIRECT 0xF0000000u // f_read "buffer": whole sectors straight into a ring (sd.c); | 1 << 27 the audio ring, 1 << 26 the big data ring

extern uint8_t sd_stream_slow;   // sd.c: a streamed block arrived damaged at 21 MHz, so 10.7 MHz since
static FIL msu_fd, msu_fa;
static uint8_t msu_on, msu_aopen, msu_aend;
static uint32_t msu_ev, msu_dto, msu_aw, msu_loop;
static uint16_t msu_late;         // times the data port got ahead of the card (shown in the menu)

// up to max bytes of a file into a ring (0 data, 1 audio) at byte position pos
// (even).  Whole sectors go straight from the card into the SRAM by hardware
// (0.22: a video in the .msu wants up to 1 MB/s; through this CPU it was 250
// KB/s at best); a file position inside a sector, and the file's last part
// sector, go through the scratch buffer.
static UINT msu_fill(FIL *f, uint32_t ring, uint32_t pos, UINT max)
{
	UINT n = 0, part = 512 - (f_tell(f) & 511);
	uint32_t rem = f_size(f) - f_tell(f);
	uint32_t base = ring ? MSU_ABUF : MSU_BIG ? MSU_DBIG : MSU_DBUF, mask = ring ? 0x7FFF : msu_ring - 1;
	if (part == 512 && max >= 512 && rem >= 512) {
		max &= ~511u;
		if (max > rem) max = rem & ~511u;
		f_read(f, (void *)(MSU_DIRECT | (ring << 27) | ((uint32_t)MSU_BIG << 26) | (pos & mask)), max, &n);
		return n;
	}
	if (max > part) max = part;
	f_read(f, scratch, max, &n);
	for (UINT i = 0; i < n; i += 2)
		tst_wr(base + ((pos + i) & mask), scratch[i] | (scratch[i + 1] << 8));
	return n;
}

static __attribute__((noinline)) void msu_set(uint32_t x) { MSU_CMD = x | (MSU_BIG ? 16 : 0); }

static void msu_stop(void)
{
	if (msu_on) f_close(&msu_fd);
	if (msu_aopen) f_close(&msu_fa);
	msu_on = msu_aopen = 0;
	MSU_CMD = 0;
}

// (rom: the ROM's size in the SRAM.  3.5 MB or less leaves 0x380000 up free,
// and the data ring is then those 256 KB: a quarter of a second of a video,
// so that a pause in the card's reading is not seen.  0.25 and 0.26 had 32 KB,
// one frame's worth.)
static void msu_start(uint32_t rom)
{
	msu_stop();
	if (sav_size > 0x10000 || f_open(&msu_fd, alt_path(rom_path, ".msu"), FA_READ) != FR_OK) return;
	msu_on = 1; msu_ev = MSU_EV; msu_dto = 0; msu_late = 0; sd_stream_slow = 0;
	msu_ring = rom <= MSU_DBIG ? 0x40000 : 0x8000;
	msu_set(1);
}

// the data ring: up to max bytes more, kept ahead of the port (whole words:
// msu_dto is even, so after a seek to an odd offset it starts a byte before
// the port).  If the port has got ahead of it (a video faster than the card),
// it skips on to the port instead of staying behind for good.
static void msu_data(int max)
{
	while (max > 0) {
		uint32_t dp = MSU_DP;
		if ((int32_t)(msu_dto - dp) < 0) { msu_dto = dp & ~511u; f_lseek(&msu_fd, msu_dto); msu_late++; }
		// (never less than a sector: a few odd bytes through the scratch
		// buffer would leave the file inside a sector, at an odd position)
		int room = (int)(msu_ring - 512) - (int)(msu_dto - dp);
		if (room < 512) return;
		UINT n = msu_fill(&msu_fd, 0, msu_dto, room < max ? room : max);
		if (!n) return;
		msu_dto += n; max -= n;
	}
}

// the audio ring: up to max bytes more, looping at the end if the game said repeat
static void msu_audio(int max)
{
	while (max > 0 && msu_aopen && !msu_aend) {
		int room = (int)(0x1FFF - ((msu_aw - MSU_AP) & 0x1FFF)) * 4 - 512;
		if (room < 512) return;
		UINT n = msu_fill(&msu_fa, 1, msu_aw * 4, room < max ? room : max) & ~3u;
		msu_aw += n / 4; max -= n;
		if (!n) {
			if (MSU_EV & (1u << 25)) f_lseek(&msu_fa, 8 + msu_loop * 4);
			else msu_aend = 1;
			max -= 4;
		}
		MSU_AW = (msu_aw & 0x1FFF) | (msu_aend ? 1u << 16 : 0);
	}
}

// back to a track's start (ring and player from 0), filled ahead
static void msu_rewind(void)
{
	f_lseek(&msu_fa, 8);
	msu_aend = 0; msu_aw = 0;
	MSU_AW = 1u << 17;
	msu_audio(8192);
}

static void msu_poll(void)
{
	if (!msu_on) return;
	uint32_t ev = MSU_EV, ch = ev ^ msu_ev;
	msu_ev = ev;
	if (ch & (1u << 31)) {                 // seek: fill from there, then ready
		msu_dto = MSU_DP & ~1u;
		f_lseek(&msu_fd, msu_dto);
		msu_data(0x8000);              // (32 KB before the game is told it is there; the rest follows)
		msu_set(1 | 2);
	}
	if (ch & (1u << 30)) {                 // track: open <game>-<n>.pcm ("MSU1", loop point, samples)
		char sfx[12]; uint32_t hdr[2]; UINT n;
		if (msu_aopen) f_close(&msu_fa);
		msu_aopen = 0;
		snprintf_(sfx, sizeof(sfx), "-%u.pcm", (unsigned)(ev & 0xFFFF));
		if (f_open(&msu_fa, alt_path(rom_path, sfx), FA_READ) == FR_OK) {
			if (f_read(&msu_fa, hdr, 8, &n) == FR_OK && n == 8 && hdr[0] == 0x3155534Du) {
				msu_aopen = 1; msu_loop = hdr[1];
				msu_rewind();
			}
			else f_close(&msu_fa);
		}
		msu_set(msu_aopen ? 1 | 4 : 1 | 4 | 8);
	}
	if ((ch & (1u << 29)) && (ev & (1u << 24)) && msu_aopen && msu_aend && ((msu_aw - MSU_AP) & 0x1FFF) == 0)
		msu_rewind();                      // played to the end, and played again: from the start
	// (the sound first, and all it has room for: a video that the card can't
	// keep up with must not starve it as well)
	msu_audio(32768);
	msu_data(32768);
}

// ------------------------------------------------------------ cartridge header
// MiSTer's Main (support/snes/snes.cpp): score the three possible header
// places by the first opcode at the reset vector and the header's own
// fields, then the ROM and save RAM sizes, the map and the region.
enum { H_MAPPER = 0x15, H_ROMTYPE = 0x16, H_ROMSIZE = 0x17, H_RAMSIZE = 0x18, H_REGION = 0x19,
       H_COMPANY = 0x1a, H_COMPLEMENT = 0x1c, H_CHECKSUM = 0x1e, H_RESET = 0x3c };

static FIL *hf;
static uint32_t h_skip, h_size;
static uint8_t file_byte(uint32_t a)
{
	uint8_t b = 0xFF; UINT n;
	if (a >= h_size) return 0xFF;
	f_lseek(hf, h_skip + a);
	f_read(hf, &b, 1, &n);
	return b;
}

static int score_header(uint32_t addr, uint8_t *h)
{
	UINT n;
	if (h_size < addr + 64) return 0;
	f_lseek(hf, h_skip + addr);
	if (f_read(hf, h, 64, &n) != FR_OK || n != 64) return 0;
	int score = 0;
	uint16_t rv = h[H_RESET] | (h[H_RESET + 1] << 8);
	uint16_t cs = h[H_CHECKSUM] | (h[H_CHECKSUM + 1] << 8);
	uint16_t cc = h[H_COMPLEMENT] | (h[H_COMPLEMENT + 1] << 8);
	uint8_t mapper = h[H_MAPPER] & ~0x10;
	if (rv < 0x8000) return 0;
	uint8_t op = file_byte((addr & ~0x7fffu) | (rv & 0x7fff));
	if (op == 0x78 || op == 0x18 || op == 0x38 || op == 0x9c || op == 0x4c || op == 0x5c) score += 8;
	if (op == 0xc2 || op == 0xe2 || op == 0xad || op == 0xae || op == 0xac || op == 0xaf || op == 0xa9 ||
	    op == 0xa2 || op == 0xa0 || op == 0x20 || op == 0x22) score += 4;
	if (op == 0x40 || op == 0x60 || op == 0x6b || op == 0xcd || op == 0xec || op == 0xcc) score -= 4;
	if (op == 0x00 || op == 0x02 || op == 0xdb || op == 0x42 || op == 0xff) score -= 8;
	if ((uint16_t)(cs + cc) == 0xffff && cs && cc) score += 4;
	if (addr == 0x007fc0 && mapper == 0x20) score += 2;
	if (addr == 0x00ffc0 && mapper == 0x21) score += 2;
	if (addr == 0x007fc0 && mapper == 0x22) score += 2;
	if (addr == 0x40ffc0 && mapper == 0x25) score += 2;
	if (h[H_COMPANY] == 0x33) score += 2;
	if (h[H_ROMTYPE] < 0x08) score++;
	if (h[H_ROMSIZE] < 0x10) score++;
	if (h[H_RAMSIZE] < 0x08) score++;
	if (h[H_REGION] < 14) score++;
	return score < 0 ? 0 : score;
}

// fills type (map_ctrl), romsz, ramsz, pal; 0 = no usable header
static __attribute__((noinline)) int detect(FIL *f, uint32_t skip, uint32_t size, uint8_t *type, uint8_t *romsz, uint8_t *ramsz, uint8_t *pal, uint8_t *chip, const char **why)
{
	uint8_t hl[64], hh[64], hx[64], *h;
	hf = f; h_skip = skip; h_size = size;
	int sl = score_header(0x007fc0, hl), sh = score_header(0x00ffc0, hh), sx = score_header(0x40ffc0, hx);
	if (sx) sx += 4;
	uint32_t addr;
	if (sl >= sh && sl >= sx) { addr = sl ? 0x007fc0 : 0; h = hl; }
	else if (sh >= sx) { addr = 0x00ffc0; h = hh; }
	else { addr = 0x40ffc0; h = hx; }
	if (!addr) { *why = "No SNES header found"; return 0; }

	uint8_t rs = h[H_RAMSIZE]; if (rs >= 0x09) rs = 0;
	uint8_t z = 15; uint32_t s = size - 1;
	if (!(s & 0xFF000000)) while (!(s & 0x1000000)) { z--; s <<= 1; }
	*type = (addr == 0x00ffc0) ? 1 : (addr == 0x40ffc0) ? 2 : 0;
	// special chips: Super FX, DSP-1..4 and OBC1 are built (MiSTer's type
	// codes); the others have no hardware here
	uint8_t m = h[H_MAPPER], t = h[H_ROMTYPE];
	*chip = 0;
	if (m == 0x23 && t >= 0x32 && t <= 0x35) { *why = "SA-1: not built"; return 0; }
	if ((m == 0x20 && t == 0xf3) || (m == 0x32 && (t == 0x43 || t == 0x45)) || (m == 0x3a && (t == 0xf5 || t == 0xf9)))
		{ *why = "CX4 / S-DD1 / SPC7110: not built"; return 0; }
	if (m == 0x30 && t == 0xf6) { *why = "ST010 / ST011: not built"; return 0; }
	if (m == 0x20 && (t == 0x13 || t == 0x14 || t == 0x15 || t == 0x1a) && addr == 0x007fc0) {
		// Super FX.  The save file's size: 32 KB, or what a new-style header
		// says (64 KB at most); a battery keeps the RAM in types 15 and 1A,
		// otherwise there is no save (rs 0).  (The Super FX itself always
		// gets 64 KB, as in MiSTer: see load_rom)
		*type = 0x70;
		rs = 5;
		if (h[H_COMPANY] == 0x33) { rs = file_byte(addr - 3); if (rs < 5 || rs > 6) rs = rs > 6 && rs < 9 ? 6 : 5; }
		if (t != 0x15 && t != 0x1a) rs = 0;
	}
	else if (m == 0x20 && t == 0x03) { *type |= 0x84; *chip = 1; }                    // DSP-1
	else if ((m == 0x21 && t == 0x03) || (m == 0x30 && t == 0x05 && h[H_COMPANY] != 0xb2) ||
	         (m == 0x31 && (t == 0x03 || t == 0x05))) { *type |= 0x80; *chip = 2; }   // DSP-1B
	else if (m == 0x20 && t == 0x05) { *type |= 0x90; *chip = 3; }                    // DSP-2
	else if (m == 0x30 && t == 0x05) { *type |= 0xA0; *chip = 4; }                    // DSP-3
	else if (m == 0x30 && t == 0x03) { *type |= 0xB0; *chip = 5; }                    // DSP-4
	else if (m == 0x30 && t == 0x25) *type |= 0xC0;                                   // OBC1
	*romsz = z;
	*ramsz = rs > 7 ? 7 : rs;              // up to 128 KB
	uint8_t reg = h[H_REGION];
	*pal = (reg >= 0x02 && reg <= 0x0C) || reg == 0x11;
	printf_("rom: header at %06X, type %02X, rom 2^%u KB, save %u KB, %s\n", (unsigned)addr, *type, *romsz,
	        *ramsz ? 1u << *ramsz : 0u, *pal ? "PAL" : "NTSC");
	return 1;
}

// The DSP-n chip's own ROM, from /snes (8192 bytes: 2048 x 3 program, 1024
// x 2 data, little-endian: dsp1.rom, dsp1b.rom, dsp2.rom, dsp3.rom,
// dsp4.rom as other emulators use them).  DSP-1 and 1B stand in for each
// other.
#define DSP_ROM     REG(0x27)
#define CC_DSPLD    (1u << 28)
static int dsp_load_file(const char *name)
{
	FIL f; UINT n;
	char p[32];
	snprintf_(p, sizeof(p), "/snes/%s.rom", name);
	if (f_open(&f, p, FA_READ) != FR_OK) return 0;
	if (f_size(&f) < 8192) { f_close(&f); return 0; }
	CORE_CFG = cfg_shadow | CC_DSPLD;
	CORE_CFG = cfg_shadow;
	uint32_t a = 0;
	while (a < 8192) {
		UINT want = 8192 - a > sizeof(scratch) ? sizeof(scratch) : 8192 - a;
		if (f_read(&f, scratch, want, &n) != FR_OK || !n) break;
		for (UINT i = 0; i < n; i++) DSP_ROM = scratch[i];
		a += n;
	}
	f_close(&f);
	printf_("dsp: %s, %u bytes\n", p, (unsigned)a);
	return a == 8192;
}
static const char *const dsp_names[6] = { "", "dsp1", "dsp1b", "dsp2", "dsp3", "dsp4" };
static int dsp_load(uint8_t chip)
{
	if (dsp_load_file(dsp_names[chip])) return 1;
	if (chip == 1) return dsp_load_file("dsp1b");
	if (chip == 2) return dsp_load_file("dsp1");
	return 0;
}

// work RAM power-on contents, MiSTer's default pattern
static void wram_fill(void)
{
	for (uint32_t a = 0; a < 0x20000; a += 2) {
		uint8_t lo = ((a >> 8) ^ (a >> 2)) & 1 ? 0x66 : 0x99;
		uint8_t hi = (((a + 1) >> 8) ^ ((a + 1) >> 2)) & 1 ? 0x66 : 0x99;
		tst_wr(WRAM_ADDR + a, lo | (hi << 8));
	}
}

static void console_restart(void)
{
	if (!rom_loaded) return;
	cfg_shadow = (cfg_shadow & ~CC_RUN) | CC_COLD;
	core_write();
	wram_fill();
	delay_ms(10);                      // the core clears its video and sound RAM meanwhile
	cfg_shadow &= ~CC_COLD;
	core_write();
	delay_ms(2);
	cfg_shadow |= CC_RUN;
	core_write();
}

// Load a .sfc/.smc file (a 512-byte copier header is skipped) to SRAM 0
static void draw_footer(const char *text, int warn);
static void flash_progress(const char *msg) { draw_footer(msg, 0); osd_update(); }

static int load_rom(const char *path)
{
	FIL f;
	status_msg[0] = 0;
	if (rom_loaded) sav_save();
	msu_stop();
	if (f_open(&f, path, FA_READ) != FR_OK) { strlcpy_(status_msg, "Can't open the file", sizeof(status_msg)); return 0; }
	uint32_t size = f_size(&f), skip = (size & 512) ? 512 : 0;
	size -= skip;
	if (size < 0x8000) { f_close(&f); strlcpy_(status_msg, "Not a SNES ROM", sizeof(status_msg)); return 0; }
	if (size > ROM_MAX + ROM_FLASH) { f_close(&f); strlcpy_(status_msg, "ROM too big (4 MB max)", sizeof(status_msg)); return 0; }
	uint8_t type, romsz, ramsz, pal, chip;
	const char *why = 0;
	if (!detect(&f, skip, size, &type, &romsz, &ramsz, &pal, &chip, &why)) { f_close(&f); strlcpy_(status_msg, why, sizeof(status_msg)); return 0; }

	// hold the console, clearing its memories
	rom_loaded = 0;
	flash_play_off();
	cfg_shadow = (cfg_shadow & ~CC_RUN) | CC_COLD;
	core_write();

	if (chip && !dsp_load(chip)) {
		f_close(&f);
		snprintf_(status_msg, sizeof(status_msg), "Put %s.rom in /snes", dsp_names[chip]);
		return 0;
	}

	// (past ROM_MAX: only a ROM of the full 4 MB is ever read there, see the
	// mirroring below, and that part goes in the flash)
	uint32_t full = size, tail = 0;
#ifdef SIMFLASH
	if (size > ROM_MAX) { tail = size - ROM_MAX; size = ROM_MAX; }
#else
	if (size > ROM_MAX) { if (size == ROM_MAX + ROM_FLASH) tail = ROM_FLASH; size = ROM_MAX; }
#endif
	f_lseek(&f, skip);
	uint32_t a = file_sram(&f, 0, size);
	if (a == size && tail && !flash_rom_tail(&f, tail, &why, flash_progress)) { f_close(&f); strlcpy_(status_msg, why, sizeof(status_msg)); return 0; }
	f_close(&f);
	if (a < size) { strlcpy_(status_msg, "Read error", sizeof(status_msg)); return 0; }
	size = full;
	printf_("rom: %s, %u KB%s\n", path, (unsigned)(size >> 10), skip ? ", header skipped" : "");

	// a size that isn't a power of two: the part above the highest power of
	// two repeats (as a power of two itself, the largest that fits)
	// the Super FX always has 64 KB of RAM, whatever the header says (Doom
	// and Star Fox 2 use all of it; MiSTer does not mask its address either)
	int gsu = (type & 0xF0) == 0x70;
	uint32_t c = (uint32_t)type | ((uint32_t)romsz << 8) | ((uint32_t)(gsu ? 6 : ramsz) << 12);
	uint32_t p2 = 1024u << romsz;
	if (size != p2) {
		uint32_t r = size - (p2 >> 1), rk = 0;
		while ((1024u << (rk + 1)) <= r && rk < 15) rk++;
		c |= CC_NP2 | (rk << 24);
	}
	rom_pal = pal;
	// (the Super FX's RAM is filled past the save, or all of it without one)
	sav_size = gsu ? 0x10000 : ramsz ? 1024u << ramsz : 0;
	wram_fill();
	if (sav_size) sav_load(ramsz ? path : 0); else sav_named = 0;
	sav_size = ramsz ? 1024u << ramsz : 0;

	cfg_shadow = (cfg_shadow & ~0x0F00FFFFu & ~CC_NP2) | c;
	core_write();
	delay_ms(10);                      // video and sound RAM cleared meanwhile
	cfg_shadow &= ~CC_COLD;
	core_write();
	delay_ms(2);
	if (path != rom_path) strlcpy_(rom_path, path, sizeof(rom_path));   // (the save and MSU-1 files go by it)
	msu_start(size);
	cfg_shadow |= CC_RUN;
	core_write();
	rom_loaded = 1;
	return 1;
}

// ------------------------------------------------------------ file list
// (0.24) Only the lines on the screen are held: a window of WIN entries of
// the folder, in the scratch buffer (loading a game overwrites it, and the
// list is read again when it next opens).  The folder is read through once
// each time the window moves, picking the entries next after (or before) a
// given one in the list's order: so a folder can hold any number of games.
// (Until 0.23 every name was kept, and a folder showed only what fitted in
// 3 KB, some 60 to 70 games.)
// An entry is a class (0 the parent folder / the other card, 1 a folder, 2 a
// game) and its name; the order is by class, then name without case.
#define WIN  13
#define SLOT 130                          // class, a name of up to FF_MAX_LFN, 0
#define SLOTP(i) ((char *)scratch + (i) * SLOT)
#define WKEY  SLOTP(WIN)                  // the entry the window is taken after / before
#define WCAND SLOTP(WIN + 1)              // the entry being looked at
#define FNAME(n) (SLOTP((n) - menu_top) + 1)
#define ISDIR(n) (SLOTP((n) - menu_top)[0] < 2)
static int menu_mode, menu_sel, menu_top;
static int file_count, wn, wrank;         // entries in the folder, in the window, before the window (forward)
static uint8_t wmode, wkeyed;             // 0 after the key, 1 from the key on, 2 before the key
static char cur_dir[128] = "/snes";

static const char *basename_(const char *p) { const char *s = strrchr(p, '/'); return s ? s + 1 : p; }

static char *mk_entry(char *e, int cls, const char *name) { e[0] = cls; strlcpy_(e + 1, name, SLOT - 1); return e; }
static int ecmp(const char *a, const char *b) { return a[0] != b[0] ? a[0] - b[0] : strcasecmp(a + 1, b + 1); }

static void win_add(int cls, const char *name)
{
	char *c = mk_entry(WCAND, cls, name);
	int i;
	file_count++;
	if (wkeyed) {
		int d = ecmp(c, WKEY);
		if (wmode == 2 ? d >= 0 : wmode ? d < 0 : d <= 0) { if (wmode != 2) wrank++; return; }
	}
	if (wmode != 2) {                     // the WIN smallest: the last one drops out
		for (i = wn; i > 0 && ecmp(c, SLOTP(i - 1)) < 0; i--) ;
		if (i >= WIN) return;
		if (wn < WIN) wn++;
		memmove(SLOTP(i + 1), SLOTP(i), (wn - 1 - i) * SLOT);
	}
	else {                                // the WIN largest: the first one drops out
		for (i = 0; i < wn && ecmp(c, SLOTP(i)) > 0; i++) ;
		if (wn < WIN) { memmove(SLOTP(i + 1), SLOTP(i), (wn - i) * SLOT); wn++; }
		else { if (!i) return; i--; memmove(SLOTP(0), SLOTP(1), i * SLOT); }
	}
	memcpy(SLOTP(i), c, SLOT);
}

// the top of a card: "", "/", "0:", "0:/", "1:", "1:/"
static int at_root(const char *p)
{
	if (p[0] && p[1] == ':') p += 2;
	return !p[0] || !strcmp(p, "/");
}
static int is_card_name(const char *n) { return (n[0] == '0' || n[0] == '1') && n[1] == ':' && !n[2]; }

// read the folder: the window becomes the entries after / from / before key
// (any entry, or one made in WKEY); without a key, the folder's first
static void win_load(const char *key, int mode)
{
	DIR d; FILINFO fi;
	wkeyed = key != 0; wmode = mode;
	if (key) memmove(WKEY, key, SLOT);
	file_count = wn = wrank = 0;
	if (!at_root(cur_dir)) win_add(0, "..");
	else if (card_ok[0] && card_ok[1]) {
		// at the top of a card: the other card is a folder too
		int here = (cur_dir[0] && cur_dir[1] == ':') ? cur_dir[0] - '0' : home_card;
		win_add(0, here ? "0:" : "1:");
	}
	if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) return;
	while (f_readdir(&d, &fi) == FR_OK && fi.fname[0]) {
		if (fi.fattrib & (AM_HID | AM_SYS)) continue;
		int dir = (fi.fattrib & AM_DIR) != 0;
		const char *ext = strrchr(fi.fname, '.');
		int match = ext && (!strcasecmp(ext, ".sfc") || !strcasecmp(ext, ".smc") || !strcasecmp(ext, ".bin"));
		if (!dir && !match) continue;
		win_add(dir ? 1 : 2, fi.fname);
	}
	f_closedir(&d);
}

// the window from the folder's first entry, or from the game called name on
static void win_start(const char *name)
{
	if (name) {
		win_load(mk_entry(WKEY, 2, name), 1);
		menu_top = wrank;
		if (wn) { menu_sel = menu_top; return; }
	}
	win_load(0, 0);
	menu_sel = menu_top = 0;
}

// ------------------------------------------------------------ menu
// The pages: M_MAIN, and three it leads to.  A page is a list of lines, each a
// setting from opts or one of the I_ lines; | RULE draws a rule under it.
enum { M_MAIN, M_CTRL, M_PIC, M_SND, M_FILES };
enum { I_GAME = N_OPT, I_RESET, I_CTRL, I_PIC, I_SND, I_DEFAULT, I_BACK, I_BTN0, I_END = 0x7F, RULE = 0x80 };
static const uint8_t pg_main[] = { I_GAME, I_RESET | RULE, I_CTRL, I_PIC, I_SND | RULE, O_REGION, O_FXT, O_TIMING, O_VGA | RULE, O_AUTO, I_BACK, I_END };
static const uint8_t pg_ctrl[] = { O_MDPAD, O_SWAP, O_AUTOFIRE | RULE, I_BTN0, I_BTN0 + 1, I_BTN0 + 2, I_BTN0 + 3, I_BTN0 + 4, I_BTN0 + 5,
                                   I_BTN0 + 6, (I_BTN0 + 7) | RULE, I_DEFAULT, I_BACK, I_END };
static const uint8_t pg_pic[]  = { O_F256, O_ASPECT, O_BLEND, O_SCAN | RULE, O_HX, O_HY, O_RX, O_RY | RULE, I_BACK, I_END };
static const uint8_t pg_snd[]  = { O_HDMIA, O_LOWPASS, O_MSUVOL, O_STEREO | RULE, I_BACK, I_END };
static const uint8_t *const pages[4] = { pg_main, pg_ctrl, pg_pic, pg_snd };
static const char *const page_names[4] = { 0, "Controls", "Picture", "Sound" };
static int cur_item(void);
// Controls page, Enter on a SNES button: the next pad button pressed becomes
// its button.  1 waiting for every button up (the fire that chose the line),
// 2 listening, 3 waiting for that button up again
static uint8_t cap_state;

// a selected name too long for its line scrolls: a pause, along to its end,
// a pause, back to the start
static int scroll_t, scroll_on;
static const char *scrolled(const char *s, int room)
{
	int max = (int)strlen(s) - room;
	if (max <= 0) return s;
	scroll_on = 1;
	if (scroll_t > max + 10) scroll_t = 0;
	int pos = scroll_t < 5 ? 0 : scroll_t - 5;
	return s + (pos > max ? max : pos);
}

static int cur_item(void) { return menu_mode == M_FILES ? I_END : pages[menu_mode][menu_sel] & 0x7F; }

static void draw_title(const char *page)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", page ? page : VERSION);
	// (0.36: the main page credits the porter; the others name the machine)
	const char *r = page ? MACHINE : "by Tyke";
	int n = strlen(line);
	while (n < OSD_COLS - 1 - (int)strlen(r)) line[n++] = ' ';
	strlcpy_(line + n, r, sizeof(line) - n);
	osd_print(0, line, 0);
	osd_style(0, ST_TITLE);
}

static void draw_footer(const char *text, int warn)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", text);
	osd_print(15, line, 0);
	osd_style(15, warn ? ST_WARN : ST_FOOT);
}

static void draw_menu(void)
{
	char v[40];
	osd_clear();
	scroll_on = 0;
	if (menu_mode != M_FILES) {
		const uint8_t *pg = pages[menu_mode];
		int it = cur_item();
		draw_title(page_names[menu_mode]);
		for (int i = 0; pg[i] != I_END; i++) {
			int x = pg[i] & 0x7F, sel = i == menu_sel, l = 1 + i;
			if (x < N_OPT) {
				const opt_t *o = &opts[x]; uint8_t val = *o->var;
				const char *t = o->names ? o->names[val] : val ? "on" : "off";
				if (x == O_SWAP) t = val ? "left port" : "right port";
				if (x == O_REGION && !val) t = rom_pal ? "Auto: PAL" : "Auto: NTSC";
				if (x == O_VGA && !val) t = next_rgb == 1 ? "as Next: RGB" : "as Next: 31 kHz";
				char pv[6];
				if (x >= O_HX) {   // (0.39) the position, -50..+50
					int d = val - 50;
					if (d) snprintf_(pv, sizeof(pv), "%c%d", d > 0 ? '+' : '-', d > 0 ? d : -d); else strcpy(pv, "0");
					t = pv;
				}
				if (x == O_ASPECT && !hdmi720) { osd_item(l, o->icon, o->label, "4:3 (480p)", 0, 0); osd_style(l, ST_DIM); }
				else osd_item(l, o->icon, o->label, t, sel, 1);
				// (the RGB lines are dimmed unless the VGA connector gives 15 kHz RGB)
				if ((x == O_RX || x == O_RY) && !sel && !video_rgb()) osd_style(l, ST_DIM);
			}
			else if (x == I_GAME) {
				const char *g = rom_path[0] ? basename_(rom_path) : "none";
				osd_item(l, IC_KICK, "Game", sel ? scrolled(g, 23) : g, sel, 0);
			}
			else if (x >= I_BTN0)
				osd_item(l, IC_JOYSTICK, snes_btn_names[x - I_BTN0],
				         sel && (cap_state == 1 || cap_state == 2) ? "press a button" : pad_btn_names[btn_src[x - I_BTN0]], sel, 1);
			else {
				static const char *const names[6] = { "Reset console", "Controls", "Picture", "Sound", "Default buttons", "Back" };
				static const char *const hints[3] = { "pads, buttons", "size, scanlines", "filter, volume" };
				osd_item(l, x == I_BACK ? IC_EXIT : x == I_RESET || x == I_DEFAULT ? IC_RESET : x == I_CTRL ? IC_JOYSTICK : x == I_PIC ? IC_VIDEO : IC_AUDIO,
				         x == I_BACK && menu_mode == M_MAIN ? "Exit menu" : names[x - I_RESET], x >= I_CTRL && x <= I_SND ? hints[x - I_CTRL] : 0, sel, 0);
			}
			if (pg[i] & RULE) osd_rule(l);
		}
		if (menu_mode == M_MAIN && !sd_mounted) draw_footer("No SD card / FAT32", 1);
		else if (menu_mode == M_MAIN && status_msg[0]) draw_footer(status_msg, 1);
		else if (menu_mode == M_MAIN && !rom_loaded) draw_footer("Choose a game in /snes", 0);
		else draw_footer(it >= I_BTN0 ? "\x1e \x1f change  Enter: listen" : it >= O_HX && it < N_OPT ? "\x1e \x1f move  Enter: middle" : it < N_OPT ? "\x1e \x1f change   Esc back" : "Enter select   Esc back", 0);
	}
	else {
		draw_title("Choose a game");
		for (int i = 0; i < 13; i++) {
			int n = menu_top + i;
			if (i >= wn) break;
			const char *ic = ISDIR(n) ? (strcmp(FNAME(n), "..") ? IC_FOLDER : IC_PARENT) : IC_KICK;
			const char *nm = !strcmp(FNAME(n), "..") ? "Parent folder" :
			                 is_card_name(FNAME(n)) ? (FNAME(n)[0] == '0' ? "SD card 0" : "SD card 1") : FNAME(n);
			if (n == menu_sel) {
				// (28 columns; the copy keeps the tail off the scroll bar's column)
				strlcpy_(v, scrolled(nm, 28), 29);
				nm = v;
			}
			osd_item(2 + i, ic, nm, 0, n == menu_sel, 0);
		}
		osd_scrollbar(2, 13, menu_top, 13, file_count);
		snprintf_(v, sizeof(v), " %s", cur_dir[0] ? cur_dir : "/");
		osd_print(1, v, 0);
		osd_style(1, ST_DIM);
		osd_rule(1);
		if (!file_count) osd_item(3, 0, "No games here", 0, 0, 0);
		draw_footer(".sfc .smc cartridges", 0);
	}
	osd_update();
}

static void menu_open(void)
{
	input_release_all();
	menu_mode = M_MAIN; menu_sel = 0;
	status_msg[0] = 0;
	// MSU-1 running: how the card is doing, for reports (a video wants 1.2 MB/s)
	if (msu_on) snprintf_(status_msg, sizeof(status_msg), "MSU-1: card %s, late %u", sd_stream_slow ? "slow" : "fast", msu_late);
	osd_show(1);
	core_write();
	draw_menu();
}

static void menu_close(void) { cap_state = 0; osd_show(0); pads_hold = 1; core_write(); }

static void open_files(void)
{
	menu_mode = M_FILES;
	// start in the folder of the current game
	if (rom_path[0]) {
		strlcpy_(cur_dir, rom_path, sizeof(cur_dir));
		char *s = strrchr(cur_dir, '/'); if (s) *s = 0;
		DIR d; if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) strcpy(cur_dir, "/snes"); else f_closedir(&d);
	}
	// from the current game on (or wherever its name would come)
	win_start(rom_path[0] ? basename_(rom_path) : 0);
}

static __attribute__((noinline)) void menu_key(int k)
{
	scroll_t = 0;
	if (cap_state) { cap_state = 0; draw_menu(); return; }   // listening for a pad button: any key cancels
	if (menu_mode != M_FILES) {
		const uint8_t *pg = pages[menu_mode];
		int n = 0, it = cur_item();
		while (pg[n] != I_END) n++;
		switch (k) {
		case MK_UP: case MK_DOWN:
			// (round the page; the aspect ratio's line is passed over at 480p)
			do menu_sel = (menu_sel + (k == MK_UP ? n - 1 : 1)) % n; while (cur_item() == O_ASPECT && !hdmi720);
			break;
		case MK_ESC: case MK_BACK:
		back:
			if (menu_mode == M_MAIN) { menu_close(); return; }
			menu_sel = menu_mode + 1; menu_mode = M_MAIN;      // (onto the line that led to the page)
			break;
		default:
			if (it < N_OPT) {
				const opt_t *o = &opts[it];
				// (0.39) the position stops at its ends, and Enter puts it back in the middle
				if (it >= O_HX) *o->var = k == MK_ENTER ? 50 : k == MK_LEFT ? (*o->var ? *o->var - 1 : 0) : (*o->var < 100 ? *o->var + 1 : 100);
				else *o->var = (*o->var + (k == MK_LEFT ? o->n - 1 : 1)) % o->n;
				if (o->act & A_CORE)  core_write();
				if (o->act & A_VIDEO) set_video();
				if (o->act & A_PADS)  pad_map_write();
				cfg_save();
				if (o->act & A_RESTART) console_restart();
			}
			else if (it >= I_BTN0) {
				uint8_t *b = &btn_src[it - I_BTN0];
				if (k == MK_ENTER) { cap_state = 1; break; }   // listen for a pad button
				*b = (*b + (k == MK_LEFT ? 7 : 1)) & 7;
				pad_map_write(); cfg_save();
			}
			else if (k == MK_LEFT) break;
			else if (it == I_GAME) open_files();
			else if (it >= I_CTRL && it <= I_SND) { menu_mode = M_CTRL + it - I_CTRL; menu_sel = 0; }
			else if (k != MK_ENTER) break;
			else if (it == I_RESET) { console_reset(); menu_close(); return; }
			else if (it == I_DEFAULT) { memcpy(btn_src, btn_default, 8); pad_map_write(); cfg_save(); }
			else goto back;
			break;
		}
	}
	else {
		switch (k) {
		// (the window follows the selection: a line at a time, or a page)
		case MK_UP:
			if (menu_sel <= 0) break;
			if (--menu_sel < menu_top) {
				int e = menu_top + wn - 1;
				win_load(SLOTP(wn - 1), 2); menu_top = e - wn;
				if (wn < WIN) { win_load(0, 0); menu_top = 0; }   // (a short window near the top: show all it can)
			}
			break;
		case MK_DOWN:
			if (menu_sel >= file_count - 1) break;
			if (++menu_sel >= menu_top + wn) { win_load(SLOTP(0), 0); menu_top++; }
			break;
		case MK_LEFT:
			if (menu_top < WIN) win_start(0);
			else { win_load(SLOTP(0), 2); menu_top -= wn; menu_sel = menu_top; }
			break;
		case MK_RIGHT:
			if (menu_top + wn < file_count) { menu_top += wn; win_load(SLOTP(wn - 1), 0); menu_sel = menu_top; }
			else if (file_count) menu_sel = file_count - 1;
			break;
		case MK_ESC: case MK_BACK: menu_mode = M_MAIN; menu_sel = 0; break;
		case MK_ENTER:
			if (!file_count) break;
			if (ISDIR(menu_sel)) {
				if (!strcmp(FNAME(menu_sel), "..")) { char *s = strrchr(cur_dir, '/'); if (s) *s = 0; }
				else if (is_card_name(FNAME(menu_sel))) strlcpy_(cur_dir, FNAME(menu_sel), sizeof(cur_dir));
				else { strlcat_(cur_dir, "/", sizeof(cur_dir)); strlcat_(cur_dir, FNAME(menu_sel), sizeof(cur_dir)); }
				win_start(0);
			}
			else {
				static char path[PATH_LEN];   // (static: load_rom's calls go deep)
				snprintf_(path, sizeof(path), "%s/%s", cur_dir, FNAME(menu_sel));
				draw_footer("Loading...", 0); osd_update();
				if (load_rom(path)) {
					strlcpy_(rom_path, path, sizeof(rom_path));
					cfg_save();
					menu_mode = M_MAIN;
					menu_close();
					return;
				}
				menu_mode = M_MAIN; menu_sel = 0;
			}
			break;
		default:
			// a letter: to the first game from that letter on
			if (k > 0 && k < 0x100) { char l[2] = { (char)k, 0 }; win_start(l); }
			break;
		}
	}
	draw_menu();
}

// The menu with a joystick: directions move (repeating while held),
// fire 1 = Enter, fire 2 = back.  Either port.
static void joy_menu_poll(void)
{
	static uint32_t prev, t_next;
	uint32_t in = INPUTS, j = (in & 0x3F) | ((in >> 8) & 0x3F);   // {fire2, fire1, up, down, left, right}
	uint32_t now = millis(), pressed = j & ~prev;
	if (pressed & 0x08) input_menu_push(MK_UP);
	if (pressed & 0x04) input_menu_push(MK_DOWN);
	if (pressed & 0x02) input_menu_push(MK_LEFT);
	if (pressed & 0x01) input_menu_push(MK_RIGHT);
	if (pressed & 0x10) input_menu_push(MK_ENTER);
	if (pressed & 0x20) input_menu_push(MK_ESC);
	if (pressed & 0x0F) t_next = now + 400;
	else if ((j & 0x0C) && (int32_t)(now - t_next) >= 0) {     // up/down repeat
		input_menu_push((j & 0x08) ? MK_UP : MK_DOWN);
		t_next = now + 80;
	}
	prev = j;
}

// ------------------------------------------------------------ main
// the card with /snes becomes the default drive (its own function, so main's
// stack frame doesn't keep the FILINFO for good)
static __attribute__((noinline)) void pick_home_card(void)
{
	FILINFO fi;
	int has0 = card_ok[0] && f_stat("0:/snes", &fi) == FR_OK;
	int has1 = card_ok[1] && f_stat("1:/snes", &fi) == FR_OK;
	home_card = (!has0 && has1) || (!card_ok[0] && card_ok[1]);
	f_chdrive(home_card ? "1:" : "0:");
	printf_("sd: SD0 %s, SD1 %s; /snes on SD%d\n", card_ok[0] ? (has0 ? "with /snes" : "mounted") : "none",
	        card_ok[1] ? (has1 ? "with /snes" : "mounted") : "none", home_card);
}

// Start + Z on a 6-button Mega Drive pad (either port, with "Mega Drive pads"
// on) opens and closes the menu.  The console sees no pad while the menu is
// open, nor afterwards until every button is up, so the press that closes the
// menu does nothing in the game.
static void pad_menu_poll(void)
{
	static uint8_t was;
	uint32_t r = JOY_RAW;
	r = (r | (r >> 11)) & 0x7FF;         // {start, A, X, Y, Z, fire 2, fire 1, up, down, left, right}
	uint8_t on = (r & 0x440) == 0x440;   // Start and Z
	if (on && !was) { input_menu_toggle(); pads_hold = 1; core_write(); }
	was = on;
	if (pads_hold && !osd_visible() && !r) { pads_hold = 0; core_write(); }
}

// The Controls page listening for a pad button (either port): the first one
// pressed, of B C A X Y Z Start Mode, becomes the selected SNES button's
// (any key gives up: menu_key)
static void capture_poll(void)
{
	static const uint8_t bit[8] = { 4, 5, 9, 8, 7, 6, 10, 11 };   // pad buttons 0..7 in r
	uint32_t raw = JOY_RAW;
	// {mode, start, A, X, Y, Z, fire 2, fire 1}, directions left out
	uint32_t r = ((raw | raw >> 11) & 0x7F0) | ((raw >> 11 | raw >> 12) & 0x800);
	if (cap_state != 2) {
		if (r) return;
		cap_state = cap_state == 1 ? 2 : 0;
	}
	else {
		if (!r) return;
		for (int i = 0; i < 8; i++) if ((r >> bit[i]) & 1) { btn_src[cur_item() - I_BTN0] = i; break; }
		pad_map_write(); cfg_save();
		cap_state = 3;
	}
	draw_menu();
}

int main(void)
{
	POST = 0x01;
	printf_("\n" VERSION " " MACHINE "\n");
	CORE_CFG = 0;
	set_video();
	osd_show(0);
	input_init();

	for (int tries = 0; tries < 3 && !card_ok[0]; tries++) {
		card_ok[0] = f_mount(&fs[0], "0:", 1) == FR_OK;
		if (!card_ok[0]) delay_ms(200);
	}
	card_ok[1] = f_mount(&fs[1], "1:", 1) == FR_OK;
	sd_mounted = card_ok[0] | card_ok[1];
	pick_home_card();
#ifdef SIMFLASH
	flash_guard_test();
#endif
	POST = sd_mounted ? 0x02 : 0x42;
	if (sd_mounted) { next_cfg_load(); cfg_load(); }
	set_video();
	core_write();
	pad_map_write();

	if (sd_mounted && autoload && rom_path[0] && load_rom(rom_path)) ;
	else menu_open();

	uint16_t pad_prev = 0;
	for (;;) {
		input_poll();
		// (not while the menu's game list has the scratch buffer)
		if (!(osd_visible() && menu_mode == M_FILES)) {
			if (rom_loaded) sav_poll();
			msu_poll();
		}
		POST = 0x80 | ((millis() >> 9) & 0x3F);
		pad_menu_poll();
		if (input_take_menu_toggle()) { if (osd_visible()) menu_close(); else menu_open(); }
		if (input_take_reset()) console_reset();
		if (osd_visible()) {
			if (cap_state) capture_poll(); else joy_menu_poll();
			int k; while ((k = input_menu_key())) menu_key(k);
			static uint32_t scroll_next;
			if (scroll_on && osd_visible() && (int32_t)(millis() - scroll_next) >= 0) {
				scroll_next = millis() + 220;
				scroll_t++;
				draw_menu();
			}
		}
		uint16_t p = input_pad();
		if (p != pad_prev) { pad_prev = p; core_write(); }
	}
}
