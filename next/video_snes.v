// SNESNext video: the SNES picture to 1280x720p or 720x480p 60 Hz for HDMI
// and VGA, or 15 kHz RGB for SCART, with the OSD.
//
// A SNES line is 1364 master clocks (341 dots of 4).  The PPU gives two
// colours a dot, main screen then sub screen (DOTCLK low / high): both are
// pixels in hires (512 a line), otherwise the main one is shown twice.  The
// line's 512 half-dots go into a 4-line buffer, 15-bit colour.
//
// 720p: clk_vid = 74.250 MHz, master clock x 429/124 (clocks_snes.v), so a
// SNES line lasts exactly three 1573-clock output lines; each SNES line is
// shown three times, every half-dot two pixels wide (a dot 4, hires 2: no
// uneven pixels), 1024 pixels in the middle of 1280.  The frame is 3 x the
// SNES's lines (786 NTSC, 936 PAL).
// 480p: 27.000 MHz (master clock x 39/31), so a SNES line is exactly two
// 858-clock lines; each SNES line is shown twice, 704 pixels wide.  The
// frame is 2 x the SNES's lines (524 NTSC, 624 PAL).
//
// The output frame is re-aligned to the SNES's once a frame.  Its line
// count comes from the SNES frame of the same field, so the counters are
// normally already right at the lock.  Every line is 858 / 1573 clocks but
// one in the vertical blanking, which takes up the SNES's short line (NTSC
// frames alternate: every second one has a line 4 master clocks short).
//
// GPL-3.0

module video_snes
(
	// SNES side (clk_snes)
	input         clk_snes,
	input   [7:0] r_in, g_in, b_in,
	input         dotclk,
	input         hde_in,       // picture dots of a line
	input         vde_in,       // picture lines of a frame
	input         hs_in, vs_in, // the SNES's own syncs (active high), for 15 kHz RGB
	input         field_in,
	input         interlace_in,
	input         v224_in,
	input         hires_in,     // both half-dots are pixels; else the first (main screen) is shown twice
	input         rgb15k,
	input         clk_sys,
	input  [15:0] pcm_l,
	input  [15:0] pcm_r,
	input         pcm_ce,

	// options (any clock, quasi-static)
	input   [1:0] scanlines,    // 0 off, 1 25 %, 2 50 %, 3 75 %
	// (0.39, as NEXT7800 / NEXTAtari800) the picture's position, -50..+50 each
	// (two's complement): [6:0] HDMI left-right (2 pixels a step at 480p, 3 at
	// 720p), [13:7] HDMI up-down (SNES lines), [20:14] RGB left-right (4 clocks
	// of 27 MHz), [27:21] RGB up-down (lines).  The HDMI ones move VGA's 31 kHz
	// picture too: it is the same signal.
	input  [27:0] pos,
	input         dvi_mode,
	input         aspect43,     // 720p: 896 pixels wide (4:3) instead of 1024 (sharp: 4 pixels a dot)
	input         mode720,      // HDMI as 1280x720p (clk_vid then 74.25 MHz) instead of 720x480p

	// OSD (clk_sys port, from the control CPU)
	input         io_osd,
	input         io_strobe,
	input  [15:0] io_din,

	// clk_pix: 27.000 MHz, the 15 kHz RGB path; clk_vid: the output pixel
	// clock, clk_pix or 74.25 MHz (720p), clk_x5 five times it
	input         clk_pix,
	input         clk_vid,
	input         clk_x5,
	input         rst,

	output reg [7:0] vga_r, vga_g, vga_b,
	output reg    vga_hs, vga_vs,

	output  [3:0] tmds_p,
	output  [3:0] tmds_n,

	// measurements for the menu's info line (quasi-static)
	output reg [9:0]  dbg_snes_lines = 0,   // SNES lines per frame
	output reg [19:0] dbg_frame_clks = 0,   // master clocks per frame
	output reg [9:0]  dbg_lock_v = 0,       // output line counter when the frame lock hits
	output reg [10:0] dbg_out_lines = 0     // output lines between two locks
);

function [7:0] x8(input [4:0] c); x8 = {c, c[4:2]}; endfunction

// ------------------------------------------------------------------ input side (clk_snes)
// 4 lines x 512 half-dots, 15-bit colour, one block RAM
reg  [14:0] lbuf [0:2047];
reg         dot_d = 0, hde_d = 0, vde_d = 0, hs_d = 0;
reg   [9:0] xin = 0;
reg   [1:0] lin = 0;
reg         sync_t = 0;
reg  [19:0] fclk = 0;
reg   [9:0] flines = 0;
reg  [19:0] f_prev = 0;        // the frame that just ended: master clocks
reg   [9:0] n_prev = 0;        //                            lines
reg         fld_prev = 0, fld_cur = 0, v224_l = 0, ilace_l = 0;
reg         first = 1;
reg  [14:0] main_c = 0;
reg  [14:0] pix_hold = 0;        // the colour shown now (main screen in low resolution), for 15 kHz
// (0.34) the 15 kHz picture's blanking, three clocks behind HDE: a dot's
// main-screen half comes two clocks after HDE rises and pix_hold takes it a
// clock later.  Until 0.33 the blanking was HDE itself, so every 15 kHz line
// began with three clocks of the colour pix_hold still held from the line
// before (its last column) and the picture sat most of a dot to the right.
reg   [2:0] blank15_d = 3'b111;
wire [31:0] fl_n = ({12'd0, fclk} + 32'd682) * 32'd3075;
always @(posedge clk_snes) begin
	dot_d <= dotclk;
	if (!dotclk || hires_in) pix_hold <= {r_in[7:3], g_in[7:3], b_in[7:3]};
	blank15_d <= {blank15_d[1:0], ~(hde_in & vde_in)};
	hde_d <= hde_in;
	vde_d <= vde_in;
	hs_d  <= hs_in;
	fclk  <= fclk + 1'd1;
	if (hs_in & ~hs_d) flines <= flines + 1'd1;
	if (hde_in & ~hde_d) begin xin <= 0; lin <= lin + 1'd1; end
	// (0.34: hde_d too, for the half-dot on the clock HDE falls: the second
	// half of the line's last dot, which until 0.33 was never written and
	// showed as a sliver of black, or of an old line, at the right edge)
	else if ((dot_d ^ dotclk) && (hde_in || hde_d) && xin != 10'd512) begin
		// each dot is two halves: the main screen (DOTCLK low) then the sub
		// screen, which is only a picture of its own in hires
		if (!dotclk) main_c <= {r_in[7:3], g_in[7:3], b_in[7:3]};
		lbuf[{lin, xin[8:0]}] <= (dotclk && !hires_in) ? main_c : {r_in[7:3], g_in[7:3], b_in[7:3]};
		xin <= xin + 1'd1;
	end
	if (vde_in & ~vde_d) begin            // the first picture line comes next
		lin <= 2'd3;                      // (so it is written to buffer line 0)
		// lines: the master clocks / 1364, rounded (x 3075 / 2^22), rather
		// than the hsyncs counted, which can lose one on the frame's edge
		f_prev <= fclk; n_prev <= fl_n[31:22];
		fld_prev <= fld_cur; fld_cur <= field_in;
		v224_l <= v224_in; ilace_l <= interlace_in;
		dbg_frame_clks <= fclk; dbg_snes_lines <= flines;
		fclk <= 20'd1; flines <= 0;
		if (!first) sync_t <= ~sync_t;
		first <= 0;
	end
end

// ------------------------------------------------------------------ output timing (clk_vid)
// SNESNext 0.12: every line has one length, 858 clocks at 480p (exactly
// half a SNES line: clocks_snes.v) or 1573 at 720p (a third), and a frame
// has 2 (480p) or 3 (720p) output lines per SNES line: 524 for an ordinary
// 262-line NTSC frame, 526 / 789 for 263, 624 / 936 for 312 PAL lines.  (Until
// 0.11 a 480p frame was 525 lines and the clocks were shared out as uneven
// line lengths, which some screens read as 721 x 480.)  The line count of
// the coming frame is the last one of the same field, so the frame lock
// normally finds the counters already right and moves nothing.
//
// The one thing whole lines can't follow: in a non-interlaced NTSC frame
// every second field has one SNES line 4 master clocks short (1360), 5.03
// clocks at 480p, 13.84 at 720p.  The frame's length in output clocks is
// worked out from its master clocks (with the fraction carried on) and the
// difference (adj) goes into one line in the vertical blanking, ADJ_LINE
// (after the picture, before the sync); every other line stays exactly
// 858 / 1573.  The HDMI transmitter re-anchors its line count on each
// hsync, so that line moves none of its data islands (0.16; until then a
// 14-clock-short line at 720p pushed them into the next picture line's
// preamble: no signal on a KOORUI while a game ran in 0.12 to 0.14.  0.15
// spread it over picture lines instead, which the monitor showed as a
// band of jittering lines).
reg        m720 = 0;
reg  [1:0] m720_s = 0;
wire [10:0] H_ACT = m720 ? 11'd1280 : 11'd720;
wire [10:0] H_SS  = m720 ? 11'd1328 : 11'd736;
wire [10:0] H_SE  = m720 ? 11'd1368 : 11'd798;
wire [10:0] H_TOT = m720 ? 11'd1573 : 11'd858;
wire [9:0]  V_ACT = m720 ? 10'd720  : 10'd480;
wire [9:0]  V_SS  = m720 ? 10'd725  : 10'd489;
wire [9:0]  V_SE  = m720 ? 10'd730  : 10'd495;
wire [9:0]  ADJ_LINE = m720 ? 10'd722 : 10'd482;
localparam X0_480 = 11'd8;            // 480p: 704 pixels from x = 8

reg [10:0] h = 0;
reg  [9:0] v = 0;
reg  [9:0] n_cur = 10'd262;           // SNES lines in the coming frame
// (v_tot follows the mode at once: with no game running there is no lock to
// set it, and a 480p count at 720p never reaches the picture's end or the
// vsync: 0.12's first build showed no picture in 720p before a game ran)
wire [9:0] v_tot = m720 ? n_cur + {n_cur[8:0], 1'b0} : {n_cur[8:0], 1'b0};
reg  [2:0] sync_s = 0;
reg [10:0] m_out = 0;
reg [10:0] h_len = 11'd858;           // this line
reg signed [7:0] adj = 0;             // clocks added to the frame (see above)

// per field: the last frame's master clocks and lines
reg [19:0] tf [0:1];
reg  [9:0] tn [0:1];
reg  [1:0] tvalid = 0;
reg [19:0] f_in_s = 0;
reg  [9:0] n_in_s = 0;
reg        fp_s = 0, fc_s = 0, v224_s = 0, il_s = 0;
initial begin tf[0] = 0; tf[1] = 0; tn[0] = 0; tn[1] = 0; end

// T = (F x NUM + carry) / DEN output clocks for the coming frame (restoring
// division, one bit per clock), then adj = T - v_tot x H_TOT.  NUM / DEN:
// 480p 39/31 (27 / 21.4615 MHz), 720p 429/124 (74.25 / 21.4615 MHz)
reg  [5:0] dv_step = 0;
reg  [1:0] dv_phase = 0;              // 0 idle, 1 dividing, 3 start
reg [27:0] dv_num = 0, dv_rem = 0;
reg [27:0] dv_q = 0;
reg [27:0] dv_den = 0;
reg [10:0] carry = 0;                 // remainder of the division, carried on
reg [20:0] t_nom = 0;                 // v_tot x H_TOT (quasi-static)
wire [10:0] NUM = m720 ? 11'd429 : 11'd39;
wire [10:0] DEN = m720 ? 11'd124 : 11'd31;
wire [28:0] dv_try = {dv_rem[26:0], dv_num[27]} - {1'b0, dv_den};

// output line 0 shows SNES picture line -top (top = 8 in 224-line mode, so
// it sits in the middle of 240); the lock is when the first SNES picture
// line starts.  That line is complete one SNES line later; output line 0
// comes 2 output lines after that.  (v is set a clock after the lock,
// with the coming frame's line count and mode: v_tot changes from frame to
// frame in interlace.)
// (0.39) top moves with the menu's HDMI up-down: + is down (more lines
// above the picture), - up; 10-bit two's complement from here on
reg  [27:0] pos_v = 0, pos_v1 = 0;
always @(posedge clk_vid) begin pos_v1 <= pos; pos_v <= pos_v1; end
wire [9:0] top    = (v224_s ? 10'd8 : 10'd0) + {{3{pos_v[13]}}, pos_v[13:7]};
wire [9:0] k      = m720 ? 10'd3 : 10'd2;

always @(posedge clk_vid) begin
	m720_s   <= {m720_s[0], mode720};
	m720     <= m720_s[1];
	sync_s   <= {sync_s[1:0], sync_t};
	t_nom    <= v_tot * H_TOT;

	// the division
	if (dv_phase == 2'd1) begin
		if (!dv_try[28]) begin dv_rem <= dv_try[27:0]; dv_q <= {dv_q[26:0], 1'b1}; end
		else begin dv_rem <= {dv_rem[26:0], dv_num[27]}; dv_q <= {dv_q[26:0], 1'b0}; end
		dv_num  <= {dv_num[26:0], 1'b0};
		dv_step <= dv_step + 1'd1;
		if (dv_step == 6'd27) begin : done
			reg [27:0] q;
			reg [21:0] d;
			q = dv_try[28] ? {dv_q[26:0], 1'b0} : {dv_q[26:0], 1'b1};
			carry <= dv_try[28] ? {dv_rem[9:0], dv_num[27]} : dv_try[10:0];
			d = q[21:0] - {1'b0, t_nom};
			// (a frame within 60 clocks of whole lines; else nothing, and
			// the lock puts it right)
			if (q[27:22] == 0 && ($signed(d) < 22'sd60) && ($signed(d) > -22'sd60)) adj <= d[7:0];
			else begin adj <= 0; carry <= 0; end
			dv_step  <= 0;
			dv_phase <= 0;
		end
	end

	if (h == h_len - 1'd1) begin : line_end
		reg [9:0] nl;
		nl = (v >= v_tot - 1'd1) ? 10'd0 : v + 1'd1;
		h <= 0;
		v <= nl;
		h_len <= (nl == ADJ_LINE) ? H_TOT + {{3{adj[7]}}, adj} : H_TOT;
	end
	else h <= h + 1'd1;
	if (h == h_len - 1'd1) m_out <= m_out + 1'd1;

	if (sync_s[2] ^ sync_s[1]) begin
		// (the input side's frame values are stable until its next frame)
		f_in_s <= f_prev; n_in_s <= n_prev;
		fp_s <= fld_prev; fc_s <= fld_cur; v224_s <= v224_l; il_s <= ilace_l;
		tf[fld_prev] <= f_prev; tn[fld_prev] <= n_prev;
		tvalid[fld_prev] <= 1'b1;
		dbg_lock_v <= v; dbg_out_lines <= m_out; m_out <= 0;
		// normally v and h are already right here; only a change of frame
		// length (or the start) moves them (v: the next clock)
		if (h > 11'd7 || h < 11'd1) h <= 11'd4;
		dv_phase <= 2'd3;                  // start the sum next clock
	end
	else if (dv_phase == 2'd3) begin
		// the coming frame is of field fc_s: its last length, else the one
		// just measured
		begin : start
			reg [19:0] f;
			reg [9:0]  n, vt;
			reg [10:0] lr;
			f = tvalid[fc_s] ? tf[fc_s] : f_in_s;
			n = tvalid[fc_s] ? tn[fc_s] : n_in_s;
			if (!(n > 10'd250 && n < 10'd330)) n = 10'd262;   // no sensible frame
			vt = m720 ? n + {n[8:0], 1'b0} : {n[8:0], 1'b0};
			n_cur <= n;
			// (0.39: top signed; lr stays positive, between 400 and 1110)
			lr = {1'b0, vt} - {1'b0, k} + (m720 ? {top[9], top} + {top, 1'b0} : {top, 1'b0}) - 11'd2;
			v  <= (lr >= {1'b0, vt}) ? lr[9:0] - vt : lr[9:0];
			dv_num  <= {8'd0, f} * NUM + carry;
			dv_den  <= {17'd0, DEN};
			dv_rem  <= 0; dv_q <= 0; dv_step <= 0;
		end
		dv_phase <= 2'd1;
	end
end

// the source line: 720p v/3, 480p v/2, minus top; the half-dot: 720p
// (h - 128) / 2, 480p (h - 8) x 8/11
reg  [9:0] vq = 0;
reg  [1:0] vr = 0;
reg  [9:0] v_prev = 0;
reg        v_ok = 0;
always @(posedge clk_vid) begin
	v_prev <= v;
	if (v != v_prev) begin
		if (v == 10'd0) begin vq <= 0; vr <= 0; v_ok <= 1; end
		else if (v == v_prev + 1'd1) begin
			if (vr == k[1:0] - 1'd1) begin vr <= 0; vq <= vq + 1'd1; end else vr <= vr + 1'd1;
		end
		else v_ok <= 0;                   // the frame lock jumped: blank until line 0
	end
end
wire [10:0] src_s = {1'b0, vq} - {top[9], top};        // signed: < 0 above the picture
wire        src_in = !src_s[10] && src_s[9:0] < (v224_s ? 10'd224 : 10'd239);
wire  [1:0] src_line = src_s[1:0];

// the half-dot: a step of 8/DEN per pixel from x = X0.  720p sharp 8/16
// (2 pixels a half-dot, 1024 wide), 720p 4:3 8/14 (896 wide: 4:3 for the 672 lines of a 224-line picture), 480p 8/11 (704)
reg         a43 = 0;
always @(posedge clk_vid) a43 <= aspect43;
wire [10:0] XW  = m720 ? (a43 ? 11'd896 : 11'd1024) : 11'd704;
wire  [4:0] DENX = m720 ? (a43 ? 5'd14 : 5'd16) : 5'd11;
// (0.39, as NEXTAtari800) the start moved by the menu's HDMI left-right, 2
// output pixels a step at 480p, 3 at 720p; a start left of the line's first
// pixel begins counting in the line before, in its blanking (X0S)
wire signed [12:0] xs1 = $signed({{6{pos_v[6]}}, pos_v[6:0]});
wire signed [12:0] xsh = m720 ? xs1 + (xs1 <<< 1) : (xs1 <<< 1);
wire signed [12:0] x0n = $signed({2'b00, m720 ? (a43 ? 11'd192 : 11'd128) : X0_480}) + xsh;
reg  signed [12:0] X0 = 13'sd8;
reg         [10:0] X0S = 11'd7;
always @(posedge clk_vid) begin
	X0  <= x0n;
	X0S <= (x0n <= 13'sd0) ? h_len - 1'd1 + x0n[10:0] : x0n[10:0] - 1'd1;
end
reg   [4:0] hx = 0;
reg   [8:0] sx = 0;
always @(posedge clk_vid) begin
	if (h == X0S) begin hx <= 0; sx <= 0; end
	else if (hx + 5'd8 >= DENX) begin hx <= hx + 5'd8 - DENX; sx <= sx + 1'd1; end
	else hx <= hx + 5'd8;
end
wire signed [12:0] h_s = $signed({2'b00, h});
wire        in_x   = (h_s >= X0) && (h_s < X0 + $signed({2'b00, XW}));
wire  [8:0] sample = sx;

reg  [14:0] pix15;
reg         de0 = 0, hs0 = 0, vs0 = 0, odd0 = 0, pic0 = 0;
always @(posedge clk_vid) begin
	pix15 <= lbuf[{src_line, sample}];
	de0  <= (h < H_ACT) && (v < V_ACT);
	pic0 <= in_x && src_in && v_ok;
	hs0  <= (h >= H_SS) && (h < H_SE);
	// (CEA-861: the vsync edges coincide with an hsync's leading edge)
	if (h == H_SS) vs0 <= (v >= V_SS) && (v < V_SE);
	odd0 <= m720 ? (vr == 2'd2) : vr[0];
end

// 5 bits to 8, then scanlines on the last line of each group
reg  [1:0] sl_p = 0;
always @(posedge clk_vid) sl_p <= scanlines;
function [7:0] dim(input [7:0] c, input [1:0] s);
	case (s)
		2'd1: dim = c - {2'b00, c[7:2]};
		2'd2: dim = {1'b0, c[7:1]};
		2'd3: dim = {2'b00, c[7:2]};
		default: dim = c;
	endcase
endfunction

reg  [23:0] rgb1;
reg         de1 = 0, hs1 = 0, vs1 = 0;
always @(posedge clk_vid) begin
	rgb1 <= !(de0 && pic0) ? 24'd0 : odd0 ? {dim(x8(pix15[14:10]), sl_p), dim(x8(pix15[9:5]), sl_p), dim(x8(pix15[4:0]), sl_p)}
	                            : {x8(pix15[14:10]), x8(pix15[9:5]), x8(pix15[4:0])};
	de1 <= de0; hs1 <= hs0; vs1 <= vs0;
end

// ------------------------------------------------------------------ 15 kHz RGB
// The SNES's own picture, sampled in clk_pix.  In RGB mode the menu goes on
// this signal instead (HDMI keeps the 480p picture without it).
// ------------------------------------------------------------------ 15 kHz RGB position (0.39)
// NEXTAtari800 moves its 15 kHz picture by sending it through a delay buffer
// and taking the syncs from it at another point; NEXTSNES has no block RAM
// left for that buffer, so here the picture stays where the SNES puts it and
// its syncs are made again, earlier or later:
//  - left-right: the line sync rises 4 clocks a step early (+, picture to
//    the right), timed from the last line's length, or late (-);
//  - up-down: the frame sync rises that many lines early (+, picture down),
//    for the coming frame, from the line count of the frame before last (in
//    interlace that is the same field), or late (-), and is as many lines long
//    as the SNES's.  It starts and ends on the moved line syncs, so composite
//    sync stays clean; when the SNES's own frame sync starts mid-line (the
//    second field in interlace) the moved one does too.
// With both at 0 the SNES's own syncs go out, exactly as before 0.39.
reg  [27:0] pos_p = 0, pos_p1 = 0;
always @(posedge clk_pix) begin pos_p1 <= pos; pos_p <= pos_p1; end
wire  [6:0] px15 = pos_p[20:14];
wire  [6:0] py15 = pos_p[27:21];
wire        px_pos = ~px15[6] & |px15[5:0];         // left-right > 0
wire  [6:0] py_mag = py15[6] ? -py15 : py15;       // |up-down|
// early frame sync: up-down > 0, or 0 with the line sync early (its line 0
// then starts in the frame before)
wire        v_adv  = (~py15[6] & |py15[5:0]) | (~|py15 & px_pos);
reg         mv15 = 0;
reg   [2:0] hs_r = 0, vs_r = 0;
always @(posedge clk_pix) begin hs_r <= {hs_r[1:0], hs_in}; vs_r <= {vs_r[1:0], vs_in}; mv15 <= |pos_p[27:14]; end
wire        hs_up = hs_r[1] & ~hs_r[2], hs_dn = ~hs_r[1] & hs_r[2];
wire        vs_up = vs_r[1] & ~vs_r[2], vs_dn = ~vs_r[1] & vs_r[2];

// the line: clocks since the SNES's line sync rose, the last line's length
// (1715 or so), its sync's width
reg  [10:0] lcnt = 0, llen = 11'd1715;
reg   [7:0] hwid = 8'd100;
// the moved line sync rises at lcnt = hfire (early: a line's length less 4
// a step, in the line before; late: 4 a step); hcnt counts from it, for the
// half-line point
wire  [8:0] h4 = {px15[6] ? -px15 : px15, 2'b00};
reg  [10:0] hfire = 0;
reg   [9:0] hcnt = 0;
always @(posedge clk_pix) hfire <= px_pos ? llen - {2'b00, h4} : {2'b00, h4};
wire        h_go = lcnt == hfire;
always @(posedge clk_pix) if (h_go) hcnt <= 0; else if (hcnt != 10'h3FF) hcnt <= hcnt + 1'd1;
wire        h_half = hcnt == llen[10:1];

// the frame: lines since the SNES's frame sync rose (a line sync within 32
// clocks after it is the frame's line 0 and not counted); per frame the
// lines (the last, the one before) and whether the sync rose mid-line
reg   [9:0] vline = 0, vtot_a = 10'd262, vtot_b = 10'd262;
reg   [5:0] since_v = 6'h3F;
reg         half_c = 0, half_a = 0;
reg   [3:0] vlen = 4'd3;
wire        v_end = lcnt > 11'd1680;                // a frame sync just before a line sync (lines are 1715 clocks)
always @(posedge clk_pix) begin
	if (hs_up) begin
		lcnt <= 0;
		if (lcnt > 11'd1500 && lcnt < 11'd1950) llen <= lcnt + 1'd1;
		if (since_v[5]) vline <= vline + 1'd1;
	end
	else if (lcnt != 11'h7FF) lcnt <= lcnt + 1'd1;
	if (hs_dn) hwid <= (lcnt > 11'd254) ? 8'd255 : lcnt[7:0] + 1'd1;
	if (vs_up) begin
		since_v <= 0;
		vline   <= 0;
		vtot_a  <= v_end ? vline + 1'd1 : vline;
		vtot_b  <= vtot_a;
		half_a  <= half_c;
		half_c  <= |lcnt[10:5] && !v_end;
	end
	else if (!since_v[5]) since_v <= since_v + 1'd1;
	if (vs_dn) vlen <= (v_end ? vline + 1'd1 : vline) > 10'd15 ? 4'd15 : (v_end ? vline[3:0] + 1'd1 : vline[3:0]);
end

// the moved syncs
reg   [7:0] hleft = 0;
reg         hs_m = 0, vs_m = 0;
reg   [3:0] vleft = 0;
reg         vpend = 0, vpend_to = 0, vh_l = 0;
wire  [9:0] v_of  = vline + {9'd0, px_pos};        // the line a moved line sync starts (early: the next)
wire  [9:0] vtgt  = v_adv ? vtot_b - {3'd0, py_mag} : {3'd0, py_mag};
wire        vhalf = v_adv ? half_a : half_c;
always @(posedge clk_pix) begin
	if (h_go) begin hs_m <= 1; hleft <= hwid; end
	else if (hleft > 8'd1) hleft <= hleft - 1'd1;
	else hs_m <= 0;
	if (h_go && !vpend) begin
		if (!vs_m && v_of == vtgt) begin
			vleft <= vlen; vh_l <= vhalf;
			if (vhalf) begin vpend <= 1; vpend_to <= 1; end else vs_m <= 1;
		end
		else if (vs_m) begin
			if (vleft <= 4'd1) begin
				if (vh_l) begin vpend <= 1; vpend_to <= 0; end else vs_m <= 0;
			end
			vleft <= vleft - 1'd1;
		end
	end
	if (vpend && h_half) begin vs_m <= vpend_to; vpend <= 0; end
end
wire        hs_15 = mv15 ? hs_m : hs_in;
wire        vs_15 = mv15 ? vs_m : vs_in;

reg  [14:0] p15_s = 0;
reg  [2:0] c15_s = 0;          // {blank, hs, vs}
reg  [23:0] rgb15 = 0;
reg         de15 = 0, hs15 = 0, vs15 = 0, sel15 = 0, hs_q15 = 0;
reg  [12:0] idle15 = 13'h1FFF;
reg  [10:0] h15 = 0;
reg   [8:0] v15 = 0;
always @(posedge clk_pix) begin
	sel15 <= rgb15k;
	p15_s <= pix_hold;
	c15_s <= {blank15_d[2], hs_15, vs_15};      // (0.39: the moved syncs, when the RGB position is set)
	// black outside the picture: a TV takes its black level from the back
	// porch, so colour there darkens everything
	// no SNES picture (no game loaded yet): a 15 kHz frame of our own, so
	// the menu is still there
	hs_q15 <= c15_s[1];
	if (c15_s[1] & ~hs_q15) idle15 <= 0;
	else if (idle15 != 13'h1FFF) idle15 <= idle15 + 1'd1;
	if (h15 == 11'd1715) begin h15 <= 0; v15 <= (v15 == 9'd261) ? 9'd0 : v15 + 1'd1; end
	else h15 <= h15 + 1'd1;
	if (idle15 == 13'h1FFF) begin
		rgb15 <= 24'd0;
		de15  <= (h15 >= 11'd330) && (h15 < 11'd1690) && (v15 >= 9'd20) && (v15 < 9'd260);
		hs15  <= h15 < 11'd127;
		vs15  <= v15 < 9'd3;
	end
	else begin
		rgb15 <= c15_s[2] ? 24'd0 : {x8(p15_s[14:10]), x8(p15_s[9:5]), x8(p15_s[4:0])};
		de15  <= ~c15_s[2];
		hs15  <= c15_s[1];
		vs15  <= c15_s[0];
	end
end

// the menu's input: the HDMI/VGA picture, or the 15 kHz one in RGB mode
reg  [23:0] rgb_o = 0;
reg         de_o = 0, hs_o = 0, vs_o = 0;
always @(posedge clk_vid) begin
	rgb_o <= sel15 ? rgb15 : rgb1;
	de_o  <= sel15 ? de15  : de1;
	hs_o  <= sel15 ? hs15  : hs1;
	vs_o  <= sel15 ? vs15  : vs1;
end

// ------------------------------------------------------------------ OSD
wire [23:0] rgb2;
wire        de2, hs2, vs2;
osd osd
(
	.clk_sys   (clk_sys),
	.io_osd    (io_osd),
	.io_strobe (io_strobe),
	.io_din    (io_din),
	.clk_video (clk_vid),
	.din       (rgb_o),
	.de_in     (de_o),
	.vs_in     (vs_o),
	.hs_in     (hs_o),
	.dout      (rgb2),
	.de_out    (de2),
	.vs_out    (vs2),
	.hs_out    (hs2),
	.osd_status()
);

// VGA: the same 480p signal, syncs negative; or 15 kHz RGB with composite
// sync on the hsync pin (vsync pin high), as the Next does in RGB mode.  In
// 720p mode the VGA connector is off (the Next's VGA DAC path is made for
// clocks around 27 MHz); its pins are clocked by the 480p clock.
always @(posedge clk_vid) begin
	{vga_r, vga_g, vga_b} <= (de2 && !m720) ? rgb2 : 24'd0;
	vga_hs <= m720 ? 1'b1 : sel15 ? ~(hs2 ^ vs2) : ~hs2;
	vga_vs <= m720 ? 1'b1 : sel15 ? 1'b1 : ~vs2;
end

// ------------------------------------------------------------------ audio into clk_vid
reg        smp_t = 0;
reg [31:0] smp;
always @(posedge clk_sys) if (pcm_ce) begin smp <= {pcm_l, pcm_r}; smp_t <= ~smp_t; end

reg  [2:0] smp_s = 0;
reg [31:0] smp_pix;
always @(posedge clk_vid) begin
	smp_s <= {smp_s[1:0], smp_t};
	if (smp_s[2] ^ smp_s[1]) smp_pix <= smp;
end

// 48 kHz from 27.000 MHz: add 16, wrap at 9000; from 74.250 MHz (720p):
// wrap at 24750 (both exactly 48000 Hz)
reg [14:0] acc = 0;
reg        audio_ce = 0;
wire [14:0] acc_wrap = m720 ? 15'd24750 : 15'd9000;
always @(posedge clk_vid) begin
	audio_ce <= 0;
	if (acc >= acc_wrap - 15'd16) begin acc <= acc + 15'd16 - acc_wrap; audio_ce <= 1; end
	else acc <= acc + 15'd16;
end

// ------------------------------------------------------------------ TMDS
reg [3:0] rst_pix = 4'hF;
reg       m720_q = 0;
always @(posedge clk_vid or posedge rst)
	if (rst) begin rst_pix <= 4'hF; m720_q <= 0; end
	else begin
		m720_q <= m720;
		// a change of mode resets the transmitter and the serialisers too
		rst_pix <= (m720_q != m720) ? 4'hF : {rst_pix[2:0], 1'b0};
	end

// HDMI: the 480p picture with the menu; in 15 kHz RGB mode the menu is on the
// RGB picture, so HDMI keeps the 480p picture without it
reg [23:0] h_rgb = 0;
reg        h_de = 0, h_hs = 0, h_vs = 0;
always @(posedge clk_vid) begin
	h_rgb <= sel15 ? (de1 ? rgb1 : 24'd0) : (de2 ? rgb2 : 24'd0);
	h_de  <= sel15 ? de1 : de2;
	// (wire level: 480p syncs negative, 720p positive)
	h_hs  <= sel15 ? ~hs1 : m720 ? hs2 : ~hs2;
	h_vs  <= sel15 ? ~vs1 : m720 ? vs2 : ~vs2;
end

wire [9:0] tmds0, tmds1, tmds2;
// (VIDEO_RATE sizes the audio clock counter: the faster of the two)
hdmi_tx #(.VIDEO_RATE(74.25E6), .VIDEO_RATE_HZ(74250000), .AUDIO_RATE(48000), .VIC(2)) tx
(
	.clk     (clk_vid),
	.vic     (m720 ? 7'd4 : 7'd2),
	.reset   (rst_pix[3]),
	.rgb_in  (h_rgb),
	.de_in   (h_de),
	.hs_in   (h_hs),
	.vs_in   (h_vs),
	.audio_ce(audio_ce),
	.audio_l (smp_pix[31:16]),
	.audio_r (smp_pix[15:0]),
	.dvi_mode(dvi_mode),
	.tmds0   (tmds0),
	.tmds1   (tmds1),
	.tmds2   (tmds2)
);

// serialiser (SNESNext 0.14, as PCENext 0.9): the Next core's own scheme,
// as AmigaNext and hdmi_out_xilinx_a7.vhd in the Next core: the 5x clock
// shifts two bits a clock into ODDRs.  (0.12 and 0.13 used OSERDESE2 10:1 at
// 720p's 371.25 MHz and a KOORUI monitor showed no signal; PCENext 0.9, with
// the same clocks and 720p timing on this scheme, works on it.)  clk_x5 and
// clk_vid come from the same PLL, in phase, so the words cross as related
// clocks.
//
// 0.29, two changes for a KOORUI monitor that stays black when 720p is chosen
// in the menu after 480p (720p from power-on works, and so does the bench):
//
// - a change between 480p and 720p takes the signal away for 2.3 s (all four
//   pairs held still, the clock too).  The pixel clock otherwise goes from
//   one rate to the other without a gap, and a monitor that has settled on
//   480p may never look at the new mode.  (0.27 tried 0.4 s, which that
//   monitor rode through.)
//
// - the word is taken into the shift register at a fixed place, three of
//   the fast clocks after the pixel clock's edge.  It used to be wherever
//   the count of five happened to stand after the two clock switches had
//   changed over, which could be on the pixel clock's edge itself: allowed
//   by the timing report, but with nothing to spare at 371 MHz.  ph_t turns
//   over with every pixel; the fast clock sees it change one clock after the
//   pixel clock's edge and sets the count from that.
reg  [1:0] mq_s = 0;
reg        mq_q = 0, mute = 0;
reg [26:0] mute_c = 0;
always @(posedge clk_sys) begin
	mq_s <= {mq_s[0], mode720};
	mq_q <= mq_s[1];
	if (mq_q != mq_s[1]) begin mute <= 1; mute_c <= 0; end
	else if (mute) begin mute_c <= mute_c + 1'd1; if (mute_c == 27'd100000000) mute <= 0; end   // 2.3 s at 42.9 MHz
end
reg ph_t = 0;
always @(posedge clk_vid) ph_t <= ~ph_t;
`ifndef SIM
(* ASYNC_REG = "TRUE" *) reg [1:0] mute_x = 0;
always @(posedge clk_x5) mute_x <= {mute_x[0], mute};
reg       ph_a = 0, ph_b = 0;
reg [2:0] mod5 = 0;
reg [9:0] sh_r = 0, sh_g = 0, sh_b = 0, sh_c = 0;
always @(posedge clk_x5) begin
	ph_a <= ph_t;
	ph_b <= ph_a;
	if (mod5[2]) begin
		mod5 <= 0;
		sh_r <= mute_x[1] ? 10'd0 : tmds2;
		sh_g <= mute_x[1] ? 10'd0 : tmds1;
		sh_b <= mute_x[1] ? 10'd0 : tmds0;
		sh_c <= mute_x[1] ? 10'd0 : 10'b0000011111;
	end
	else begin
		mod5 <= mod5 + 1'd1;
		sh_r <= {2'b00, sh_r[9:2]};
		sh_g <= {2'b00, sh_g[9:2]};
		sh_b <= {2'b00, sh_b[9:2]};
		sh_c <= {2'b00, sh_c[9:2]};
	end
	if (ph_a != ph_b) mod5 <= 3'd4;      // two clocks after the pixel clock's edge: the word is taken on the next
end

wire [1:0] bits [0:3];
assign bits[0] = sh_b[1:0];
assign bits[1] = sh_g[1:0];
assign bits[2] = sh_r[1:0];
assign bits[3] = sh_c[1:0];

genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : ser
	wire q;
	ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("ASYNC")) oddr
		(.Q(q), .C(clk_x5), .CE(1'b1), .D1(bits[i][0]), .D2(bits[i][1]), .R(1'b0), .S(1'b0));
	OBUFDS #(.IOSTANDARD("TMDS_33")) obuf (.I(q), .O(tmds_p[i]), .OB(tmds_n[i]));
end endgenerate
`else
assign tmds_p = 4'd0;
assign tmds_n = 4'hF;
`endif

endmodule
