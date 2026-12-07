// SNESNext Verilator testbench top: the core, the video block and a
// 2M x 16 asynchronous SRAM.  Clocks, SD card and capture are in main.cpp.
module tb
(
	input         clk_sys,
	input         clk_snes,
	input         clk_pix,
	input         clk_vid,      // = clk_pix in 480p; the 720p clock when hdmi720
	input         reset,

	output        sd_cs_n,
	output        sd_cs1_n,
	output        sd_sclk,
	output        sd_mosi,
	input         sd_miso,
	output        uart_tx,

	input   [5:0] joy_pins,
	input   [6:0] keyb_col_n,

	output  [7:0] vga_r, vga_g, vga_b,
	output        vga_hs, vga_vs,
	output        pcm_ce,
	output [15:0] pcm_l,
	output [31:0] core_cfg,
	output  [9:0] tmds0, tmds1, tmds2,
	output        de_tx,
	output [23:0] rgb_tx,
	output        hdmi720,
	output [41:0] dbg_tx,

	input         clk_fl,
	output        fl_cs_n,
	output        fl_sck,
	output  [3:0] fl_io_o,
	input   [3:0] fl_out,
	input   [1:0] fl_drv
);
assign tmds0 = video.tmds0;
assign tmds1 = video.tmds1;
assign tmds2 = video.tmds2;
assign de_tx = video.h_de;
assign rgb_tx = video.h_rgb;
// SW720: the HDMI mode is switched by the bench: 720p from 0.5 s, 480p from 0.8 s, 720p from 1.1 s
`ifdef SW720
integer swt = 0;
always @(posedge clk_sys) swt <= swt + 1;
wire m720_w = (swt > 21461538 && swt < 34338461) || swt > 47215384;
`else
wire m720_w = video_cfg[14] & ~misc[1];
`endif
assign hdmi720 = m720_w;
assign dbg_tx = {video.tx.act_h, video.tx.frame_h, video.tx.line_len, video.tx.act_w};

wire [20:0] sram_a;
wire [15:0] sram_dout, sram_din;
wire        sram_dout_en, sram_ce_n, sram_oe_n, sram_we_n, sram_ub_n, sram_lb_n;
reg  [15:0] mem [0:2097151];
assign sram_din = (~sram_ce_n & ~sram_oe_n) ? mem[sram_a] : 16'hFFFF;
reg we_d = 1;
always @(posedge clk_sys) begin
	we_d <= sram_we_n;
	if (~we_d & sram_we_n & ~sram_ce_n & sram_dout_en) begin
		if (~sram_ub_n) mem[sram_a][15:8] <= sram_dout[15:8];
		if (~sram_lb_n) mem[sram_a][7:0]  <= sram_dout[7:0];
	end
end

wire  [7:0] vr, vg, vb;
wire        vdot, vhde, vvde, vhs_t, vvs_t, vfield, vilace, vv224, vhires, io_osd, io_strobe;
wire [15:0] io_din, video_cfg, pcm_r;
wire  [9:0] dbg_snes_lines, dbg_lock_v;
wire [19:0] dbg_frame_clks;
wire [10:0] dbg_out_lines;
wire  [7:0] misc, keyb_row_n;

snesnext_core #(.FW_HEX("fw.hex")) core
(
	.clk_sys(clk_sys), .clk_snes(clk_snes), .reset(reset),
	.sram_a(sram_a), .sram_dout(sram_dout), .sram_dout_en(sram_dout_en), .sram_din(sram_din),
	.sram_ce_n(sram_ce_n), .sram_oe_n(sram_oe_n), .sram_we_n(sram_we_n), .sram_ub_n(sram_ub_n), .sram_lb_n(sram_lb_n),
	.sd_cs_n(sd_cs_n), .sd_cs1_n(sd_cs1_n), .sd_sclk(sd_sclk), .sd_mosi(sd_mosi), .sd_miso(sd_miso),
	.ps2_clk_in(2'b11), .ps2_dat_in(2'b11), .ps2_clk_low(), .ps2_dat_low(),
	.keyb_row_n(keyb_row_n), .keyb_col_n(keyb_col_n),
	.joy_pins(joy_pins), .joy_sel(), .buttons_n(3'b111), .uart_tx(uart_tx),
	.vid_r(vr), .vid_g(vg), .vid_b(vb), .vid_dotclk(vdot), .vid_hde(vhde), .vid_vde(vvde), .vid_hs(vhs_t), .vid_vs(vvs_t),
	.vid_field(vfield), .vid_interlace(vilace), .vid_v224(vv224), .vid_hires(vhires),
	.io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din),
	.audio_l(), .audio_r(), .pcm_l(pcm_l), .pcm_r(pcm_r), .pcm_ce(pcm_ce),
	.pal(), .misc(misc), .video_cfg(video_cfg),
	.vid_dbg1({2'd0, dbg_snes_lines, dbg_frame_clks}), .vid_dbg2({11'd0, dbg_lock_v, dbg_out_lines}),
	.flash_cs_n(fl_scs_n), .flash_sel(fl_ssel), .flash_miso(fl_di[1]),
	.clk_fl(clk_fl), .fq_mode(fq_mode), .fq_cs_n(fq_cs_n), .fq_sck(fq_sck), .fq_oe(fq_oe), .fq_do(fq_do), .fq_di(fl_di)
);
// the configuration flash's pins, as snesnext_top.v wires them; the flash
// itself is modelled in main.cpp
wire       fl_scs_n, fl_ssel, fq_mode, fq_cs_n, fq_sck;
wire [3:0] fq_oe, fq_do;
assign fl_cs_n = fq_mode ? fq_cs_n : fl_scs_n;
assign fl_sck  = fq_mode ? fq_sck : (sd_sclk & fl_ssel);
assign fl_io_o = fq_mode ? (fq_do | ~fq_oe) : {3'b111, sd_mosi};          // (pull-ups)
wire [3:0] fl_di = fl_drv[1] ? fl_out : {2'b11, fl_drv[0] ? fl_out[1] : 1'b1, fl_io_o[0]};
assign core_cfg = core.core_cfg;

reg [7:0] misc_d = 0;
always @(posedge clk_sys) begin misc_d <= misc; if (misc != misc_d) $display("[tb] misc %02x", misc); end

// every ~100 ms: console SRAM reads/writes
integer tr_n = 0, tr_rom = 0, tr_wr = 0, tr_wrd = 0;
always @(posedge clk_sys) begin
	if (core.st == 1 && core.who == 0) tr_rom <= tr_rom + 1;
	if (core.st == 1 && core.who == 1) tr_wrd <= tr_wrd + 1;
	if (core.st == 3 && core.who != 3) tr_wr <= tr_wr + 1;
	tr_n <= tr_n + 1;
	if (tr_n == 4292308) begin   // 100 ms of 42.923 MHz
		$display("[tb] snes: rom rd %0d, wram rd %0d, ram wr %0d; lines %0d, clocks %0d", tr_rom, tr_wrd, tr_wr, dbg_snes_lines, dbg_frame_clks);
		tr_n <= 0; tr_rom <= 0; tr_wr <= 0; tr_wrd <= 0;
	end
end

// frame locks: where the output counters were, and the frame's length
integer lk = 0;
always @(posedge clk_vid) if (video.sync_s[2] ^ video.sync_s[1]) begin
	lk <= lk + 1;
	if (lk < 40) $display("[tx] line_len %0d act_w %0d act_h %0d frame_h %0d cy %0d npk %0d", video.tx.line_len, video.tx.act_w, video.tx.act_h, video.tx.frame_h, video.tx.cy, video.tx.num_packets);
	if (lk < 40) $display("[lock] v %0d h %0d out lines %0d; snes frame %0d clocks %0d lines field %0d; v_tot %0d adj %0d",
		video.v, video.h, video.m_out, video.f_prev, video.n_prev, video.fld_prev, video.v_tot, video.adj);
end

// the control CPU's stack: its lowest point, against the end of the firmware's data
reg [31:0] sp_min = 32'hFFFFFFFF;
always @(posedge clk_sys) if (core.soc.cpu.cpuregs[2] != 0 && core.soc.cpu.cpuregs[2] < sp_min) begin
	sp_min <= core.soc.cpu.cpuregs[2];
	if (sp_min[31:6] != core.soc.cpu.cpuregs[2][31:6]) $display("[stack] lowest %0d bytes used (sp %05X)", 40960 - core.soc.cpu.cpuregs[2], core.soc.cpu.cpuregs[2]);
end

reg [23:0] pm_q = 0; reg [11:0] p1_q = 0;
always @(posedge clk_snes) begin
	pm_q <= core.pm_s; p1_q <= core.p1;
	if (core.pm_s != pm_q) $display("[pad] map %06X", core.pm_s);
	if (core.p1 != p1_q) $display("[pad] p1 %03X (joy_r %02X pads_off %0d)", core.p1, core.jr_s, core.pads_off);
end
`ifdef MSUREF
reg [7:0] msuref [0:6291455];
initial $readmemh("msuref.hex", msuref);
`endif
// the game's writes to the MSU-1
integer mwr = 0;
always @(posedge clk_snes) if (core.msu.sel && core.SYSCLKF_CE && !core.CPUWR_N && mwr < 300) begin
	mwr <= mwr + 1; $display("[msu] write $200%0d = %02X  (dp %0d, busy %0d)", core.CA[2:0], core.DO, core.msu_dp, core.msu.data_busy);
end
// every byte the data port gives the console, against msutest.msu's pattern
integer mbad = 0, mgood = 0, mdiff = 0; reg [31:0] mdp_q = 0;
always @(posedge clk_snes) if (core.msu.sel && core.SYSCLKF_CE && !core.CPURD_N && core.CA[2:0] == 3'd1 && !core.msu.data_busy) begin : dchk
	reg [7:0] want;
`ifdef MSUREF
	want = core.msu_dp < 6291456 ? msuref[core.msu_dp[22:0]] : core.msu_q;
`else
	want = (core.msu_dp * 7 + (core.msu_dp >> 8)) & 8'hFF;
`endif
	if (core.msu_q !== want) begin mbad = mbad + 1; if (((core.msu_q - want) & 8'hFF) != mdiff || core.msu_dp != mdp_q + 1) $display("[msu] WRONG from %0d (ring %0d): %0d off", core.msu_dp, core.msu_dp[14:0], (core.msu_q - want) & 8'hFF); mdiff = (core.msu_q - want) & 8'hFF; mdp_q = core.msu_dp; end
	else begin if (mdiff != 0) $display("[msu] right again from %0d", core.msu_dp); mdiff = 0; mgood = mgood + 1; end
end
// MSU-1 data ring: bytes the firmware writes and the console reads, per 50 ms
integer mw = 0, mr = 0, mt = 0; reg mf_q = 0;
always @(posedge clk_sys) begin
	mf_q <= core.msu_fetch_t;
	if (core.st == 3 && core.who == 3 && (core.sram_a[20:14] == 7'b1111010 || core.sram_a[20:17] == 4'b1110)) mw <= mw + 2;
	if (core.msu_fetch_t != mf_q) mr <= mr + 1;
	mt <= mt + 1;
	if (mt == 2146154) begin
		if (mw != 0 || mr != 0) $display("[msu] data ring: written %0d KB/s, read %0d KB/s; right %0d, wrong %0d", mw * 20 / 1024, mr * 20 / 1024, mgood, mbad);
		mt <= 0; mw <= 0; mr <= 0;
	end
end
// MSU-1: play / end / track events
// every ROM byte the console gets, against the SRAM's copy
reg rqv_q = 0; integer rom_bad = 0;
always @(posedge clk_sys) begin
	rqv_q <= core.rq_valid;
	if (core.rq_valid && !rqv_q) begin : chk
		reg [15:0] w; reg [7:0] b;
		w = mem[core.rq_a[21:1]]; b = core.rq_a[0] ? w[15:8] : w[7:0];
		if (b !== core.ROM_QB && rom_bad < 10) begin rom_bad <= rom_bad + 1; $display("[rom] BAD read at %06X: got %02X want %02X", core.rq_a, core.ROM_QB, b); end
	end
end
// the CPU's own cycles: report when it stops touching the bus for long
integer idle = 0;
always @(posedge clk_snes) begin
	if (core.SYSCLKF_CE && (!core.CPURD_N || !core.CPUWR_N)) idle <= 0; else idle <= idle + 1;
	if (idle == 100000) $display("[cpu] no bus cycle for 100000 clocks: CA %06X", core.CA);
end
reg [7:0] st_last = 8'hEE; integer st_reads = 0;
always @(posedge clk_snes) if (core.msu.sel && core.SYSCLKF_CE && !core.CPURD_N && core.CA[2:0] == 3'd0) begin
	st_reads <= st_reads + 1;
	if (core.msu.dout != st_last) begin st_last <= core.msu.dout; $display("[msu] $2000 reads %02X (read %0d)", core.msu.dout, st_reads); end
end
reg msu_play_q = 0, msu_end_q = 0, m_aend_q = 0;
always @(posedge clk_sys) begin
	msu_play_q <= core.msu_play; msu_end_q <= core.msu_end_t; m_aend_q <= core.m_aend;
	if (core.msu_play != msu_play_q) $display("[msu] playing %0d (ap %0d aw %0d aend %0d)", core.msu_play, core.m_ap, core.m_aw, core.m_aend);
	if (core.msu_end_t != msu_end_q) $display("[msu] end toggle (ap %0d aw %0d)", core.m_ap, core.m_aw);
	if (core.m_aend != m_aend_q) $display("[msu] aend %0d (ap %0d aw %0d)", core.m_aend, core.m_ap, core.m_aw);
end

video_snes video
(
	.clk_snes(clk_snes), .r_in(vr), .g_in(vg), .b_in(vb), .dotclk(vdot), .hde_in(vhde), .vde_in(vvde), .hs_in(vhs_t), .vs_in(vvs_t),
	.field_in(vfield), .interlace_in(vilace), .v224_in(vv224), .hires_in(vhires & ~video_cfg[2]), .aspect43(video_cfg[3]), .rgb15k(misc[1]),
	.clk_sys(clk_sys), .pcm_l(pcm_l), .pcm_r(pcm_r), .pcm_ce(pcm_ce),
	.scanlines(video_cfg[1:0]), .dvi_mode(misc[2]), .mode720(m720_w),
	.io_osd(io_osd), .io_strobe(io_strobe), .io_din(io_din),
	.clk_pix(clk_pix), .clk_vid(clk_vid), .clk_x5(1'b0), .rst(reset),
	.vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
	.tmds_p(), .tmds_n(),
	.dbg_snes_lines(dbg_snes_lines), .dbg_frame_clks(dbg_frame_clks), .dbg_lock_v(dbg_lock_v), .dbg_out_lines(dbg_out_lines)
);
// MSU-1 stream: blocks received at each SPI divider, and how many failed their CRC
reg sb_q = 0; integer sb_fast = 0, sb_slow = 0, sb_bad = 0;
always @(posedge clk_sys) begin
	sb_q <= core.soc.str_on;
	if (sb_q && !core.soc.str_on) begin
		if (core.soc.spi_div == 0) sb_fast = sb_fast + 1; else sb_slow = sb_slow + 1;
		if (|core.soc.bcrc) sb_bad = sb_bad + 1;
		if ((sb_fast + sb_slow) % 500 == 1) $display("[msu] stream blocks: %0d at 21 MHz, %0d slower, %0d bad CRC", sb_fast, sb_slow, sb_bad);
	end
end
// the console's sound: new samples a second (32000 wanted), counted over 0.25 s from the first
integer au_n = 0, au_c = 0;
always @(posedge clk_sys) begin
	if (core.au_stb) au_n = au_n + 1;
	if (au_n != 0) au_c = au_c + 1;
	if (au_c == 10730769) $display("[tb] console sound: %0d samples a second", au_n * 4);
end
// FXDUMP: the Super FX test cartridge's RAM at the end of each 100 ms
`ifdef FXDUMP
integer fxc = 0;
function [7:0] fxb(input [21:0] a); reg [15:0] w; begin w = mem[a[21:1]]; fxb = a[0] ? w[15:8] : w[7:0]; end endfunction
integer fxt = 0; reg [7:0] fxo = 0; reg fxa = 0; reg [31:0] fxv = 0;
always @(posedge clk_snes) begin
	if (core.gsumap.gsu.en) begin
		if (core.gsumap.gsu.opcode == 8'h02) fxa <= 1;
		fxo <= core.gsumap.gsu.opcode;
		if (fxa && fxt < 60 && (fxo != core.gsumap.gsu.opcode || core.gsumap.gsu.cache_valid != fxv)) begin
			fxv <= core.gsumap.gsu.cache_valid;
			fxt <= fxt + 1;
			$display("[gsu] op %h data %h  r15 %h r12 %h r13 %h r1 %h  cbr %h cache_run %b valid %h pos %h q_a %h code_in_rom %b romst %0d", core.gsumap.gsu.opcode, core.gsumap.gsu.opdata,
				core.gsumap.gsu.r[15:0], core.gsumap.gsu.r[63:48], core.gsumap.gsu.r[47:32], core.gsumap.gsu.r[239:224], core.gsumap.gsu.cbr, core.gsumap.gsu.cache_run, core.gsumap.gsu.cache_valid, core.gsumap.gsu.cache_pos, core.gsumap.gsu.bram_cache_q_a, core.gsumap.gsu.code_in_rom, core.gsumap.gsu.romst);
		end
	end
end
integer fxi, fxn;
always @(posedge clk_sys) begin
	if (fxc % 4292307 == 4292306) begin
		fxn = 0; for (fxi = 0; fxi < 1024; fxi = fxi + 1) if (fxb(22'h3C0400 + fxi) != 8'hFF) fxn = fxn + 1;
		$display("[fx] 0400: %h %h %h %h %h %h %h %h, %0d of 1024 bytes written; gsu rom_req %b ram_req %b rom_rdy %b ram_rdy %b", fxb(22'h3C0400), fxb(22'h3C0401), fxb(22'h3C0402), fxb(22'h3C0403), fxb(22'h3C0404), fxb(22'h3C0405), fxb(22'h3C0406), fxb(22'h3C0407), fxn, core.gsu_rom_req, core.gsu_ram_req, core.gsu_rom_rdy, core.gsu_ram_rdy);
	end
	fxc <= fxc + 1;
	if (fxc % 4292307 == 4292306) $display("[fx] t=%0d 0100:%h %h %h %h %h 0106:%h %h 07FE:%h %h 2000:%h %h  type %h ramsz %h run %b turbo %b", fxc / 42923,
		fxb(22'h3C0100), fxb(22'h3C0101), fxb(22'h3C0102), fxb(22'h3C0103), fxb(22'h3C0104), fxb(22'h3C0106), fxb(22'h3C0107), fxb(22'h3C07FE), fxb(22'h3C07FF), fxb(22'h3C2000), fxb(22'h3C2001),
		core.cfg_m[7:0], core.cfg_m[15:12], core.cfg_m[16], core.cfg_m[30]);
end
`endif
// EDGE: the half-dots written for picture line 100 of one frame, around both ends
`ifdef EDGE
integer eg_n = 0, eg_i;
always @(posedge clk_snes) begin
	if (video.hde_in & ~video.hde_d) begin
		eg_n = eg_n + 1;
		if (eg_n == 8000 || eg_n == 10000) begin
			$write("[edge] line %0d buffer %0d:", eg_n, video.lin - 2'd2);
			for (eg_i = 0; eg_i < 4; eg_i = eg_i + 1) $write(" %h", video.lbuf[{video.lin - 2'd2, eg_i[8:0]}]);
			$write(" ...");
			for (eg_i = 504; eg_i < 512; eg_i = eg_i + 1) $write(" %h", video.lbuf[{video.lin - 2'd2, eg_i[8:0]}]);
			$display("  (xin reached %0d)", video.xin);
		end
	end
end
`endif
`ifdef EDGE
integer e15 = -1;
always @(posedge clk_snes) begin
	if ((video.hde_in ^ video.hde_d) && (eg_n == 9000 || eg_n == 9001)) e15 = 0;
	if (e15 >= 0 && e15 < 14) begin
		$display("[e15] n%0d %0d hde %b dot %b r_in %h %h %h pix_hold %h xin %0d", eg_n, e15, video.hde_in, video.dotclk, video.r_in[7:3], video.g_in[7:3], video.b_in[7:3], video.pix_hold, video.xin);
		e15 = e15 + 1;
	end
end
`endif
endmodule
