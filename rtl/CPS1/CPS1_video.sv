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

/*  The video of the CPS1: CPS-A (three scrolls and the objects) and CPS-B (order and priority of the layers, palette).
    Behaviour from MAME's cps1_v.cpp.

    Line N + 1 is prepared in the line buffers while line N is shown, with the registers as they are at the start of line
    N; the layer order and the priority masks travel with the line. Line buffers: two halves, one shown and one written.

    Flipped screen (bit 15 of the video control): the whole picture turned upside down. The lines are prepared from the
    last to the first and read from the end.

    CRT Rotate (CPS1_rot): while it is on the line side rests, and its ports, the list of the objects and the palette are
    for the column side.

    Not here: the raster counters of the CPS-B-21. No game of the core uses them.
*/
module CPS1_video
(
	input  wire          clk,
	input  wire          reset,
	input  wire [2175:0] cfg,
	// raster
	input  wire          ce_pix,
	input  wire    [9:0] hpos,
	input  wire    [9:0] vpos,
	input  wire          vblank,
	// registers (32 words each) and the writes to the CPS-A
	input  wire  [511:0] cpsa_regs,
	input  wire  [511:0] cpsb_regs,
	input  wire          cpsa_wr,
	input  wire    [4:0] cps_wr_reg,
	// video RAM, in the SDRAM: request held until valid, the two words at an even address, {even, odd}
	output reg           vm_req,
	output reg    [16:0] vm_addr,
	input  wire          vm_valid,
	input  wire   [31:0] vm_data,
	input  wire          vram_writing,   // a write of the 68000 is still on its way there
	// palette RAM, 3072 words: write port, and read port with the data one clock later
	output reg           pal_we,
	output reg    [11:0] pal_waddr,
	output reg    [15:0] pal_wdata,
	output wire   [11:0] pal_raddr,
	input  wire   [15:0] pal_rdata,
	// graphics ROM: ports 0, 1, 2 the scrolls, 3 and 4 the objects, 5 the stars, or the objects too if the game has
	// none; with the CRT Rotate the letters of the cut
	output wire    [5:0] gfx_req,
	output wire  [143:0] gfx_addr,
	input  wire  [191:0] gfx_data,
	input  wire    [5:0] gfx_valid,
	// picture: of the pixel at hpos, in the last two clocks of it
	output wire    [7:0] r,
	output wire    [7:0] g,
	output wire    [7:0] b,
	output reg           overrun,      // a line was not ready in time (stays up; for simulation)
	// CRT Rotate (CPS1_rot)
	input  wire          rot_req,
	input  wire          rot_ccw,
	input  wire          rot_ilace,
	input  wire          rot_cut,
	input  wire          rot_follow,
	input  wire signed [7:0] rot_pos,
	input  wire    [1:0] ram_we,       // writes to the work RAM, for the camera
	input  wire   [14:0] ram_addr,
	input  wire   [15:0] ram_wdata,
	output wire          rot_act,
	output wire          rot_hb,
	output wire          rot_vb,
	output wire    [7:0] rot_x,
	output wire    [7:0] rot_y,
	output wire          rot_f1,
	output wire          rot_half_vs,
	output wire          rot_cut_on,
	output wire          rot_late
);

	localparam [9:0] H_VIS = 10'd100, V_VIS = 10'd26;      // first visible pixel and line (CPS1_video_timing)
	localparam OBJ_BASE = 0, SCROLL1_BASE = 1, SCROLL2_BASE = 2, SCROLL3_BASE = 3, OTHER_BASE = 4, PALETTE_BASE = 5,
	           SCROLL1_X = 6, SCROLL1_Y = 7, SCROLL2_X = 8, SCROLL2_Y = 9, SCROLL3_X = 10, SCROLL3_Y = 11,
	           STARS1_X = 12, STARS1_Y = 13, STARS2_X = 14, STARS2_Y = 15,
	           ROWSCROLL_OFFS = 16, VIDEOCONTROL = 17;
	`define CPSA(n) cpsa_regs[16*(n) +: 16]

	// CPS-B registers: their place comes from the board of the game; FF = the board has none
	wire [7:0] c_layer = cfg[8*7 +: 8], c_pal = cfg[8*12 +: 8];
	wire [15:0] layer_control = (c_layer == 8'hFF) ? 16'd0 : cpsb_regs[16*c_layer[5:1] +: 16];
	wire [15:0] palette_control = (c_pal == 8'hFF) ? 16'h003F : cpsb_regs[16*c_pal[5:1] +: 16];
	wire [63:0] masks;
	genvar gm;
	generate
		for (gm = 0; gm < 4; gm = gm + 1) begin : g_mask
			wire [7:0] c_m = cfg[8*(8+gm) +: 8];
			assign masks[16*gm +: 16] = (c_m == 8'hFF) ? 16'd0 : cpsb_regs[16*c_m[5:1] +: 16];
		end
	endgenerate

	// A base register counts in 256 bytes; the address goes back to the boundary of what it points to, and stays inside
	// the 192 KB. Word addresses.
	function [16:0] base16k(input [15:0] a);
		base16k = (a[9:8] == 2'b11) ? 17'h16000 : {a[9:6], 13'd0};
	endfunction
	function [16:0] base2k(input [15:0] a);
		base2k = (a[9:8] == 2'b11) ? 17'h17C00 : {a[9:3], 10'd0};
	endfunction

	// ── lines ────────────────────────────────────────────────────────────────
	reg ce_d;
	always @(posedge clk) ce_d <= ce_pix;
	wire tick  = ce_d && (hpos == 10'd0);                                     // first clock of a line
	wire start = tick && (vpos >= V_VIS - 10'd1) && (vpos < V_VIS + 10'd223) && !rot_act;  // the next line is visible
	wire       flip   = cpsa_regs[16*VIDEOCONTROL + 15];
	wire [9:0] next10 = vpos - V_VIS + 10'd17;                                // the next line, in the raster of the CPS-A
	wire [9:0] line10 = flip ? (10'd255 - next10) : next10;                   // the line of the picture shown there
	wire       wr_half = ~vpos[0], rd_half = vpos[0];

	// pixel of the line buffers shown at hpos (from the end if the screen is flipped)
	wire [8:0] hx = hpos[8:0] - H_VIS[8:0];
	wire [8:0] vx = d_flip ? (9'd383 - hx) : hx;

	// registers that travel with the line: prepared, shown
	reg [15:0] p_lc, d_lc;
	reg [63:0] p_mask, d_mask;
	reg  [3:1] p_en, d_en;
	reg        p_flip, d_flip;
	wire [3:1] en_now = {(|(layer_control[7:0] & cfg[8*15 +: 8])) & cpsa_regs[16*VIDEOCONTROL + 3],
	                     (|(layer_control[7:0] & cfg[8*14 +: 8])) & cpsa_regs[16*VIDEOCONTROL + 2],
	                      |(layer_control[7:0] & cfg[8*13 +: 8])};
	always @(posedge clk) if (tick) begin
		p_lc <= layer_control; p_mask <= masks;  p_en <= en_now; p_flip <= flip;
		d_lc <= p_lc;          d_mask <= p_mask; d_en <= p_en;   d_flip <= p_flip;
	end

	// ── video RAM: one pair of words at a time, to the first who asks in this order ────
	wire [5:0]  v_req;
	wire [16:0] v_addr [0:5];
	wire [2:0]  n_v_req;                  // the scrolls: of the line side, of the column side (with the letters of the cut)
	wire [3:0]  r_v_req;
	wire [50:0] n_v_addr;
	wire [67:0] r_v_addr;
	assign v_req[5]   = rot_act & r_v_req[3];
	assign v_addr[5]  = r_v_addr[67:51];
	assign v_req[2:0] = rot_act ? r_v_req[2:0] : n_v_req;
	assign v_addr[0]  = rot_act ? r_v_addr[16:0]  : n_v_addr[16:0];
	assign v_addr[1]  = rot_act ? r_v_addr[33:17] : n_v_addr[33:17];
	assign v_addr[2]  = rot_act ? r_v_addr[50:34] : n_v_addr[50:34];
	reg         v_run;                // a read is in progress
	reg  [5:0]  v_who, v_valid;
	reg  [31:0] v_data;
	wire [5:0]  v_ack = v_run ? 6'd0 : (v_req & (~v_req + 6'd1));
	always @(posedge clk) begin
		v_valid <= 6'd0;
		if (reset) begin
			v_run  <= 1'b0;
			vm_req <= 1'b0;
		end else if (!v_run) begin
			if (|v_req) begin
				v_run   <= 1'b1;
				v_who   <= v_ack;
				vm_req  <= 1'b1;
				vm_addr <= v_ack[0] ? v_addr[0] : v_ack[1] ? v_addr[1] : v_ack[2] ? v_addr[2] : v_ack[3] ? v_addr[3] : v_ack[4] ? v_addr[4] : v_addr[5];
			end
		end else if (vm_valid) begin
			v_run   <= 1'b0;
			vm_req  <= 1'b0;
			v_valid <= v_who;
			v_data  <= vm_data;
		end
	end

	// ── scrolls ──────────────────────────────────────────────────────────────
	wire        s1_we, s2_we, s3_we;
	wire  [9:0] s1_wa, s2_wa, s3_wa;
	wire [10:0] s1_wd, s2_wd, s3_wd;
	wire  [4:0] busy;
	wire  [9:0] row_index = line10 + cpsa_regs[16*ROWSCROLL_OFFS +: 10];
	wire         has_stars = cfg[8*257];
	wire   [4:0] n_g_req;                 // graphics ports 0..4, the same way
	wire   [5:0] r_g_req;
	wire [119:0] n_g_addr;
	wire [143:0] r_g_addr;
	wire         st_req, ob_req2;         // port 5
	wire  [23:0] st_addr, ob_addr2;
	assign gfx_req[5]        = rot_act ? r_g_req[5]         : has_stars ? st_req  : ob_req2;
	assign gfx_addr[143:120] = rot_act ? r_g_addr[143:120] : has_stars ? st_addr : ob_addr2;
	assign gfx_req[4:0]    = rot_act ? r_g_req[4:0]    : n_g_req;
	assign gfx_addr[119:0] = rot_act ? r_g_addr[119:0] : n_g_addr;

	// the row scroll of the line stays as it is at its start until it is read
	reg         q_row_en;
	reg  [16:0] q_row_addr;
	wire        r_row_en   = tick ? cpsa_regs[16*VIDEOCONTROL] : q_row_en;
	wire [16:0] r_row_addr = tick ? (base2k(`CPSA(OTHER_BASE)) + {7'd0, row_index}) : q_row_addr;
	always @(posedge clk) if (tick) begin q_row_en <= r_row_en; q_row_addr <= r_row_addr; end

	CPS1_scroll #(.KIND(1)) u_scroll1 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(start), .bank(wr_half), .line(line10[8:0]),
		.map_base(base16k(`CPSA(SCROLL1_BASE))), .scroll_x(`CPSA(SCROLL1_X)), .scroll_y(`CPSA(SCROLL1_Y)),
		.row_en(1'b0), .row_addr(17'd0),
		.v_req(n_v_req[0]), .v_addr(n_v_addr[16:0]), .v_ack(v_ack[0]), .v_valid(v_valid[0]), .v_data(v_data),
		.g_req(n_g_req[0]), .g_addr(n_g_addr[23:0]), .g_valid(gfx_valid[0]), .g_data(gfx_data[31:0]),
		.lb_we(s1_we), .lb_addr(s1_wa), .lb_data(s1_wd), .busy(busy[0])
	);
	CPS1_scroll #(.KIND(2)) u_scroll2 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(start), .bank(wr_half), .line(line10[8:0]),
		.map_base(base16k(`CPSA(SCROLL2_BASE))), .scroll_x(`CPSA(SCROLL2_X)), .scroll_y(`CPSA(SCROLL2_Y)),
		.row_en(r_row_en), .row_addr(r_row_addr),
		.v_req(n_v_req[1]), .v_addr(n_v_addr[33:17]), .v_ack(v_ack[1]), .v_valid(v_valid[1]), .v_data(v_data),
		.g_req(n_g_req[1]), .g_addr(n_g_addr[47:24]), .g_valid(gfx_valid[1]), .g_data(gfx_data[63:32]),
		.lb_we(s2_we), .lb_addr(s2_wa), .lb_data(s2_wd), .busy(busy[1])
	);
	CPS1_scroll #(.KIND(3)) u_scroll3 (
		.clk(clk), .reset(reset), .cfg(cfg), .start(start), .bank(wr_half), .line(line10[8:0]),
		.map_base(base16k(`CPSA(SCROLL3_BASE))), .scroll_x(`CPSA(SCROLL3_X)), .scroll_y(`CPSA(SCROLL3_Y)),
		.row_en(1'b0), .row_addr(17'd0),
		.v_req(n_v_req[2]), .v_addr(n_v_addr[50:34]), .v_ack(v_ack[2]), .v_valid(v_valid[2]), .v_data(v_data),
		.g_req(n_g_req[2]), .g_addr(n_g_addr[71:48]), .g_valid(gfx_valid[2]), .g_data(gfx_data[95:64]),
		.lb_we(s3_we), .lb_addr(s3_wa), .lb_data(s3_wd), .busy(busy[2])
	);

	// ── objects ──────────────────────────────────────────────────────────────
	reg vbl_d;
	always @(posedge clk) vbl_d <= vblank;
	wire         ob_we;
	wire   [9:0] ob_wa;
	wire   [8:0] ob_wd;
	wire [383:0] ob_taken;
	wire         cut;
	wire   [8:0] l_n;                     // the list, for the column side
	wire   [7:0] l_idx;
	wire  [15:0] l_x, l_y, l_c, l_a;
	CPS1_objects u_objects (
		.clk(clk), .reset(reset), .cfg(cfg),
		.copy_start(vblank & ~vbl_d), .copy_base(base2k(`CPSA(OBJ_BASE))),
		.v_req(v_req[3]), .v_addr(v_addr[3]), .v_ack(v_ack[3]), .v_valid(v_valid[3]), .v_data(v_data),
		.start(start), .bank(wr_half), .line(line10[8:0]),
		.close(ce_d && (hpos == 10'd496)), .third(~has_stars), .cut(cut),
		.g_req({ob_req2, n_g_req[4:3]}), .g_addr({ob_addr2, n_g_addr[119:72]}), .g_valid({gfx_valid[5] & ~has_stars, gfx_valid[4:3]}), .g_data(gfx_data[191:96]),
		.lb_we(ob_we), .lb_addr(ob_wa), .lb_data(ob_wd), .taken(ob_taken), .busy(busy[3]),
		.ext(rot_act), .ext_idx(l_idx), .n_obj(l_n), .ex(l_x), .ey(l_y), .ec(l_c), .ea(l_a)
	);

	// ── stars ────────────────────────────────────────────────────────────────
	wire        star_v;
	wire [11:0] star;
	wire  [1:0] star_en = {2{cfg[8*257]}} & {|(layer_control[7:0] & cfg[8*17 +: 8]), |(layer_control[7:0] & cfg[8*16 +: 8])};
	CPS1_stars u_stars (
		.clk(clk), .reset(reset), .start(start), .bank(wr_half), .en(star_en), .rom_high(cfg[8*257 + 1]), .line(line10[8:0]),
		.x1(`CPSA(STARS1_X)), .y1(`CPSA(STARS1_Y)), .x2(`CPSA(STARS2_X)), .y2(`CPSA(STARS2_Y)),
		.g_req(st_req), .g_addr(st_addr), .g_valid(gfx_valid[5] & has_stars), .g_data(gfx_data[191:160]),
		.vblank(vblank), .rd_bank(rd_half), .x(vx + 9'd64), .star_v(star_v), .star(star), .busy(busy[4])
	);

	always @(posedge clk) begin
		if (reset)                     overrun <= 1'b0;
		else if ((tick && (|busy)) || cut) overrun <= 1'b1;
	end

	// ── palette copy ─────────────────────────────────────────────────────────
	// A write to the palette base copies the palette from the video RAM: six pages of 512 colours, those whose bit of the
	// palette control is set, one after the other from the base. A page not copied is skipped in the source too, except
	// before the first one copied. Beyond the video RAM the colours are 0.
	reg        pb_wr_d, c_pend, c_run, c_moved;
	reg  [2:0] c_page;
	reg  [8:0] c_off;
	reg  [5:0] c_ctrl;
	reg  [8:0] c_src;             // source page, in 512 words (beyond 0..191 nothing answers)
	wire       pb_wr = cpsa_wr && (cps_wr_reg == PALETTE_BASE);
	assign v_req[4]  = c_run && (c_page < 3'd6) && c_ctrl[c_page];
	assign v_addr[4] = {c_src[7:0], c_off};
	reg [11:0] c_dst;             // of the pair being read
	reg        c_out, c_odd;
	reg [15:0] c_word;            // second word of the pair
	always @(posedge clk) begin
		pb_wr_d <= pb_wr;
		if (v_ack[4]) begin
			c_dst <= {c_page, c_off};
			c_out <= c_src[8] | (c_src[7:6] == 2'b11);
		end
		// the two words of a pair, one after the other
		pal_we <= v_valid[4] | c_odd;
		c_odd  <= v_valid[4];
		if (v_valid[4]) begin
			pal_waddr <= c_dst;
			pal_wdata <= c_out ? 16'd0 : v_data[31:16];
			c_word    <= c_out ? 16'd0 : v_data[15:0];
		end else begin
			pal_waddr[0] <= 1'b1;
			pal_wdata    <= c_word;
		end
		if (reset) begin
			c_pend <= 1'b0; c_run <= 1'b0;
		end else begin
			if (pb_wr_d & ~pb_wr) c_pend <= 1'b1;        // the write is over: the register has its value
			if (!c_run) begin
				if (c_pend && !vram_writing) begin
					c_pend  <= pb_wr_d & ~pb_wr;
					c_run   <= 1'b1;
					c_moved <= 1'b0;
					c_page  <= 3'd0;
					c_off   <= 9'd0;
					c_ctrl  <= palette_control[5:0];
					c_src   <= {1'b0, cpsa_regs[16*PALETTE_BASE + 2 +: 8]};
				end
			end else if (c_page == 3'd6) begin
				c_run <= 1'b0;
			end else if (!c_ctrl[c_page]) begin
				c_page <= c_page + 3'd1;
				if (c_moved) c_src <= c_src + 9'd1;
			end else if (v_ack[4]) begin
				c_off <= c_off + 9'd2;
				if (c_off == 9'd510) begin
					c_page  <= c_page + 3'd1;
					c_src   <= c_src + 9'd1;
					c_moved <= 1'b1;
				end
			end
		end
	end

	// ── line buffers: the read side follows hpos ─────────────────────────────
	wire       h_vis = (hpos >= H_VIS) && (hpos < H_VIS + 10'd384);
	wire [10:0] s1_q, s2_q, s3_q, ob_q;
	CPS1_linebuf u_lb1 (.clk(clk), .we(s1_we), .wa(s1_wa), .wd(s1_wd),         .ra({rd_half, vx}), .rd(s1_q));
	CPS1_linebuf u_lb2 (.clk(clk), .we(s2_we), .wa(s2_wa), .wd(s2_wd),         .ra({rd_half, vx}), .rd(s2_q));
	CPS1_linebuf u_lb3 (.clk(clk), .we(s3_we), .wa(s3_wa), .wd(s3_wd),         .ra({rd_half, vx}), .rd(s3_q));
	CPS1_linebuf u_lbo (.clk(clk), .we(ob_we), .wa(ob_wa), .wd({2'b00, ob_wd}), .ra({rd_half, vx}), .rd(ob_q));
	reg [383:0] ob_shown;      // the pixels of the line shown that an object covers: pixel hpos at [0]
	reg         ob_v;
	wire [383:0] ob_load;      // in the order in which they are shown
	genvar gt;
	generate for (gt = 0; gt < 384; gt = gt + 1) begin : g_taken assign ob_load[gt] = p_flip ? ob_taken[383-gt] : ob_taken[gt]; end endgenerate
	always @(posedge clk) begin
		if (tick)                  ob_shown <= ob_load;
		else if (ce_pix && h_vis)  ob_shown <= {1'b0, ob_shown[383:1]};
		ob_v <= ob_shown[0];
	end

	// ── mixer ────────────────────────────────────────────────────────────────
	// Four layers from the back, two bits each from bit 6 of the layer control: 0 the objects, 1..3 the scrolls. The
	// scroll just below the objects keeps in front of them the pens set in the mask of its tile (one of four).
	reg [11:0] mix, index;
	reg        marked;
	reg  [1:0] lay;
	reg [10:0] lq;
	reg [15:0] lm;
	integer    k;
	always @(*) begin
		mix    = star_v ? star : 12'hBFF;
		marked = 1'b0;
		lay    = 2'd0;
		lq     = 11'd0;
		lm     = 16'd0;
		for (k = 0; k < 4; k = k + 1) begin
			lay = d_lc[6 + 2*k +: 2];
			if (lay == 2'd0) begin
				if (ob_v && !marked) mix = {3'b000, ob_q[8:0]};
				marked = 1'b0;
			end else begin
				lq     = (lay == 2'd1) ? s1_q : (lay == 2'd2) ? s2_q : s3_q;
				marked = 1'b0;
				if (d_en[lay]) begin
					if (lq[3:0] != 4'hF) mix = {1'b0, lay, lq[8:0]};
					lm = d_mask[16*lq[10:9] +: 16];
					if ((k < 3) && (d_lc[8 + 2*k +: 2] == 2'd0)) marked = lm[lq[3:0]];
				end
			end
		end
	end
	always @(posedge clk) index <= mix;
	wire [11:0] r_index;
	assign pal_raddr = rot_act ? r_index : index;

	// ── colour ───────────────────────────────────────────────────────────────
	// A word of the palette: brightness, red, green, blue, 4 bits each: level = c * 17 * (15 + 2 * brightness) / 45
	reg [7:0] level [0:255];
	reg [7:0] lv_r, lv_g, lv_b;
	integer   li;
	initial for (li = 0; li < 256; li = li + 1) level[li] = ((li % 16) * 17 * (15 + 2 * (li / 16))) / 45;
	always @(posedge clk) begin
		lv_r <= level[{pal_rdata[15:12], pal_rdata[11:8]}];
		lv_g <= level[{pal_rdata[15:12], pal_rdata[7:4]}];
		lv_b <= level[{pal_rdata[15:12], pal_rdata[3:0]}];
	end

	// ── CRT Rotate ───────────────────────────────────────────────────────────
	wire  [7:0] rot_r, rot_g, rot_b;
	wire [26:0] pl_col;
	wire  [2:0] pl_on;
	CPS1_rot_cam u_rot_cam (
		.clk(clk), .reset(reset), .cfg(cfg), .ram_we(ram_we), .ram_addr(ram_addr), .ram_wdata(ram_wdata), .scroll2_x(`CPSA(SCROLL2_X)),
		.col(pl_col), .on(pl_on)
	);
	CPS1_rot u_rot (
		.clk(clk), .reset(reset), .cfg(cfg), .rot_req(rot_req), .ccw_req(rot_ccw), .ilace_req(rot_ilace), .rot_act(rot_act),
		.cut_req(rot_cut), .follow_req(rot_follow), .pos_req(rot_pos), .pl_col(pl_col), .pl_on(pl_on),
		.ce_pix(ce_pix), .hpos(hpos), .vpos(vpos), .tick(tick), .flip(flip),
		.map1(base16k(`CPSA(SCROLL1_BASE))), .map2(base16k(`CPSA(SCROLL2_BASE))), .map3(base16k(`CPSA(SCROLL3_BASE))),
		.x1(`CPSA(SCROLL1_X)), .y1(`CPSA(SCROLL1_Y)), .x2(`CPSA(SCROLL2_X)), .y2(`CPSA(SCROLL2_Y)), .x3(`CPSA(SCROLL3_X)), .y3(`CPSA(SCROLL3_Y)),
		.row_en(cpsa_regs[16*VIDEOCONTROL]), .row_base(base2k(`CPSA(OTHER_BASE))), .row_offs(cpsa_regs[16*ROWSCROLL_OFFS +: 10]),
		.layer_control(layer_control), .masks(masks), .en(en_now),
		.n_obj(l_n), .l_idx(l_idx), .l_x(l_x), .l_y(l_y), .l_c(l_c), .l_a(l_a),
		.v_req(r_v_req), .v_addr(r_v_addr), .v_ack({v_ack[5], v_ack[2:0]}), .v_valid({v_valid[5], v_valid[2:0]}), .v_data(v_data),
		.gfx_req(r_g_req), .gfx_addr(r_g_addr), .gfx_data(gfx_data), .gfx_valid(gfx_valid),
		.index(r_index), .level_r(lv_r), .level_g(lv_g), .level_b(lv_b),
		.r(rot_r), .g(rot_g), .b(rot_b), .hb(rot_hb), .vb(rot_vb), .out_x(rot_x), .out_y(rot_y), .f1(rot_f1), .half_vs(rot_half_vs), .cut_on(rot_cut_on), .late(rot_late)
	);
	assign r = rot_act ? rot_r : lv_r;
	assign g = rot_act ? rot_g : lv_g;
	assign b = rot_act ? rot_b : lv_b;
	`undef CPSA

endmodule


/*  A line buffer: two halves of 512 entries, written by a layer and read by the mixer (data one clock later).  */
module CPS1_linebuf
(
	input  wire        clk,
	input  wire        we,
	input  wire  [9:0] wa,
	input  wire [10:0] wd,
	input  wire  [9:0] ra,
	output reg  [10:0] rd
);
	(* ramstyle = "M10K,no_rw_check" *) reg [10:0] mem [0:1023];
	always @(posedge clk) begin
		if (we) mem[wa] <= wd;
		rd <= mem[ra];
	end
endmodule
