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

/*  The objects of the CPS-A.

    The object RAM (256 entries of 4 words: x, y, code, attribute) is copied at the start of the vertical blank and shown
    in the next frame. The list ends at the first attribute $FFxx.
    Attribute: [4:0] colour, [5] flip x, [6] flip y, [11:8] width and [15:12] height of the block in 16 x 16 tiles,
    minus one. In a block the code grows by one to the right, within its group of 16, and by 16 downwards.

    At `start` one line is prepared. A scan of the list, one entry per clock, puts the entries that cross the line in a
    queue; the drawing side takes them in order, finds their graphics and writes the pixels. The first entry of the list
    is in front: a pixel already taken is not written again. An entry that repeats the one before is skipped. A line with
    more than it can hold (about 180 tiles) loses the objects at the back.

    While no line is being prepared the list can be read from outside (ext, CRT Rotate).
*/
module CPS1_objects
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	// the copy of the list
	input  wire          copy_start,   // one clock: start of the vertical blank
	input  wire   [16:0] copy_base,    // word address of the object RAM
	output wire          v_req,
	output wire   [16:0] v_addr,
	input  wire          v_ack,
	input  wire          v_valid,
	input  wire   [31:0] v_data,       // two words: {even, odd}
	// one line
	input  wire          start,
	input  wire          bank,
	input  wire    [8:0] line,
	input  wire          close,        // the line is about to end: what is not drawn yet, the back of the list, is left out
	input  wire          third,        // the third port is free
	output reg     [2:0] g_req,        // graphics ROM
	output reg    [71:0] g_addr,
	input  wire    [2:0] g_valid,
	input  wire   [95:0] g_data,
	output wire          lb_we,
	output wire    [9:0] lb_addr,
	output wire    [8:0] lb_data,      // {colour, pen}
	output reg   [383:0] taken,        // pixels of the line being prepared that an object covers
	output wire          busy,
	output reg           cut,          // a line was left incomplete (stays up; for simulation)
	// the list, for the CRT Rotate: entry ext_idx, one clock later
	input  wire          ext,
	input  wire    [7:0] ext_idx,
	output reg     [8:0] n_obj,        // entries of the list
	output reg    [15:0] ex, ey, ec, ea
);

	// ── the copy ──
	reg  [9:0] req_n, rcv_n;       // pairs of words asked for, received (512: done)
	reg        ended;
	reg [16:0] src;
	assign v_req  = (req_n != 10'd512);
	assign v_addr = src + {7'd0, req_n[8:0], 1'b0};
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] obj_x [0:255];
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] obj_y [0:255];
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] obj_c [0:255];
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] obj_a [0:255];
	wire copy_we = v_valid && (rcv_n != 10'd512);
	always @(posedge clk) begin
		if (copy_we && !rcv_n[0]) obj_x[rcv_n[8:1]] <= v_data[31:16];
		if (copy_we && !rcv_n[0]) obj_y[rcv_n[8:1]] <= v_data[15:0];
		if (copy_we &&  rcv_n[0]) obj_c[rcv_n[8:1]] <= v_data[31:16];
		if (copy_we &&  rcv_n[0]) obj_a[rcv_n[8:1]] <= v_data[15:0];
	end
	always @(posedge clk) begin
		if (reset) begin
			req_n <= 10'd512; rcv_n <= 10'd512; ended <= 1'b1; n_obj <= 9'd0;
		end else if (copy_start && (req_n == 10'd512) && (rcv_n == 10'd512)) begin
			req_n <= 10'd0; rcv_n <= 10'd0; ended <= 1'b0; n_obj <= 9'd256; src <= copy_base;
		end else begin
			if (v_req & v_ack) req_n <= req_n + 10'd1;
			if (copy_we) begin
				rcv_n <= rcv_n + 10'd1;
				if (rcv_n[0] && (v_data[15:8] == 8'hFF) && !ended) begin
					ended <= 1'b1;
					n_obj <= {1'b0, rcv_n[8:1]};
				end
			end
		end
	end

	// ── the scan ──
	reg        wbank;
	reg  [8:0] ly;
	reg  [8:0] s_idx;
	reg        s_run, s_v;
	reg        pv;                                             // the entry before
	reg [63:0] pe;
	wire [7:0] l_ra = ext ? ext_idx : s_idx[7:0];
	always @(posedge clk) begin
		ex <= obj_x[l_ra];
		ey <= obj_y[l_ra];
		ec <= obj_c[l_ra];
		ea <= obj_a[l_ra];
	end
	wire [8:0] dy    = ly - ey[8:0];                           // line within the block
	wire       on_line = s_v && ({1'b0, ea[15:12]} >= dy[8:4]) && !(pv && (pe == {ex, ey, ec, ea}));
	wire [3:0] s_row = ea[6] ? (ea[15:12] - dy[7:4]) : dy[7:4];  // row of tiles of the block
	wire [3:0] s_ty  = ea[6] ? ~dy[3:0] : dy[3:0];               // line of the tile

	// queue: {x, code, colour, flip x, width, row of tiles, line of the tile}
	localparam QW = 43;
	reg [QW-1:0] q [0:15];
	reg  [4:0] q_w, q_r;
	wire [4:0] q_n = q_w - q_r;
	wire       q_stop = (q_n >= 5'd13);       // room for the entries already on their way
	wire [QW-1:0] q_out = q[q_r[3:0]];
	reg        q_take;
	wire       go = start && !busy;

	always @(posedge clk) begin
		s_v <= 1'b0;
		pv  <= (pv | s_v) & ~go;
		if (s_v) pe <= {ex, ey, ec, ea};
		if (reset) begin
			s_run <= 1'b0; q_w <= 5'd0; q_r <= 5'd0;
		end else if (go) begin
			wbank <= bank; ly <= line; s_idx <= 9'd0; s_run <= 1'b1; q_w <= 5'd0; q_r <= 5'd0;
		end else begin
			if (s_run) begin
				if (s_idx >= n_obj) s_run <= 1'b0;
				else if (!q_stop) begin
					s_v   <= 1'b1;
					s_idx <= s_idx + 9'd1;
				end
			end
			if (on_line) begin
				q[q_w[3:0]] <= {ex[8:0], ec, ea[4:0], ea[5], ea[11:8], s_row, s_ty};
				q_w <= q_w + 5'd1;
			end
			if (q_take) q_r <= q_r + 5'd1;
			if (closing) begin s_run <= 1'b0; s_v <= 1'b0; q_w <= 5'd0; q_r <= 5'd0; end
		end
	end

	// ── the graphics ──
	// Rows of 8 pixels, two per tile, read in turn on two ports, or three if the third is free, and written in the same
	// order: while one is being written the next ones are on their way.
	localparam D_IDLE = 2'd0, D_MAP = 2'd1, D_TILE = 2'd2;
	reg  [1:0] d_st;
	reg        closing;           // the time of the line is over
	reg  [8:0] o_x;
	reg [15:0] o_c;
	reg  [4:0] o_col;
	reg        o_fx, o_h;         // o_h: half of the tile, from the left of the screen
	reg  [3:0] o_nx, o_row, o_ty, o_i;
	reg        map_go;
	wire       map_done, map_hit;
	wire [16:0] map_tile;
	CPS1_gfx_map u_map (
		.clk(clk), .reset(reset), .cfg(cfg), .kind(4'b0001),
		.go(map_go), .code8({2'd0, o_c, 1'b0}), .done(map_done), .hit(map_hit), .tile8(map_tile)
	);
	wire  [8:0] t_x    = o_x + {1'b0, o_i, 4'd0};                          // raster position of the tile, modulo 512
	wire        t_vis  = (t_x > 9'd48) && (t_x < 9'd448);                  // a pixel of it is on columns 64..447
	wire  [8:0] h_x    = t_x + {5'd0, o_h, 3'd0};
	wire        h_vis  = (h_x > 9'd56) && (h_x < 9'd448);                  // the same for the half
	wire [15:0] t_c    = map_tile[16:1];
	wire  [3:0] t_lo   = t_c[3:0] + (o_fx ? (o_nx - o_i) : o_i);
	wire [16:0] t_tile = {1'b0, t_c[15:4], t_lo} + {9'd0, o_row, 4'd0};    // in 16 x 16 tiles; beyond the ROM: not drawn
	wire        last_i = (o_i == o_nx);

	reg   [2:0] l_wait, l_full;   // the ports: being read, waiting to be written
	reg  [31:0] l_dat [0:2];
	reg   [8:0] l_x   [0:2];
	reg   [5:0] l_at  [0:2];      // {flip, colour}
	reg   [1:0] ip, dp;           // next port to read on, next to be written
	wire  [1:0] ip_n = (ip == (third ? 2'd2 : 2'd1)) ? 2'd0 : (ip + 2'd1);
	wire  [1:0] dp_n = (dp == (third ? 2'd2 : 2'd1)) ? 2'd0 : (dp + 2'd1);
	wire        l_room = ~l_wait[ip] & ~l_full[ip];
	wire        w_free;
	wire        w_load = l_full[dp] & w_free;
	integer     n;

	always @(posedge clk) begin
		map_go <= 1'b0;
		q_take <= 1'b0;
		if (w_load) begin l_full[dp] <= 1'b0; dp <= dp_n; end
		for (n = 0; n < 3; n = n + 1) if (l_wait[n] & g_valid[n]) begin
			g_req[n] <= 1'b0; l_wait[n] <= 1'b0; l_full[n] <= 1'b1; l_dat[n] <= g_data[32*n +: 32];
		end
		if (go)         closing <= 1'b0;
		else if (close) closing <= 1'b1;
		if (reset) begin
			d_st   <= D_IDLE;
			g_req  <= 3'b000;
			l_wait <= 3'b000;
			l_full <= 3'b000;
			ip     <= 2'd0;
			dp     <= 2'd0;
			cut    <= 1'b0;
		end else if (closing) begin
			d_st <= D_IDLE;
		end else begin
			if (close && (s_run || s_v || (q_n != 5'd0) || (d_st != D_IDLE))) cut <= 1'b1;
			case (d_st)
				D_IDLE: if ((q_n != 5'd0) && !q_take && !go) begin
					{o_x, o_c, o_col, o_fx, o_nx, o_row, o_ty} <= q_out;
					o_i    <= 4'd0;
					o_h    <= 1'b0;
					q_take <= 1'b1;
					map_go <= 1'b1;
					d_st   <= D_MAP;
				end
				D_MAP: if (map_done) d_st <= map_hit ? D_TILE : D_IDLE;
				D_TILE: if (!t_vis || t_tile[16]) begin
					o_i  <= o_i + 4'd1;
					d_st <= last_i ? D_IDLE : D_TILE;
				end else if (!h_vis || l_room) begin
					if (h_vis) begin
						g_req[ip]           <= 1'b1;
						g_addr[24*ip +: 24] <= {1'b0, t_tile[15:0], o_ty, o_h ^ o_fx, 2'b00};
						l_wait[ip]          <= 1'b1;
						l_x[ip]             <= h_x;
						l_at[ip]            <= {o_fx, o_col};
						ip                  <= ip_n;
					end
					o_h <= ~o_h;
					if (o_h) begin
						o_i  <= o_i + 4'd1;
						d_st <= last_i ? D_IDLE : D_TILE;
					end
				end
				default: d_st <= D_IDLE;
			endcase
		end
	end

	wire        w_px;
	wire  [3:0] w_pen;
	wire  [6:0] w_col;
	wire signed [10:0] w_x;
	wire  [5:0] d_at = l_at[dp];
	CPS1_pixel_row u_px (
		.clk(clk), .reset(reset), .load(w_load), .data(l_dat[dp]), .flip(d_at[5]),
		.x($signed({2'b00, l_x[dp]}) - 11'sd64), .tag({2'b00, d_at[4:0]}),
		.free(w_free), .px_valid(w_px), .px_x(w_x), .px_pen(w_pen), .px_tag(w_col)
	);
	assign lb_we   = w_px && (w_x >= 11'sd0) && (w_x < 11'sd384) && (w_pen != 4'hF) && !taken[w_x[8:0]];
	assign lb_addr = {wbank, w_x[8:0]};
	assign lb_data = {w_col[4:0], w_pen};

	always @(posedge clk) begin
		if (reset || go)  taken <= 384'd0;
		else if (lb_we)   taken[w_x[8:0]] <= 1'b1;
	end

	assign busy = s_run | s_v | (q_n != 5'd0) | (d_st != D_IDLE) | (|l_wait) | (|l_full) | ~w_free;

endmodule
