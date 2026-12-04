// SNESNext MSU-1: the cartridge-side registers ($2000-$2007 in banks $00-$3F
// and $80-$BF), as the MSU-1 (revision 2) has them:
//   write $2000-$2003  data seek offset (32 bits, little-endian); $2003 seeks
//         $2004-$2005  audio track (16 bits); $2005 selects the track
//         $2006        volume (0-255)
//         $2007        [0] play, [1] repeat, [2] resume (ignored while the
//                      audio is busy)
//   read  $2000        [7] data busy [6] audio busy [5] repeat [4] playing
//                      [3] track missing [2:0] revision (2)
//         $2001        the data port: the next byte of the .msu file
//         $2002-$2007  "S-MSU1"
//
// The firmware streams the files into the SRAM (snesnext_core.v): the data
// port's byte comes from there, one byte read ahead (fetch_t / fetch_ack_t,
// served between the console's own accesses), and the audio is played from
// there by the core's MSU audio player.  The firmware hears of seeks, track
// changes and play/stop through the toggles below and answers through cmd:
//   cmd [0] MSU-1 present (registers answer)  [1] data ready (data busy off)
//       [2] audio ready (audio busy off)      [3] with [2]: track missing
//   each write toggles cmd_t; [1] and [2] act once per toggle
//
// GPL-3.0

module msu1
(
	input             clk,            // clk_snes
	input             rst_n,          // the console running

	input      [23:0] CA,
	input             CPURD_N,
	input             CPUWR_N,
	input             SYSCLKF_CE,
	input       [7:0] DI,             // the CPU's data out
	output            sel,
	output reg  [7:0] dout,

	// data port: dp is the offset of the byte the port gives next
	output reg [31:0] dp = 0,
	output reg        fetch_t = 0,    // fetch the byte at dp (toggles)
	input             fetch_ack_t,    // = fetch_t once data_q is that byte
	input       [7:0] data_q,

	// firmware
	input       [7:0] cmd,
	input             cmd_t,
	output reg        seek_t = 0,     // toggles on a seek ($2003)
	output reg        track_t = 0,    // toggles on a track select ($2005)
	output reg        ctrl_t = 0,     // toggles on a play/stop write ($2007)
	output reg [15:0] track = 0,
	output reg  [7:0] volume = 0,
	output reg        playing = 0,
	output reg        repeat_ = 0,
	output reg        resume = 0,
	output reg        audio_busy = 0,
	input             end_t           // the audio player reached the track's end (toggles)
);

assign sel = cmd[0] && !CA[22] && CA[15:3] == 13'h0400;   // $2000-$2007, banks $00-$3F / $80-$BF

reg data_busy = 0, missing = 0;
reg cmd_q = 0, end_q = 0;

always @(*) begin
	case (CA[2:0])
		3'd0: dout = {data_busy, audio_busy, repeat_, playing, missing, 3'd2};
		3'd1: dout = data_q;
		3'd2: dout = 8'h53;   // S
		3'd3: dout = 8'h2D;   // -
		3'd4: dout = 8'h4D;   // M
		3'd5: dout = 8'h53;   // S
		3'd6: dout = 8'h55;   // U
		default: dout = 8'h31;   // 1
	endcase
end

always @(posedge clk) begin
	cmd_q <= cmd_t;
	end_q <= end_t;
	if (cmd_q != cmd_t) begin
		if (cmd[1]) begin data_busy <= 0; fetch_t <= ~fetch_t; end   // the buffer is filled: fetch again
		if (cmd[2]) begin audio_busy <= 0; missing <= cmd[3]; end
	end
	if (end_q != end_t) playing <= 0;

	if (sel && SYSCLKF_CE) begin
		if (!CPUWR_N) case (CA[2:0])
			3'd0: dp[7:0]   <= DI;
			3'd1: dp[15:8]  <= DI;
			3'd2: dp[23:16] <= DI;
			3'd3: begin dp[31:24] <= DI; data_busy <= 1; seek_t <= ~seek_t; end
			3'd4: track[7:0] <= DI;
			3'd5: begin track[15:8] <= DI; audio_busy <= 1; playing <= 0; repeat_ <= 0; missing <= 0; track_t <= ~track_t; end
			3'd6: volume <= DI;
			3'd7: if (!audio_busy) begin
				playing <= DI[0] & ~missing; repeat_ <= DI[1]; resume <= DI[2]; ctrl_t <= ~ctrl_t;
			end
		endcase
		else if (!CPURD_N && CA[2:0] == 3'd1 && !data_busy) begin
			dp <= dp + 1'd1;
			fetch_t <= ~fetch_t;
		end
	end

	if (!rst_n || !cmd[0]) begin
		data_busy <= 0; audio_busy <= 0; missing <= 0;
		playing <= 0; repeat_ <= 0; resume <= 0; volume <= 0;
	end
end

endmodule
