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

/*  The raster of the CPS1 boards (MAME cps1.cpp: pixel clock 8 MHz, 512 x 262, 384 x 224 visible).

    Pixel clock: 48 MHz / 6 = 8 MHz. Line: 512 pixels = 64 us (15.625 kHz). Frame: 262 lines = 59.637 Hz.
    mode_60hz: 260 lines = 60.096 Hz. The two lines come off the front porch: sync, picture and interrupt stay put.
    A line is laid out sync, back porch, visible, front porch:
      hpos   0.. 35  sync (4.5 us)
            36.. 99  back porch
           100..483  visible (384 pixels)
           484..511  front porch
    and a frame the same way:
      vpos   0..  2  sync
             3.. 25  back porch
            26..249  visible (224 lines)
           250..261  front porch (250..259 at 60 Hz)
    The vertical blank starts at the end of the last visible line: that is where the board raises its interrupt
    and copies the object RAM.
*/

module CPS1_video_timing
(
	input  wire        clk,            // 48 MHz
	input  wire        reset,
	input  wire        mode_60hz,      // 0 = the board, 59.637 Hz; 1 = 60.096 Hz
	output reg         ce_pix,         // pixel clock enable (clk / 6 = 8 MHz)
	output reg [9:0]   hpos,           // 0..511
	output reg [9:0]   vpos,           // 0..261
	output wire [9:0]  active_x,       // 0..383 in the visible part
	output wire [8:0]  active_y,       // 0..223 in the visible part
	output wire        hblank,
	output wire        vblank,
	output wire        hsync,
	output wire        vsync,
	output wire        de
);

	localparam [9:0] H_TOTAL     = 10'd512;
	localparam [9:0] H_SYNC      = 10'd36;
	localparam [9:0] H_VIS_START = 10'd100;
	localparam [9:0] H_VIS_END   = 10'd484;
	localparam [9:0] V_TOTAL_59  = 10'd262;
	localparam [9:0] V_TOTAL_60  = 10'd260;
	localparam [9:0] V_SYNC      = 10'd3;
	localparam [9:0] V_VIS_START = 10'd26;
	localparam [9:0] V_VIS_END   = 10'd250;

	wire [9:0] v_total = mode_60hz ? V_TOTAL_60 : V_TOTAL_59;

	// pixel clock enable: one clock in six
	reg [2:0] cediv;
	always @(posedge clk) begin
		if (reset) begin
			cediv  <= 3'd0;
			ce_pix <= 1'b0;
		end else begin
			cediv  <= (cediv == 3'd5) ? 3'd0 : cediv + 3'd1;
			ce_pix <= (cediv == 3'd0);
		end
	end

	always @(posedge clk) begin
		if (reset) begin
			hpos <= 10'd0;
			vpos <= 10'd0;
		end else if (ce_pix) begin
			if (hpos == H_TOTAL - 10'd1) begin
				hpos <= 10'd0;
				// not '==': the mode may change while the raster is on the lines that go away
				if (vpos >= v_total - 10'd1) vpos <= 10'd0;
				else                         vpos <= vpos + 10'd1;
			end else begin
				hpos <= hpos + 10'd1;
			end
		end
	end

	assign hsync  = (hpos < H_SYNC);
	assign vsync  = (vpos < V_SYNC);
	assign hblank = (hpos < H_VIS_START) || (hpos >= H_VIS_END);
	assign vblank = (vpos < V_VIS_START) || (vpos >= V_VIS_END);
	assign de     = ~hblank & ~vblank;

	assign active_x = de ? (hpos - H_VIS_START)            : 10'd0;
	assign active_y = de ? (vpos[8:0] - V_VIS_START[8:0])  : 9'd0;

endmodule
