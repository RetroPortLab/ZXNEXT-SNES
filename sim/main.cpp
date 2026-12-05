// SNESNext Verilator harness: clk_sys, clk_snes (half of it, edges aligned),
// clk_pix and the 720p clock in their real ratios, SD card model on a FAT image, UART console, VGA frame capture.
//   Vtb sd.img [max_ms]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <string>
#include "Vtb.h"
#include "Vtb___024root.h"
#include "verilated.h"
#include "hdmi_decode.h"
static Hdmi hdmi;

static Vtb *top;
static int pcm_max = 0;

// ------------------------------------------------------------ SD card
struct SdCard {
	int which = 0;                 // 0: SD0 (sd_cs_n), 1: SD1 (sd_cs1_n)
	FILE *img = nullptr;
	bool cs_prev = true, sclk_prev = false, pend = true;
	uint8_t rx = 0; int rx_bits = 0;
	uint8_t tx = 0xFF; int tx_bits = 0;
	std::vector<uint8_t> out;        // bytes queued to send
	uint8_t cmdbuf[6]; int cmdlen = 0;
	bool app = false, idle = true;
	// write state
	int wr_state = 0; uint32_t wr_lba = 0; int wr_count = 0; uint8_t wr_buf[512];
	uint64_t reads = 0, writes = 0;
	bool mb = false; uint32_t mb_lba = 0;           // CMD18 multi-block read in progress
	void queue_block(uint32_t lba) {
		// SD_PAUSE=period,bytes: every period-th block of a multi-block read keeps the host waiting bytes more (a card's pause)
		{ static int per = -1, len = 0; if (per < 0) { const char *e = getenv("SD_PAUSE"); per = 0; if (e) sscanf(e, "%d,%d", &per, &len); }
		  if (per && reads % per == per - 1) for (int i = 0; i < len; i++) queue(0xFF); }
		queue(0xFF); queue(0xFE);
		uint8_t b[512]; memset(b, 0, 512);
		fseek(img, (long)lba * 512, SEEK_SET); if (fread(b, 1, 512, img) != 512) {}
		for (int i = 0; i < 512; i++) queue(b[i]);
		queue_crc(b);
		reads++;
	}

	void queue(uint8_t b) { out.push_back(b); }
	bool bad_crc() { const char *e = getenv("SD_BADCRC"); return e && reads < (uint64_t)atoi(e); }   // test: first N blocks arrive damaged
	void queue_crc(const uint8_t *b) {
		uint16_t c = 0;
		for (int i = 0; i < 512; i++) { c ^= b[i] << 8; for (int k = 0; k < 8; k++) c = (c & 0x8000) ? (c << 1) ^ 0x1021 : c << 1; }
		if (bad_crc()) c ^= 1;
		queue(c >> 8); queue(c & 0xFF);
	}
	void command(uint8_t c, uint32_t arg) {
		queue(0xFF);                                    // NCR
		if (app) {
			app = false;
			if (c == 41) { idle = false; queue(0x00); return; }
			queue(idle ? 1 : 0); return;
		}
		switch (c) {
		case 0:  idle = true; queue(0x01); break;
		case 8:  queue(0x01); queue(0); queue(0); queue(1); queue(0xAA); break;
		case 55: app = true; queue(idle ? 1 : 0); break;
		case 58: queue(0x00); queue(0xC0); queue(0xFF); queue(0x80); queue(0x00); break;
		case 16: queue(0x00); break;
		case 17: {
			queue(0x00); queue(0xFF); queue(0xFE);
			uint8_t b[512]; memset(b, 0, 512);
			fseek(img, (long)arg * 512, SEEK_SET); if (fread(b, 1, 512, img) != 512) {}
			for (int i = 0; i < 512; i++) queue(b[i]);
			queue_crc(b);
			reads++;
			break; }
		case 18: queue(0x00); mb = true; mb_lba = arg; queue_block(mb_lba++); break;
		case 12: out.clear(); mb = false; queue(0xFF); queue(0x00); queue(0x00); queue(0x00); queue(0xFF); break;
		case 24: queue(0x00); wr_state = 1; wr_lba = arg; break;
		default: queue(0x04); break;                    // illegal command
		}
	}
	void byte_in(uint8_t b) {
		if (wr_state == 1) { if (b == 0xFE) { wr_state = 2; wr_count = 0; } return; }
		if (wr_state == 2) {
			if (wr_count < 512) wr_buf[wr_count] = b;
			if (++wr_count == 514) {
				fseek(img, (long)wr_lba * 512, SEEK_SET); fwrite(wr_buf, 1, 512, img); fflush(img);
				writes++;
				queue(0x05); queue(0x00); queue(0x00); queue(0xFF);
				wr_state = 0;
			}
			return;
		}
		if (cmdlen == 0 && (b & 0xC0) != 0x40) return;
		cmdbuf[cmdlen++] = b;
		if (cmdlen == 6) {
			cmdlen = 0;
			command(cmdbuf[0] & 0x3F, (cmdbuf[1] << 24) | (cmdbuf[2] << 16) | (cmdbuf[3] << 8) | cmdbuf[4]);
		}
	}
	void load_tx() {
		if (out.empty() && mb) queue_block(mb_lba++);
		if (!out.empty()) { tx = out.front(); out.erase(out.begin()); } else tx = 0xFF;
		tx_bits = 0;
	}
	// called every clk_sys cycle
	void tick() {
		bool cs = (which ? top->sd_cs1_n : top->sd_cs_n) || !img, sclk = top->sd_sclk;
		if (cs) { cmdlen = 0; rx_bits = 0; cs_prev = cs; sclk_prev = sclk; return; }   // (MISO idles high: main loop)
		if (cs_prev && !cs) { rx_bits = 0; load_tx(); }
		if (!sclk_prev && sclk) {                       // rising: sample MOSI
			rx = (rx << 1) | (top->sd_mosi & 1);
			if (++rx_bits == 8) { rx_bits = 0; byte_in(rx); }
		}
		if (sclk_prev && !sclk) {                       // falling: next MISO bit
			if (++tx_bits == 8) load_tx();
		}
		// SD_DELAY: the card's bit arrives a clk_sys period (23 ns) late, as a slow card on a real board
		{ static bool dly = getenv("SD_DELAY") != 0; bool m = (tx >> (7 - tx_bits)) & 1; if (dly) { top->sd_miso = pend; pend = m; } else top->sd_miso = m; }
		cs_prev = cs; sclk_prev = sclk;
	}
} sd, sd1;

// ------------------------------------------------------------ UART (115200 @ 43.182 MHz: 375 clocks a bit)
struct Uart {
	int state = -1; int cnt = 0; uint8_t byte = 0; bool prev = true;
	std::string line;
	void tick() {
		bool tx = top->uart_tx;
		if (state < 0) { if (prev && !tx) { state = 0; cnt = 375 + 187; byte = 0; } }
		else if (--cnt == 0) {
			if (state < 8) { byte |= (tx ? 1 : 0) << state; state++; cnt = 375; }
			else {
				state = -1;
				if (byte == '\n') { printf("[fw] %s\n", line.c_str()); fflush(stdout); line.clear(); }
				else if (byte != '\r') line += (char)byte;
			}
		}
		prev = tx;
	}
} uart;

// ------------------------------------------------------------ HDMI structure check (clk_pix)
// control tokens on channel 0 carry {vsync, hsync}; count lines and video
// pixels per frame as a sink would see them
struct HdmiCheck {
	// per line: did video data come, and was it preceded by an 8-cycle video
	// preamble (ch1 CTL=01, ch2 CTL=00) and a 2-cycle video guard?
	int ctrl[1024]; int pre = 0, guard = 0; bool in_video = false; int frames = 0;
	int lines_video = 0, lines_ok = 0, lines_de = 0; bool de_p = false;
	HdmiCheck() { for (int i = 0; i < 1024; i++) ctrl[i] = -1; ctrl[0b1101010100] = 0; ctrl[0b0010101011] = 1; ctrl[0b0101010100] = 2; ctrl[0b1010101011] = 3; }
	// sync as a sink decodes it: channel 0's control or TERC4 symbols carry
	// {vsync, hsync} (wire level; low = in the pulse for 480p)
	long clk = 0, hs_fall = -1, vs_fall = -1; int hsv = 1, vsv = 1;
	int hcount = 0, hper_min = 99999, hper_max = 0, hw_min = 99999, hw_max = 0, vs_w = 0, vs_off = -1, sframes = 0;
	long vs_lines_start = 0; int last_w = 0;
	void sync_tick(int q0) {
		clk++;
		int sym = -1;
		if (ctrl[q0] >= 0) sym = ctrl[q0];
		else { static int t4[1024]; static bool init = false;
			if (!init) { static const char *t[16] = {"1010011100","1001100011","1011100100","1011100010","0101110001","0100011110",
				"0110001110","0100111100","1011001100","0100111001","0110011100","1011000110","1010001110","1001110001","0101100011","1011000011"};
				for (int i = 0; i < 1024; i++) t4[i] = -1;
				for (int k = 0; k < 16; k++) { int v = 0; for (int b = 0; b < 10; b++) v = (v << 1) | (t[k][b] - '0'); t4[v] = k; }
				init = true; }
			if (t4[q0] >= 0 && !(q0 == 0b1011001100)) sym = t4[q0] & 3; }
		if (sym < 0) return;                       // video: syncs hold
		int h = sym & 1, v = (sym >> 1) & 1;
		if (hsv && !h) { if (hs_fall >= 0) { int p = clk - hs_fall; if (sframes == 15 && p != 858) printf("[sync] line %d period %d pulse-before %d\n", hcount, p, last_w); if (p < hper_min) hper_min = p; if (p > hper_max) hper_max = p; } hs_fall = clk; hcount++; }
		if (!hsv && h && hs_fall >= 0) { int w = clk - hs_fall; last_w = w; if (w < hw_min) hw_min = w; if (w > hw_max) hw_max = w; }
		if (vsv && !v) {
			if (sframes < 30 && vs_fall >= 0) printf("[sync] frame %d: %d hsyncs, h period %d-%d, h pulse %d-%d, vsync %ld clocks before was %d wide, vsync starts %ld clocks after an hsync\n",
				sframes, hcount, hper_min, hper_max, hw_min, hw_max, clk - vs_fall, vs_w, clk - hs_fall);
			sframes++; vs_fall = clk; hcount = 0; hper_min = 99999; hper_max = 0; hw_min = 99999; hw_max = 0;
		}
		if (!vsv && v) vs_w = clk - vs_fall;
		hsv = h; vsv = v;
	}
	void tick(int q0, int q1, int q2, bool de, bool vs) {
		sync_tick(q0);
		if (de && !de_p) lines_de++;
		de_p = de;
		bool isctrl = ctrl[q0] >= 0 && ctrl[q1] >= 0 && ctrl[q2] >= 0;
		bool vguard = q0 == 0b1011001100 && q1 == 0b0100110011 && q2 == 0b1011001100;
		if (isctrl) { if (ctrl[q1] == 1 && ctrl[q2] == 0) pre++; else pre = 0; guard = 0; in_video = false; return; }
		if (vguard) { guard++; return; }
		if (guard == 2 && !in_video) { lines_video++; if (pre == 8) lines_ok++; }
		if (guard) in_video = true;
		guard = 0; pre = 0;
	}
	void frame() {
		if (frames < 200) printf("[hdmi] tx act_h %d frame_h %d line_len %d act_w %d\n", (int)((top->dbg_tx >> 32) & 0x3FF), (int)((top->dbg_tx >> 22) & 0x3FF), (int)((top->dbg_tx >> 11) & 0x7FF), (int)(top->dbg_tx & 0x7FF));
		if (frames++ < 200) printf("[hdmi] frame: DE lines %d, video periods %d, with preamble+guard %d\n", lines_de, lines_video, lines_ok);
		lines_de = lines_video = lines_ok = 0;
	}
} hdmichk;

// ------------------------------------------------------------ VGA capture (clk_pix)
struct Video {
	int x = 0, y = 0, frames = 0; bool hs_prev = true, vs_prev = true, act_prev = false;
	std::vector<uint32_t> fb = std::vector<uint32_t>(858 * 525, 0);
	void save(const char *name) {
		FILE *f = fopen(name, "wb");
		fprintf(f, "P6\n858 525\n255\n");
		for (int i = 0; i < 858 * 525; i++) { uint32_t p = fb[i]; fputc(p >> 16, f); fputc(p >> 8, f); fputc(p, f); }
		fclose(f);
	}
	void tick() {
		bool hs = top->vga_hs, vs = top->vga_vs;     // active low
		if (vs_prev && !vs) { y = -36; frames++; hdmichk.frame(); }    // 480p: picture starts 36 lines after the sync starts
		if (hs_prev && !hs) { x = -122; y++; }        // and 122 clocks after the line's sync starts
		else x++;
		if (x >= 0 && x < 858 && y >= 0 && y < 525) fb[y * 858 + x] = (top->vga_r << 16) | (top->vga_g << 8) | top->vga_b;
		hs_prev = hs; vs_prev = vs;
	}
} video;

// 15 kHz RGB capture (misc[1]): composite sync on vga_hs, vga_vs high.  A
// low pulse longer than half a line is vertical sync.
struct Video15 {
	int x = 0, y = 0, frames = 0, low = 0; bool cs_prev = true, in_vs = false;
	std::vector<uint32_t> fb = std::vector<uint32_t>(1716 * 263, 0);
	void save(const char *name) {
		FILE *f = fopen(name, "wb");
		fprintf(f, "P6\n1716 263\n255\n");
		for (int i = 0; i < 1716 * 263; i++) { uint32_t p = fb[i]; fputc(p >> 16, f); fputc(p >> 8, f); fputc(p, f); }
		fclose(f);
	}
	void tick() {
		bool cs = top->vga_hs;
		if (!cs) low++;
		if (!cs_prev && cs) {
			if (low > 900 && !in_vs) { in_vs = true; y = -20; frames++;
				char fn[64]; snprintf(fn, sizeof fn, "rgb15_%03d.ppm", frames); if (frames % 10 == 0) save(fn); }
			else if (low < 900) in_vs = false;
			low = 0;
		}
		if (cs_prev && !cs) { x = 0; y++; } else x++;
		if (x < 1716 && y >= 0 && y < 263) fb[y * 1716 + x] = (top->vga_r << 16) | (top->vga_g << 8) | top->vga_b;
		cs_prev = cs;
	}
} video15;

// HDMI picture capture from the transmitter's input (DE + RGB, clk_vid)
struct HdCap {
	int x = 0, y = -1, w = 0, frames = 0; long gap = 0; bool de_prev = false;
	std::vector<uint32_t> fb = std::vector<uint32_t>(1280 * 720, 0);
	void tick(bool de, uint32_t rgb) {
		if (de && !de_prev) { if (gap > 5000) { if (y > 0) { if (top->hdmi720) hdmichk.frame(); if (++frames % 10 == 0) save(); } y = 0; } else y++; x = 0; }
		if (de) { if (x < 1280 && y >= 0 && y < 720) fb[y * 1280 + x] = rgb; x++; if (x > w) w = x; gap = 0; } else gap++;
		de_prev = de;
	}
	void save() {
		char fn[64]; snprintf(fn, sizeof fn, "hd_%03d.ppm", frames);
		int h = y + 1; if (h > 720) h = 720; int ww = w > 1280 ? 1280 : w;
		FILE *f = fopen(fn, "wb"); fprintf(f, "P6\n%d %d\n255\n", ww, h);
		for (int j = 0; j < h; j++) for (int i = 0; i < ww; i++) { uint32_t p = fb[j * 1280 + i]; fputc(p >> 16, f); fputc(p >> 8, f); fputc(p, f); }
		fclose(f); printf("[tb] HDMI frame %d: %d x %d -> %s\n", frames, ww, h, fn);
	}
} hdcap;

// The configuration flash (a Macronix MX25L256): plain SPI commands, the
// quad I/O read with its continuous ("performance enhance") mode, page
// program and erases.  It counts what it is asked to do, to check the
// hardware guard: nothing may be written below 0x01100000.
struct Flash {
	std::vector<uint8_t> mem;
	bool enh = false, wel = false;
	int wip = 0, psck = 0, pcs = 1;
	enum { CMD, ADDR1, OUT1, DIN, QADDR, QMODE, QDUMMY, QOUT, IDLE } ph = IDLE;
	int bits = 0, cnt = 0, obit = 0, onib = 0; uint8_t cmd = 0, pb = 0, cur = 0; uint32_t addr = 0; int abits = 0;
	std::vector<uint8_t> page; int dbits = 0;
	int n_prog = 0, n_erase = 0, n_low = 0, n_unknown = 0, n_qread = 0;
	Flash() : mem(32u << 20, 0xFF) {}
	uint8_t out1() {
		if (cmd == 0x9F) { static const uint8_t id[3] = { 0xC2, 0x20, 0x19 }; return id[cnt % 3]; }
		if (cmd == 0x05) { uint8_t v = 0x40 | (wel ? 2 : 0) | (wip ? 1 : 0); if (wip) wip--; return v; }
		if (cmd == 0x13) return mem[(addr + cnt) & (mem.size() - 1)];
		return 0;
	}
	void step(Vtb *top) {
		int cs = top->fl_cs_n, sck = top->fl_sck, io = top->fl_io_o;
		if (pcs && !cs) { bits = 0; cnt = 0; abits = 0; addr = 0; cmd = 0; page.clear(); dbits = 0; ph = enh ? QADDR : CMD; top->fl_drv = 0; }
		if (!cs && sck && !psck) {            // rising edge: the flash samples
			switch (ph) {
			case CMD:
				cmd = (cmd << 1) | (io & 1);
				if (++bits == 8) {
					if (cmd == 0x9F || cmd == 0x05 || cmd == 0x15) { ph = OUT1; obit = 0; cnt = 0; cur = out1(); }
					else if (cmd == 0x13 || cmd == 0x12 || cmd == 0x21 || cmd == 0xDC) ph = ADDR1;
					else if (cmd == 0x06) { wel = true; ph = IDLE; }
					else if (cmd == 0x04) { wel = false; ph = IDLE; }
					else if (cmd == 0xEC) { ph = QADDR; cnt = 0; }
					else if (cmd == 0xFF) ph = IDLE;
					else { n_unknown++; printf("[flash] COMMAND %02X\n", cmd); ph = IDLE; }
				}
				break;
			case ADDR1:
				addr = (addr << 1) | (io & 1);
				if (++abits == 32) { if (cmd == 0x13) { ph = OUT1; obit = 0; cnt = 0; cur = out1(); } else if (cmd == 0x12) ph = DIN; else ph = IDLE; }
				break;
			case DIN: { static uint8_t b; b = (b << 1) | (io & 1); if (++dbits % 8 == 0) page.push_back(b); break; }
			case QADDR: addr = (addr << 4) | (io & 15); if (++cnt == 8) { ph = QMODE; cnt = 0; } break;
			case QMODE: pb = (pb << 4) | (io & 15); if (++cnt == 2) { enh = ((pb >> 4) == ((~pb) & 15)); ph = QDUMMY; cnt = 0; } break;
			case QDUMMY: if (++cnt == 4) { ph = QOUT; onib = 0; n_qread++; if (n_qread < 60 || getenv("FLASHLOG")) printf("[flash] quad read %08X = %02X (enhance bits %02X)\n", addr, mem[addr & (mem.size() - 1)], pb); } break;
			default: break;
			}
		}
		if (!cs && !sck && psck) {            // falling edge: the flash drives
			if (ph == OUT1) { top->fl_drv = 1; top->fl_out = ((cur >> (7 - obit)) & 1) << 1; if (++obit == 8) { obit = 0; cnt++; cur = out1(); } }
			else if (ph == QOUT) { uint8_t v = mem[(addr + onib / 2) & (mem.size() - 1)]; top->fl_drv = 2; top->fl_out = (onib & 1) ? (v & 15) : (v >> 4); onib++; }
		}
		if (!pcs && cs) {                     // deselected: a program or an erase starts
			if (cmd == 0x12 && ph == DIN && dbits % 8 == 0 && !page.empty() && wel) {
				if (addr < 0x01100000) { n_low++; printf("[flash] PROGRAM BELOW THE FLOOR at %08X\n", addr); }
				for (size_t i = 0; i < page.size(); i++) mem[(addr & ~0xFFu) | ((addr + i) & 0xFF)] &= page[i];
				n_prog++; wel = false; wip = 2;
			}
			else if ((cmd == 0x21 || cmd == 0xDC) && abits == 32 && wel) {
				uint32_t sz = cmd == 0x21 ? 0x1000 : 0x10000, a0 = addr & ~(sz - 1);
				if (addr < 0x01100000) { n_low++; printf("[flash] ERASE BELOW THE FLOOR at %08X\n", addr); }
				for (uint32_t i = 0; i < sz; i++) mem[a0 + i] = 0xFF;
				printf("[flash] erase %u KB at %08X\n", sz >> 10, a0);
				n_erase++; wel = false; wip = 3;
			}
			top->fl_drv = 0; ph = IDLE;
		}
		psck = sck; pcs = cs;
	}
};

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	if (argc < 2) { fprintf(stderr, "usage: Vtb sd.img [max_ms]\n"); return 2; }
	sd.img = fopen(argv[1], "r+b");
	if (!sd.img) { perror(argv[1]); return 2; }
	sd1.which = 1;
	if (getenv("SD1")) { sd1.img = fopen(getenv("SD1"), "r+b"); if (!sd1.img) { perror(getenv("SD1")); return 2; } }
	double max_ms = argc > 2 ? atof(argv[2]) : 1000;
	top = new Vtb;
	top->reset = 1; top->clk_sys = 0; top->clk_snes = 0; top->clk_pix = 0; top->clk_vid = 0; top->sd_miso = 1;
	top->joy_pins = 0x3F; top->keyb_col_n = 0x7F;
	// FLASHBIT=file: the flash is simulated (clk_fl runs), with that file as
	// this core's bitstream in slot 8 (from its sync word less 48 bytes)
	Flash *flash = 0;
	top->clk_fl = 0; top->fl_drv = 0; top->fl_out = 15;
	if (getenv("FLASHBIT")) {
		flash = new Flash;
		FILE *bf = fopen(getenv("FLASHBIT"), "rb"); if (!bf) { perror("FLASHBIT"); return 2; }
		std::vector<uint8_t> b(4 << 20); size_t bn = fread(b.data(), 1, b.size(), bf); fclose(bf);
		size_t so = 0; while (so + 4 < bn && !(b[so] == 0xAA && b[so + 1] == 0x99 && b[so + 2] == 0x55 && b[so + 3] == 0x66)) so++;
		memcpy(&flash->mem[0x01100000], &b[so - 48], bn - (so - 48));
		if (getenv("FLASHTAIL")) {       // a ROM whose end (past 64 KB) is in the flash already
			FILE *rf = fopen(getenv("FLASHTAIL"), "rb"); if (!rf) { perror("FLASHTAIL"); return 2; }
			fseek(rf, 0x10000, SEEK_SET); size_t rn = fread(&flash->mem[0x01100000 + 0x220000 - 0x40000], 1, 0x40000, rf); fclose(rf);
			memcpy(&flash->mem[0x01100000 + 0x220000 - 0x41000], "SNESNext ROM end", 16); (void)rn;
		}
		if (getenv("FLASHJUNK")) memset(&flash->mem[0x01100000 + 0x220000 - 0x20000], 0x5A, 16);   // something else in the area
	}
	top->eval();
	// half periods in one time unit, in the clocks' real ratios (0.12):
	// clk_pix 27.000 MHz 132990, clk_sys 27 x 62/39 MHz 83655, 720p
	// 74.25 MHz 48360, flash 82.5 MHz 43524 (clk_snes: every second clk_sys
	// rising edge)
	const uint64_t HS = 83655, HP = 132990, HH = 48360, HF = 43524;
	uint64_t t = 0, sys_cycles = 0;
	int last_frames = 0;
	uint64_t next_sys = HS, next_pix = HP, next_hd = HH, next_fl = flash ? HF : ~0ull;
	for (;;) {
		uint64_t nt = next_sys < next_pix ? next_sys : next_pix;
		if (next_hd < nt) nt = next_hd;
		if (next_fl < nt) nt = next_fl;
		t = nt;
		if (t == next_fl) { top->clk_fl = !top->clk_fl; next_fl += HF; }
		bool hd = top->hdmi720;
		if (t == next_hd) {
			if (hd) {
				if (!top->clk_vid) { hdcap.tick(top->de_tx, top->rgb_tx); }
				static int hq0, hq1, hq2, hde;
				if (!top->clk_vid) { hq0 = top->tmds0; hq1 = top->tmds1; hq2 = top->tmds2; hde = top->de_tx; }
				top->clk_vid = !top->clk_vid;
				top->eval();
				if (top->clk_vid) { hdmichk.tick(hq0, hq1, hq2, hde, 0); hdmi.tick(hq0, hq1, hq2, 0, hde); }
			}
			next_hd += HH;
		}
		if (t == next_sys) {
			top->clk_sys = !top->clk_sys; next_sys += HS;
			if (top->clk_sys) top->clk_snes = !top->clk_snes;
			if (top->clk_sys) { sys_cycles++; if (sys_cycles == 20) top->reset = 0; }
		}
		static int pq0, pq1, pq2, pde, pvs;
		if (t == next_pix) { if (!top->clk_pix) { pq0 = top->tmds0; pq1 = top->tmds1; pq2 = top->tmds2; pde = top->de_tx; pvs = !top->vga_vs; video15.tick(); if (!hd) hdcap.tick(top->de_tx, top->rgb_tx); } top->clk_pix = !top->clk_pix; if (!hd) top->clk_vid = top->clk_pix; next_pix += HP; }
		top->eval();
		if (flash) flash->step(top);
		if (top->clk_sys && t + HS == next_sys) { if (top->sd_cs_n && top->sd_cs1_n) top->sd_miso = 1; sd.tick(); sd1.tick(); uart.tick(); if (top->pcm_ce) { int v = (int16_t)top->pcm_l; if (v < 0) v = -v; if (v > pcm_max) pcm_max = v; static FILE *af = fopen("audio.raw", "wb"); int16_t sv = (int16_t)top->pcm_l; fwrite(&sv, 2, 1, af); } }
		if (top->clk_pix && t + HP == next_pix) { video.tick(); if (!hd) { hdmichk.tick(pq0, pq1, pq2, pde, pvs); hdmi.tick(pq0, pq1, pq2, 0, pde); } }
		if (video.frames != last_frames) {
			last_frames = video.frames;
			double ms = sys_cycles / 42923.077;
			printf("[tb] %6.1f ms  frame %d  sd reads %llu  core_cfg %08X\n", ms, video.frames, (unsigned long long)sd.reads, top->core_cfg);
			fflush(stdout);
			char fn[64]; snprintf(fn, sizeof fn, "frame_%03d.ppm", video.frames); static int every = getenv("TB_EVERY") ? atoi(getenv("TB_EVERY")) : 10; if (video.frames % every == 0) video.save(fn);
		}
		// joystick test: hold up + fire 1 from 150 ms (pins active low: {p9,p6,p4,p3,p2,p1});
		// TB_RUN=ms,ms,...: press Run (both fire buttons) for 150 ms at those times instead
		// TB_JOY=ms:pins,ms:pins,...: the joystick pins (hex, active low) from each time on
		static const char *joy_at = getenv("TB_JOY");
		if (joy_at && sys_cycles % 4290 == 0) {
			double ms = sys_cycles / 42923.077; int want = 0x3F;
			for (const char *q = joy_at; *q; ) { double r = atof(q); const char *c = strchr(q, ':'); if (c && ms >= r) want = (int)strtol(c + 1, 0, 16); q = strchr(q, ','); if (!q) break; q++; }
			if (want != top->joy_pins) { top->joy_pins = want; printf("[tb] %.0f ms: joystick pins %02X\n", ms, want); }
		}
		static const char *run_at = getenv("TB_RUN");
		if (joy_at) ; else if (!run_at) { if (sys_cycles == (uint64_t)(150 * 42923)) { top->joy_pins = 0x3F & ~0x10 & ~0x01; printf("[tb] joystick: up + fire 1\n"); } }
		else if (sys_cycles % 4290 == 0) {
			double ms = sys_cycles / 42923.077; bool on = false;
			for (const char *q = run_at; *q; ) { double r = atof(q); if (ms >= r && ms < r + 150) on = true; q = strchr(q, ','); if (!q) break; q++; }
			uint8_t want = on ? (0x3F & ~0x30) : 0x3F;
			if (want != top->joy_pins) { top->joy_pins = want; printf("[tb] %.0f ms: Run %s\n", ms, on ? "down" : "up"); }
		}
		if (sys_cycles / 42923.077 > max_ms) break;
	}
	video.save("frame.ppm");
	if (flash) printf("[flash] %d programs, %d erases, %d quad reads; below the floor %d, unknown commands %d\n", flash->n_prog, flash->n_erase, flash->n_qread, flash->n_low, flash->n_unknown);
	{ // the cartridge's RAM (SRAM byte 0x3C0000 on), for the Super FX test cartridge
	  auto rb = [&](uint32_t o) { uint16_t w = top->rootp->tb__DOT__mem[(0x3C0000 + o) >> 1]; return (o & 1) ? w >> 8 : w & 0xFF; };
	  printf("[tb] cart RAM 0100: %02X %02X %02X %02X %02X %02X  2000: %02X %02X\n", rb(0x100), rb(0x101), rb(0x102), rb(0x103), rb(0x104), rb(0x105), rb(0x2000), rb(0x2001)); }
	{ // work RAM (SRAM byte 0x3E0000 on): the MSU-1 test cartridge's results
	  auto wb = [&](uint32_t o) { uint16_t w = top->rootp->tb__DOT__mem[(0x3E0000 + o) >> 1]; return (o & 1) ? w >> 8 : w & 0xFF; };
	  printf("[tb] WRAM 10:"); for (int i = 0x10; i < 0x16; i++) printf(" %02X", wb(i));
	  printf("  20:"); for (int i = 0x20; i < 0x24; i++) printf(" %02X", wb(i));
	  printf("  30: %02X %02X  FF: %02X\n[tb] WRAM 40:", wb(0x30), wb(0x31), wb(0xFF));
	  for (int i = 0x40; i < 0x50; i++) printf(" %02X", wb(i)); printf("\n"); }
	printf("[tb] audio: largest PSG sample %d\n", pcm_max);
	printf("[tb] hdmi: %llu packets, %llu bad ECC, %llu bad structure; ACR %llu (N %u CTS %u), audio %llu (%zu samples), AVI %llu, SPD %llu, audio infoframe %llu\n",
	       (unsigned long long)hdmi.packets, (unsigned long long)hdmi.bad_ecc, (unsigned long long)hdmi.bad_structure,
	       (unsigned long long)hdmi.types[1], hdmi.acr_n, hdmi.acr_cts, (unsigned long long)hdmi.types[2], hdmi.left.size(),
	       (unsigned long long)hdmi.types[0x82], (unsigned long long)hdmi.types[0x83], (unsigned long long)hdmi.types[0x84]);
	{ int mx = 0; for (auto v : hdmi.left) { int a = v < 0 ? -v : v; if (a > mx) mx = a; } printf("[tb] hdmi audio: largest sample %d\n", mx); }
	{ uint32_t p = video.fb[200 * 858 + 100 + 0]; int v = ((p >> 13) & 7) << 6 | ((p >> 21) & 7) << 3 | ((p >> 5) & 7);
	  printf("[tb] pixel (100,200) %06X -> palette low byte %02X\n", p, v & 0xFF); }
	top->final();
	delete top;
	return 0;
}
