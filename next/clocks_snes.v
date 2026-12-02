// SNESNext clock generation for the ZX Spectrum Next (Artix-7)
//
// 50 MHz board oscillator -> one MMCM, VCO = 50 x 19 = 950 MHz
//   clk_sys  = 950 / 22    = 43.182 MHz  control CPU, SRAM, joysticks
//   clk_snes = 950 / 44    = 21.591 MHz  SNES master clock (real: 21.477, +0.5 %)
//   clk_pix  = 950 / 35    = 27.143 MHz  720x480p pixel clock (CEA: 27.000)
//   clk_pix5 = 950 / 7     = 135.71 MHz  480p HDMI serialiser (5 x clk_pix)
//   clk_ph   = clk_pix, +27 deg (~2.8 ns)   VGA DAC data
//   (720p)   = 950 / 30.25  = 31.405 MHz  into a PLL (VCO x45 = 1413.2 MHz):
//   clk_hd   = 1413.2 / 20  = 70.661 MHz  1280x720p pixel clock
//   clk_hd5  = 1413.2 / 4   = 353.31 MHz  720p HDMI serialiser
//   clk_fl   = 1413.2 / 17  = 83.13 MHz   quad reads of the configuration flash
//                                         (its limit for that read is 84 MHz)
//
// (CLKOUT0 fractional takes CLKOUT5's counter, so clk_snes is on CLKOUT6;
// that needs an integer CLKFBOUT, hence 950 MHz rather than PCENext's 943.75.)
//
// clk_snes and clk_sys come from one VCO with aligned edges: clk_sys reads
// the console's bus directly.  clk_hd = clk_snes x 44/30.25 x 45/20 =
// clk_snes x 36/11, so a SNES line (1364 master clocks) lasts exactly three
// 1488-clock 720p lines (video_snes.v).
//
// clk_vid / clk_vid5 are the output's pixel and serialiser clocks: the 480p
// pair, or the 720p pair when sel720 (BUFGMUX_CTRL, glitch free).
//
// GPL-3.0

module clocks_snes
(
	input  clk_50,
	input  sel720,
	output clk_sys,
	output clk_snes,
	output clk_pix,
	output clk_ph,
	output clk_vid,
	output clk_vid5,
	output clk_fl,
	output locked
);

wire clk_50b;
BUFG b50 (.I(clk_50), .O(clk_50b));

wire clkfb, clkfb_buf;
wire c0, c1, c2, c3, c4, c5;
wire locked_m, locked_p;

MMCME2_BASE #(
	.BANDWIDTH        ("OPTIMIZED"),
	.CLKIN1_PERIOD    (20.0),
	.DIVCLK_DIVIDE    (1),
	.CLKFBOUT_MULT_F  (19.0),
	.CLKFBOUT_PHASE   (0.0),
	.CLKOUT0_DIVIDE_F (30.25),   // 31.405 MHz, to the PLL
	.CLKOUT1_DIVIDE   (35),      // 27.143 MHz
	.CLKOUT2_DIVIDE   (7),       // 135.71 MHz
	.CLKOUT3_DIVIDE   (35),      // 27.143 MHz, delayed
	.CLKOUT4_DIVIDE   (22),      // 43.182 MHz
	.CLKOUT0_PHASE    (0.0),
	.CLKOUT1_PHASE    (0.0),
	.CLKOUT2_PHASE    (0.0),
	.CLKOUT3_PHASE    (27.0),    // a multiple of 45/35 degrees: 21 steps, 2.8 ns
	.CLKOUT4_PHASE    (0.0),
	.CLKOUT6_DIVIDE   (44),      // 21.591 MHz
	.CLKOUT6_PHASE    (0.0),
	.STARTUP_WAIT     ("FALSE")
) mmcm (
	.CLKIN1   (clk_50b),
	.CLKFBIN  (clkfb_buf),
	.CLKFBOUT (clkfb),
	.CLKFBOUTB(),
	.CLKOUT0  (c0),
	.CLKOUT0B (),
	.CLKOUT1  (c1),
	.CLKOUT1B (),
	.CLKOUT2  (c2),
	.CLKOUT2B (),
	.CLKOUT3  (c3),
	.CLKOUT3B (),
	.CLKOUT4  (c4),
	.CLKOUT5  (),
	.CLKOUT6  (c5),
	.LOCKED   (locked_m),
	.PWRDWN   (1'b0),
	.RST      (1'b0)
);

BUFG bfb (.I(clkfb), .O(clkfb_buf));
BUFG b4  (.I(c4), .O(clk_sys));
BUFG b5  (.I(c5), .O(clk_snes));
BUFG b1  (.I(c1), .O(clk_pix));
BUFG b3  (.I(c3), .O(clk_ph));

// 720p: 70.66 MHz and five times it, in phase, from a PLL
wire c0b, pfb, pfb_buf, p0, p1, p2;
BUFG b0 (.I(c0), .O(c0b));
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (31.84),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (45),        // VCO 1413.2 MHz
	.CLKOUT0_DIVIDE (20),        // 70.661 MHz
	.CLKOUT1_DIVIDE (4),         // 353.31 MHz
	.CLKOUT2_DIVIDE (17),        // 83.13 MHz
	.STARTUP_WAIT   ("FALSE")
) pll (
	.CLKIN1  (c0b),
	.CLKFBIN (pfb_buf),
	.CLKFBOUT(pfb),
	.CLKOUT0 (p0),
	.CLKOUT1 (p1),
	.CLKOUT2 (p2), .CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_p),
	.PWRDWN  (1'b0),
	.RST     (~locked_m)
);
BUFG bpfb (.I(pfb), .O(pfb_buf));
BUFG bfl  (.I(p2), .O(clk_fl));

// the output clocks: 480p or 720p
BUFGMUX_CTRL mvid  (.I0(c1), .I1(p0), .S(sel720), .O(clk_vid));
BUFGMUX_CTRL mvid5 (.I0(c2), .I1(p1), .S(sel720), .O(clk_vid5));

assign locked = locked_m & locked_p;

endmodule
