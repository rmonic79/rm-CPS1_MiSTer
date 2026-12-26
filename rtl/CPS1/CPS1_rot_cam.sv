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

/*  CRT Rotate, cut with the camera: where the players of a vertical game are.

    The writes to the work RAM are watched, those of a savestate too. Where the program keeps the players comes from the
    MRA (bytes 258-264 of CPS1_config), so nothing here depends on the game:
      1941    column $FF1430, in play $FF141C, $80 bytes per player
      Mercs   column $FF1152, in play $FF1150, $B0 bytes per player (three players)
      Varth   column $FF830C, in play $FF8300, $100 bytes per player; the column is the one in the level, on 1024: the
              one in the picture is found by taking away the scroll of layer 2
    A player is in play when the byte at that (even) address is not zero.
    The addresses were found by playing every set of the three games.
*/
module CPS1_rot_cam
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	// writes to the work RAM: word address from $FF0000, {high, low} byte
	input  wire    [1:0] ram_we,
	input  wire   [14:0] ram_addr,
	input  wire   [15:0] ram_wdata,
	input  wire   [15:0] scroll2_x,
	output reg    [26:0] col,         // column of each player in the picture, 0..383 (9 bits each)
	output reg     [2:0] on           // players in play
);
	wire [15:0] a_col = cfg[8*258 +: 16], a_step = cfg[8*260 +: 16], a_on = cfg[8*262 +: 16];
	wire  [1:0] n     = cfg[8*264 +: 2];
	wire        level = cfg[8*264 + 7];

	reg  [15:0] ac [0:2], ao [0:2];
	reg  [15:0] x  [0:2];
	reg   [2:0] live;
	integer     k;
	always @(posedge clk) begin
		ac[0] <= a_col; ac[1] <= a_col + a_step; ac[2] <= a_col + (a_step << 1);
		ao[0] <= a_on;  ao[1] <= a_on  + a_step; ao[2] <= a_on  + (a_step << 1);
		if (reset) begin
			x[0] <= 16'd0; x[1] <= 16'd0; x[2] <= 16'd0;
			live <= 3'b000;
		end else for (k = 0; k < 3; k = k + 1) begin
			if (ram_we[1] && (ram_addr == ac[k][15:1])) x[k][15:8] <= ram_wdata[15:8];
			if (ram_we[0] && (ram_addr == ac[k][15:1])) x[k][7:0]  <= ram_wdata[7:0];
			if (ram_we[1] && (ram_addr == ao[k][15:1])) live[k]    <= (ram_wdata[15:8] != 8'd0);
		end
		on <= {live[2] & (n == 2'd3), live[1] & (n >= 2'd2), live[0] & (n != 2'd0)};
	end

	// the column in the picture, held inside it
	wire [15:0] d [0:2];
	wire  [9:0] m [0:2];
	genvar g;
	generate for (g = 0; g < 3; g = g + 1) begin : g_col
		assign d[g] = x[g] - scroll2_x - 16'd64;
		assign m[g] = d[g][9:0];
		always @(posedge clk)
			if (level) col[9*g +: 9] <= (m[g] >= 10'd704) ? 9'd0 : (m[g] > 10'd383) ? 9'd383 : m[g][8:0];
			else       col[9*g +: 9] <= x[g][15]          ? 9'd0 : (x[g] > 16'd383) ? 9'd383 : x[g][8:0];
	end endgenerate
endmodule
