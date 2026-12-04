// SNESNext: a quad I/O read of the configuration flash, for the speed test.
//
// One read = the flash's 4READ4B command (EC), sent every time:
//   8 clocks  the command, on D0
//   8 clocks  the 32-bit address, 4 bits a clock on D3..D0
//   2 clocks  "performance enhance" bits, sent as 00 (the flash stays in its
//             normal mode: the next thing it expects is a command)
//   4 clocks  nothing (the flash turns round)
//   8 clocks  the flash sends 4 bytes, a nibble a clock
// = 30 clocks of clk_fl (82.5 MHz).  READ ONLY: this module can only send
// that one command.
//
// Continuous reads (the flash's "performance enhance" mode): when a read's
// enhance bits are A5, the next read starts at the address, with no
// command: 22 clocks, 16 up to the first byte.  The mode ends with a read
// whose enhance bits are 00 (or, from the firmware, a byte of FF).  While it
// lasts the flash takes anything sent to it as an address, so the FPGA must
// not be reloaded before it is ended.
//
// How long the data takes to come back (the clock out through STARTUPE2,
// the flash's own delay, the way in) is what the test measures: D3..D0 are
// sampled on both edges of clk_fl through the 8 data clocks, and the
// firmware looks for the bytes in the two sets of samples.
//
// Play mode: the end of a game's ROM is read from the flash while the SNES
// runs.  The firmware has put the flash in continuous mode; from then on
// every SNES cycle that addresses that part of the ROM (p_need, with p_tog
// toggling as the cycle starts and p_a the address in it) is one continuous
// read, of the address register + p_a.  The byte is in p_q 16 clocks after
// the cycle is seen starting: at most 229 ns into it, and the shortest SNES
// cycle is 278 ns.  p_need, p_a and p_q cross between the SNES's clock and
// clk_fl without synchronisers: each is still by the time it is taken (the
// constraints file bounds the delays).
//
// Firmware side (clk_sys), on the host port's spare "Akiko" registers:
//   AK_CS [0]      1: the flash pins belong to this module
//         [1]      the read has no command (the flash is in continuous mode)
//         [2]      enhance bits A5 (stay in / enter continuous mode), else 00
//         [3]      play mode: writes to AK_DATA only set the address register
//   AK_DATA write  the address, high word then low word; the second starts
//   AK_STATUS [0]  busy
//   AK_DATA read   4 words: samples at rising edges (first nibble in bits
//                  15:12 of the first word), then at falling edges
//
// GPL-3.0

module flash_qread
(
	input         clk_sys,
	input   [3:0] ak_cs,
	input         ak_wr,
	input         ak_rd,
	input  [15:0] ak_din,
	output [15:0] ak_dout,
	output  [6:0] ak_status,

	input         clk_fl,       // 82.5 MHz, not related to clk_sys
	output        q_mode,       // this module has the flash pins
	output reg    q_cs_n = 1,
	output        q_sck,        // gated clk_fl (to CCLK)
	output reg [3:0] q_oe = 0,
	output reg [3:0] q_do = 0,
	input   [3:0] q_di,

	// play mode (the SNES's clock)
	input         p_tog,
	input         p_need,
	input  [17:0] p_a,
	output reg [7:0] p_q = 0
);

assign q_mode = ak_cs[0];

// ---- clk_sys side
reg [31:0] addr = 0;
reg        half = 0, start_t = 0;
reg  [2:0] done_s = 0;
reg        busy = 0;
reg  [1:0] idx = 0;
reg [31:0] cap_p = 0, cap_n = 0;      // (clk_fl; still while not busy)
wire [63:0] cap = {cap_p, cap_n};
reg        done_t = 0;
always @(posedge clk_sys) begin
	done_s <= {done_s[1:0], done_t};
	if (done_s[2] ^ done_s[1]) busy <= 0;
	if (!ak_cs[0]) begin half <= 0; idx <= 0; end
	else begin
		if (ak_wr) begin
			addr <= {addr[15:0], ak_din};
			half <= ~half;
			if (half && !ak_cs[3]) begin start_t <= ~start_t; busy <= 1; idx <= 0; end
		end
		if (ak_rd) idx <= idx + 1'd1;
	end
end
assign ak_dout   = cap[63 - 16 * idx -: 16];
assign ak_status = {6'd0, busy};

// ---- clk_fl side.  Everything that reaches the flash changes on the
// falling edge (the flash samples on the rising one); the clock is gated by
// an enable that changes on the falling edge too, so it never glitches.
reg  [2:0] start_s = 0;
reg  [5:0] n = 0;                     // 0 idle, 1 chip select, 2..31 the 30 clocks, 32 end
reg        sck_en = 0;
reg  [7:0] cmd = 0;
reg [31:0] sh = 0;
assign q_sck = clk_fl & sck_en;

reg  [2:0] ptog_s = 0;
reg        play_rd = 0;
wire [31:0] p_addr = {addr[31:16] + p_a[17:16], p_a[15:0]};

always @(negedge clk_fl) begin
	start_s <= {start_s[1:0], start_t};
	ptog_s  <= {ptog_s[1:0], p_tog};
	case (n)
		6'd0: begin
			q_cs_n <= 1; sck_en <= 0; q_oe <= 0; play_rd <= 0;
			if (ak_cs[3]) begin
				// play: chip select, the clock and the first address nibble at once
				if ((ptog_s[2] ^ ptog_s[1]) && p_need) begin
					q_cs_n <= 0; sck_en <= 1; play_rd <= 1;
					q_oe <= 4'b1111; q_do <= p_addr[31:28]; sh <= {p_addr[27:0], 4'd0};
					n <= 6'd10;
				end
			end
			else if (start_s[2] ^ start_s[1]) begin q_cs_n <= 0; cmd <= 8'hEC; sh <= addr; n <= ak_cs[1] ? 6'd9 : 6'd1; end
		end
		6'd32: begin sck_en <= 0; n <= 6'd33; end
		6'd33: begin q_cs_n <= 1; done_t <= ~done_t; n <= 6'd0; end
		default: begin
			sck_en <= 1;
			n <= n + 1'd1;
			if (n <= 6'd8) begin                       // clocks 1..8: the command
				q_oe <= 4'b0001; q_do <= {3'b000, cmd[7]}; cmd <= {cmd[6:0], 1'b0};
			end
			else if (n <= 6'd16) begin                 // 9..16: the address
				q_oe <= 4'b1111; q_do <= sh[31:28]; sh <= {sh[27:0], 4'd0};
			end
			else if (n <= 6'd18) begin                 // 17..18: enhance bits, A5 or 00
				q_oe <= 4'b1111; q_do <= !ak_cs[2] ? 4'h0 : (n == 6'd17) ? 4'hA : 4'h5;
			end
			else q_oe <= 4'b0000;                      // 19..22 turn round, 23..30 data
			// samples at the falling edges after clocks 22..29
			if (n >= 6'd24 && n <= 6'd31) cap_n <= {cap_n[27:0], q_di};
			// play: the byte is the first two of those samples
			if (play_rd && n == 6'd25) begin p_q <= {cap_n[3:0], q_di}; n <= 6'd32; end
		end
	endcase
end
// samples at the rising edges of clocks 23..30
always @(posedge clk_fl) if (sck_en && n >= 6'd24 && n <= 6'd31) cap_p <= {cap_p[27:0], q_di};
// (n is the number of the clock about to rise + 1 at that point: n = 24
// while clock 23 is high)

endmodule
