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

/*  One scroll layer of the CPS-A: 64 x 64 tiles of 8 x 8 (KIND 1), 16 x 16 (KIND 2) or 32 x 32 (KIND 3) pixels.

    At `start` it prepares one line of the raster in its line buffer, while the line before is shown. Two stages work
    at the same time: the first reads the two words of a tile in the video RAM (code and attribute, one read) and finds
    its place in the graphics ROM; the second reads the ROM, 8 pixels (32 bits) at a time, and writes the pixels.
    Attribute: [4:0] colour, [5] flip x, [6] flip y, [8:7] which of the four priority masks the tile uses.
    Entry of the line buffer: {mask number, colour, pen}; pen 15 is transparent. All the pixels of the line are
    written, also the transparent ones: their mask number counts for the priority.
*/
module CPS1_scroll #(parameter KIND = 1)
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	input  wire          start,        // one clock: prepare line `line`
	input  wire          bank,         // half of the line buffer to write
	input  wire    [8:0] line,         // line of the raster (16..239 are visible)
	input  wire   [16:0] map_base,     // word address of the tile map in the video RAM
	input  wire   [15:0] scroll_x,
	input  wire   [15:0] scroll_y,
	input  wire          row_en,       // add the word at row_addr to scroll_x
	input  wire   [16:0] row_addr,
	// video RAM: request held until ack; the two words of the pair come with valid, {even word, odd word}
	output wire          v_req,
	output wire   [16:0] v_addr,
	input  wire          v_ack,
	input  wire          v_valid,
	input  wire   [31:0] v_data,
	// graphics ROM: request held until valid
	output reg           g_req,
	output reg    [23:0] g_addr,
	input  wire          g_valid,
	input  wire   [31:0] g_data,
	// line buffer
	output wire          lb_we,
	output wire    [9:0] lb_addr,      // {half, pixel}
	output wire   [10:0] lb_data,
	output wire          busy
);

	localparam T    = KIND + 2;                 // log2 of the side of a tile
	localparam LAST = (1 << (KIND - 1)) - 1;    // groups of 8 pixels in a row of a tile, minus one

	reg        wbank;
	reg [16:0] mbase;             // map_base as it was at start

	// ── stage 1: the tile map ──
	localparam A_IDLE = 3'd0, A_ROW = 3'd1, A_POS = 3'd2, A_TILE = 3'd3, A_MAP = 3'd4, A_PUSH = 3'd5;
	reg  [2:0] a_st;
	reg        a_sent;            // the request of this state has been taken
	reg [15:0] sx;
	reg [15:0] sy;
	reg  [5:0] col;
	reg signed [10:0] ax;         // pixel of the left side of the tile, from -31
	reg [15:0] code, attr;
	reg        map_go;
	wire       map_done, map_hit;
	wire [16:0] map_tile;
	wire  [5:0] row = sy[T +: 6];
	wire [11:0] idx = (KIND == 1) ? {row[5],   col, row[4:0]}
	                : (KIND == 2) ? {row[5:4], col, row[3:0]}
	                :               {row[5:3], col, row[2:0]};
	assign v_req  = ((a_st == A_ROW) || (a_st == A_TILE)) & ~a_sent;
	assign v_addr = (a_st == A_ROW) ? {row_addr[16:1], 1'b0} : (mbase + {4'd0, idx, 1'b0});

	wire [18:0] code8 = (KIND == 1) ? {3'd0, code} : (KIND == 2) ? {2'd0, code, 1'b0} : {2'd0, code[13:0], 3'd0};
	CPS1_gfx_map u_map (
		.clk(clk), .reset(reset), .cfg(cfg), .kind(4'd1 << KIND),
		.go(map_go), .code8(code8), .done(map_done), .hit(map_hit), .tile8(map_tile)
	);

	// the tile handed to the second stage
	reg               d_v;
	reg signed [10:0] d_x;
	reg               d_hit, d_fx;
	reg         [6:0] d_col;      // {mask number, colour}
	reg        [23:0] d_addr;     // byte address of the row of the tile
	wire              d_take;

	wire [T-1:0] ty  = attr[6] ? ~sy[T-1:0] : sy[T-1:0];
	wire [23:0] row_byte = (KIND == 3) ? ({19'd0, ty} << 4)
	                     : (KIND == 2) ? ({20'd0, ty} << 3)
	                     :               (({21'd0, ty} << 3) | {21'd0, col[0], 2'b00});

	always @(posedge clk) begin
		map_go <= 1'b0;
		if (d_take) d_v <= 1'b0;
		if (reset) begin
			a_st   <= A_IDLE;
			a_sent <= 1'b0;
			d_v    <= 1'b0;
		end else begin
			if (v_req & v_ack) a_sent <= 1'b1;
			if (v_valid)       a_sent <= 1'b0;
			case (a_st)
				A_IDLE: if (start && !busy) begin
					wbank <= bank;
					mbase <= map_base;
					sx    <= scroll_x + 16'd64;
					sy    <= scroll_y + {7'd0, line};
					a_st  <= row_en ? A_ROW : A_POS;
				end
				A_ROW: if (v_valid) begin
					sx   <= sx + (row_addr[0] ? v_data[15:0] : v_data[31:16]);
					a_st <= A_POS;
				end
				A_POS: begin
					col  <= sx[T +: 6];
					ax   <= -$signed({{(11-T){1'b0}}, sx[T-1:0]});
					a_st <= A_TILE;
				end
				A_TILE: if (v_valid) begin
					code   <= v_data[31:16];
					attr   <= v_data[15:0];
					map_go <= 1'b1;
					a_st   <= A_MAP;
				end
				A_MAP:  if (map_done) a_st <= A_PUSH;
				A_PUSH: if (!d_v) begin
					d_v    <= 1'b1;
					d_x    <= ax;
					d_hit  <= map_hit;
					d_fx   <= attr[5];
					d_col  <= {attr[8:7], attr[4:0]};
					d_addr <= {1'b0, map_tile, 6'd0} + row_byte;
					col    <= col + 6'd1;
					ax     <= ax + $signed(11'd1 << T);
					a_st   <= ((ax + $signed(11'd1 << T)) >= 11'sd384) ? A_IDLE : A_TILE;
				end
				default: a_st <= A_IDLE;
			endcase
		end
	end

	// ── stage 2: the graphics ──
	localparam B_IDLE = 2'd0, B_REQ = 2'd1, B_WR = 2'd2;
	reg   [1:0] b_st;
	reg   [1:0] grp;              // group of 8 pixels of the tile, from the left of the screen
	reg  [31:0] gdat;
	wire        w_free;
	wire        w_load = (b_st == B_WR) & w_free;
	wire  [1:0] src    = d_fx ? (LAST[1:0] - grp) : grp;
	assign d_take = w_load & (grp == LAST[1:0]);

	always @(posedge clk) begin
		if (reset) begin
			b_st  <= B_IDLE;
			g_req <= 1'b0;
			grp   <= 2'd0;
		end else begin
			case (b_st)
				B_IDLE: if (d_v && !d_take) begin
					gdat <= 32'hFFFFFFFF;
					if (d_hit) begin
						g_req  <= 1'b1;
						g_addr <= d_addr + {20'd0, src, 2'b00};
						b_st   <= B_REQ;
					end else begin
						b_st   <= B_WR;
					end
				end
				B_REQ: if (g_valid) begin
					g_req <= 1'b0;
					gdat  <= g_data;
					b_st  <= B_WR;
				end
				B_WR: if (w_free) begin
					grp  <= (grp == LAST[1:0]) ? 2'd0 : grp + 2'd1;
					b_st <= B_IDLE;
				end
				default: b_st <= B_IDLE;
			endcase
		end
	end

	// ── the pixels ──
	wire signed [10:0] wx = d_x + $signed({6'd0, grp, 3'd0});
	wire        w_px;
	wire  [3:0] w_pen;
	wire  [6:0] w_col;
	wire signed [10:0] w_x;
	CPS1_pixel_row u_px (
		.clk(clk), .reset(reset), .load(w_load), .data(gdat), .flip(d_fx), .x(wx), .tag(d_col),
		.free(w_free), .px_valid(w_px), .px_x(w_x), .px_pen(w_pen), .px_tag(w_col)
	);
	assign lb_we   = w_px && (w_x >= 11'sd0) && (w_x < 11'sd384);
	assign lb_addr = {wbank, w_x[8:0]};
	assign lb_data = {w_col, w_pen};

	assign busy = (a_st != A_IDLE) | d_v | (b_st != B_IDLE) | ~w_free;

endmodule


/*  Eight pixels of the graphics ROM, one per clock. The 32 bits are {byte 1, byte 0, byte 3, byte 2} of the file: byte p
    is plane p of the eight pixels, bit 7 the leftmost.  */
module CPS1_pixel_row
(
	input  wire               clk,
	input  wire               reset,
	input  wire               load,      // with free
	input  wire        [31:0] data,
	input  wire               flip,
	input  wire signed [10:0] x,         // of the first pixel
	input  wire         [6:0] tag,
	output wire               free,
	output wire               px_valid,
	output reg  signed [10:0] px_x,
	output wire         [3:0] px_pen,
	output reg          [6:0] px_tag
);
	reg [3:0] left;
	reg [7:0] p0, p1, p2, p3;
	reg       fl;
	assign free     = (left <= 4'd1);       // a new row can follow the last pixel without a gap
	assign px_valid = (left != 4'd0);
	assign px_pen   = fl ? {p3[0], p2[0], p1[0], p0[0]} : {p3[7], p2[7], p1[7], p0[7]};
	always @(posedge clk) begin
		if (reset) begin
			left <= 4'd0;
		end else if (load) begin
			left   <= 4'd8;
			p0     <= data[23:16];
			p1     <= data[31:24];
			p2     <= data[7:0];
			p3     <= data[15:8];
			fl     <= flip;
			px_x   <= x;
			px_tag <= tag;
		end else if (left != 4'd0) begin
			left <= left - 4'd1;
			px_x <= px_x + 11'sd1;
			if (fl) begin p0 <= p0 >> 1; p1 <= p1 >> 1; p2 <= p2 >> 1; p3 <= p3 >> 1; end
			else    begin p0 <= p0 << 1; p1 <= p1 << 1; p2 <= p2 << 1; p3 <= p3 << 1; end
		end
	end
endmodule
