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

// CPS1_qsound_bus — the 68000 on the memory it shares with the Z80 of the QSound board ($F18000, $F1E000, and the program
// of the Z80 at $F00000). The board has no memory with two ports: the 68000 asks the Z80 for its bus (BUSREQ), gets it when the
// machine cycle in course is over (BUSACK) and gives it back at the end of its access. How long an access takes depends on
// where the Z80 is, about 12 clocks of the 68000 against the 5 of the others.
//
// There are no schematics of this board: the delays below are the ones that give the eight loops measured on a board of
// Cadillacs and Dinosaurs (published in the cps2recomp project), with the Z80 in the idle loop of the program of the game.
// While the game is paused the Z80 does not answer: the 68000, which the savestate still runs, does not wait for it.

module CPS1_qsound_bus #(
	parameter REQ  = 6,          // clocks (48 MHz) from the start of the access to BUSREQ
	parameter ACK  = 8,          // from BUSACK to the word
	parameter REL  = 6           // from the end of the access to the release of BUSREQ
) (
	input  wire clk,
	input  wire reset,
	input  wire paused,
	input  wire access,          // the 68000 has the shared memory on its bus (the whole bus cycle)
	output wire ready,           // the access may end
	output reg  busreq_n,        // to the Z80
	input  wire busack_n
);

reg [3:0] cnt_req, cnt_ack;
always @(posedge clk) begin
	if (reset) begin
		busreq_n <= 1'b1;
		cnt_req  <= 4'd0;
		cnt_ack  <= 4'd0;
	end else begin
		// BUSREQ follows the access, late by REQ and by REL
		if (access == ~busreq_n)                                       cnt_req <= 4'd0;
		else if (cnt_req == (access ? REQ[3:0] : REL[3:0]) - 4'd1) begin cnt_req <= 4'd0; busreq_n <= ~access; end
		else                                                           cnt_req <= cnt_req + 4'd1;
		if (busack_n)                  cnt_ack <= 4'd0;
		else if (cnt_ack != ACK[3:0])  cnt_ack <= cnt_ack + 4'd1;
	end
end
assign ready = access & (paused | (~busack_n & ~busreq_n & (cnt_ack == ACK[3:0])));

endmodule
