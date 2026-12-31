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

/*  The two dials of Forgotten Worlds: the counters of the uPD4701A of the B-board (MAME cps1.cpp, forgottn_map, and
    devices/machine/upd4701.cpp by smf and AJR, BSD-3-Clause), and the spinners and buttons that turn them.

    The program reads the two counters, 12 bits each, once per frame in its vertical blank, twice in a row: if the two readings
    differ it takes no movement. Then it clears them. The number read is the movement since the frame before: 64 is one of the
    32 directions of the player, 2048 a whole turn, positive clockwise; from $100 up it is taken as negative.
    So here the counters move once per frame, at `tick`, far from the reading, by 255 at the most; what is left waits for the
    next frame, and so does all of it if the program has not taken the movement before.

    A button turns by 32 a frame: a direction every two frames, a turn in 64. A spinner turns by its own counts, times the
    speed of the OSD. Buttons and spinners work together.

    The counters are not in the savestate: they are empty at every frame, as the other inputs.
*/
module CPS1_dials
(
	input  wire        clk,
	input  wire        reset,
	input  wire        run,           // 0 in the pause: the dials are ignored
	input  wire        tick,          // one clock per frame
	input  wire  [2:0] speed,         // of the spinners: 0 100%, 1 200%, 2 400%, 3 25%, 4 50%
	input  wire  [8:0] spinner_0,     // of the MiSTer: [8] changes at every move, [7:0] the counts, signed, positive clockwise
	input  wire  [8:0] spinner_1,
	input  wire  [1:0] left,          // buttons: [0] player 1, [1] player 2
	input  wire  [1:0] right,
	input  wire  [1:0] clear,         // the program clears the counter
	output wire [11:0] x,             // player 1
	output wire [11:0] y              // player 2
);

	localparam signed [15:0] BUTTON = 16'sd32, MOST = 16'sd255, FULL = 16'sd4092;

	wire  [8:0] spin [0:1];
	assign spin[0] = spinner_0;
	assign spin[1] = spinner_1;
	reg  [11:0] cnt  [0:1];
	assign x = cnt[0];
	assign y = cnt[1];

	genvar p;
	generate
		for (p = 0; p < 2; p = p + 1) begin : g_dial
			reg                was;
			reg signed  [15:0] pend;          // the counts of the spinner still to give, in quarters
			reg signed  [15:0] add;
			wire signed [15:0] move = {{8{spin[p][7]}}, spin[p][7:0]};
			always @(*) begin
				case (speed)
					3'd1:    add = move <<< 3;
					3'd2:    add = move <<< 4;
					3'd3:    add = move;
					3'd4:    add = move <<< 1;
					default: add = move <<< 2;
				endcase
			end
			wire signed [15:0] btn  = (right[p] & ~left[p]) ? BUTTON : (left[p] & ~right[p]) ? -BUTTON : 16'sd0;
			wire signed [15:0] sum  = (pend >>> 2) + btn;
			wire signed [15:0] step = (sum > MOST) ? MOST : (sum < -MOST) ? -MOST : sum;
			wire               give = tick & (cnt[p] == 12'd0);
			wire signed [15:0] next = pend - (give ? ((step - btn) <<< 2) : 16'sd0) + ((spin[p][8] != was) ? add : 16'sd0);
			always @(posedge clk) begin
				was <= spin[p][8];
				if (reset | ~run)      pend <= 16'sd0;
				else if (next > FULL)  pend <= FULL;
				else if (next < -FULL) pend <= -FULL;
				else                   pend <= next;
				if (reset | clear[p])  cnt[p] <= 12'd0;
				else if (run & give)   cnt[p] <= step[11:0];
			end
		end
	endgenerate

endmodule
