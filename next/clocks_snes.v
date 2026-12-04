// SNESNext clock generation for the ZX Spectrum Next (Artix-7)
//
// SNESNext 0.12: integer HDMI clocks straight off the oscillator, and the
// console's clocks made from the pixel clock (as PCENext 0.8).  Until 0.11
// everything came from one MMCM at 950 MHz: the SNES ran 0.5 % fast, 480p
// was 27.143 MHz, and 720p came from a fractional output through a second
// PLL (70.66 MHz, 1488-clock lines).
//
//   pllv: 50 MHz x 27 = 1350 MHz VCO
//     clk_pix  = 1350 / 50 = 27.000 MHz   720x480p pixel clock (CEA exact)
//     clk_pix5 = 1350 / 10 = 135.00 MHz   480p HDMI serialiser (5 x clk_pix)
//     clk_ph   = clk_pix, +27 deg (2.8 ns) VGA DAC data
//   mmcm: 27 MHz x 31 = 837 MHz VCO
//     clk_snes = 837 / 39   = 21.4615 MHz SNES master clock (real 21.4773:
//                                          0.07 % slow)
//     clk_sys  = 837 / 19.5 = 42.9231 MHz control CPU, SRAM, joysticks
//                                          (2 x clk_snes)
//   pll:  27 MHz x 55 = 1485 MHz VCO
//     clk_hd   = 1485 / 20 = 74.250 MHz   1280x720p pixel clock (CEA exact)
//     clk_hd5  = 1485 / 4  = 371.25 MHz   720p HDMI serialiser
//     clk_fl   = 1485 / 18 = 82.500 MHz   quad reads of the configuration
//                                          flash (its limit there is 84 MHz)
//
// clk_snes = 27 x 31/39 = 27 x 1364/1716, so a SNES line (1364 master
// clocks) lasts exactly two 858-clock 480p lines, or three 1573-clock 720p
// lines (1716 x 74.25/27 = 4719 = 3 x 1573).
//
// clk_sys reads the console's bus directly, so it must be exactly twice
// clk_snes with aligned edges.  Both come from the one VCO, counters
// released together, phase 0: clk_snes is an integer /39 (a rising edge
// every 39 VCO periods), clk_sys the fractional CLKOUT0 at 19.5 (the
// fractional counter steps in eighths of a VCO period, so 19.5 is exact and
// every clk_sys period is the same 19.5 VCO periods: every second clk_sys
// rising edge falls on a clk_snes one).  The fractional CLKOUT0 takes
// CLKOUT5's counter, so clk_snes is on CLKOUT1; CLKFBOUT stays integer.
// No integer arrangement exists: 2 x 27 x 31/39 needs a VCO of 1674 MHz.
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

// ---- 480p clocks: integer PLL off the oscillator
wire vfb, vfb_buf, v0, v1, v2, locked_v;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (20.0),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (27),        // VCO 1350 MHz
	.CLKOUT0_DIVIDE (50),        // 27.000 MHz
	.CLKOUT1_DIVIDE (10),        // 135.00 MHz
	.CLKOUT2_DIVIDE (50),        // 27.000 MHz, delayed
	.CLKOUT2_PHASE  (27.0),      // a multiple of 45/50 degrees: 30 steps, 2.8 ns
	.STARTUP_WAIT   ("FALSE")
) pllv (
	.CLKIN1  (clk_50b),
	.CLKFBIN (vfb_buf),
	.CLKFBOUT(vfb),
	.CLKOUT0 (v0),
	.CLKOUT1 (v1),
	.CLKOUT2 (v2),
	.CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_v),
	.PWRDWN  (1'b0),
	.RST     (1'b0)
);
BUFG bvfb (.I(vfb), .O(vfb_buf));
BUFG b1   (.I(v0), .O(clk_pix));
BUFG b3   (.I(v2), .O(clk_ph));

// ---- the console clocks, from clk_pix
wire clkfb, clkfb_buf, c0, c1, locked_m;
MMCME2_BASE #(
	.BANDWIDTH        ("OPTIMIZED"),
	.CLKIN1_PERIOD    (37.037),
	.DIVCLK_DIVIDE    (1),
	.CLKFBOUT_MULT_F  (31.0),    // VCO 837 MHz
	.CLKFBOUT_PHASE   (0.0),
	.CLKOUT0_DIVIDE_F (19.5),    // 42.9231 MHz: clk_sys
	.CLKOUT0_PHASE    (0.0),
	.CLKOUT1_DIVIDE   (39),      // 21.4615 MHz: clk_snes
	.CLKOUT1_PHASE    (0.0),
	.STARTUP_WAIT     ("FALSE")
) mmcm (
	.CLKIN1   (clk_pix),
	.CLKFBIN  (clkfb_buf),
	.CLKFBOUT (clkfb),
	.CLKFBOUTB(),
	.CLKOUT0  (c0),
	.CLKOUT0B (),
	.CLKOUT1  (c1),
	.CLKOUT1B (),
	.CLKOUT2 (), .CLKOUT2B (), .CLKOUT3 (), .CLKOUT3B (),
	.CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
	.LOCKED   (locked_m),
	.PWRDWN   (1'b0),
	.RST      (~locked_v)
);
BUFG bfb (.I(clkfb), .O(clkfb_buf));
BUFG b0  (.I(c0), .O(clk_sys));
BUFG b5  (.I(c1), .O(clk_snes));

// ---- 720p: 74.25 MHz and five times it, in phase, and the flash clock,
// from clk_pix
wire pfb, pfb_buf, p0, p1, p2, locked_p;
PLLE2_BASE #(
	.BANDWIDTH      ("OPTIMIZED"),
	.CLKIN1_PERIOD  (37.037),
	.DIVCLK_DIVIDE  (1),
	.CLKFBOUT_MULT  (55),        // VCO 1485 MHz
	.CLKOUT0_DIVIDE (20),        // 74.250 MHz
	.CLKOUT1_DIVIDE (4),         // 371.25 MHz
	.CLKOUT2_DIVIDE (18),        // 82.500 MHz
	.STARTUP_WAIT   ("FALSE")
) pll (
	.CLKIN1  (clk_pix),
	.CLKFBIN (pfb_buf),
	.CLKFBOUT(pfb),
	.CLKOUT0 (p0),
	.CLKOUT1 (p1),
	.CLKOUT2 (p2),
	.CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (),
	.LOCKED  (locked_p),
	.PWRDWN  (1'b0),
	.RST     (~locked_v)
);
BUFG bpfb (.I(pfb), .O(pfb_buf));
BUFG bfl  (.I(p2), .O(clk_fl));

// the output clocks: 480p or 720p
BUFGMUX_CTRL mvid  (.I0(v0), .I1(p0), .S(sel720), .O(clk_vid));
BUFGMUX_CTRL mvid5 (.I0(v1), .I1(p1), .S(sel720), .O(clk_vid5));

assign locked = locked_v & locked_m & locked_p;

endmodule
