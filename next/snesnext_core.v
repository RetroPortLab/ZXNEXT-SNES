// SNESNext core: MiSTer's SNES (srg320) with the Next's I/O.
//
//   SNES          the console (5A22 CPU, PPUs, SPC700 + DSP), MiSTer VHDL
//   DSP_LHRomMap  the ordinary cartridge: LoROM / HiROM / ExHiROM, with
//                 DSP-1..4, OBC1 and S-RTC
//   GSUMap        the Super FX cartridge (GSU), its ROM and its RAM
//   host_soc      PicoRV32 control CPU: SD card, menu, loads ROMs into SRAM
//   SRAM          ROM, work RAM and cartridge save RAM
//   block RAM     64 KB video RAM, 64 KB sound RAM
//
// Clocks: clk_snes is the master clock (21.4615 MHz, 27 x 31/39: 0.07 %
// slower than a real SNES); clk_sys (twice it, 42.9231 MHz, from the same
// MMCM with aligned edges) runs the control CPU, the SRAM and the joystick
// scan.  (Until 0.11: 21.591 / 43.182 MHz, 0.5 % fast.)
//
// core_cfg (control CPU register 0x1C):
//   [7:0]   ROM type (MiSTer's map_ctrl: [3:0] map, [7:4] chip)
//   [11:8]  ROM size: mask = 1 KB << n            [15:12] save RAM size (0 none)
//   [16] run (0 holds the console in reset)       [17] clear memories while held
//   [18] PAL timing                               [19] pads off (menu open)
//   [20] swap the joystick ports                  [21] Mega Drive pad scan
//   [22] colour blend (hires)                     [23] ROM size not a power of two:
//   [27:24] the part beyond the highest power of two, as a mask (1 KB << n) - 1
//   [29] NTSC with the real console's short line (off: every frame the same length)
//   [28] restart the DSP-n ROM loader (then 8192 bytes to register 0x27:
//        2048 x 3 program, 1024 x 2 data, little-endian, as dsp1b.rom)
// pad_map (register 0x29) = the pad button each SNES button takes (see pads)
// joy_mask (register 0x19) = keyboard pad, MiSTer order:
//   [0] R [1] L [2] D [3] U [4] A [5] B [6] X [7] Y [8] L [9] R [10] Select [11] Start
//
// SRAM (4 MB, byte addresses):
//   0x000000  ROM (up to 3.75 MB)
//   0x3C0000  the cartridge's RAM (save RAM up to 128 KB; the Super FX works in its 64 KB)
//   0x380000  MSU-1 data ring of 256 KB (0.27), when the ROM is 3.5 MB or less
//   0x3D0000  MSU-1 data ring (32 KB) and 0x3D8000 MSU-1 audio ring (32 KB),
//             only when the save RAM is 64 KB or less (the firmware decides)
//   0x3E0000  work RAM (128 KB)
//
// GPL-3.0

module snesnext_core #(
	parameter FW_HEX = "fw.hex"
)(
	input         clk_sys,       // 42.9231 MHz
	input         clk_snes,      // 21.4615 MHz, clk_sys / 2, edges aligned
	input         reset,

	// SRAM
	output reg [20:0] sram_a = 0,
	output reg [15:0] sram_dout = 0,
	output reg    sram_dout_en = 0,
	input  [15:0] sram_din,
	output        sram_ce_n,
	output reg    sram_oe_n = 1,
	output reg    sram_we_n = 1,
	output reg    sram_ub_n = 0,
	output reg    sram_lb_n = 0,

	// SD card
	output        sd_cs_n,
	output        sd_cs1_n,
	output        sd_sclk,
	output        sd_mosi,
	input         sd_miso,

	// configuration flash on the same SPI engine (SPI_CTRL bit 2)
	output        flash_cs_n,
	output        flash_sel,
	input         flash_miso,
	// and its quad read (flash_qread.v), for the speed test
	input         clk_fl,
	output        fq_mode,
	output        fq_cs_n,
	output        fq_sck,
	output  [3:0] fq_oe,
	output  [3:0] fq_do,
	input   [3:0] fq_di,

	// PS/2
	input   [1:0] ps2_clk_in,
	input   [1:0] ps2_dat_in,
	output  [1:0] ps2_clk_low,
	output  [1:0] ps2_dat_low,

	// Next keyboard, joysticks, buttons
	output  [7:0] keyb_row_n,
	input   [6:0] keyb_col_n,
	input   [5:0] joy_pins,
	output        joy_sel,
	input   [2:0] buttons_n,
	output        uart_tx,

	// video (to video_snes, clk_snes)
	output  [7:0] vid_r, vid_g, vid_b,
	output        vid_dotclk,
	output        vid_hde, vid_vde,
	output        vid_hs, vid_vs,
	output        vid_field, vid_interlace, vid_v224,
	output        vid_hires,     // the line's half-dots are pixels (hires, or pseudo-hires without blend)
	output        io_osd,
	output        io_strobe,
	output [15:0] io_din,

	// audio
	output        audio_l,
	output        audio_r,
	output [15:0] pcm_l,
	output [15:0] pcm_r,
	output reg    pcm_ce = 0,

	output        pal,
	output  [7:0] misc,
	output [15:0] video_cfg,
	output [27:0] pos_cfg,       // (0.39) the picture's position (register 0x32)
	input  [31:0] vid_dbg1,
	input  [31:0] vid_dbg2
);

assign sram_ce_n = 1'b0;

// ------------------------------------------------------------------ control CPU
wire [55:0] keyb_matrix;
wire  [5:0] joy_l, joy_r;
wire  [5:0] ext_l, ext_r;
wire [31:0] core_cfg;
wire [26:0] pad_map;
wire  [7:0] audio_cfg;
// MSU-1 (see its sections below)
localparam MSU_DBUF = 22'h3D0000, MSU_ABUF = 22'h3D8000;
wire        msu_sel;
wire  [7:0] msu_do;
wire [31:0] msu_dp;
wire        msu_fetch_t, msu_seek_t, msu_track_t, msu_ctrl_t;
wire [15:0] msu_track;
wire  [7:0] msu_vol;
wire        msu_play, msu_rep, msu_res, msu_abusy;
reg         msu_ack_t = 0, msu_end_t = 0;
reg   [7:0] msu_q = 8'hFF;
wire  [7:0] msu_cmd;
wire        msu_cmd_t, msu_aw_t;
wire [17:0] msu_aw;
reg  [12:0] m_ap = 0, m_aw = 0;
reg         m_aend = 0, maw_q = 0;
reg  [23:0] m_acc = 0;
reg         m_need = 0;
reg  signed [15:0] m_out_l = 0, m_out_r = 0;
reg         m_fetch = 0, m_kind = 0, m_half = 0, m_done = 0;
reg  signed [15:0] m_l = 0, m_r = 0;
wire [21:0] kpad;
wire        tst_req_t, tst_we;
reg         tst_ack_t = 0;
wire [23:1] tst_addr;
wire [15:0] tst_wdata;
reg  [15:0] tst_rdata = 0;
wire        soc_uart_tx, joy_p7;
wire  [7:0] post_code;
wire        brm_dirty_clr;
wire        hbrm_we;
wire  [7:0] hbrm_wd;
reg         bsram_dirty = 0;

reg [2:0] btn_s1 = 0, btn_s2 = 0;
always @(posedge clk_sys) begin btn_s1 <= ~buttons_n; btn_s2 <= btn_s1; end

wire soc_sd_cs_n, soc_sd_card, soc_flash;
wire  [3:0] ak_cs;
wire        ak_wr, ak_rd;
wire [15:0] ak_din, ak_dout;
wire  [6:0] ak_status;
reg  [21:0] rom_pa;              // the ROM address the cartridge asks for, as an offset in the file
wire [21:0] rom_ma;
reg         r_tog = 0, f_tog = 0; // SYSCLKR_CE / SYSCLKF_CE as toggles
wire        fl_need;              // this SNES cycle reads the part of the ROM kept in the flash
wire  [7:0] fl_q;
assign sd_cs_n    = soc_sd_cs_n |  soc_sd_card | soc_flash;
assign sd_cs1_n   = soc_sd_cs_n | ~soc_sd_card | soc_flash;
assign flash_cs_n = soc_sd_cs_n | ~soc_flash;
assign flash_sel  = soc_flash;

localparam FW_WORDS = 10240;    // 40 KB, 10 block RAMs (fw_a.hex ... fw_j.hex)
host_soc #(
	.FW_HEX   (FW_HEX),
	.RAM_WORDS(FW_WORDS),
	.MS_DIV   (42922),          // 42.9231 MHz: 42923 clocks a ms
	.UART_DIV (372),            // 373 clocks a bit: 115075 baud
	.STACK    (FW_WORDS * 4)
) soc (
	.clk          (clk_sys),
	.reset        (reset),
	.io_uio       (),
	.io_fpga      (),
	.io_osd       (io_osd),
	.io_strobe    (io_strobe),
	.io_din       (io_din),
	.io_dout      (16'd0),
	.io_wait      (1'b0),
	.kbd_mouse_data(), .kbd_mouse_type(), .kbd_mouse_level(), .mouse_buttons(),
	.sd_cs_n      (soc_sd_cs_n),
	.sd_card      (soc_sd_card),
	.sd_flash     (soc_flash),
	.sd_sclk      (sd_sclk),
	.sd_mosi      (sd_mosi),
	.sd_miso      (soc_flash ? flash_miso : sd_miso),
	.ps2_clk_in   (ps2_clk_in),
	.ps2_dat_in   (ps2_dat_in),
	.ps2_clk_low  (ps2_clk_low),
	.ps2_dat_low  (ps2_dat_low),
	.keyb_matrix  (keyb_matrix),
	.joy_l        (joy_l),
	.joy_r        (joy_r),
	.buttons      (btn_s2),
	.uart_tx      (soc_uart_tx),
	.fdd_led      (1'b0),
	.aga_build    (1'b0),
	.post_code    (post_code),
	.trap         (),
	.misc         (misc),
	.tst_req_t    (tst_req_t),
	.tst_ack_t    (tst_ack_t),
	.tst_addr     (tst_addr),
	.tst_fast     (),
	.tst_we       (tst_we),
	.tst_wdata    (tst_wdata),
	.tst_rdata    (tst_rdata),
	.ak_cs(ak_cs), .ak_wr(ak_wr), .ak_rd(ak_rd), .ak_din(ak_din), .ak_dout(ak_dout), .ak_status(ak_status),
	.cdda_wr(), .cdda_din(), .cdda_flush(),
	.joy_raw      ({ext_r[5], ext_l[5], ext_r[4:0], joy_r, ext_l[4:0], joy_l}),
	.joy_mask     (kpad),
	.video_cfg    (video_cfg),
	.pos_cfg      (pos_cfg),
	.core_cfg     (core_cfg),
	.pad_map      (pad_map),
	.audio_cfg    (audio_cfg),
	.msu_cmd      (msu_cmd),
	.msu_cmd_t    (msu_cmd_t),
	.msu_aw       (msu_aw),
	.msu_aw_t     (msu_aw_t),
	.msu_r0       ({msu_seek_t, msu_track_t, msu_ctrl_t, 2'd0, msu_res, msu_rep, msu_play, msu_vol, msu_track}),
	.msu_r1       (msu_dp),
	.msu_r2       ({18'd0, msu_abusy, m_ap}),
	.core_status  (vid_dbg1),
	.core_status2 (vid_dbg2),
	.cd_dat_wr    (), .cd_dat(), .cd_stat_wr(), .cd_stat(),
	.cd_comm      (96'd0),
	.cd_comm_send (1'b0),
	.cd_dout      (80'd0),
	.cd_dout_send (1'b0),
	.cd_dat_req   (1'b0),
	.cd_reset     (1'b0),
	.brm_a        (),
	.brm_we       (hbrm_we),
	.brm_wd       (hbrm_wd),
	.brm_q        (8'd0),
	.brm_dirty    (bsram_dirty),
	.brm_dirty_clr(brm_dirty_clr)
);

flash_qread fq
(
	.clk_sys(clk_sys), .ak_cs(ak_cs), .ak_wr(ak_wr), .ak_rd(ak_rd), .ak_din(ak_din), .ak_dout(ak_dout), .ak_status(ak_status),
	.clk_fl(clk_fl), .q_mode(fq_mode), .q_cs_n(fq_cs_n), .q_sck(fq_sck), .q_oe(fq_oe), .q_do(fq_do), .q_di(fq_di),
	.p_tog(f_tog), .p_need(fl_need), .p_a(rom_ma[17:0]), .p_q(fl_q)
);

next_keyb keyb (.clk(clk_sys), .row_n(keyb_row_n), .col_n(keyb_col_n), .matrix(keyb_matrix));

wire md_en = core_cfg[21];
next_joystick #(.SLOT(85845), .STEP(514), .MID(455)) joy   // 2 ms, 12 us at 42.9231 MHz
(
	.clk  (clk_sys),
	.p1(joy_pins[0]), .p2(joy_pins[1]), .p3(joy_pins[2]), .p4(joy_pins[3]), .p6(joy_pins[4]), .p9(joy_pins[5]),
	.md_en(md_en),
	.sel  (joy_sel),
	.p7   (joy_p7),
	.joy_l(joy_l),
	.joy_r(joy_r),
	.ext_l(ext_l),
	.ext_r(ext_r)
);
assign uart_tx = md_en ? joy_p7 : soc_uart_tx;

// ------------------------------------------------------------------ settings into clk_snes
reg [31:0] cfg_s = 0, cfg_m = 0;
always @(posedge clk_snes) begin cfg_s <= core_cfg; cfg_m <= cfg_s; end
wire  [7:0] rom_type = cfg_m[7:0];
wire  [3:0] rom_size = cfg_m[11:8];
wire  [3:0] ram_size = cfg_m[15:12];
wire        run      = cfg_m[16];
wire        cold     = cfg_m[17];
assign      pal      = cfg_m[18];
wire        blend    = cfg_m[22];
wire [23:0] rom_mask = (24'd1024 << rom_size) - 1'd1;
wire [23:0] ram_mask = ram_size ? (24'd1024 << ram_size) - 1'd1 : 24'd0;

reg  [3:0] run_s = 0;
always @(posedge clk_snes) run_s <= {run_s[2:0], run & ~reset};
wire       rst_n = run_s[3];

// memory clear while the console is held with [17]: sound RAM (MiSTer's
// pattern 0), video RAM (0); the work RAM is filled by the control CPU
reg  [16:0] fill_a = 0;
reg         filling = 0;
always @(posedge clk_snes) begin
	if (!rst_n && cold) begin
		filling <= ~&fill_a;
		fill_a  <= &fill_a ? fill_a : fill_a + 1'd1;
	end
	else begin
		filling <= 0;
		fill_a  <= 0;
	end
end
wire [7:0] aram_fill = (fill_a[8] ^ fill_a[2]) ? 8'h66 : 8'h99;

// ------------------------------------------------------------------ console
wire [23:0] CA;
wire        CPURD_N, CPUWR_N;
wire  [7:0] DO;
wire  [7:0] DI;
wire        RAMSEL_N, ROMSEL_N;
wire  [7:0] PA;
wire        PARD_N, PAWR_N;
wire        SYSCLKF_CE, SYSCLKR_CE, REFRESH;
wire        IRQ_N;

wire [16:0] WRAM_ADDR;
wire  [7:0] WRAM_D;
reg   [7:0] WRAM_Q = 8'hFF;
wire        WRAM_CE_N, WRAM_OE_N, WRAM_WE_N;

wire [15:0] VRAM1_ADDR, VRAM2_ADDR;
wire  [7:0] VRAM1_D, VRAM2_D;
wire        VRAM1_WE_N, VRAM2_WE_N, VRAM_OE_N;
wire  [7:0] VRAM1_Q, VRAM2_Q;

wire [15:0] ARAM_ADDR;
wire  [7:0] ARAM_D;
wire  [7:0] ARAM_Q;
wire        ARAM_CE_N, ARAM_OE_N, ARAM_WE_N;

wire [23:0] ROM_ADDR;
reg   [7:0] ROM_QB = 8'hFF;
wire        ROM_CE_N, ROM_OE_N, ROM_WORD;
wire [19:0] BSRAM_ADDR;
wire  [7:0] BSRAM_D;
reg   [7:0] BSRAM_Q = 8'hFF;
wire        BSRAM_CE_N, BSRAM_OE_N, BSRAM_WE_N;

wire  [1:0] JOY1_DI, JOY2_DI;
wire        JOY_STRB, JOY1_CLK, JOY2_CLK, JOY1_P6, JOY2_P6;
wire [15:0] AUDIO_L, AUDIO_R;
wire        SND_RDY;
wire [23:0] RGB;

SNES snes
(
	.MCLK        (clk_snes),
	.DSPCLK      (clk_snes),
	.RST_N       (rst_n),
	.ENABLE      (1'b1),
	.PAL         (pal),
	.BLEND       (blend),
	.NTSC_SHORT  (cfg_m[29]),

	.CA          (CA),
	.CPURD_N     (CPURD_N),
	.CPUWR_N     (CPUWR_N),
	.PA          (PA),
	.PARD_N      (PARD_N),
	.PAWR_N      (PAWR_N),
	.DI          (DI),
	.DO          (DO),
	.RAMSEL_N    (RAMSEL_N),
	.ROMSEL_N    (ROMSEL_N),
	.SYSCLKF_CE  (SYSCLKF_CE),
	.SYSCLKR_CE  (SYSCLKR_CE),
	.REFRESH     (REFRESH),
	.IRQ_N       (IRQ_N),

	.WSRAM_ADDR  (WRAM_ADDR),
	.WSRAM_D     (WRAM_D),
	.WSRAM_Q     (WRAM_Q),
	.WSRAM_CE_N  (WRAM_CE_N),
	.WSRAM_OE_N  (WRAM_OE_N),
	.WSRAM_WE_N  (WRAM_WE_N),

	.VRAM_ADDRA  (VRAM1_ADDR),
	.VRAM_ADDRB  (VRAM2_ADDR),
	.VRAM_DAI    (VRAM1_Q),
	.VRAM_DBI    (VRAM2_Q),
	.VRAM_DAO    (VRAM1_D),
	.VRAM_DBO    (VRAM2_D),
	.VRAM_WRA_N  (VRAM1_WE_N),
	.VRAM_WRB_N  (VRAM2_WE_N),
	.VRAM_RD_N   (VRAM_OE_N),

	.ARAM_ADDR   (ARAM_ADDR),
	.ARAM_D      (ARAM_D),
	.ARAM_Q      (ARAM_Q),
	.ARAM_CE_N   (ARAM_CE_N),
	.ARAM_OE_N   (ARAM_OE_N),
	.ARAM_WE_N   (ARAM_WE_N),

	.HIGH_RES    (vid_hires),
	.FIELD_OUT   (vid_field),
	.INTERLACE   (vid_interlace),
	.V224_MODE   (vid_v224),
	.DOTCLK      (vid_dotclk),
	.RGB_OUT     (RGB),
	.HDE         (vid_hde),
	.VDE         (vid_vde),
	.HSYNC       (vid_hs),
	.VSYNC       (vid_vs),
	.HVCNT_ATZERO(),

	.JOY1_DI     (JOY1_DI),
	.JOY2_DI     (JOY2_DI),
	.JOY_STRB    (JOY_STRB),
	.JOY1_CLK    (JOY1_CLK),
	.JOY2_CLK    (JOY2_CLK),
	.JOY1_P6     (JOY1_P6),
	.JOY2_P6     (JOY2_P6),
	.JOY2_P6_in  (JOY2_P6),
	.SNI_JOY     (),

	.LRCK(), .BCK(), .SDAT(),

	.GG_EN       (1'b0),
	.GG_CODE     (129'd0),
	.GG_RESET    (1'b0),
	.GG_AVAILABLE(),

	.SPC_MODE    (1'b0),
	.IO_ADDR     (17'd0),
	.IO_DAT      (16'd0),
	.IO_WR       (1'b0),

	.SS_ADDR     (9'd0),
	.SS_BUSY     (1'b0),
	.SS_REGS_SEL (1'b0),
	.SS_SMP_SEL  (1'b0),
	.SS_WR       (1'b0),
	.SS_DI       (8'd0),
	.SS_SPC_DO   (),
	.SS_PPU_DO   (),

	.TURBO       (1'b0),
	.DSP_FREQ    (1'b0),
	.DBG_BG_EN   (5'b11111),
	.DBG_CPU_EN  (1'b1),

	.AUDIO_L     (AUDIO_L),
	.AUDIO_R     (AUDIO_R),
	.SND_RDY     (SND_RDY)
);
// (RGB_OUT is {B, G, R})
assign vid_r = RGB[7:0];
assign vid_g = RGB[15:8];
assign vid_b = RGB[23:16];

// ------------------------------------------------------------------ DSP-n ROM loader (clk_sys)
reg  [10:0] ld_a = 0, ld_n = 0;
reg  [23:0] ld_d = 0;
reg  [15:0] ld_sh = 0;
reg   [1:0] ld_ph = 0;
reg         ld_data = 0, ld_pwe = 0, ld_dwe = 0, ld_done = 0;
always @(posedge clk_sys) begin
	ld_pwe <= 0; ld_dwe <= 0;
	if (core_cfg[28]) begin ld_n <= 0; ld_ph <= 0; ld_data <= 0; ld_done <= 0; end
	else if (hbrm_we && !ld_done) begin
		ld_sh <= {hbrm_wd, ld_sh[15:8]};
		if (ld_ph == (ld_data ? 2'd1 : 2'd2)) begin
			ld_ph <= 0;
			ld_a  <= ld_n;
			ld_d  <= ld_data ? {8'd0, hbrm_wd, ld_sh[15:8]} : {hbrm_wd, ld_sh};
			ld_pwe <= ~ld_data; ld_dwe <= ld_data;
			ld_n  <= ld_n + 1'd1;
			if (!ld_data && ld_n == 11'd2047) begin ld_data <= 1; ld_n <= 0; end
			if (ld_data && ld_n == 11'd1023) ld_done <= 1;
		end
		else ld_ph <= ld_ph + 1'd1;
	end
end

// ------------------------------------------------------------------ cartridges
// Two are built: the ordinary one (LoROM / HiROM / ExHiROM, with DSP-1..4,
// OBC1 and S-RTC) and the Super FX one.  The ROM type picks (MiSTer's 7x is
// the Super FX); the other is held in reset.
wire        gsu_sel = (rom_type[7:4] == 4'h7);

wire [23:0] L_ROM_ADDR, L_ROM_NOW;
wire        L_ROM_CE_N;
wire [19:0] L_BSRAM_ADDR;
wire  [7:0] L_BSRAM_D, L_DO;
wire        L_BSRAM_CE_N, L_BSRAM_WE_N, L_IRQ_N;

`ifdef SIM
DSP_LHRomMap lhrom          // the simulation's copy is GHDL output with USE_DSPn fixed
`else
DSP_LHRomMap #(.USE_DSPn(1'b1)) lhrom
`endif
(
	.MCLK        (clk_snes),
	.RST_N       (rst_n & ~gsu_sel),
	.ENABLE      (1'b1),
	.CA          (CA),
	.DI          (DO),
	.DO          (L_DO),
	.CPURD_N     (CPURD_N),
	.CPUWR_N     (CPUWR_N),
	.PA          (PA),
	.PARD_N      (PARD_N),
	.PAWR_N      (PAWR_N),
	.ROMSEL_N    (ROMSEL_N),
	.RAMSEL_N    (RAMSEL_N),
	.SYSCLKF_CE  (SYSCLKF_CE),
	.SYSCLKR_CE  (SYSCLKR_CE),
	.REFRESH     (REFRESH),
	.IRQ_N       (L_IRQ_N),
	.ROM_ADDR    (L_ROM_ADDR),
	.ROM_ADDR_NOW(L_ROM_NOW),
	.ROM_Q       ({8'hFF, fl_need ? fl_q : ROM_QB}),
	.ROM_CE_N    (L_ROM_CE_N),
	.ROM_OE_N    (),
	.ROM_WORD    (),
	.BSRAM_ADDR  (L_BSRAM_ADDR),
	.BSRAM_D     (L_BSRAM_D),
	.BSRAM_Q     (BSRAM_Q),
	.BSRAM_CE_N  (L_BSRAM_CE_N),
	.BSRAM_OE_N  (),
	.BSRAM_WE_N  (L_BSRAM_WE_N),
	.MAP_ACTIVE  (),
	.MAP_CTRL    (rom_type),
	.ROM_MASK    (rom_mask),
	.BSRAM_MASK  (ram_mask),
	.LD_CLK      (clk_sys),
	.LD_A        (ld_a),
	.LD_D        (ld_d),
	.LD_PWE      (ld_pwe),
	.LD_DWE      (ld_dwe),
	.EXT_RTC     (65'd0),
	.CC_DIP      (8'd0),
	.SS_BUSY     (1'b0),
	.SS_RAM_A    (12'd0),
	.SS_DSPN_RAM_SEL (1'b0),
	.SS_DSPN_REGS_SEL(1'b0),
	.SS_DI       (8'd0),
	.SS_DO       ()
);

wire gsu_rom_rdy, gsu_ram_rdy;       // to the GSU: the byte it waits for is there / its write is done
wire gsu_rom_req, gsu_ram_req;       // the GSU waits for a byte of ROM / RAM
wire gsu_rom, gsu_ram;               // the GSU has the ROM / the RAM (the SNES is shut out)
wire snes_rom_sel, snes_ram_sel;     // the SNES address is in the Super FX cartridge's ROM / RAM
wire [22:0] G_ROM_ADDR;
wire [19:0] G_BSRAM_ADDR;
wire  [7:0] G_BSRAM_D, G_DO;
wire        G_BSRAM_CE_N, G_BSRAM_WE_N, G_IRQ_N;

GSUMap gsumap
(
	.MCLK        (clk_snes),
	.RST_N       (rst_n),
	.ENABLE      (1'b1),
	.CA          (CA),
	.DI          (DO),
	.DO          (G_DO),
	.CPURD_N     (CPURD_N),
	.CPUWR_N     (CPUWR_N),
	.PA          (PA),
	.PARD_N      (PARD_N),
	.PAWR_N      (PAWR_N),
	.ROMSEL_N    (ROMSEL_N),
	.RAMSEL_N    (RAMSEL_N),
	.SYSCLKF_CE  (SYSCLKF_CE),
	.SYSCLKR_CE  (SYSCLKR_CE),
	.REFRESH     (REFRESH),
	.IRQ_N       (G_IRQ_N),
	.ROM_ADDR    (G_ROM_ADDR),
	.ROM_Q       ({8'hFF, ROM_QB}),
	.ROM_CE_N    (),
	.ROM_OE_N    (),
	.ROM_WORD    (),
	.BSRAM_ADDR  (G_BSRAM_ADDR),
	.BSRAM_D     (G_BSRAM_D),
	.BSRAM_Q     (BSRAM_Q),
	.BSRAM_CE_N  (G_BSRAM_CE_N),
	.BSRAM_OE_N  (),
	.BSRAM_WE_N  (G_BSRAM_WE_N),
	.MAP_ACTIVE  (),
	.MAP_CTRL    (rom_type),
	.ROM_MASK    (rom_mask),
	.BSRAM_MASK  (ram_mask),
	.TURBO       (cfg_m[30]),      // 0.30: the Super FX at full speed whatever the game sets (cfg fx_turbo=1)
	.FASTROM     (1'b1),
	.ROM_RDY     (gsu_rom_rdy),
	.RAM_RDY     (gsu_ram_rdy),
	.ROM_REQ     (gsu_rom_req),
	.RAM_REQ     (gsu_ram_req),
	.GSU_ROM     (gsu_rom),
	.GSU_RAM     (gsu_ram),
	.SNES_ROM_SEL(snes_rom_sel),
	.SNES_RAM_SEL(snes_ram_sel),
	.SS_BUSY     (1'b0),
	.SS_WR       (1'b0),
	.SS_DO       ()
);

assign ROM_ADDR   = gsu_sel ? {1'b0, G_ROM_ADDR} : L_ROM_ADDR;
assign BSRAM_ADDR = gsu_sel ? G_BSRAM_ADDR : L_BSRAM_ADDR;
assign BSRAM_D    = gsu_sel ? G_BSRAM_D    : L_BSRAM_D;
assign BSRAM_CE_N = gsu_sel ? G_BSRAM_CE_N : L_BSRAM_CE_N;
assign BSRAM_WE_N = gsu_sel ? G_BSRAM_WE_N : L_BSRAM_WE_N;
assign DI         = msu_sel ? msu_do : gsu_sel ? G_DO : L_DO;
assign IRQ_N      = gsu_sel ? G_IRQ_N      : L_IRQ_N;
// ------------------------------------------------------------------ MSU-1
// msu1.v has the registers; the data port's byte and the audio samples come
// from the SRAM (the controller below), streamed there by the firmware.
msu1 msu
(
	.clk(clk_snes), .rst_n(rst_n),
	.CA(CA), .CPURD_N(CPURD_N), .CPUWR_N(CPUWR_N), .SYSCLKF_CE(SYSCLKF_CE), .DI(DO),
	.sel(msu_sel), .dout(msu_do),
	.dp(msu_dp), .fetch_t(msu_fetch_t), .fetch_ack_t(msu_ack_t), .data_q(msu_q),
	.cmd(msu_cmd), .cmd_t(msu_cmd_t),
	.seek_t(msu_seek_t), .track_t(msu_track_t), .ctrl_t(msu_ctrl_t),
	.track(msu_track), .volume(msu_vol), .playing(msu_play), .repeat_(msu_rep), .resume(msu_res),
	.audio_busy(msu_abusy), .end_t(msu_end_t)
);

// the SNES's own use of the cartridge's ROM / RAM this cycle
// The end of a ROM too big for the SRAM (past 3.75 MB) is in the flash:
// flash_qread.v reads it when the firmware has set it up (AK_CS bit 3).
// (Such a ROM is 4 MB, a power of two: the address needs no folding, which
// keeps this short.  It has little time: see flash_qread.v.)
assign rom_ma = L_ROM_NOW[21:0];   // the live address: the latched one comes too late for the flash
`ifdef SIMFLASH
wire in_flash = |rom_ma[21:16];          // (the simulation's test ROM is small: past 64 KB)
`else
wire in_flash = &rom_ma[21:18];
`endif
// (from the address alone, as the cycle starts: the cartridge's own ROM
// select waits for the SNES's read strobe, half way through the cycle.
// The ROM is at 8000-FFFF of banks 00-3F and 80-BF, and in banks 40-7D and
// C0-FF.)
wire rom_space = CA[22] ? (CA[23:17] != 7'b0111111) : CA[15];
assign fl_need = ak_cs[3] & ~gsu_sel & rom_space & in_flash;
`ifdef SIMFLASH
// simulation only: how long before the CPU takes the byte is it ready? (in 12 ns flash clocks)
integer fc = 0, t_f = 0, t_q = 0, worst = 1000, nrd = 0, nlate = 0; reg prd = 0;
always @(posedge clk_fl) begin fc <= fc + 1; if (fq.play_rd && fq.n == 6'd25) begin t_q <= fc + 1; nrd <= nrd + 1; end end
always @(posedge clk_snes) if (SYSCLKF_CE && ak_cs[3]) begin
	if (fl_need && t_q > t_f && (fc - t_q) < worst) begin worst <= fc - t_q; $display("[m] margin %0d, cycle %0d, reads %0d", fc - t_q, fc - t_f, nrd); end
	if (fl_need && t_q <= t_f) begin nlate <= nlate + 1; if (nlate < 20) $display("[m] LATE at %06x, cycle %0d", CA, fc - t_f); end
	t_f <= fc;
end
`endif
wire cart_rom_sel = gsu_sel ? (snes_rom_sel & ~gsu_rom) : (~L_ROM_CE_N & ~fl_need);
wire cart_ram_sel = gsu_sel ? (snes_ram_sel & ~gsu_ram) : ~L_BSRAM_CE_N;

// ------------------------------------------------------------------ video RAM
// two 32 KB halves (the PPU reads both bytes of a word at once); a read
// outside a VRAM read cycle returns FF, as MiSTer's
reg  [7:0] vram1 [0:32767], vram2 [0:32767];
reg  [7:0] vram1_q, vram2_q;
reg        vram_oe_d = 1;
wire [14:0] v1a = filling ? fill_a[14:0] : VRAM1_ADDR[14:0];
wire [14:0] v2a = filling ? fill_a[14:0] : VRAM2_ADDR[14:0];
always @(posedge clk_snes) begin
	vram_oe_d <= VRAM_OE_N;
	if (filling ? 1'b1 : ~VRAM1_WE_N) vram1[v1a] <= filling ? 8'h00 : VRAM1_D;
	vram1_q <= vram1[v1a];
end
always @(posedge clk_snes) begin
	if (filling ? 1'b1 : ~VRAM2_WE_N) vram2[v2a] <= filling ? 8'h00 : VRAM2_D;
	vram2_q <= vram2[v2a];
end
assign VRAM1_Q = (!VRAM_OE_N && !vram_oe_d) ? vram1_q : 8'hFF;
assign VRAM2_Q = (!VRAM_OE_N && !vram_oe_d) ? vram2_q : 8'hFF;

// ------------------------------------------------------------------ sound RAM
reg  [7:0] aram [0:65535];
reg  [7:0] aram_q;
wire [15:0] aa = filling ? fill_a[15:0] : ARAM_ADDR;
always @(posedge clk_snes) begin
	if (filling | (~ARAM_CE_N & ~ARAM_WE_N)) aram[aa] <= filling ? aram_fill : ARAM_D;
	aram_q <= aram[aa];
end
assign ARAM_Q = aram_q;

// ------------------------------------------------------------------ SRAM
// The console's bus does one access per CPU/DMA cycle (6 master clocks at
// the fastest); a DMA cycle may read the cartridge and the work RAM ($2180)
// at once.  The cartridge address is latched at SYSCLKR_CE, and the data is
// taken at SYSCLKF_CE, 3 master clocks later in a fast cycle: so every
// cycle's reads start at SYSCLKR_CE for whatever is selected (as MiSTer's
// SDRAM does), and writes are taken at SYSCLKF_CE (address and data still
// on the bus) and done straight after.
//
// clk_sys is twice the master clock from the same MMCM, so the console's
// signals are read directly (2 clk_sys per master clock).  One SRAM access
// is 3 clk_sys (70 ns) for a read, 4 for a write; a read is done 2.5 clk_sys
// ... 2 master clocks after SYSCLKR_CE.  The control CPU's port gets the slot just after
// SYSCLKF_CE when no write is waiting (or any time while the console is
// held), so it never delays a read.
//
// The Super FX uses the same SRAM for its ROM and its RAM, in the time the
// console leaves.  It asks (gsu_rom_req / gsu_ram_req, or a write) and waits
// for the answer (gsu_rom_rdy / gsu_ram_rdy) in place of counting cycles as
// it does with MiSTer's memories.  ROM_QB and BSRAM_Q are tagged with the
// address they were read from; "ready" is the tag matching the address the
// GSU has out.  One of its accesses is never started when the console is
// about to read or write (SYSCLKR_CE / SYSCLKF_CE seen coming), so the
// console's own timing is as without it.
localparam BSRAM_BASE = 22'h3C0000, WRAM_BASE = 22'h3E0000;

// the part of the ROM beyond its highest power of two is mirrored (MiSTer's
// main does this in the file; here in the address)
wire        rom_np2  = cfg_m[23];
wire [23:0] rom_hi   = (24'd1024 << rom_size) >> 1;             // highest power of two
wire [23:0] rom_rmsk = (24'd1024 << cfg_m[27:24]) - 1'd1;
always @(*) begin
	rom_pa = ROM_ADDR[21:0] & rom_mask[21:0];
	if (rom_np2 && (rom_pa >= rom_hi[21:0] + rom_rmsk[21:0] + 1'd1))
		rom_pa = rom_hi[21:0] + ((rom_pa - rom_hi[21:0]) & rom_rmsk[21:0]);
end

// SYSCLKR_CE / SYSCLKF_CE as toggles; writes are taken at SYSCLKF_CE
reg        ww_req = 0, bw_req = 0;
reg [16:0] ww_a = 0;
reg  [7:0] ww_d = 0;
reg [19:0] bw_a = 0;
reg  [7:0] bw_d = 0;
always @(posedge clk_snes) begin
	if (SYSCLKR_CE) r_tog <= ~r_tog;
	if (SYSCLKF_CE) begin
		f_tog  <= ~f_tog;
		ww_req <= ~WRAM_CE_N & ~WRAM_WE_N;
		ww_a   <= WRAM_ADDR;
		ww_d   <= WRAM_D;
		bw_req <= cart_ram_sel & ~BSRAM_WE_N & |ram_mask;
		bw_a   <= BSRAM_ADDR & ram_mask[19:0];
		bw_d   <= BSRAM_D;
	end
end

reg  [1:0] f_s = 0, r_s = 0;
reg        w_wram = 0, w_bsram = 0;
reg  [2:0] host_win = 0;          // clk_sys since SYSCLKF_CE was seen
reg        rd_rom = 0, rd_wram = 0, rd_bsram = 0;
reg [21:0] rr_a = 0, rw_a = 0, rb_a = 0;

localparam S_IDLE = 0, S_RD1 = 1, S_RD2 = 2, S_WR1 = 3, S_WR2 = 4, S_WR3 = 5;
localparam C_ROM = 0, C_WRAM = 1, C_BSRAM = 2, C_HOST = 3, C_GWR = 4, C_MSU = 5;
// MSU-1 reads: the data port's next byte (m_fetch: the toggle it answers),
// then the audio player's samples, two words each (m_half)
wire        m_dneed = msu_fetch_t != msu_ack_t;
reg  [2:0] st = S_IDLE;
reg  [2:0] who = C_ROM;
reg        sel_hi = 0;
reg  [1:0] tst_s = 0;
reg        tst_busy = 0;

// (speculative: whatever the address selects, read or not; but not what
// the cycle writes.  A DMA from the cartridge's RAM to $2180 selects both
// that RAM and the work RAM: a read of each would not fit in the cycle, and
// only the first is wanted.  Star Fox 2 moves its data that way.)
wire rom_req   = cart_rom_sel;
wire wram_rdq  = ~WRAM_CE_N & WRAM_WE_N;
wire bsram_rdq = cart_ram_sel & CPUWR_N & |ram_mask;

// the Super FX's side
wire [21:0] g_ram_a = BSRAM_BASE + (BSRAM_ADDR & ram_mask[19:0]);
reg  [21:0] acc_a = 0;            // the address of the read in hand
reg  [21:0] rq_a = 0, bq_a = 0;   // where ROM_QB / BSRAM_Q were read from
reg         rq_valid = 0, bq_valid = 0;
reg         gw_done = 0;          // the GSU's write (its write enable still low) is done
assign gsu_rom_rdy = rq_valid && rq_a == rom_pa;
wire   bq_hit      = bq_valid && bq_a == g_ram_a;
assign gsu_ram_rdy = BSRAM_WE_N ? bq_hit : gw_done;
wire g_wr  = gsu_ram & ~BSRAM_CE_N & ~BSRAM_WE_N & ~gw_done & |ram_mask;
wire g_rrd = gsu_ram_req & ~bq_hit & |ram_mask;
wire g_ord = gsu_rom_req & ~gsu_rom_rdy;
// the console is about to use the SRAM: within two clk_sys of its request
wire snes_soon = ((SYSCLKR_CE | (r_tog ^ r_s[0]) | (r_s[1] ^ r_s[0])) & (rom_req | wram_rdq | bsram_rdq)) |
                 (SYSCLKF_CE & ((~WRAM_CE_N & ~WRAM_WE_N) | (cart_ram_sel & ~BSRAM_WE_N))) |
                 (((f_tog ^ f_s[0]) | (f_s[1] ^ f_s[0])) & (ww_req | bw_req));

always @(posedge clk_sys) begin
	m_done <= 0;
	tst_s <= {tst_s[0], tst_req_t};
	if (tst_s[1] ^ tst_s[0]) tst_busy <= 1;
	if (brm_dirty_clr) bsram_dirty <= 0;

	f_s <= {f_s[0], f_tog};
	r_s <= {r_s[0], r_tog};
	host_win <= (host_win == 3'd7) ? host_win : host_win + 1'd1;
	if (f_s[1] ^ f_s[0]) begin
		w_wram  <= ww_req;
		w_bsram <= bw_req;
		if (bw_req) bsram_dirty <= 1;
		host_win <= 0;
	end
	if (r_s[1] ^ r_s[0]) begin
		rd_rom   <= rom_req;   rr_a <= rom_pa;
		rd_wram  <= wram_rdq;  rw_a <= WRAM_BASE + WRAM_ADDR;
		rd_bsram <= bsram_rdq; rb_a <= BSRAM_BASE + (BSRAM_ADDR & ram_mask[19:0]);
	end
	if (!rst_n) begin rd_rom <= 0; rd_wram <= 0; rd_bsram <= 0; w_wram <= 0; w_bsram <= 0; end
	if (BSRAM_WE_N | !rst_n) gw_done <= 0;

	case (st)
		S_IDLE: begin
			sram_oe_n <= 1; sram_we_n <= 1; sram_dout_en <= 0;
			sram_ub_n <= 0; sram_lb_n <= 0;
			if (w_wram | w_bsram) begin
				w_wram <= 0;
				if (w_wram) begin
					who <= C_WRAM;
					sram_a <= (WRAM_BASE + ww_a) >> 1;
					sram_dout <= {ww_d, ww_d};
					sram_ub_n <= ~ww_a[0]; sram_lb_n <= ww_a[0];
				end
				else begin
					w_bsram <= 0;
					bq_valid <= 0;
					who <= C_BSRAM;
					sram_a <= (BSRAM_BASE + bw_a) >> 1;
					sram_dout <= {bw_d, bw_d};
					sram_ub_n <= ~bw_a[0]; sram_lb_n <= bw_a[0];
				end
				sram_dout_en <= 1;
				st <= S_WR1;
			end
			else if (rd_rom | rd_wram | rd_bsram) begin
				if (rd_rom)       begin rd_rom   <= 0; who <= C_ROM;   sram_a <= rr_a[21:1]; sel_hi <= rr_a[0]; acc_a <= rr_a; rq_valid <= 0; end
				else if (rd_wram) begin rd_wram  <= 0; who <= C_WRAM;  sram_a <= rw_a[21:1]; sel_hi <= rw_a[0]; end
				else              begin rd_bsram <= 0; who <= C_BSRAM; sram_a <= rb_a[21:1]; sel_hi <= rb_a[0]; acc_a <= rb_a; bq_valid <= 0; end
				sram_oe_n <= 0;
				st <= S_RD1;
			end
			else if (tst_busy && (!rst_n || (host_win < 3'd2 && !(f_s[1] ^ f_s[0])))) begin
				who <= C_HOST;
				sram_a <= tst_addr[21:1];
				if (tst_we) begin
					sram_dout <= tst_wdata;
					sram_dout_en <= 1;
					st <= S_WR1;
				end
				else begin
					sram_oe_n <= 0;
					st <= S_RD1;
				end
			end
			else if (rst_n && !snes_soon) begin
				// the Super FX: a write, a byte of its RAM, a byte of its ROM
				if (g_wr) begin
					who <= C_GWR;
					bq_valid <= 0;
					sram_a <= g_ram_a[21:1];
					sram_dout <= {BSRAM_D, BSRAM_D};
					sram_ub_n <= ~g_ram_a[0]; sram_lb_n <= g_ram_a[0];
					sram_dout_en <= 1;
					st <= S_WR1;
				end
				else if (g_rrd) begin
					who <= C_BSRAM; bq_valid <= 0;
					sram_a <= g_ram_a[21:1]; sel_hi <= g_ram_a[0]; acc_a <= g_ram_a;
					sram_oe_n <= 0;
					st <= S_RD1;
				end
				else if (g_ord) begin
					who <= C_ROM; rq_valid <= 0;
					sram_a <= rom_pa[21:1]; sel_hi <= rom_pa[0]; acc_a <= rom_pa;
					sram_oe_n <= 0;
					st <= S_RD1;
				end
				// the MSU-1: the data port's byte, then audio samples
				else if (m_dneed) begin
					who <= C_MSU; m_kind <= 0; m_fetch <= msu_fetch_t;
					// (0.27, msu_cmd[4]: the data ring is the 256 KB at 0x380000)
					sram_a <= msu_cmd[4] ? {4'b1110, msu_dp[17:1]} : (MSU_DBUF >> 1) + msu_dp[14:1]; sel_hi <= msu_dp[0];
					sram_oe_n <= 0;
					st <= S_RD1;
				end
				else if (m_need && !m_done) begin
					who <= C_MSU; m_kind <= 1;
					sram_a <= (MSU_ABUF >> 1) + {m_ap, m_half};
					sram_oe_n <= 0;
					st <= S_RD1;
				end
			end
		end
		S_RD1: st <= S_RD2;
		S_RD2: begin
			sram_oe_n <= 1;
			case (who)
				C_ROM:   begin ROM_QB  <= sel_hi ? sram_din[15:8] : sram_din[7:0]; rq_a <= acc_a; rq_valid <= 1; end
				C_WRAM:  WRAM_Q  <= sel_hi ? sram_din[15:8] : sram_din[7:0];
				C_BSRAM: begin BSRAM_Q <= sel_hi ? sram_din[15:8] : sram_din[7:0]; bq_a <= acc_a; bq_valid <= 1; end
				C_MSU:   if (!m_kind) begin msu_q <= sel_hi ? sram_din[15:8] : sram_din[7:0]; msu_ack_t <= m_fetch; end
				         else if (!m_half) begin m_l <= sram_din; m_half <= 1; end
				         else begin m_r <= sram_din; m_half <= 0; m_done <= 1; end
				default: begin tst_rdata <= sram_din; tst_busy <= 0; tst_ack_t <= tst_req_t; end
			endcase
			st <= S_IDLE;
		end
		S_WR1: begin sram_we_n <= 0; st <= S_WR2; end
		S_WR2: begin sram_we_n <= 1; st <= S_WR3; end
		S_WR3: begin
			sram_dout_en <= 0;
			if (who == C_HOST) begin tst_busy <= 0; tst_ack_t <= tst_req_t; end
			if (who == C_GWR && !BSRAM_WE_N) gw_done <= 1;
			st <= S_IDLE;
		end
		default: st <= S_IDLE;
	endcase
	if (!rst_n) begin rq_valid <= 0; bq_valid <= 0; m_half <= 0; end
end

// ------------------------------------------------------------------ pads
// Next sticks: joy = {fire2, fire1, up, down, left, right}; Mega Drive
// extras ext = {mode, start, A, X, Y, Z}.  Each SNES button takes the pad
// button pad_map picks for it (0.17, the menu's Controls page): 0 B (fire 1),
// 1 C (fire 2), 2 A, 3 X, 4 Y, 5 Z, 6 Start, 7 Mode.  The default (and
// until 0.16 the only) map: SNES B = B, A = C, X = A, Y = Y, L = X, R = Z,
// Start, Select = Mode.
// MiSTer order: [0] R [1] L [2] D [3] U [4] A [5] B [6] X [7] Y [8] L [9] R [10] Sel [11] Start
wire        swap = cfg_m[20];
wire        pads_off = cfg_m[19];
reg   [5:0] jl_s, jr_s;
reg   [5:0] el_s, er_s;
reg  [11:0] kp_s;
reg  [26:0] pm_s;
always @(posedge clk_snes) begin jl_s <= joy_l; jr_s <= joy_r; el_s <= ext_l; er_s <= ext_r; kp_s <= kpad[11:0]; pm_s <= pad_map; end
// 0.32, autofire: the SNES button pm_s[26:24] picks (1..6 = A B X Y L R,
// bits 4..9 of a pad word) is let through two frames in four while it is
// held, so a game sees it pressed and let go 15 times a second.  A frame is
// one latch of the pads (JOY_STRB).
reg  [1:0] af_n = 0;
reg        strb_d = 0;
always @(posedge clk_snes) begin strb_d <= JOY_STRB; if (JOY_STRB & ~strb_d) af_n <= af_n + 1'd1; end
function [11:0] autofire(input [11:0] p);
	begin
		autofire = p;
		if (pm_s[26:24] != 0 && af_n[1]) autofire[4'd3 + pm_s[26:24]] = 1'b0;
	end
endfunction
function [11:0] snes_pad(input [5:0] j, input [5:0] e, input [23:0] m);
	reg [7:0] s;
	begin
		s = {e[5], e[4], e[0], e[1], e[2], e[3], j[5], j[4]};   // Mode Start Z Y X A C B
		snes_pad = {s[m[23:21]], s[m[20:18]], s[m[17:15]], s[m[14:12]],   // Start Select R L
		            s[m[11:9]], s[m[8:6]], s[m[5:3]], s[m[2:0]],         // Y X B A
		            j[3], j[2], j[1], j[0]};
	end
endfunction
wire [11:0] p1 = pads_off ? 12'd0 : autofire(snes_pad(swap ? jl_s : jr_s, swap ? el_s : er_s, pm_s[23:0]) | kp_s);   // player 1: the right port
wire [11:0] p2 = pads_off ? 12'd0 : autofire(snes_pad(swap ? jr_s : jl_s, swap ? er_s : el_s, pm_s[23:0]));

// the serial order: B Y Select Start Up Down Left Right A X L R, then 1s
function [15:0] serial(input [11:0] p);
	serial = ~{p[5], p[7], p[10], p[11], p[3], p[2], p[1], p[0], p[4], p[6], p[8], p[9], 4'b0000};
endfunction
reg  [15:0] sh1 = 16'hFFFF, sh2 = 16'hFFFF;
reg         c1_d = 0, c2_d = 0;
always @(posedge clk_snes) begin
	c1_d <= JOY1_CLK;
	c2_d <= JOY2_CLK;
	if (JOY_STRB) begin sh1 <= serial(p1); sh2 <= serial(p2); end
	else begin
		if (~c1_d & JOY1_CLK) sh1 <= {sh1[14:0], 1'b0};
		if (~c2_d & JOY2_CLK) sh2 <= {sh2[14:0], 1'b0};
	end
end
// (line low = pressed; after the 16 bits a pad reads 1 in $4016/$4017:
// the shifted-in 0s; bit 1 high = no multitap)
assign JOY1_DI = {1'b1, sh1[15]};
assign JOY2_DI = {1'b1, sh2[15]};

// ------------------------------------------------------------------ MSU-1 audio
// The firmware writes the track's samples (44.1 kHz, 16-bit stereo, as in
// the .pcm file) into the audio ring at MSU_ABUF, 8192 samples of 4 bytes,
// and says how far with msu_aw ([12:0] samples written, mod 8192; [16] the
// track ends there; [17] start again at 0).  m_ap is the sample played next.
always @(posedge clk_sys) begin
	maw_q <= msu_aw_t;
	// 44.1 kHz: add 17199, wrap at 16740000 (exact at 27 x 62/39 MHz)
	if (m_acc >= 24'd16740000 - 24'd17199) m_acc <= m_acc + 24'd17199 - 24'd16740000;
	else m_acc <= m_acc + 24'd17199;
	if (m_done) begin m_need <= 0; m_ap <= m_ap + 1'd1; m_out_l <= m_l; m_out_r <= m_r; end
	else if (m_acc >= 24'd16740000 - 24'd17199 && !m_need) begin
		if (msu_play && !msu_abusy) begin
			if (m_ap != m_aw) m_need <= 1;
			else if (m_aend) msu_end_t <= ~msu_end_t;   // the track is over: msu1.v stops
		end
		else begin m_out_l <= 0; m_out_r <= 0; end
	end
	if (maw_q != msu_aw_t) begin
		m_aw <= msu_aw[12:0]; m_aend <= msu_aw[16];
		if (msu_aw[17]) m_ap <= 0;   // (sent with the audio stopped: no fetch is under way)
	end
	if (!rst_n) begin m_need <= 0; m_out_l <= 0; m_out_r <= 0; end
end

// mixed into the console's sound, at the MSU-1's volume, clipped.  The
// console's samples are first taken into clk_sys registers with nothing in
// the way (au_l / au_r, as until 0.16): 0.18 to 0.20 had the adder and the
// clipping in the crossing from clk_snes itself, and ordinary games had
// noise in their sound at times.
//
// 0.26: each stream is then drawn as straight lines between its samples
// (audio_interp), and those are what is mixed.  SND_RDY is one clk_snes
// clock (two of clk_sys) as the console's sample changes; an MSU-1 sample is
// due on each 44.1 kHz tick.
reg  signed [23:0] mv_l = 0, mv_r = 0;
reg  [15:0] au_l = 0, au_r = 0;
reg  [15:0] al = 0, ar = 0;
reg         rdy_q = 0, au_stb = 0;
wire signed [15:0] ai_l, ai_r, mi_l, mi_r;
wire        m_tick = m_acc >= 24'd16740000 - 24'd17199;
function [15:0] sat(input signed [16:0] v);
	sat = (v[16] != v[15]) ? {v[16], {15{~v[16]}}} : v[15:0];
endfunction
// the console gives 32072 samples a second here (1338.3 clocks of clk_sys
// each); 44.1 kHz is 973.31
audio_interp #(.STEP(784))  a_int (.clk(clk_sys), .stb(au_stb), .din_l(au_l),    .din_r(au_r),    .out_l(ai_l), .out_r(ai_r));
audio_interp #(.STEP(1077)) m_int (.clk(clk_sys), .stb(m_tick), .din_l(m_out_l), .din_r(m_out_r), .out_l(mi_l), .out_r(mi_r));
// 0.32, the Sound page (audio_cfg): an MSU-1 track at 100, 75, 50 or 25 % of
// the level the game sets; then stereo, mono or the two sides swapped; then
// a one-pole low-pass at 13.3 kHz or 6.7 kHz (clk_sys / (2 pi 2^9 or 2^10)),
// as a real console's output stage rounds the sound off.
function signed [15:0] mlev(input signed [15:0] v);
	case (audio_cfg[3:2])
		2'd0: mlev = v;
		2'd1: mlev = v - (v >>> 2);
		2'd2: mlev = v >>> 1;
		2'd3: mlev = v >>> 2;
	endcase
endfunction
wire signed [15:0] ml = mlev(mv_l[23:8]), mr = mlev(mv_r[23:8]);
always @(posedge clk_sys) begin
	rdy_q  <= SND_RDY;
	au_stb <= SND_RDY & ~rdy_q;
	au_l <= AUDIO_L;
	au_r <= AUDIO_R;
	mv_l <= mi_l * $signed({1'b0, msu_vol});
	mv_r <= mi_r * $signed({1'b0, msu_vol});
	al <= sat($signed({ai_l[15], ai_l}) + $signed({ml[15], ml}));
	ar <= sat($signed({ai_r[15], ai_r}) + $signed({mr[15], mr}));
end
wire signed [16:0] mono = $signed({al[15], al}) + $signed({ar[15], ar});
reg  signed [15:0] sl = 0, sr = 0;
always @(posedge clk_sys) begin
	sl <= audio_cfg[4] ? mono[16:1] : audio_cfg[5] ? ar : al;
	sr <= audio_cfg[4] ? mono[16:1] : audio_cfg[5] ? al : ar;
end
lowpass1 lp_l (.clk(clk_sys), .mode(audio_cfg[7:6]), .x(sl), .y(pcm_l));
lowpass1 lp_r (.clk(clk_sys), .mode(audio_cfg[7:6]), .x(sr), .y(pcm_r));

// 48 kHz from 42.9231 MHz (27 x 62/39): add 13, wrap at 11625 (exact:
// 48000 x 11625/13 = 42923077)
reg [15:0] aacc = 0;
always @(posedge clk_sys) begin
	pcm_ce <= 0;
	if (aacc >= 16'd11625 - 16'd13) begin aacc <= aacc + 16'd13 - 16'd11625; pcm_ce <= 1; end
	else aacc <= aacc + 16'd13;
end

// (0.38) the jack's modulators step at clk_sys / 4
reg [1:0] dac_div = 0;
always @(posedge clk_sys) dac_div <= dac_div + 2'd1;
sigma_delta2 dac_l (.clk(clk_sys), .ce(dac_div == 0), .din(pcm_l), .dout(audio_l));
sigma_delta2 dac_r (.clk(clk_sys), .ce(dac_div == 0), .din(pcm_r), .dout(audio_r));

endmodule
