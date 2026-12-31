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

// CPS1_bus_request — the bus of the 68000 taken by the CPS-A. At the start of a line the CPS-A asks the processor for its
// bus (BR, BG, BGACK) and reads from the video RAM what the picture needs; the processor stands still meanwhile. The games
// run at the pace this leaves them: Street Fighter II' Hyper Fighting even times its extra steps on the processor time left.
// The video of this core has its own port on the memory: nothing is read here, only the time is taken.
//
// Lines, order and lengths are those of the chip, from the reverse engineering of the DL-0311 by Loic Petit (its description
// and its schematics, gitlab.com/loic.petit/cps2-reverse). One word is read every cycle of 4 MHz:
//   1  objects       5 cycles     every line but 239-244
//   2  row scroll    1            lines 15-238
//   3  scroll 1     98            lines 9, 17 .. 233  (49 tiles of two words)
//   4  scroll 2     96            lines 0, 16 .. 224  (48 tiles)
//   5  scroll 3     26            lines 0, 32 .. 224 and the last but one before line 0  (13 tiles)
//   6  palette    3072, or 512    from line 240 to line 15, once for each write of PALETTE-BASE (512: its bit 0 is set)
// 2 to 5 only with their bit of VIDEO-CONTROL. The palette stops at every new line for the objects and then goes on.
// The lines are numbered as in the chip, from -3 to 258: the picture is on 16-239, the vertical blank starts at 240.
// (Its other reader, the copy to a graphics RAM of the development boards, is not on the boards of the games.)

module CPS1_bus_request
(
	input  wire        clk,
	input  wire        reset,
	input  wire        run,          // 0 = the processor is paused: the bus is not asked
	input  wire        ce_pix,       // 8 MHz
	input  wire  [9:0] hpos,         // raster of CPS1_video_timing
	input  wire  [9:0] vpos,
	input  wire  [3:0] layers,       // VIDEO-CONTROL bits 3-0: scroll 3, 2, 1, row scroll
	input  wire        pal_wr,       // the 68000 is writing PALETTE-BASE
	input  wire        pal_one,      // bit 0 of PALETTE-BASE: one page only
	input  wire        cpu_as_n,
	input  wire        cpu_bg_n,
	input  wire        cpu_cenb,     // phi2 of the processor
	input  wire  [4:0] cpu_late,     // clocks the processor is behind the board (cpu68000_bridge)
	output wire        br_n,
	output wire        bgack_n,
	output reg         cpu_slip      // the processor loses one clock
);

// The raster as the processor sees it. When the SDRAM is late the processor is some clocks behind the board and makes up for
// them on its next cycles (cpu68000_bridge). A stop must find it at the same point of the program as on the board, and give it
// back as late as it was: so here the raster is as many clocks behind. With the real one, the 4 MHz would swallow the delay
// at the end of a stop and the processor would make up for it all the same: too fast by a clock or two at every stop.
// `age` clocks have gone by since the last pixel, `last`; back from there by cpu_late clocks is the pixel last - 6 + back.
// The delay falls by 5 clocks at most in one clock, so the pixels go by one at a time.
reg  [2:0] age_q;
reg  [9:0] last_q = 10'd511;
wire [2:0] age  = ce_pix ? 3'd0 : age_q;
wire [9:0] last = ce_pix ? hpos : last_q;
wire [5:0] from = 6'd36 + {3'd0, age} - {1'b0, cpu_late};
reg  [2:0] back;                         // from / 6
always @(*) begin
	if      (from >= 6'd36) back = 3'd6;
	else if (from >= 6'd30) back = 3'd5;
	else if (from >= 6'd24) back = 3'd4;
	else if (from >= 6'd18) back = 3'd3;
	else if (from >= 6'd12) back = 3'd2;
	else if (from >= 6'd6)  back = 3'd1;
	else                    back = 3'd0;
end
wire       odd    = last[0] ^ back[0];   // bit 0 of that pixel
wire       first  = (last == {7'd0, 3'd6 - back});   // the first pixel of the line
reg        odd_q;
always @(posedge clk) begin
	age_q  <= (age == 3'd5) ? 3'd5 : age + 3'd1;
	last_q <= last;
	odd_q  <= odd;
end

// the two edges of the 4 MHz of the chip
wire tick   = ~odd &  odd_q;
wire tick_b =  odd & ~odd_q;

// line of the chip, 9 bits: 509-511 are -3 to -1
reg  [8:0] line_q = 9'd240;
wire [8:0] line = ~first ? line_q : (vpos >= 10'd7) ? (vpos[8:0] - 9'd10) : (vpos[8:0] + 9'd252);
always @(posedge clk) line_q <= line;

localparam [2:0] OBJ = 3'd1, ROW = 3'd2, SCR1 = 3'd3, SCR2 = 3'd4, SCR3 = 3'd5, PAL = 3'd6, IDLE = 3'd7;

// who wants the bus on this line
reg  pal_todo;
wire pal_last;             // its last word is on the bus
wire above = line < 9'd240;
wire [6:1] want;
assign want[OBJ]  = (line < 9'd239) | (line > 9'd244);
assign want[ROW]  = layers[0] & (line >= 9'd15) & (line < 9'd239);
assign want[SCR1] = layers[1] & above & (line[2:0] == 3'd1) & (line[8:3] != 6'd0);
assign want[SCR2] = layers[2] & above & (line[3:0] == 4'd0);
assign want[SCR3] = layers[3] & ((above & (line[4:0] == 5'd0)) | (line == 9'd510));
assign want[PAL]  = pal_todo  & ~pal_last & (~above | (line < 9'd16));

// the next one: at a new line from the top of the list, otherwise from the one after the present
reg        new_line;
reg  [2:0] state;
reg  [2:0] next;
integer i;
always @(*) begin
	next = IDLE;
	for (i = 6; i >= 1; i = i - 1)
		if (want[i] & (new_line | (i[2:0] > state))) next = i[2:0];
end

reg   [6:0] cnt;           // cycles of the present reader
reg  [11:0] pal_cnt;       // words of the palette, kept across the lines
reg         ack;           // BGACK seen
wire        br    = run & (new_line ? (want != 6'd0) : (state != IDLE));
wire        ready = br & ack;
wire        pal_end = (&pal_cnt[8:0]) & (pal_one | (pal_cnt[11] & pal_cnt[9]));
assign      pal_last = ack & (state == PAL) & pal_end;
reg         done;
always @(*) begin
	case (state)
		OBJ:     done = cnt == 7'd4;
		ROW:     done = 1'b1;
		SCR1:    done = cnt == 7'd97;
		SCR2:    done = cnt == 7'd95;
		SCR3:    done = cnt == 7'd25;
		PAL:     done = pal_end;
		default: done = 1'b0;
	endcase
end

// The processor and the picture have a crystal each on the board, and one slides on the other all the time: the stops fall on
// every point of the clock of the processor. Here both clocks come from the same 48 MHz and would stay as they were at the
// reset, one way out of four, each with a pace of its own (up to 0.16% apart). So the processor loses one clock every 8 lines:
// 33 in a frame, 41 parts per million, no more than a crystal may be off.
reg [3:0] slides;
initial slides = 4'd0;
always @(posedge clk) begin
	cpu_slip <= ce_pix & (hpos == 10'd255) & (vpos[2:0] == 3'd0);
	if (cpu_slip) slides <= slides + 4'd1;
end

// The logic of the board between the chip and the processor (sheet 1 of the schematics of the A board, 88617A). The request of
// the chip (br_q) is taken by a flip-flop on the other edge of the 4 MHz (br_a), then by one on the clock of the processor, and
// goes away with BGACK. BGACK: from the grant, once the cycle of the processor is over, to the end of br_a. It goes through
// three gates of the board and reaches the chip and the processor late: 47 ns. That is the delay that brings the loops of the
// CPS1 Bus Test to the numbers of a real board, and it comes out the same at 12 and at 10 MHz. Here: two clocks, and three one
// time out of four.
reg br_q, br_a, br_b, bgack;
reg [2:0] bgack_late;
wire      bgack_seen = (&slides[3:2]) ? bgack_late[2] : bgack_late[1];
always @(posedge clk) begin
	if (reset | ~run) begin
		new_line <= 1'b0;
		state    <= IDLE;
		cnt      <= 7'd0;
		ack      <= 1'b0;
		br_q     <= 1'b0;
		br_a     <= 1'b0;
		br_b     <= 1'b0;
		bgack    <= 1'b0;
		bgack_late <= 3'b000;
	end else begin
		if (tick) begin
			br_a     <= br_q;
			new_line <= first;
			ack      <= bgack_seen;
			if (new_line | (ready & done)) begin
				state <= next;
				cnt   <= 7'd0;
			end else if (ready) begin
				cnt   <= cnt + 7'd1;
			end
		end
		if (tick_b) br_q <= br;
		if (bgack_seen | ~br_a) br_b <= 1'b0;
		else if (cpu_cenb)      br_b <= 1'b1;
		bgack      <= br_a & (bgack | (~cpu_bg_n & cpu_as_n));
		bgack_late <= {bgack_late[1:0], bgack};
	end

	if (reset) begin
		pal_todo <= 1'b0;
		pal_cnt  <= 12'd0;
	end else begin
		if (pal_wr)                                 pal_todo <= 1'b1;
		else if (tick & pal_last)                   pal_todo <= 1'b0;
		if (~pal_todo)                              pal_cnt  <= 12'd0;
		else if (tick & ready & (state == PAL))     pal_cnt  <= pal_cnt + 12'd1;
	end
end

assign br_n    = ~(br_a & br_b & ~bgack_seen);
assign bgack_n = ~bgack_seen;

endmodule
