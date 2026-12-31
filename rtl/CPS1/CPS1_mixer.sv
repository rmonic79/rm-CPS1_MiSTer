// SPDX-License-Identifier: GPL-3.0-or-later
/*  This file is part of rm-CPS1_MiSTer.

    rm-CPS1_MiSTer is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    rm-CPS1_MiSTer is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with rm-CPS1_MiSTer.  If not, see <http://www.gnu.org/licenses/>.

    Author: Umberto Parisi (rmonic79)
    Version: 1.0
    Date: 2026

*/

// CPS1_mixer — the sound of the CPS1 board: the YM2151 and the MSM6295 to one mono channel, with the filter that the board has
// on the MSM6295 alone (voices, hits, drums). The music goes through as it is.
//
// Capcom made two A boards that sound different; `board` chooses which one, or neither:
//   0  new board, 89626A: the MSM6295 2.9 dB louder against the music than in MAME, and a low-pass that starts late and falls fast:
//      in practice a third order Butterworth at 4 kHz. From recordings of two boards: a test ROM, within 0.1 dB up to 3.4 kHz,
//      and the demo of Three Wonders, within 1 dB up to 8 kHz.
//   1  old board, 88617A: a much darker one, -3 dB at 720 Hz. The network of the schematics (sheet 8), with the level of the
//      recordings, within 0.2 dB.
//   2  off: no filter and the mix of MAME, 35% each side of the YM2151 and 30% the MSM6295.
// The whole mix is set so that the loudness stays that of `off` and the sum does not clip: the balance comes from the music going
// down, not from the MSM6295 going up.
//
// The filter runs at 187.5 kHz (48 MHz / 256): the capacitor in series, a high-pass at 29 Hz, then a second order state variable
// low-pass, x -> lo, with the band `ba` as its other state, then one more pole, lo -> po (none on the old board: p = 1). One
// multiplier does the four products.

module CPS1_mixer
(
	input  wire               clk,
	input  wire               reset,
	input  wire signed [15:0] ym_left,
	input  wire signed [15:0] ym_right,
	input  wire signed [13:0] oki,        // sum of the four voices, 12 bits each
	input  wire         [1:0] board,
	input  wire         [5:0] fm_vol,     // Q4.4: 16 = 100%
	input  wire         [5:0] oki_vol,
	output reg  signed [15:0] mono
);

wire old_board = (board == 2'd1);
wire off       = board[1];

// ── the filter ──
wire signed [17:0] f = old_board ? 18'sd9634  : 18'sd8579;     // Q16
wire signed [17:0] q = old_board ? 18'sd24986 : 18'sd4095;     // Q12, 1/Q
wire signed [17:0] p = old_board ? 18'sd65536 : 18'sd8893;     // Q16

reg         [7:0] cnt;
reg  signed [35:0] hp;                 // the charge of the capacitor
reg  signed [26:0] x, lo, ba, hi, po;  // 10 bits of fraction
reg  signed [26:0] ma;
reg  signed [17:0] mb;
reg  signed [44:0] mp;
reg  signed [19:0] y;                  // 4 bits of fraction
always @(posedge clk) begin
	mp <= ma * mb;
	if (reset) begin
		cnt <= 8'd0;
		hp  <= 36'sd0;
		x   <= 27'sd0;
		lo  <= 27'sd0;
		ba  <= 27'sd0;
		hi  <= 27'sd0;
		po  <= 27'sd0;
		y   <= 20'sd0;
	end else begin
		cnt <= cnt + 8'd1;
		case (cnt)
			8'd0: x  <= $signed({oki, 10'd0}) - $signed(hp[35:10]);
			8'd1: begin hp <= hp + x; ma <= ba; mb <= f; end
			8'd3: begin lo <= lo + $signed(mp[42:16]); ma <= ba; mb <= q; end
			8'd5: hi <= x - lo - $signed(mp[38:12]);
			8'd6: begin ma <= hi; mb <= f; end
			8'd8: begin ba <= ba + $signed(mp[42:16]); ma <= lo - po; mb <= p; end
			8'd10: po <= po + $signed(mp[42:16]);
			8'd11: y  <= po[25:6];
			default: ;
		endcase
	end
end

// ── the mix ── each term through its OSD volume; the division by 100 is x 5243 / 2^19. One step per clock: the sound changes every
// several hundred clocks, the delay does not matter.
wire signed  [6:0] fm_w  = off ? 7'sd35   : old_board ? 7'sd20   : 7'sd28;
wire signed [10:0] oki_w = off ? 11'sd480 : old_board ? 11'sd589 : 11'sd536;
reg  signed [16:0] ym_sum;
reg  signed [19:0] oki_in;
reg  signed [23:0] fm_term;
reg  signed [30:0] oki_term;
reg  signed [30:0] fm_v;
reg  signed [33:0] oki_v;
reg  signed [30:0] mix_sum;
reg  signed [44:0] mix_div;
wire signed [25:0] mix = mix_div[44:19];
always @(posedge clk) begin
	ym_sum   <= ym_left + ym_right;
	oki_in   <= off ? {{2{oki[13]}}, oki, 4'd0} : y;
	fm_term  <= ym_sum * fm_w;
	oki_term <= oki_in * oki_w;
	fm_v     <= fm_term * $signed({1'b0, fm_vol});
	oki_v    <= $signed(oki_term[30:4]) * $signed({1'b0, oki_vol});
	mix_sum  <= $signed(fm_v[30:4]) + $signed(oki_v[33:4]);
	mix_div  <= mix_sum * 14'sd5243;
	mono     <= reset ? 16'sd0 : (mix > 26'sd32767) ? 16'sh7FFF : (mix < -26'sd32768) ? 16'sh8000 : mix[15:0];
end

endmodule
