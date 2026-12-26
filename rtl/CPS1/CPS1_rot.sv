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

/*  CRT Rotate: a vertical game (1941, Mercs, Varth) already turned by 90 degrees, for a horizontal 15 kHz CRT, with no
    frame in memory: every line of the tube is made of columns of the game, computed here by columns.

    THE PICTURE. I(X, Y), X 0..383 and Y 0..223, is the picture of the board, not flipped. Output column u (0 = top of the
    tube) and output pixel P (0 = left):
      counterclockwise   X = 383 - u, Y = P            clockwise   X = u, Y = 223 - P
    The flipped screen of the board is a turn of 180 degrees: it swaps the two.

    THE RASTER is the one of the game: same pixel (8 MHz), same line, same frame, same syncs. Only the window changes: 224
    pixels from 180 (same centre) and 240 lines from 16 after the start of the vertical sync.
    THE PROPORTIONS. On the tube the CRT chain of sys_top reads the line at its own pace (CRT_RD_BASE): 6.25 clocks a pixel in
    the Fusion and in the 480i (224 pixels = 29.2 us; the game in 3:4 asks for 28.9), 10 in the Cut, where a line is one
    column and the picture is 1.6 times taller (46.7 us; asked 46.3). Towards the HDMI the aspect says the same: 3:4, and
    6:5 for the window of the Cut (224 lines of the game by 240 of its 384 columns).

    THE FIT. The 384 columns go into the 240 lines.
      Fusion  one frame, every line covers 8/5 of a column: the two or three columns it falls on, mixed in light (squares,
              weighted sum, root), each with its share. No column is lost.
      480i    two fields of 240 lines, every line covers 4/5 of a column: 384 columns in 480 lines. The game still runs
              one frame per field. The field whose lines go above those of the other has its vertical sync half a line
              later: sys_top does it, on the analog output only.
    Positions in fifths of a column: the weights are whole numbers and add up to 8.
      Cut     one frame, every line is one column: 240 of the 384, sharp, through a window. Fixed: it starts centred and
              the menu moves it. Follow: it goes after the players in play (the middle of them), which it keeps in the
              lower part, 150 lines from the top of the game; the menu moves that place.

    THE LETTERS IN THE CUT. Scores, lives and energy are on scroll 1, at the two ends of the picture. While somebody is in
    play the layer does not go with the window: the first 64 columns of the game (48 at the other end, where lives and
    energy are) stay at the ends of the tube, drawn over what the middle of the layer shows there, and the middle stays
    in the middle. With nobody in play (titles, pictures) the layer goes with the others, so nothing is broken in two.

    THE WORK. Strips of 16 columns: the three scrolls, the letters of the cut and the objects at the same time, each on its own
    ports of the SDRAM, into five strip buffers; then the mixer of the board writes the palette index in a ring of 64 columns, which the output
    reads. The strips may run up to four ahead of the output, so a place full of objects spreads over the ones nearby. A
    column that is not ready comes out black.
    The registers are taken once per frame, when the first strip starts: 12 lines before the picture, at least 14 after
    the start of the vertical blank, when the games have already written them.

    The game stays on its own vertical blank. The stars are not here: no vertical game has them.
*/
module CPS1_rot
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	input  wire          rot_req,       // CRT Rotate on; taken at the start of a frame, like the next four
	input  wire          ccw_req,
	input  wire          ilace_req,     // 480i
	input  wire          cut_req,       // cut
	input  wire          follow_req,    // cut: the window goes after the players
	input  wire signed [7:0] pos_req,   // cut: the window, or the place of the players, moved by so many columns
	input  wire   [26:0] pl_col,        // columns of the players in the picture (CPS1_rot_cam)
	input  wire    [2:0] pl_on,
	output reg           rot_act,       // the ports and the output are for the turned picture
	// raster of the game
	input  wire          ce_pix,
	input  wire    [9:0] hpos,
	input  wire    [9:0] vpos,
	input  wire          tick,          // first clock of a line
	// registers
	input  wire          flip,
	input  wire   [16:0] map1, map2, map3,
	input  wire   [15:0] x1, y1, x2, y2, x3, y3,
	input  wire          row_en,
	input  wire   [16:0] row_base,
	input  wire    [9:0] row_offs,
	input  wire   [15:0] layer_control,
	input  wire   [63:0] masks,
	input  wire    [3:1] en,
	// the list of the objects (data one clock after the index)
	input  wire    [8:0] n_obj,
	output wire    [7:0] l_idx,
	input  wire   [15:0] l_x, l_y, l_c, l_a,
	// video RAM: one client per scroll, and one for the letters of the cut
	output wire    [3:0] v_req,
	output wire   [67:0] v_addr,
	input  wire    [3:0] v_ack,
	input  wire    [3:0] v_valid,
	input  wire   [31:0] v_data,
	// graphics ROM: ports 0, 1, 2 the scrolls, 3 and 4 the objects, 5 the letters of the cut
	output wire    [5:0] gfx_req,
	output wire  [143:0] gfx_addr,
	input  wire  [191:0] gfx_data,
	input  wire    [5:0] gfx_valid,
	// palette: index out, colour back two clocks later (palette RAM and level table)
	output reg    [11:0] index,
	input  wire    [7:0] level_r, level_g, level_b,
	// output
	output reg     [7:0] r, g, b,       // of the pixel at hpos
	output wire          hb, vb,        // blanks of the turned picture
	output wire    [7:0] out_x,         // pixel and line in the window
	output wire    [7:0] out_y,
	output wire          f1,            // 480i: the field with the even lines, the upper ones (as the scaler wants it)
	output wire          half_vs,       // 480i: the next vertical sync goes out half a line later
	output wire          cut_on,        // the Cut is on, for this frame
	output reg           late           // a column was shown before it was ready (stays up; for simulation)
);

	localparam [9:0] O_H = 10'd180, O_V = 10'd16, V_GO = 10'd4;

	localparam P_IDLE = 3'd0, P_CLR = 3'd1, P_GO = 3'd2, P_REND = 3'd3, P_WAIT = 3'd4, P_MIX = 3'd5;
	reg  [2:0] p_st;

	// ── frame ────────────────────────────────────────────────────────────────
	reg ccw, ilace, odd, cut, follow;
	always @(posedge clk) begin
		if (reset) begin
			rot_act <= 1'b0; ccw <= 1'b0; ilace <= 1'b0; odd <= 1'b0; cut <= 1'b0; follow <= 1'b0;
		end else if (tick && (vpos == 10'd0)) begin
			rot_act <= rot_req | (p_st != P_IDLE);        // the ports are given back only when nothing is being read
			ccw     <= ccw_req;
			ilace   <= ilace_req & rot_req;
			odd     <= ilace_req & rot_req & ~odd;
			cut     <= cut_req & rot_req & ~ilace_req;
			follow  <= follow_req;
		end
	end
	assign f1      = ilace & ~odd;
	// the vertical sync that comes from the middle of the frame on opens the next field
	assign half_vs = ilace & ((vpos >= 10'd131) ? odd : ~odd);
	assign cut_on  = cut;

	wire       h_in = (hpos >= O_H) && (hpos < O_H + 10'd224);
	wire       v_in = (vpos >= O_V) && (vpos < O_V + 10'd240);
	wire [9:0] hx   = hpos - O_H, vx = vpos - O_V;
	assign hb    = ~h_in;
	assign vb    = ~v_in;
	assign out_x = hx[7:0];
	assign out_y = vx[7:0];

	// ── the window of the cut ────────────────────────────────────────────────
	// Worked out in the lines before the first strip. The window goes towards its place by a sixteenth of what is missing,
	// rounded up, at most 8 columns a frame, and rests when less than 5 are missing.
	localparam signed [10:0] EXTRA = 11'sd144;                     // columns out of the window
	wire              dc = ccw ^ flip;
	wire        [8:0] pu0 = dc ? (9'd383 - pl_col[8:0])   : pl_col[8:0];       // the players, from the top of the tube
	wire        [8:0] pu1 = dc ? (9'd383 - pl_col[17:9])  : pl_col[17:9];
	wire        [8:0] pu2 = dc ? (9'd383 - pl_col[26:18]) : pl_col[26:18];
	wire        [8:0] lo0 = pl_on[0] ? pu0 : 9'h1FF, lo1 = pl_on[1] ? pu1 : 9'h1FF, lo2 = pl_on[2] ? pu2 : 9'h1FF;
	wire        [8:0] hi0 = pl_on[0] ? pu0 : 9'd0,   hi1 = pl_on[1] ? pu1 : 9'd0,   hi2 = pl_on[2] ? pu2 : 9'd0;
	wire        [8:0] lo01 = (lo0 < lo1) ? lo0 : lo1, hi01 = (hi0 > hi1) ? hi0 : hi1;
	reg         [8:0] p_lo, p_hi;
	reg               play, cam_was;                               // somebody in play; the window was following already
	reg signed [10:0] want;
	reg         [8:0] cam;                                         // first column of the window
	wire        [9:0] p_sum  = {1'b0, p_lo} + {1'b0, p_hi};
	wire signed [10:0] want_c = (want < 11'sd0) ? 11'sd0 : (want > EXTRA) ? EXTRA : want;
	wire signed [10:0] miss   = want_c - $signed({2'b00, cam});
	wire       [10:0] far    = miss[10] ? -miss : miss;
	wire       [10:0] st_up  = (far + 11'd15) >> 4;
	wire        [8:0] step   = (far < 11'd5) ? 9'd0 : (st_up > 11'd8) ? 9'd8 : st_up[8:0];
	always @(posedge clk) begin
		if (reset) begin
			play <= 1'b0; cam_was <= 1'b0; cam <= 9'd72;
		end else if (tick) case (vpos)
			10'd1: begin
				p_lo <= (lo01 < lo2) ? lo01 : lo2;
				p_hi <= (hi01 > hi2) ? hi01 : hi2;
				play <= |pl_on;
			end
			10'd2: want <= ((follow && play) ? ($signed({2'b00, p_sum[9:1]}) - (dc ? 11'sd150 : 11'sd90)) : (EXTRA >>> 1))
			               + {{3{pos_req[7]}}, pos_req};
			10'd3: begin
				cam     <= !(follow && cam_was) ? want_c[8:0] : miss[10] ? (cam - step) : (cam + step);
				cam_was <= cut & follow;
			end
			default: ;
		endcase
	end

	// ── the line: first column and weights ───────────────────────────────────
	reg  [8:0] c0;                 // first column of the line (in the cut, of the window)
	reg  [2:0] f;                  // where the line starts in it, in fifths
	reg  [3:0] w0, w1, w2;         // weights in eighths
	wire [2:0] f_nx = (f >= 3'd2) ? (f - 3'd2) : (f + 3'd3);       // + 8 fifths per line, in both modes
	wire [2:0] f_go = (vpos == O_V) ? ((ilace & odd) ? 3'd4 : 3'd0) : f_nx;
	wire [3:0] span = ilace ? 4'd4 : 4'd8;
	wire [3:0] left = 4'd5 - {1'b0, f_go};                         // fifths left in the first column
	wire [3:0] p0   = (left < span) ? left : span;
	wire [3:0] rem1 = span - p0;
	wire [3:0] p1   = (rem1 < 4'd5) ? rem1 : 4'd5;
	wire [3:0] p2   = rem1 - p1;
	always @(posedge clk) if (tick && v_in) begin
		f  <= f_go;
		c0 <= (vpos == O_V) ? 9'd0 : (c0 + ((!cut && (f >= 3'd2)) ? 9'd2 : 9'd1));
		w0 <= cut ? 4'd8 : ilace ? (p0 << 1) : p0;
		w1 <= cut ? 4'd0 : ilace ? (p1 << 1) : p1;
		w2 <= cut ? 4'd0 : ilace ? (p2 << 1) : p2;
	end

	// ── producer: the strips ─────────────────────────────────────────────────
	reg        pend, dirty, fpar, dcc;      // dcc: the columns go from the last to the first
	reg  [4:0] sn;                          // strip: 0..23, or 0..14 of the window in the cut
	reg  [8:0] used;                        // the columns below this one are no longer needed
	reg        go;
	reg [12:0] cnt;                         // mixer and clear: {-, column, line}
	reg        mx_run, mx_v;
	reg [11:0] mx_a;
	reg        ring_we;
	reg [16:0] q_map1, q_map2, q_map3, q_row_base;
	reg [15:0] q_x1, q_y1, q_x2, q_y2, q_x3, q_y3, q_lc;
	reg        q_row_en;
	reg  [9:0] q_row_offs;
	reg [63:0] q_masks;
	reg  [3:1] q_en;
	wire [4:0] busy;
	// first column of the strip, from the top of the tube and in the picture; scroll 1 has its own in the cut
	reg        q_cut, q_two;                // q_two: the letters stay in place
	reg  [8:0] q_us;
	wire [8:0] js   = {sn, 4'd0};
	wire [8:0] u0   = js + q_us;
	wire       z_a  = (sn <  (dcc ? 5'd4  : 5'd3));                // the end of the scores is the longer one
	wire       z_b  = (sn >= (dcc ? 5'd12 : 5'd11));
	wire       lett = q_two & (z_a | z_b) & q_en[1];               // this strip has letters over the layer
	wire [8:0] u1   = q_two ? (js + 9'd72) : u0;
	wire [8:0] ul   = z_a ? js : (js + 9'd144);
	wire [8:0] x0   = dcc ? (9'd368 - u0) : u0;
	wire [8:0] x0_1 = dcc ? (9'd368 - u1) : u1;
	wire [8:0] x0_l = dcc ? (9'd368 - ul) : ul;

	always @(posedge clk) begin
		go <= 1'b0;
		if (reset) begin
			p_st <= P_IDLE; pend <= 1'b0; dirty <= 1'b1; fpar <= 1'b0; used <= 9'd0; mx_run <= 1'b0;
		end else begin
			if (tick && (vpos == V_GO) && rot_act) pend <= 1'b1;
			else if (tick && v_in)                 used <= (vpos == O_V) ? 9'd0 : c0;     // one line behind: never too early
			case (p_st)
				P_IDLE: if (pend) begin
					pend  <= 1'b0;
					fpar  <= ~fpar;
					used  <= 9'd0;
					sn    <= 5'd0;
					cnt   <= 13'd0;
					dcc   <= dc;
					q_cut <= cut;
					q_two <= cut & play;
					q_us  <= cut ? cam : 9'd0;
					{q_map1, q_map2, q_map3}             <= {map1, map2, map3};
					{q_x1, q_y1, q_x2, q_y2, q_x3, q_y3} <= {x1, y1, x2, y2, x3, y3};
					{q_row_en, q_row_base, q_row_offs}   <= {row_en, row_base, row_offs};
					{q_lc, q_masks, q_en}                <= {layer_control, masks, en};
					p_st  <= dirty ? P_CLR : P_GO;
				end
				P_CLR: begin                                     // the object buffer, once
					cnt <= cnt + 13'd1;
					if (cnt == 13'd4095) begin dirty <= 1'b0; p_st <= P_GO; end
				end
				P_GO: begin
					go   <= 1'b1;
					p_st <= P_REND;
				end
				P_REND: if (!go && (busy == 5'd0)) p_st <= P_WAIT;
				// room in the ring: these columns take the place of those 64 before
				P_WAIT: if ({1'b0, sn, 4'd0} + 10'd16 <= {1'b0, used} + 10'd64) begin
					cnt    <= 13'd0;
					mx_run <= 1'b1;
					p_st   <= P_MIX;
				end
				P_MIX: begin
					if (mx_run) begin
						if (cnt[7:0] == 8'd223) begin
							cnt <= {1'b0, cnt[11:8] + 4'd1, 8'd0};
							if (cnt[11:8] == 4'd15) mx_run <= 1'b0;
						end else cnt <= cnt + 13'd1;
					end else if (!mx_v && !ring_we) begin
						sn   <= sn + 5'd1;
						p_st <= (sn == (q_cut ? 5'd14 : 5'd23)) ? P_IDLE : P_GO;
					end
				end
				default: p_st <= P_IDLE;
			endcase
		end
	end

	// ── the engines ──────────────────────────────────────────────────────────
	wire        s1_we, s2_we, s3_we, sl_we, ob_we;
	wire [11:0] s1_wa, s2_wa, s3_wa, sl_wa, ob_wa;
	wire [10:0] s1_wd, s2_wd, s3_wd, sl_wd;
	wire  [8:0] ob_wd;
	CPS1_rot_scroll #(.KIND(1)) u_s1 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(go & q_en[1]), .x0(x0_1),
		.map_base(q_map1), .scroll_x(q_x1), .scroll_y(q_y1), .row_en(1'b0), .row_base(17'd0), .row_offs(10'd0),
		.v_req(v_req[0]), .v_addr(v_addr[16:0]), .v_ack(v_ack[0]), .v_valid(v_valid[0]), .v_data(v_data),
		.g_req(gfx_req[0]), .g_addr(gfx_addr[23:0]), .g_valid(gfx_valid[0]), .g_data(gfx_data[31:0]),
		.we(s1_we), .wa(s1_wa), .wd(s1_wd), .busy(busy[0])
	);
	CPS1_rot_scroll #(.KIND(2)) u_s2 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(go & q_en[2]), .x0(x0),
		.map_base(q_map2), .scroll_x(q_x2), .scroll_y(q_y2), .row_en(q_row_en), .row_base(q_row_base), .row_offs(q_row_offs),
		.v_req(v_req[1]), .v_addr(v_addr[33:17]), .v_ack(v_ack[1]), .v_valid(v_valid[1]), .v_data(v_data),
		.g_req(gfx_req[1]), .g_addr(gfx_addr[47:24]), .g_valid(gfx_valid[1]), .g_data(gfx_data[63:32]),
		.we(s2_we), .wa(s2_wa), .wd(s2_wd), .busy(busy[1])
	);
	CPS1_rot_scroll #(.KIND(3)) u_s3 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(go & q_en[3]), .x0(x0),
		.map_base(q_map3), .scroll_x(q_x3), .scroll_y(q_y3), .row_en(1'b0), .row_base(17'd0), .row_offs(10'd0),
		.v_req(v_req[2]), .v_addr(v_addr[50:34]), .v_ack(v_ack[2]), .v_valid(v_valid[2]), .v_data(v_data),
		.g_req(gfx_req[2]), .g_addr(gfx_addr[71:48]), .g_valid(gfx_valid[2]), .g_data(gfx_data[95:64]),
		.we(s3_we), .wa(s3_wa), .wd(s3_wd), .busy(busy[2])
	);
	CPS1_rot_scroll #(.KIND(1)) u_sl (                              // the letters
		.clk(clk), .reset(reset), .cfg(cfg), .start(go & lett), .x0(x0_l),
		.map_base(q_map1), .scroll_x(q_x1), .scroll_y(q_y1), .row_en(1'b0), .row_base(17'd0), .row_offs(10'd0),
		.v_req(v_req[3]), .v_addr(v_addr[67:51]), .v_ack(v_ack[3]), .v_valid(v_valid[3]), .v_data(v_data),
		.g_req(gfx_req[5]), .g_addr(gfx_addr[143:120]), .g_valid(gfx_valid[5]), .g_data(gfx_data[191:160]),
		.we(sl_we), .wa(sl_wa), .wd(sl_wd), .busy(busy[4])
	);
	CPS1_rot_objects u_ob (
		.clk(clk), .reset(reset), .cfg(cfg), .start(go), .x0(x0),
		.n_obj(n_obj), .l_idx(l_idx), .ex(l_x), .ey(l_y), .ec(l_c), .ea(l_a),
		.g_req(gfx_req[4:3]), .g_addr(gfx_addr[119:72]), .g_valid(gfx_valid[4:3]), .g_data(gfx_data[159:96]),
		.we(ob_we), .wa(ob_wa), .wd(ob_wd), .busy(busy[3])
	);

	// ── strip buffers ────────────────────────────────────────────────────────
	// The scrolls write every pixel; the objects only what they cover, and the mixer clears what it has read.
	wire [10:0] s1_b, s2_q, s3_q, sl_q;
	wire  [8:0] ob_q;
	wire        clr = (p_st == P_CLR);
	CPS1_rot_ram #(.DW(11), .AW(12)) u_b1 (.clk(clk), .we(s1_we), .wa(s1_wa), .wd(s1_wd), .ra(cnt[11:0]), .rd(s1_b));
	CPS1_rot_ram #(.DW(11), .AW(12)) u_bl (.clk(clk), .we(sl_we), .wa(sl_wa), .wd(sl_wd), .ra(cnt[11:0]), .rd(sl_q));
	wire [10:0] s1_q = (lett && (sl_q[3:0] != 4'hF)) ? sl_q : s1_b;       // the letters over the layer
	CPS1_rot_ram #(.DW(11), .AW(12)) u_b2 (.clk(clk), .we(s2_we), .wa(s2_wa), .wd(s2_wd), .ra(cnt[11:0]), .rd(s2_q));
	CPS1_rot_ram #(.DW(11), .AW(12)) u_b3 (.clk(clk), .we(s3_we), .wa(s3_wa), .wd(s3_wd), .ra(cnt[11:0]), .rd(s3_q));
	CPS1_rot_ram #(.DW(9),  .AW(12)) u_bo (.clk(clk), .we(ob_we | mx_v | clr), .wa(clr ? cnt[11:0] : mx_v ? mx_a : ob_wa),
		.wd((clr | mx_v) ? 9'h00F : ob_wd), .ra(cnt[11:0]), .rd(ob_q));

	// ── mixer: the one of the board (CPS1_video) ─────────────────────────────
	always @(posedge clk) begin
		mx_v <= (p_st == P_MIX) & mx_run;
		mx_a <= cnt[11:0];
	end
	reg [11:0] mix;
	reg        marked;
	reg  [1:0] lay;
	reg [10:0] lq;
	reg [15:0] lm;
	integer    k;
	always @(*) begin
		mix    = 12'hBFF;
		marked = 1'b0;
		lay    = 2'd0;
		lq     = 11'd0;
		lm     = 16'd0;
		for (k = 0; k < 4; k = k + 1) begin
			lay = q_lc[6 + 2*k +: 2];
			if (lay == 2'd0) begin
				if ((ob_q[3:0] != 4'hF) && !marked) mix = {3'b000, ob_q};
				marked = 1'b0;
			end else begin
				lq     = (lay == 2'd1) ? s1_q : (lay == 2'd2) ? s2_q : s3_q;
				marked = 1'b0;
				if (q_en[lay]) begin
					if (lq[3:0] != 4'hF) mix = {1'b0, lay, lq[8:0]};
					lm = q_masks[16*lq[10:9] +: 16];
					if ((k < 3) && (q_lc[8 + 2*k +: 2] == 2'd0)) marked = lm[lq[3:0]];
				end
			end
		end
	end

	// ── ring: 64 columns x 256 lines, and whose column is in each place ──────
	wire  [8:0] mx_u = {sn, dcc ? ~mx_a[11:8] : mx_a[11:8]};       // output column
	reg  [13:0] ring_wa, ring_ra;
	reg  [11:0] ring_wd;
	wire [11:0] ring_q;
	reg   [9:0] tag [0:63];                                        // {frame, column}
	reg   [9:0] ring_wt;
	always @(posedge clk) begin
		ring_we <= mx_v & ~reset;
		ring_wa <= {mx_u[5:0], mx_a[7:0]};
		ring_wd <= mix;
		ring_wt <= {fpar, mx_u};
		if (ring_we) tag[ring_wa[13:8]] <= ring_wt;
	end
	CPS1_rot_ram #(.DW(12), .AW(14)) u_ring (.clk(clk), .we(ring_we), .wa(ring_wa), .wd(ring_wd), .ra(ring_ra), .rd(ring_q));

	// ── consumer ─────────────────────────────────────────────────────────────
	// Three columns per pixel, one per clock in the first three clocks of the pixel three before the one shown. Then the
	// palette, the squares, the weights, the sum (10 clocks after the first), and the root of the three colours one after
	// the other (15..17).
	reg [2:0] ph;                                  // clock of the pixel, 0..5
	always @(posedge clk) ph <= ce_pix ? 3'd0 : (ph + 3'd1);

	wire [9:0] px   = hpos + 10'd3 - O_H;
	wire [7:0] py   = dcc ? px[7:0] : (8'd223 - px[7:0]);
	wire [8:0] u_rd = c0 + {7'd0, ph[1:0]};
	wire [3:0] w_rd = (ph == 3'd0) ? w0 : (ph == 3'd1) ? w1 : w2;
	wire       t_ok = (tag[u_rd[5:0]] == {fpar, u_rd});
	reg  [3:0] wt  [1:6];
	reg        fst [1:6];
	integer    i;
	reg [15:0] sq_r, sq_g, sq_b;
	reg [19:0] pr_r, pr_g, pr_b, ac_r, ac_g, ac_b;
	reg        fst7;
	always @(posedge clk) begin
		ring_ra <= {u_rd[5:0], py};
		wt[1]   <= (t_ok && (ph < 3'd3)) ? w_rd : 4'd0;
		fst[1]  <= (ph == 3'd0);
		for (i = 2; i <= 6; i = i + 1) begin wt[i] <= wt[i-1]; fst[i] <= fst[i-1]; end
		index   <= ring_q;                         // with wt[3]
		sq_r    <= level_r * level_r;              // level with wt[5]
		sq_g    <= level_g * level_g;
		sq_b    <= level_b * level_b;
		pr_r    <= {4'd0, sq_r} * {16'd0, wt[6]};
		pr_g    <= {4'd0, sq_g} * {16'd0, wt[6]};
		pr_b    <= {4'd0, sq_b} * {16'd0, wt[6]};
		fst7    <= fst[6];
		ac_r    <= fst7 ? pr_r : (ac_r + pr_r);
		ac_g    <= fst7 ? pr_g : (ac_g + pr_g);
		ac_b    <= fst7 ? pr_b : (ac_b + pr_b);
		if (reset)                                                                              late <= 1'b0;
		else if (rot_act && v_in && (px < 10'd224) && (ph < 3'd3) && !t_ok && (w_rd != 4'd0))   late <= 1'b1;
	end

	// the sum is still for four clocks from the fifth clock of the pixel: red, green, blue enter the root one by one
	wire [19:0] ac_m = ((ph == 3'd4) ? ac_r : (ph == 3'd5) ? ac_g : ac_b) + 20'd4;
	wire  [7:0] rt;
	CPS1_rot_sqrt u_root (.clk(clk), .a(ac_m[18:3]), .q(rt));      // five clocks
	reg   [7:0] n_r, n_g;
	always @(posedge clk) begin
		if (ph == 3'd3) n_r <= rt;
		if (ph == 3'd4) n_g <= rt;
		if (ph == 3'd5) {r, g, b} <= {n_r, n_g, rt};
	end

endmodule


/*  One scroll layer for a strip of 16 columns of the picture, all its 224 lines (see CPS1_scroll for the tiles). For every
    line the two or three groups of 8 pixels that fall on the strip; the tiles of the row being read are kept, so each is
    read in the map once. With the row scroll every line starts from its own place.  */
module CPS1_rot_scroll #(parameter KIND = 1)
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	input  wire          start,
	input  wire    [8:0] x0,           // first column of the picture; like the registers, still during the strip
	input  wire   [16:0] map_base,
	input  wire   [15:0] scroll_x,
	input  wire   [15:0] scroll_y,
	input  wire          row_en,
	input  wire   [16:0] row_base,
	input  wire    [9:0] row_offs,
	output wire          v_req,
	output wire   [16:0] v_addr,
	input  wire          v_ack,
	input  wire          v_valid,
	input  wire   [31:0] v_data,
	output reg           g_req,
	output reg    [23:0] g_addr,
	input  wire          g_valid,
	input  wire   [31:0] g_data,
	output wire          we,
	output wire   [11:0] wa,           // {column, line}
	output wire   [10:0] wd,           // {mask number, colour, pen}
	output wire          busy
);

	localparam T    = KIND + 2;
	localparam LAST = (1 << (KIND - 1)) - 1;

	// ── stage 1: lines, tiles ──
	localparam A_IDLE = 3'd0, A_LINE = 3'd1, A_ROW = 3'd2, A_POS = 3'd3, A_LOOK = 3'd4, A_MAP = 3'd5, A_RES = 3'd6;
	reg         [2:0] a_st;
	reg               a_sent;
	reg         [7:0] y;
	reg        [15:0] sx, sy;         // place in the layer of the first pixel of the group
	reg signed  [4:0] off;            // its column in the strip
	reg               rp_v;           // the last pair of the row scroll
	reg        [15:0] rp_a;
	reg        [31:0] rp_d;
	wire        [9:0] r_line = {2'b00, y} + 10'd16 + row_offs;
	wire       [16:0] r_addr = row_base + {7'd0, r_line};
	wire              r_hit  = rp_v && (rp_a == r_addr[16:1]);

	wire  [5:0] col = sx[T +: 6], row = sy[T +: 6];
	wire [11:0] idx = (KIND == 1) ? {row[5],   col, row[4:0]}
	                : (KIND == 2) ? {row[5:4], col, row[3:0]}
	                :               {row[5:3], col, row[2:0]};
	// the tiles kept
	reg   [3:0] c_v;
	reg  [11:0] c_tag  [0:3];
	reg  [26:0] c_tile [0:3];         // {found, mask number, flip y, flip x, colour, tile}
	wire  [1:0] e     = col[1:0];
	wire        c_hit = c_v[e] && (c_tag[e] == {row, col});
	wire [26:0] c_q   = c_tile[e];

	reg  [15:0] code;
	reg   [8:0] attr;
	reg         map_go;
	wire        map_done, map_hit;
	wire [16:0] map_tile;
	wire [18:0] code8 = (KIND == 1) ? {3'd0, code} : (KIND == 2) ? {2'd0, code, 1'b0} : {2'd0, code[13:0], 3'd0};
	CPS1_gfx_map u_map (
		.clk(clk), .reset(reset), .cfg(cfg), .kind(4'd1 << KIND),
		.go(map_go), .code8(code8), .done(map_done), .hit(map_hit), .tile8(map_tile)
	);
	assign v_req  = (((a_st == A_ROW) && !r_hit) || (a_st == A_MAP)) & ~a_sent;
	assign v_addr = (a_st == A_ROW) ? {r_addr[16:1], 1'b0} : (map_base + {4'd0, idx, 1'b0});

	// the group handed to the second stage
	reg               d_v;
	reg signed  [4:0] d_x;
	reg         [7:0] d_y;
	reg               d_hit, d_fx;
	reg         [6:0] d_col;
	reg        [23:0] d_addr;
	wire              d_take;
	wire      [T-1:0] ty  = c_q[23] ? ~sy[T-1:0] : sy[T-1:0];
	wire        [1:0] grp = sx[4:3] & LAST[1:0];
	wire        [1:0] src = c_q[22] ? (LAST[1:0] - grp) : grp;
	wire       [23:0] row_byte = (KIND == 3) ? ({19'd0, ty} << 4)
	                           : (KIND == 2) ? ({20'd0, ty} << 3)
	                           :               (({21'd0, ty} << 3) | {21'd0, col[0], 2'b00});

	always @(posedge clk) begin
		map_go <= 1'b0;
		if (d_take) d_v <= 1'b0;
		if (reset) begin
			a_st <= A_IDLE; a_sent <= 1'b0; d_v <= 1'b0; c_v <= 4'd0; rp_v <= 1'b0;
		end else begin
			if (v_req & v_ack) a_sent <= 1'b1;
			if (v_valid)       a_sent <= 1'b0;
			case (a_st)
				A_IDLE: if (start) begin
					y    <= 8'd0;
					c_v  <= 4'd0;                    // the map may have changed
					rp_v <= 1'b0;
					a_st <= A_LINE;
				end
				A_LINE: begin
					sy   <= scroll_y + 16'd16 + {8'd0, y};
					sx   <= scroll_x + 16'd64 + {7'd0, x0};
					a_st <= row_en ? A_ROW : A_POS;
				end
				A_ROW: begin
					if (r_hit) begin
						sx   <= sx + (r_addr[0] ? rp_d[15:0] : rp_d[31:16]);
						a_st <= A_POS;
					end else if (v_valid) begin
						rp_v <= 1'b1; rp_a <= r_addr[16:1]; rp_d <= v_data;
					end
				end
				A_POS: begin
					off  <= -$signed({2'b00, sx[2:0]});
					sx   <= {sx[15:3], 3'd0};
					a_st <= A_LOOK;
				end
				A_LOOK: if (!c_hit) a_st <= A_MAP;
				else if (!d_v || d_take) begin
					d_v    <= 1'b1;
					d_x    <= off;
					d_y    <= y;
					d_hit  <= c_q[26];
					d_fx   <= c_q[22];
					d_col  <= {c_q[25:24], c_q[21:17]};
					d_addr <= {1'b0, c_q[16:0], 6'd0} + (row_byte | {20'd0, src, 2'b00});
					off    <= off + 5'sd8;
					sx     <= sx + 16'd8;
					if (off >= 5'sd8) begin          // the last group of the line
						y    <= y + 8'd1;
						a_st <= (y == 8'd223) ? A_IDLE : A_LINE;
					end
				end
				A_MAP: if (v_valid) begin
					code   <= v_data[31:16];
					attr   <= v_data[8:0];
					map_go <= 1'b1;
					a_st   <= A_RES;
				end
				A_RES: if (map_done) begin
					c_v[e]    <= 1'b1;
					c_tag[e]  <= {row, col};
					c_tile[e] <= {map_hit, attr[8:7], attr[6], attr[5], attr[4:0], map_tile};
					a_st      <= A_LOOK;
				end
				default: a_st <= A_IDLE;
			endcase
		end
	end

	// ── stage 2: the graphics ──
	localparam B_IDLE = 2'd0, B_REQ = 2'd1, B_WR = 2'd2;
	reg         [1:0] b_st;
	reg signed  [4:0] b_x;
	reg         [7:0] b_y, w_y;
	reg               b_fx;
	reg         [6:0] b_col;
	reg        [31:0] gdat;
	wire              w_free;
	wire              w_load = (b_st == B_WR) & w_free;
	assign d_take = (b_st == B_IDLE) & d_v;
	always @(posedge clk) begin
		if (reset) begin
			b_st  <= B_IDLE;
			g_req <= 1'b0;
		end else case (b_st)
			B_IDLE: if (d_v) begin
				{b_x, b_y, b_fx, b_col} <= {d_x, d_y, d_fx, d_col};
				gdat   <= 32'hFFFFFFFF;
				g_req  <= d_hit;
				g_addr <= d_addr;
				b_st   <= d_hit ? B_REQ : B_WR;
			end
			B_REQ: if (g_valid) begin
				g_req <= 1'b0;
				gdat  <= g_data;
				b_st  <= B_WR;
			end
			B_WR: if (w_free) b_st <= B_IDLE;
			default: b_st <= B_IDLE;
		endcase
		if (w_load) w_y <= b_y;
	end

	// ── the pixels ──
	wire               w_px;
	wire         [3:0] w_pen;
	wire         [6:0] w_col;
	wire signed [10:0] w_x;
	CPS1_pixel_row u_px (
		.clk(clk), .reset(reset), .load(w_load), .data(gdat), .flip(b_fx), .x({{6{b_x[4]}}, b_x}), .tag(b_col),
		.free(w_free), .px_valid(w_px), .px_x(w_x), .px_pen(w_pen), .px_tag(w_col)
	);
	assign we = w_px && (w_x[10:4] == 7'd0);
	assign wa = {w_x[3:0], w_y};
	assign wd = {w_col, w_pen};

	assign busy = (a_st != A_IDLE) | d_v | (b_st != B_IDLE) | ~w_free;

endmodule


/*  The objects for a strip of 16 columns of the picture (see CPS1_objects for the list). The list is taken from the last
    to the first, so that what is written later is in front. Of every block at most two tiles side by side fall on the
    strip. Rows of 8 pixels are read in turn on the two ports and written in the same order.  */
module CPS1_rot_objects
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	input  wire          start,
	input  wire    [8:0] x0,
	input  wire    [8:0] n_obj,
	output wire    [7:0] l_idx,
	input  wire   [15:0] ex, ey, ec, ea,
	output reg     [1:0] g_req,
	output reg    [47:0] g_addr,
	input  wire    [1:0] g_valid,
	input  wire   [63:0] g_data,
	output wire          we,
	output wire   [11:0] wa,           // {column, line}
	output wire    [8:0] wd,           // {colour, pen}
	output wire          busy
);

	// ── the scan ──
	reg   [8:0] s_left;
	reg         s_run, s_v;
	reg         pv;                    // the entry before, to skip one that repeats it
	reg  [63:0] pe;
	wire  [8:0] s_next = s_left - 9'd1;
	assign      l_idx  = s_next[7:0];
	wire  [8:0] rel = 9'd64 + x0 - ex[8:0];                        // the strip within the block
	wire  [4:0] i1  = rel[8:4] + 5'd1;
	wire        v0  = (rel[8:4] <= {1'b0, ea[11:8]});
	wire        v1  = (rel[3:0] != 4'd0) && (i1 <= {1'b0, ea[11:8]});
	wire        on_strip = s_v && (v0 | v1) && !(pv && (pe == {ex, ey, ec, ea}));

	// queue: {tiles on the strip, first tile, place, code, colour, flip x, flip y, width, height, y}
	localparam QW = 50;
	reg  [QW-1:0] q [0:15];
	reg     [4:0] q_w, q_r;
	wire    [4:0] q_n = q_w - q_r;
	wire          q_stop = (q_n >= 5'd13);       // room for the entries already on their way
	wire [QW-1:0] q_out = q[q_r[3:0]];
	reg           q_take;
	always @(posedge clk) begin
		s_v <= 1'b0;
		if (reset) begin
			s_run <= 1'b0; q_w <= 5'd0; q_r <= 5'd0; pv <= 1'b0;
		end else if (start) begin
			s_left <= n_obj; s_run <= 1'b1; q_w <= 5'd0; q_r <= 5'd0; pv <= 1'b0;
		end else begin
			if (s_run) begin
				if (s_left == 9'd0) s_run <= 1'b0;
				else if (!q_stop) begin
					s_v    <= 1'b1;
					s_left <= s_next;
				end
			end
			if (s_v) begin pv <= 1'b1; pe <= {ex, ey, ec, ea}; end
			if (on_strip) begin
				q[q_w[3:0]] <= {v1, v0, rel[7:4], rel[3:0], ec, ea[4:0], ea[5], ea[6], ea[11:8], ea[15:12], ey[8:0]};
				q_w <= q_w + 5'd1;
			end
			if (q_take) q_r <= q_r + 5'd1;
		end
	end

	// ── the blocks ──
	localparam D_IDLE = 3'd0, D_MAP = 3'd1, D_ROW = 3'd2, D_CHK = 3'd3, D_ITEM = 3'd4;
	reg   [2:0] d_st;
	reg         o_v1, o_v0, o_fx, o_fy;
	reg   [3:0] o_i, o_rel, o_nx, o_ny, o_j, o_r;
	reg  [15:0] o_c;
	reg   [4:0] o_col;
	reg   [8:0] o_y, o_yb;             // o_yb: line of the picture of the first line of this row of tiles
	reg  [16:0] o_t0, o_t1;
	reg   [3:0] o_m, o_mr;             // halves on the strip: {right tile: right, left; left tile: right, left}; still to do
	reg         map_go;
	wire        map_done, map_hit;
	wire [16:0] map_tile;
	CPS1_gfx_map u_map (
		.clk(clk), .reset(reset), .cfg(cfg), .kind(4'b0001),
		.go(map_go), .code8({2'd0, o_c, 1'b0}), .done(map_done), .hit(map_hit), .tile8(map_tile)
	);
	wire [15:0] t_c   = map_tile[16:1];
	wire  [3:0] o_i1  = o_i + 4'd1;
	wire  [3:0] lo0   = t_c[3:0] + (o_fx ? (o_nx - o_i)  : o_i);
	wire  [3:0] lo1   = t_c[3:0] + (o_fx ? (o_nx - o_i1) : o_i1);
	wire  [3:0] s_row = o_fy ? (o_ny - o_j) : o_j;
	wire  [3:0] m_all = {o_v1 & (o_rel > 4'd8), o_v1, o_v0, o_v0 & (o_rel < 4'd8)};
	wire  [3:0] m_row = m_all & {{2{~o_t1[16]}}, {2{~o_t0[16]}}};  // beyond the ROM: not drawn
	wire        row_out = (o_yb >= 9'd224) && (o_yb < 9'd497);     // none of the 16 lines is in the picture
	wire  [8:0] i_y   = o_yb + {5'd0, o_r};
	wire        i_in  = (i_y < 9'd224);
	wire  [1:0] i_n   = o_mr[0] ? 2'd0 : o_mr[1] ? 2'd1 : o_mr[2] ? 2'd2 : 2'd3;   // the half to read now
	wire  [3:0] i_rest = o_mr & (o_mr - 4'd1);
	wire [16:0] i_t   = i_n[1] ? o_t1 : o_t0;
	wire  [3:0] i_ty  = o_fy ? ~o_r : o_r;
	wire signed [5:0] i_x = $signed({1'b0, i_n, 3'd0}) - $signed({2'b00, o_rel});  // column of its first pixel

	// the two ports: each half being read, or waiting to be written
	reg   [1:0] l_wait, l_full;
	reg  [31:0] l_dat [0:1];
	reg   [4:0] l_x   [0:1];
	reg   [7:0] l_y   [0:1];
	reg   [5:0] l_at  [0:1];           // {flip, colour}
	reg         ip, dp;
	wire        l_room = ~l_wait[ip] & ~l_full[ip];
	wire        w_free;
	wire        w_load = l_full[dp] & w_free;

	always @(posedge clk) begin
		map_go <= 1'b0;
		q_take <= 1'b0;
		if (w_load) begin l_full[dp] <= 1'b0; dp <= ~dp; end
		if (l_wait[0] & g_valid[0]) begin g_req[0] <= 1'b0; l_wait[0] <= 1'b0; l_full[0] <= 1'b1; l_dat[0] <= g_data[31:0];  end
		if (l_wait[1] & g_valid[1]) begin g_req[1] <= 1'b0; l_wait[1] <= 1'b0; l_full[1] <= 1'b1; l_dat[1] <= g_data[63:32]; end
		if (reset) begin
			d_st <= D_IDLE; g_req <= 2'b00; l_wait <= 2'b00; l_full <= 2'b00; ip <= 1'b0; dp <= 1'b0;
		end else begin
			case (d_st)
				D_IDLE: if ((q_n != 5'd0) && !q_take && !start) begin
					{o_v1, o_v0, o_i, o_rel, o_c, o_col, o_fx, o_fy, o_nx, o_ny, o_y} <= q_out;
					o_j    <= 4'd0;
					q_take <= 1'b1;
					map_go <= 1'b1;
					d_st   <= D_MAP;
				end
				D_MAP: if (map_done) d_st <= map_hit ? D_ROW : D_IDLE;
				D_ROW: begin
					o_t0 <= {1'b0, t_c[15:4], lo0} + {9'd0, s_row, 4'd0};
					o_t1 <= {1'b0, t_c[15:4], lo1} + {9'd0, s_row, 4'd0};
					o_yb <= o_y + {1'b0, o_j, 4'd0} - 9'd16;
					o_r  <= 4'd0;
					d_st <= D_CHK;
				end
				D_CHK: begin
					o_m  <= m_row;
					o_mr <= m_row;
					if (row_out || (m_row == 4'd0)) begin
						o_j  <= o_j + 4'd1;
						d_st <= (o_j == o_ny) ? D_IDLE : D_ROW;
					end else d_st <= D_ITEM;
				end
				D_ITEM: if (!i_in || l_room) begin
					if (i_in) begin
						g_req[ip]           <= 1'b1;
						g_addr[24*ip +: 24] <= {1'b0, i_t[15:0], i_ty, i_n[0] ^ o_fx, 2'b00};
						l_wait[ip]          <= 1'b1;
						l_x[ip]             <= i_x[4:0];
						l_y[ip]             <= i_y[7:0];
						l_at[ip]            <= {o_fx, o_col};
						ip                  <= ~ip;
					end
					if (!i_in || (i_rest == 4'd0)) begin
						o_mr <= o_m;
						o_r  <= o_r + 4'd1;
						if (o_r == 4'd15) begin
							o_j  <= o_j + 4'd1;
							d_st <= (o_j == o_ny) ? D_IDLE : D_ROW;
						end
					end else o_mr <= i_rest;
				end
				default: d_st <= D_IDLE;
			endcase
		end
	end

	// ── the pixels ──
	reg          [7:0] w_y;
	wire               w_px;
	wire         [3:0] w_pen;
	wire         [6:0] w_col;
	wire signed [10:0] w_x;
	wire         [4:0] d_lx = l_x[dp];
	wire         [5:0] d_at = l_at[dp];
	always @(posedge clk) if (w_load) w_y <= l_y[dp];
	CPS1_pixel_row u_px (
		.clk(clk), .reset(reset), .load(w_load), .data(l_dat[dp]), .flip(d_at[5]), .x({{6{d_lx[4]}}, d_lx}),
		.tag({2'b00, d_at[4:0]}),
		.free(w_free), .px_valid(w_px), .px_x(w_x), .px_pen(w_pen), .px_tag(w_col)
	);
	assign we = w_px && (w_x[10:4] == 7'd0) && (w_pen != 4'hF);
	assign wa = {w_x[3:0], w_y};
	assign wd = {w_col[4:0], w_pen};

	assign busy = s_run | s_v | (q_n != 5'd0) | (d_st != D_IDLE) | (|l_wait) | (|l_full) | ~w_free;

endmodule


/*  One write, one read; data one clock after the address.  */
module CPS1_rot_ram #(parameter DW = 8, AW = 12)
(
	input  wire          clk,
	input  wire          we,
	input  wire [AW-1:0] wa,
	input  wire [DW-1:0] wd,
	input  wire [AW-1:0] ra,
	output reg  [DW-1:0] rd
);
	(* ramstyle = "M10K,no_rw_check" *) reg [DW-1:0] mem [0:(1<<AW)-1];
	always @(posedge clk) begin
		if (we) mem[wa] <= wd;
		rd <= mem[ra];
	end
endmodule


/*  Square root, rounded, one per clock: two bits of the result per clock, then the rounding. Five clocks.  */
module CPS1_rot_sqrt
(
	input  wire        clk,
	input  wire [15:0] a,
	output reg   [7:0] q
);
	// {rest, root, bits of a still to take} after one more bit of the root
	function [33:0] one(input [33:0] s);
		reg [9:0] rest;
		reg [7:0] root;
		reg [9:0] try_v;
		begin
			rest  = {s[31:24], s[15:14]};
			root  = s[23:16];
			try_v = {root, 2'b01};
			if (rest >= try_v) one = {rest - try_v, root[6:0], 1'b1, s[13:0], 2'b00};
			else               one = {rest,         root[6:0], 1'b0, s[13:0], 2'b00};
		end
	endfunction
	reg [33:0] s1, s2, s3, s4;
	always @(posedge clk) begin
		s1 <= one(one({18'd0, a}));
		s2 <= one(one(s1));
		s3 <= one(one(s2));
		s4 <= one(one(s3));
		q  <= (s4[33:24] > {2'b00, s4[23:16]}) ? (s4[23:16] + 8'd1) : s4[23:16];
	end
endmodule
