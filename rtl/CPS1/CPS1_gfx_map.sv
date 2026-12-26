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

/*  Tile code to graphics ROM: the PAL of the B-board.

    A tile code of a kind (objects, scroll 1, 2, 3) belongs to the first range of the board's list that has that kind
    and contains it; the range gives the ROM bank, and the code is taken modulo the size of the bank. With no range no
    ROM answers: the tile is transparent. Codes, sizes and results are in units of 8 x 8 tiles (64 bytes).
    One range per clock: a hit on range n (from 1) answers n clocks after `go`, a miss one clock after the last range:
    19 clocks at most.
*/
module CPS1_gfx_map
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,        // the board of the game (CPS1_config)
	input  wire    [3:0] kind,       // one bit: [0] objects, [1] scroll 1, [2] scroll 2, [3] scroll 3
	input  wire          go,         // one clock; code8 held until done
	input  wire   [18:0] code8,
	output reg           done,       // one clock
	output reg           hit,
	output reg    [16:0] tile8
);

	wire [4:0] n_ranges = (cfg[8*21 +: 8] > 8'd18) ? 5'd18 : cfg[8*21 +: 5];

	// sizes of the four banks, and where each starts
	wire [17:0] size0 = cfg[8*24 +: 18], size1 = cfg[8*28 +: 18], size2 = cfg[8*32 +: 18], size3 = cfg[8*36 +: 18];
	reg  [17:0] start1, start2, start3;
	always @(posedge clk) begin
		start1 <= size0;
		start2 <= size0 + size1;
		start3 <= size0 + size1 + size2;
	end

	reg        run;
	reg  [4:0] idx;
	wire [95:0] range = cfg[8*40 + 96*idx +: 96];
	wire        in_range = (|(range[3:0] & kind)) && (code8 >= range[32 +: 19]) && (code8 <= range[64 +: 19]);
	reg  [17:0] size_m1, start_b;
	always @(*) begin
		case (range[9:8])
			2'd0:    begin size_m1 = size0 - 18'd1; start_b = 18'd0;  end
			2'd1:    begin size_m1 = size1 - 18'd1; start_b = start1; end
			2'd2:    begin size_m1 = size2 - 18'd1; start_b = start2; end
			default: begin size_m1 = size3 - 18'd1; start_b = start3; end
		endcase
	end
	wire [17:0] place = start_b + (code8[17:0] & size_m1);

	always @(posedge clk) begin
		done <= 1'b0;
		if (reset) begin
			run <= 1'b0;
		end else if (go) begin
			run <= 1'b1;
			idx <= 5'd0;
		end else if (run) begin
			if (idx >= n_ranges) begin
				run <= 1'b0; done <= 1'b1; hit <= 1'b0;
			end else if (in_range) begin
				run <= 1'b0; done <= 1'b1; hit <= 1'b1; tile8 <= place[16:0];
			end else begin
				idx <= idx + 5'd1;
			end
		end
	end

endmodule
