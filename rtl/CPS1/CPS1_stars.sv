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

/*  The two star fields of the CPS-A (Strider, Forgotten Worlds), behind every layer.

    The graphics ROM describes 4096 places: 16 columns of 32 pixels by 256 lines, 8 bytes each; byte 0 is the star of
    field 1 and byte 4 the star of field 2:
      [4:0] pixel within the 32 ($0F: no star), [7:5] colour
    Each field has its own scroll. The stars twinkle: the low bits of the colour step every 16 frames, over 16 values, or
    over 15 for the colours with bit 7 set. Field 1 takes the palette from $800 and is in front, field 2 from $A00.

    One line is prepared while the one before is shown: 16 places of each field, kept as they are; the pixel is compared
    with the place it falls in. The board of the game says whether it has the ROM (byte 257 of CPS1_config).
*/
module CPS1_stars
(
	input  wire         clk,
	input  wire         reset,
	input  wire         start,       // prepare line `line`
	input  wire         bank,        // half to write
	input  wire   [1:0] en,          // fields enabled, for the line prepared
	input  wire         rom_high,    // the stars are at $200000 of the graphics ROM (otherwise at its start)
	input  wire   [8:0] line,
	input  wire  [15:0] x1, y1, x2, y2,
	output reg          g_req,
	output reg   [23:0] g_addr,
	input  wire         g_valid,
	input  wire  [31:0] g_data,
	input  wire         vblank,
	// shown: raster position of the pixel; the star comes one clock later
	input  wire         rd_bank,
	input  wire   [8:0] x,
	output reg          star_v,
	output reg   [11:0] star,
	output wire         busy
);

	// ── the line being prepared ──
	(* ramstyle = "MLAB,no_rw_check" *) reg [7:0] place [0:63];     // {half, field, column}
	reg  [1:0] on [0:1];
	reg  [8:0] sx1 [0:1], sx2 [0:1];
	reg  [5:0] n;                 // place being read: {done, field, column}
	reg        wbank;
	wire [7:0] row = n[4] ? (line_q + y2[7:0]) : (line_q + y1[7:0]);
	reg  [7:0] line_q;
	assign busy = ~n[5] | g_req;

	always @(posedge clk) begin
		if (reset) begin
			n     <= 6'h20;
			g_req <= 1'b0;
			on[0] <= 2'b00;
			on[1] <= 2'b00;
		end else if (start && !busy) begin
			wbank     <= bank;
			on[bank]  <= en;
			sx1[bank] <= x1[8:0];
			sx2[bank] <= x2[8:0];
			line_q    <= line[7:0];
			n         <= (en != 2'b00) ? 6'h00 : 6'h20;
		end else if (!n[5]) begin
			if (!g_req) begin
				g_req  <= 1'b1;
				g_addr <= {2'b00, rom_high, 6'd0, n[3:0], row, n[4], 2'b00};
			end else if (g_valid) begin
				g_req <= 1'b0;
				place[{wbank, n[4:0]}] <= g_data[23:16];
				n <= n + 6'd1;
			end
		end
	end

	// ── twinkle ──
	reg       vbl_d;
	reg [3:0] frame, c16, c15;
	always @(posedge clk) begin
		vbl_d <= vblank;
		if (reset) begin
			frame <= 4'd0; c16 <= 4'd0; c15 <= 4'd0;
		end else if (vblank & ~vbl_d) begin
			frame <= frame + 4'd1;
			if (frame == 4'd15) begin
				c16 <= c16 + 4'd1;
				c15 <= (c15 == 4'd14) ? 4'd0 : c15 + 4'd1;
			end
		end
	end

	// ── the pixel ──
	wire [8:0] p1 = x + sx1[rd_bank], p2 = x + sx2[rd_bank];
	wire [7:0] s1 = place[{rd_bank, 1'b0, p1[8:5]}], s2 = place[{rd_bank, 1'b1, p2[8:5]}];
	wire       v1 = on[rd_bank][0] && (s1[4:0] == p1[4:0]) && (s1[4:0] != 5'h0F);
	wire       v2 = on[rd_bank][1] && (s2[4:0] == p2[4:0]) && (s2[4:0] != 5'h0F);
	always @(posedge clk) begin
		star_v <= v1 | v2;
		star   <= v1 ? {5'b10000, s1[7:5], s1[7] ? c15 : c16} : {5'b10100, s2[7:5], s2[7] ? c15 : c16};
	end

endmodule
