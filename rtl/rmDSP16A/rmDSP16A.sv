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

/*  rmDSP16A - the WE DSP16A digital signal processor, as the QSound board uses it (DL-1425).

    The behaviour is the one of MAME's DSP16 core (src/devices/cpu/dsp16, Vas Crabb, BSD-3-Clause), machine cycle for machine
    cycle: the same phases of an instruction (purge, first and second cycle, prefetch), the same instruction cache of the "do"
    loops, the same serial and parallel ports with their strobes and clock dividers, the same order of the side effects inside a
    cycle. It was simulated in lockstep with that core, comparing every register at every machine cycle.

    One machine cycle per `ce` (two clocks of the 60 MHz of the board: 30 million a second). A read of the program space beyond
    the internal ROM goes out on `ext_*` and holds the next cycle (`busy`) until its data comes back; the internal ROM answers
    one clock later.

    What an instruction needs is ready in registers when its first cycle starts: the instruction itself (opr) and the word of
    RAM it may read (block RAM, addressed one clock ahead). Inside a "do" loop both are known ahead from the cache; in the code
    that runs from the ROM a second copy of the ROM is read ahead at the address after the next (pf_*). Where that guess fails (a
    jump, an interrupt, a register loaded with an immediate) the next cycle waits one clock (`ready`), and `ce` has to be held: the
    order and the content of the machine cycles do not change, only the clock they run in.

    The host logic around the chip sees the parallel port at the end of its strobes (pio_rd: the data is taken from pio_din in
    that cycle; pio_wr), and the OCK line when the chip drives it, with the lines it reads at that moment.

    The state is one structure; a machine cycle is a chain of functions from the state to the state, in the order of MAME.

    Savestate (ss_*, only with the chip stopped: no ce and nothing awaited): words of 32 bits, 0x000-0x7FF the RAM (low 16 bits),
    0x800 and up the state structure, then the loads in flight.
*/
module rmDSP16A
(
	input  wire        clk,
	input  wire        reset,
	input  wire        ce,              // asks for a machine cycle: held until `cycle`
	output wire        busy,            // waiting for external memory
	output wire        cycle,           // a machine cycle runs in this clock
	// internal ROM, 4096 words, written from outside (the DL-1425 program, from the MRA)
	input  wire        rom_we,
	input  wire [11:0] rom_waddr,
	input  wire [15:0] rom_wdata,
	// external memory (program space from 0x1000): the address with ext_go, the word with ext_valid
	output reg         ext_go,
	output reg  [15:0] ext_addr,
	input  wire        ext_valid,
	input  wire [15:0] ext_data,
	// interrupt request (level)
	input  wire        int_in,
	// parallel I/O, active mode
	output wire        pio_rd,          // a read strobe ends: pio_din is taken in this cycle
	input  wire [15:0] pio_din,
	output wire        pio_wr,          // a write strobe ends
	output wire [15:0] pio_dout,
	output wire        psel,
	// serial output: the OCK line as the host sees it, up to two changes per cycle (mode change first, then the clock)
	output wire  [1:0] ock_ev,
	output wire  [1:0] ock_lvl,
	output wire  [1:0] ock_do,          // the lines at each change: DO, OSE, PSEL, OLD
	output wire  [1:0] ock_ose,
	output wire  [1:0] ock_psel,
	output wire  [1:0] ock_old,
	// the external read of this cycle (used by CPS1_qsound); dbg_bad is for simulation
	output wire        dbg_bad,         // a reserved instruction or field (MAME stops there)
	output wire        dbg_rd_ext,      // the cycle reads external memory at dbg_rd_addr
	output wire [15:0] dbg_rd_addr,
	// savestate
	input  wire        ss_en,           // the chip is stopped for a savestate (no ce): the RAM is read at ss_addr, one clock later
	input  wire [11:0] ss_addr,
	input  wire [31:0] ss_wdata,
	input  wire        ss_we,
	output wire [31:0] ss_rdata
);

	localparam [1:0] C_NONE = 2'd0, C_LOAD = 2'd1, C_EXEC = 2'd2;
	localparam [1:0] P_PURGE = 2'd0, P_OP1 = 2'd1, P_OP2 = 2'd2, P_PREFETCH = 2'd3;
	localparam [1:0] PRED_NONE = 2'd0, PRED_TRUE = 2'd1, PRED_FALSE = 2'd2;
	localparam [1:0] IACK_NONE = 2'd0, IACK_SET = 2'd1, IACK_CLEAR = 2'd2;
	localparam [4:0] T_ROMDATA = 5'd16, T_NONE = 5'd31;

	typedef struct packed {
		// ── registers ──
		logic [15:0] pc, pt, pr, pi, i;          // i: 12 bits, kept sign extended to 16 as MAME does
		logic [3:0][15:0] r;
		logic [15:0] rb, re, j, k;
		logic [15:0] x;
		logic [31:0] y, p;
		logic [1:0][35:0] a;                     // 36 bits; MAME keeps them sign extended
		logic [2:0][7:0] c;
		logic [6:0]  auc;
		logic [15:0] psw, temp;
		logic [15:0][15:0] cache;
		logic [1:0]  cmode, phase;
		logic [4:0]  ien0, ien1;
		logic [1:0]  pred, iack;
		logic [3:0]  cptr, climit;
		logic [7:0]  citer;
		logic [15:0] rom_data, cpcbase, stpc;
		logic        iack_out, do_out, ose_out, psel, pids_out, pods_out;
		logic [9:0]  sioc;
		logic [15:0] obuf, osr, ofsr;
		logic        sclk, sld;
		logic [2:0]  sclk_div, sclk_res, sld_div;
		logic [1:0]  sio_flags;
		logic [15:0] pioc, pdx_in, pdx_out;
		logic [2:0]  pids_cnt, pods_cnt;
		// ── what the cycle does besides the registers (cleared at its start) ──
		logic        we;                         // RAM write
		logic [10:0] waddr;
		logic [15:0] wdata;
		logic        rd_en;                      // program space read
		logic [15:0] rd_addr;
		logic [4:0]  rd_dst;                     // 0-15 cache, 16 rom_data, 31 none
		logic        pio_rd, pio_wr;
		logic [1:0]  ock_ev, ock_lvl, ock_do, ock_ose, ock_psel, ock_old;
		logic        bad;
		logic [15:0] rv;                         // the value of get_r
		logic [35:0] res;                        // the value of dau_f1
		logic        hd;                         // op1_common / op2_common took the instruction
	} st_t;

	// ── helpers (src/devices/cpu/dsp16/dsp16core.h, .ipp) ───────────────────
	function automatic logic [39:0] sx36(input logic [35:0] v); return {{4{v[35]}}, v}; endfunction
	function automatic logic [39:0] sx32(input logic [31:0] v); return {{8{v[31]}}, v}; endfunction
	function automatic logic [35:0] sx32_36(input logic [31:0] v); return {{4{v[31]}}, v}; endfunction
	function automatic logic [15:0] sx12(input logic [15:0] v); return {{4{v[11]}}, v[11:0]}; endfunction
	function automatic logic [15:0] rev16(input logic [15:0] v);
		for (int b = 0; b < 16; b++) rev16[b] = v[15 - b];
	endfunction
	function automatic logic [15:0] pt_next(input logic [15:0] pt, input logic [15:0] i, input logic xb);
		return {pt[15:12], pt[11:0] + (xb ? i[11:0] : 12'd1)};
	endfunction

	function automatic logic [39:0] p_aligned(input st_t s);
		case (s.auc[1:0])
			2'd0:    p_aligned = sx32(s.p);
			2'd1:    p_aligned = $signed(sx32(s.p)) >>> 2;
			default: p_aligned = sx32(s.p) << 2;           // 3 is reserved (MAME stops): treated as 2
		endcase
	endfunction

	// the flags of a result (bits 15..12 of PSW), the value kept on 36 bits
	function automatic st_t set_flags(input st_t s0, input logic [39:0] d);
		st_t s = s0;
		s.psw[15] = d[35];
		s.psw[14] = (d[35:0] == 36'd0);
		s.psw[13] = (d[39:36] != {4{d[35]}});
		s.psw[12] = (d[35:32] != {4{d[31]}});
		return s;
	endfunction

	// the accumulator, saturated to 32 bits unless AUC says not to
	function automatic logic [35:0] sat(input st_t s, input logic n);
		logic [35:0] v; v = s.a[n];
		if (s.auc[2 + n])                                   sat = v;
		else if (!v[35] && (v[34:31] != 4'd0))              sat = 36'h0_7FFF_FFFF;
		else if (v[35] && (v[34:31] != 4'hF))               sat = 36'hF_8000_0000;
		else                                                sat = v;
	endfunction
	function automatic logic [15:0] sat_hi(input st_t s, input logic n); logic [35:0] v; v = sat(s, n); return v[31:16]; endfunction
	function automatic logic [15:0] sat_lo(input st_t s, input logic n); logic [35:0] v; v = sat(s, n); return v[15:0]; endfunction

	function automatic logic [15:0] psw_now(input st_t s);
		return (s.psw & 16'hFE10) | {7'd0, s.a[1][35:32], 1'b0, s.a[0][35:32]};
	endfunction

	// F1: the new aD in s.res, the flags and p in s
	function automatic st_t dau_f1(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [39:0] sv, d;
		logic [31:0] prod;
		logic        keep;
		sv = sx36(s.a[op[9]]);
		prod = $signed(s.x) * $signed(s.y[31:16]);
		keep = 1'b0; d = 40'd0;
		case (op[8:5])
			4'h0: begin d = p_aligned(s); s.p = prod; end
			4'h1: begin d = sv + p_aligned(s); s.p = prod; end
			4'h2: begin s.p = prod; keep = 1'b1; end
			4'h3: begin d = sv - p_aligned(s); s.p = prod; end
			4'h4: d = p_aligned(s);
			4'h5: d = sv + p_aligned(s);
			4'h6: keep = 1'b1;
			4'h7: d = sv - p_aligned(s);
			4'h8: d = sv | sx32(s.y);
			4'h9: d = sv ^ sx32(s.y);
			4'hA: begin s = set_flags(s, sv & sx32(s.y)); keep = 1'b1; end
			4'hB: begin s = set_flags(s, sv - sx32(s.y)); keep = 1'b1; end
			4'hC: d = sx32(s.y);
			4'hD: d = sv + sx32(s.y);
			4'hE: d = sv & sx32(s.y);
			default: d = sv - sx32(s.y);
		endcase
		if (s.auc[1:0] == 2'd3) s.bad = 1'b1;
		if (keep) s.res = s.a[op[10]];
		else begin s = set_flags(s, d); s.res = d[35:0]; end
		return s;
	endfunction

	// F2: writes aD and the flags
	function automatic st_t dau_f2(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [39:0] sv, d;
		logic [31:0] lo;
		sv = sx36(s.a[op[9]]); lo = s.a[op[9]][31:0];
		case (op[8:5])
			4'h0: d = $signed(sv) >>> 1;
			4'h1: d = sx32({lo[30:0], 1'b0});
			4'h2: d = $signed(sv) >>> 4;
			4'h3: d = sx32({lo[27:0], 4'd0});
			4'h4: d = $signed(sv) >>> 8;
			4'h5: d = sx32({lo[23:0], 8'd0});
			4'h6: d = $signed(sv) >>> 16;
			4'h7: d = sx32({lo[15:0], 16'd0});
			4'h8: begin d = p_aligned(s); if (s.auc[1:0] == 2'd3) s.bad = 1'b1; end
			4'h9: begin
				d = sx32({lo[31:16], 16'd0}) + 40'h00_0001_0000;
				if (s.auc[4 + op[9]]) d[15:0] = d[15:0] | s.a[op[10]][15:0];
			end
			4'hA: begin d = 40'd0; s.bad = 1'b1; end
			4'hB: d = (sv + (sv[39] ? 40'h00_0000_7FFF : 40'h00_0000_8000)) & 40'hFF_FFFF_0000;
			4'hC: d = sx32(s.y);
			4'hD: d = sv + 40'd1;
			4'hE: d = sv;
			default: d = 40'd0 - sv;
		endcase
		s = set_flags(s, d);
		s.a[op[10]] = d[35:0];
		return s;
	endfunction

	function automatic st_t set_atx(input st_t s0, input logic [15:0] op, input logic [15:0] v);
		st_t s = s0;
		logic t; t = ~op[10];
		if (op[4]) s.a[t] = sx32_36({v, s.psw[4 + t] ? s.a[t][15:0] : 16'd0});
		else       s.a[t][15:0] = v;
		return s;
	endfunction

	function automatic st_t set_at(input st_t s0, input logic [15:0] op, input logic [15:0] v);
		st_t s = s0;
		logic t; t = ~op[10];
		s.a[t] = sx32_36({v, s.psw[4 + t] ? s.a[t][15:0] : 16'd0});
		return s;
	endfunction

	function automatic st_t set_y_op(input st_t s0, input logic [15:0] op, input logic [15:0] v);
		st_t s = s0;
		if (op[4]) s.y = {v, s.auc[6] ? s.y[15:0] : 16'd0};
		else       s.y[15:0] = v;
		return s;
	endfunction

	function automatic logic [15:0] get_y_op(input st_t s, input logic [15:0] op);
		return op[4] ? s.y[31:16] : s.y[15:0];
	endfunction

	// YAAU: post-modification after a read or a write, and after a write of the Z instructions
	function automatic st_t postmod(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [15:0] r; r = s.r[op[3:2]];
		case (op[1:0])
			2'd0: ;
			2'd1: r = ((s.re != 16'd0) && (s.re == r)) ? s.rb : (r + 16'd1);
			2'd2: r = r - 16'd1;
			2'd3: r = r + s.j;
		endcase
		s.r[op[3:2]] = r;
		return s;
	endfunction

	function automatic st_t postmod_z(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [15:0] r; r = s.r[op[3:2]];
		case (op[1:0])
			2'd0: r = ((s.re != 16'd0) && (s.re == r)) ? s.rb : (r + 16'd1);
			2'd1: ;
			2'd2: r = r + 16'd2;
			2'd3: r = r + s.k;
		endcase
		s.r[op[3:2]] = r;
		return s;
	endfunction

	function automatic st_t ram_write(input st_t s0, input logic [15:0] op, input logic [15:0] v);
		st_t s = s0;
		s.we = 1'b1; s.waddr = s.r[op[3:2]][10:0]; s.wdata = v;
		return postmod(s, op);
	endfunction

	function automatic st_t ram_write_z(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		s.we = 1'b1; s.waddr = s.r[op[3:2]][10:0]; s.wdata = s.temp;
		return postmod_z(s, op);
	endfunction

	function automatic st_t prd(input st_t s0, input logic [15:0] a, input logic [4:0] dst);
		st_t s = s0;
		s.rd_en = 1'b1; s.rd_addr = a; s.rd_dst = dst;
		return s;
	endfunction

	function automatic logic interruptible(input logic [15:0] op);
		case (op[15:11])
			5'h00, 5'h01, 5'h0E, 5'h10, 5'h11, 5'h18, 5'h1A, 5'h1E: interruptible = 1'b0;
			default: interruptible = 1'b1;
		endcase
	endfunction

	function automatic logic con_val(input st_t s, input logic [15:0] op);
		logic r;
		case (op[4:1])
			4'h0: r = s.psw[15];
			4'h1: r = s.psw[14];
			4'h2: r = s.psw[13];
			4'h3: r = s.psw[12];
			4'h5: r = ~s.c[0][7];
			4'h6: r = ~s.c[1][7];
			4'h7: r = 1'b1;
			4'h8: r = ~s.psw[15] & ~s.psw[14];
			default: r = 1'b0;
		endcase
		return op[0] ? ~r : r;
	endfunction

	function automatic logic con_bad(input logic [15:0] op);
		return (op[4:1] == 4'h4) || (op[4:1] > 4'h8);          // heads/tails, reserved: MAME stops
	endfunction

	function automatic st_t con_inc(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		if (op[4:1] == 4'h5) s.c[0] = s.c[0] + 8'd1;
		if (op[4:1] == 4'h6) s.c[1] = s.c[1] + 8'd1;
		return s;
	endfunction

	function automatic st_t set_pc_offset(input st_t s0, input logic [15:0] off);
		st_t s = s0;
		s.pc = {s.pc[15:12], off[11:0]};
		if (s.iack_out) s.pi = s.pc;
		return s;
	endfunction

	function automatic st_t pdx_read(input st_t s0, input logic sel);
		st_t s = s0;
		s.pioc[2] = 1'b0;
		s.psel = sel;
		if (s.pioc[11]) begin                              // active
			if (s.pids_cnt == 3'd0) s.pids_out = 1'b0;
			s.pids_cnt = {1'b0, s.pioc[14:13]} + 3'd2;      // strobe + 1, decremented this cycle
		end
		return s;
	endfunction

	function automatic st_t pdx_write(input st_t s0, input logic sel, input logic [15:0] v);
		st_t s = s0;
		s.pioc[1] = 1'b0;
		s.pdx_out = v;
		s.psel = sel;
		if (s.pioc[12]) begin
			if (s.pods_cnt == 3'd0) s.pods_out = 1'b0;
			s.pods_cnt = {1'b0, s.pioc[14:13]} + 3'd2;
		end
		return s;
	endfunction

	// the R registers: the value in s.rv
	function automatic st_t get_r(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [5:0] r; r = op[9:4];
		case (r)
			6'h00, 6'h01, 6'h02, 6'h03: s.rv = s.r[r[1:0]];
			6'h04: s.rv = s.j;
			6'h05: s.rv = s.k;
			6'h06: s.rv = s.rb;
			6'h07: s.rv = s.re;
			6'h08: s.rv = s.pt;
			6'h09: s.rv = s.pr;
			6'h0A: s.rv = s.pi;
			6'h0B: s.rv = s.i;
			6'h10: s.rv = s.x;
			6'h11: s.rv = s.y[31:16];
			6'h12: s.rv = s.y[15:0];
			6'h13: s.rv = {9'd0, s.auc};
			6'h14: begin s.psw = psw_now(s); s.rv = s.psw; end
			6'h15: s.rv = {{8{s.c[0][7]}}, s.c[0]};
			6'h16: s.rv = {{8{s.c[1][7]}}, s.c[1]};
			6'h17: s.rv = {{8{s.c[2][7]}}, s.c[2]};
			6'h18: s.rv = {6'd0, s.sioc};
			6'h19, 6'h1A, 6'h1B: s.rv = 16'd0;              // srta, sdx, tdms: not implemented in MAME
			6'h1C: s.rv = s.pioc;
			6'h1D, 6'h1E: begin s.rv = s.pdx_in; s = pdx_read(s, r[1]); end
			default: begin s.rv = 16'd0; s.bad = 1'b1; end
		endcase
		return s;
	endfunction

	function automatic st_t set_r(input st_t s0, input logic [15:0] op, input logic [15:0] v);
		st_t s = s0;
		logic [5:0] r; logic och;
		r = op[9:4];
		case (r)
			6'h00, 6'h01, 6'h02, 6'h03: s.r[r[1:0]] = v;
			6'h04: s.j = v;
			6'h05: s.k = v;
			6'h06: s.rb = v;
			6'h07: s.re = v;
			6'h08: s.pt = v;
			6'h09: s.pr = v;
			6'h0A: if (!s.iack_out) s.pi = v;
			6'h0B: s.i = sx12(v);
			6'h10: s.x = v;
			6'h11: s.y = {v, s.auc[6] ? s.y[15:0] : 16'd0};
			6'h12: s.y[15:0] = v;
			6'h13: s.auc = v[6:0];
			6'h14: begin s.psw = v; s.a[0][35:32] = v[3:0]; s.a[1][35:32] = v[8:5]; end
			6'h15: s.c[0] = v[7:0];
			6'h16: s.c[1] = v[7:0];
			6'h17: s.c[2] = v[7:0];
			6'h18: begin                                    // SIOC
				och = v[3] ^ s.sioc[3];
				s.sioc = v[9:0];
				case (v[8:7])
					2'd0: s.sclk_res = 3'd0;                // CKI/4
					2'd1: s.sclk_res = 3'd2;                // CKI/12
					2'd2: s.sclk_res = 3'd3;                // CKI/16
					2'd3: s.sclk_res = 3'd4;                // CKI/20
				endcase
				if (!s.sclk && och) begin                   // the host sees OCK follow the new mode
					s.ock_ev[0] = 1'b1; s.ock_lvl[0] = ~v[3];
					s.ock_do[0] = s.do_out; s.ock_ose[0] = s.ose_out; s.ock_psel[0] = s.psel;
					s.ock_old[0] = v[5] ? s.sld : 1'b1;
				end
			end
			6'h19, 6'h1B: ;                                 // srta, tdms: not implemented in MAME
			6'h1A: begin s.obuf = v; s.pioc[3] = 1'b0; end  // SDX
			6'h1C: begin                                    // PIOC
				s.pioc = (s.pioc & 16'h801F) | (v & 16'h7FE0);
				s.ien1 = v[9:5];
				if (!s.pioc[11]) begin s.pids_cnt = 3'd0; s.pids_out = 1'b1; end
				if (!s.pioc[12]) begin s.pods_cnt = 3'd0; s.pods_out = 1'b1; end
			end
			6'h1D, 6'h1E: s = pdx_write(s, r[1], v);
			default: s.bad = 1'b1;
		endcase
		return s;
	endfunction

	function automatic st_t short_imm(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		logic [15:0] m; m = {7'd0, op[8:0]};               // 16-bit YAAU: the 9 bits are not sign extended
		case (op[11:9])
			3'd0: s.j = m;
			3'd1: s.k = m;
			3'd2: s.rb = m;
			3'd3: s.re = m;
			default: s.r[op[10:9]] = m;
		endcase
		return s;
	endfunction

	// the first cycle of an instruction that runs in the same way from ROM and from the cache: F1 with RAM, moves
	function automatic st_t op1_common(input st_t s0, input logic [15:0] op, input logic [15:0] ram_q);
		st_t s = s0;
		s.hd = 1'b1;
		case (op[15:11])
			5'h02, 5'h03: s = short_imm(s, op);
			5'h05: begin
				s = dau_f1(s, op);
				s.temp = op[4] ? sat_hi(s, ~op[10]) : sat_lo(s, ~op[10]);
				s.a[op[10]] = s.res;
				s = set_atx(s, op, ram_q); s = postmod(s, op);
				s.phase = P_OP2;
			end
			5'h06: begin s = dau_f1(s, op); s.a[op[10]] = s.res; s = postmod(s, op); end
			5'h07: begin s = dau_f1(s, op); s.a[op[10]] = s.res; s = set_atx(s, op, ram_q); s = postmod(s, op); end
			5'h08: begin s = get_r(s, op); s = set_at(s, op, s.rv); s.phase = P_OP2; end
			5'h09, 5'h0B: begin s = set_r(s, op, sat_hi(s, op[12])); s.phase = P_OP2; end
			5'h0D: begin s = get_r(s, op); s.temp = s.rv; s = set_r(s, op, ram_q); s = postmod(s, op); s.phase = P_OP2; end
			5'h0F: begin s = set_r(s, op, ram_q); s = postmod(s, op); s.phase = P_OP2; end
			5'h12: begin
				if (con_bad(op)) s.bad = 1'b1;
				if (con_val(s, op)) begin s.c[1] = s.c[1] + 8'd1; s = dau_f2(s, op); s.c[2] = s.c[1]; end
				else s.c[1] = s.c[1] + 8'd1;
			end
			5'h13: begin
				if (con_bad(op)) s.bad = 1'b1;
				if (con_val(s, op)) begin s = con_inc(s, op); s = dau_f2(s, op); end
				else s = con_inc(s, op);
			end
			5'h14: begin s = dau_f1(s, op); s.a[op[10]] = s.res; s.phase = P_OP2; end
			5'h15: begin
				s = dau_f1(s, op); s.a[op[10]] = s.res;
				s.temp = get_y_op(s, op); s = set_y_op(s, op, ram_q); s = postmod(s, op);
				s.phase = P_OP2;
			end
			5'h16: begin s = dau_f1(s, op); s.a[op[10]] = s.res; s.x = ram_q; s = postmod(s, op); end
			5'h17: begin s = dau_f1(s, op); s.a[op[10]] = s.res; s = set_y_op(s, op, ram_q); s = postmod(s, op); end
			default: s.hd = 1'b0;
		endcase
		return s;
	endfunction

	// the second cycle, the same from ROM and from the cache
	function automatic st_t op2_common(input st_t s0, input logic [15:0] op);
		st_t s = s0;
		s.hd = 1'b1;
		case (op[15:11])
			5'h04, 5'h1C: begin
				s = ram_write(s, op, op[4] ? sat_hi(s, ~op[14]) : sat_lo(s, ~op[14]));
				s = dau_f1(s, op); s.a[op[10]] = s.res;
			end
			5'h05, 5'h0D, 5'h15: s = ram_write_z(s, op);
			5'h08, 5'h09, 5'h0B, 5'h0F: ;
			5'h0C: begin s = get_r(s, op); s = ram_write(s, op, s.rv); end
			5'h14: s = ram_write(s, op, get_y_op(s, op));
			5'h19, 5'h1B, 5'h1F: begin s.pt = pt_next(s.pt, s.i, op[4]); s.x = s.rom_data; end
			5'h1D: begin s.pt = pt_next(s.pt, s.i, op[4]); s.x = s.rom_data; s = ram_write_z(s, op); end
			default: s.hd = 1'b0;
		endcase
		return s;
	endfunction

	function automatic logic xpt_op(input logic [15:0] op);       // instructions that read *pt++ in the cycle after
		return (op[15:11] == 5'h19) || (op[15:11] == 5'h1B) || (op[15:11] == 5'h1F);
	endfunction

	// ── execute from ROM (MAME execute_some_rom) ──
	function automatic st_t rom_step(input st_t s0, input logic [15:0] op, input logic [15:0] ram_q, input logic irq);
		st_t s = s0;
		logic [15:0] faddr;
		logic [4:0]  ftgt, cnext;
		logic        caching, lastload, taken, b;
		logic [1:0]  pred_new;
		caching  = (s.cmode == C_LOAD);
		lastload = caching && (s.cptr == s.climit);
		cnext    = {1'b0, s.cptr + (caching ? 4'd1 : 4'd0)};
		ftgt     = cnext;
		faddr    = 16'd0; pred_new = PRED_NONE;
		case (s.phase)
			P_PURGE: begin
				faddr = s.pc;
				s.phase = P_OP1;
			end
			P_OP1: begin
				case (s.iack)
					IACK_SET:   if (s.iack_out) s.iack_out = 1'b0;
					IACK_CLEAR: if (!s.iack_out) begin s.iack_out = 1'b1; s.pioc[0] = 1'b0; end
					default: ;
				endcase
				s.iack = IACK_NONE;
				taken = s.iack_out && !caching && (((s.pioc[4:1] & s.ien0[4:1]) != 4'd0) || (s.ien0[0] && irq)) && interruptible(op);
				if (taken) begin
					if (s.pioc[5] && irq) s.pioc[0] = 1'b1;
					s.iack = IACK_SET;
					faddr = {s.pc[15:12], s.pc[11:0] + 12'd1};
					s.ien0 = s.ien1;
					s.pc = 16'h0001;
					s.phase = P_PURGE;
				end else begin
					s = set_pc_offset(s, s.pc + 16'd1);
					faddr = s.pc;
					s.ien0 = s.ien1;
					s = op1_common(s, op, ram_q);
					if (s.hd) begin
						// RAM and moves: the next word is fetched unless the instruction takes two cycles
						if (s.phase == P_OP2) ftgt = T_NONE;
					end else case (op[15:11])
						5'h00, 5'h01, 5'h10, 5'h11: begin               // goto / call JA
							b = (s.pred != PRED_FALSE); s.pred = PRED_NONE;
							if (b) begin
								if (op[15]) s.pr = s.pc;
								s = set_pc_offset(s, {4'd0, op[11:0]});
							end
							s.phase = P_PURGE;
						end
						5'h04, 5'h1C: begin ftgt = T_NONE; s.phase = P_OP2; end
						5'h0A: begin s.phase = P_OP2; ftgt = T_ROMDATA; end
						5'h0C: begin ftgt = T_NONE; s.phase = P_OP2; end
						5'h0E: begin                                    // do K
							if (op[10:7] != 4'd0) begin
								s.cptr = 4'd1; ftgt = 5'd1;
								s.cmode = C_LOAD; s.climit = op[10:7]; s.cpcbase = s.stpc;
							end else begin
								ftgt = T_NONE; s.cmode = C_EXEC; s.phase = P_PREFETCH; s.cptr = 4'd1;
							end
							s.citer = {1'b0, op[6:0]};
							if (op[6:1] == 6'd0) s.bad = 1'b1;
						end
						5'h18: begin                                    // goto B
							case (op[10:8])
								3'd0: begin b = (s.pred != PRED_FALSE); s.pred = PRED_NONE; if (b) s.pc = s.pr; end
								3'd1: begin s.iack = IACK_CLEAR; s.pc = s.pi; end
								3'd2: begin b = (s.pred != PRED_FALSE); s.pred = PRED_NONE; if (b) s.pc = s.pt; end
								3'd3: begin b = (s.pred != PRED_FALSE); s.pred = PRED_NONE; if (b) begin s.pr = s.pc; s.pc = s.pt; end end
								default: s.bad = 1'b1;
							endcase
							if (s.iack_out) s.pi = s.pc;
							s.phase = P_PURGE;
						end
						5'h19, 5'h1B: begin                             // F1 ; y = aN ; x = *pt++[i]
							s = dau_f1(s, op);
							s.y = s.a[op[12]][31:0];
							s.a[op[10]] = s.res;
							ftgt = T_NONE;
							s = prd(s, s.pt, T_ROMDATA);
							s.phase = P_OP2;
						end
						5'h1A: begin                                    // if CON # icall
							if (con_bad(op)) s.bad = 1'b1;
							pred_new = con_val(s, op) ? PRED_TRUE : PRED_FALSE;
							s = con_inc(s, op);
							if (op[10]) begin ftgt = T_NONE; s.phase = P_OP2; end
						end
						5'h1D: begin                                    // F1 ; Z : y ; x = *pt++[i]
							s = dau_f1(s, op); s.a[op[10]] = s.res;
							s.temp = s.y[31:16];
							s.y = {ram_q, s.auc[6] ? s.y[15:0] : 16'd0}; s = postmod(s, op);
							ftgt = T_NONE;
							s = prd(s, s.pt, T_ROMDATA);
							s.phase = P_OP2;
						end
						5'h1F: begin                                    // F1 ; y = Y ; x = *pt++[i]
							s = dau_f1(s, op); s.a[op[10]] = s.res;
							s.y = {ram_q, s.auc[6] ? s.y[15:0] : 16'd0}; s = postmod(s, op);
							ftgt = T_NONE;
							s = prd(s, s.pt, T_ROMDATA);
							s.phase = P_OP2;
						end
						default: s.bad = 1'b1;                          // 0x1E is reserved
					endcase
					if (caching && (s.phase == P_OP1)) begin
						if (lastload) begin
							ftgt = T_NONE; s.cmode = C_EXEC; s.phase = P_PREFETCH; s.cptr = 4'd1; s.citer = s.citer - 8'd1;
						end else s.cptr = cnext[3:0];
					end
				end
			end
			P_OP2: begin
				s.phase = P_OP1;
				s = op2_common(s, op);
				if (!s.hd) case (op[15:11])
					5'h0A: begin s = set_pc_offset(s, s.pc + 16'd1); s = set_r(s, op, s.rom_data); end
					5'h1A: begin
						b = (s.pred != PRED_FALSE); s.pred = PRED_NONE;
						if (b) begin s.iack = IACK_SET; s.pc = 16'h0002; end
						s.phase = P_PURGE;
					end
					default: s.bad = 1'b1;
				endcase
				if (lastload) begin
					ftgt = T_NONE; s.cmode = C_EXEC; s.cptr = 4'd1; s.citer = s.citer - 8'd1;
					if (xpt_op(s.cache[1])) s = prd(s, s.pt, T_ROMDATA);   // overlap_rom_data_read
				end else begin
					faddr = s.pc;
					if (caching) s.cptr = cnext[3:0];
				end
			end
			default: s.bad = 1'b1;
		endcase
		if (s.pred != PRED_NONE) s.bad = 1'b1;
		s.pred = pred_new;
		if (ftgt != T_NONE) s = prd(s, faddr, ftgt);
		if (s.phase == P_OP1)
			s.stpc = (s.cmode != C_EXEC) ? s.pc : {s.cpcbase[15:12], s.cpcbase[11:0] + {8'd0, s.cptr}};
		return s;
	endfunction

	// ── execute from the cache (MAME execute_some_cache) ──
	function automatic st_t cache_step(input st_t s0, input logic [15:0] op, input logic [15:0] ram_q);
		st_t s = s0;
		logic        at_limit, lastins;
		at_limit = (s.cptr == s.climit);
		lastins  = at_limit && (s.citer == 8'd1);
		case (s.phase)
			P_OP1: begin
				s.ien0 = s.ien1;
				s = op1_common(s, op, ram_q);
				if (!s.hd) case (op[15:11])
					5'h04, 5'h1C, 5'h0C: s.phase = P_OP2;
					5'h19, 5'h1B: begin
						s = dau_f1(s, op);
						s.y = s.a[op[12]][31:0];
						s.a[op[10]] = s.res;
						if (lastins) begin s = prd(s, s.pt, T_ROMDATA); s.phase = P_OP2; end
						else begin s.pt = pt_next(s.pt, s.i, op[4]); s.x = s.rom_data; end
					end
					5'h1D: begin
						s = dau_f1(s, op); s.a[op[10]] = s.res;
						s.temp = s.y[31:16];
						s.y = {ram_q, s.auc[6] ? s.y[15:0] : 16'd0}; s = postmod(s, op);
						s = prd(s, s.pt, T_ROMDATA);
						s.phase = P_OP2;
					end
					5'h1F: begin
						s = dau_f1(s, op); s.a[op[10]] = s.res;
						s.y = {ram_q, s.auc[6] ? s.y[15:0] : 16'd0}; s = postmod(s, op);
						if (lastins) begin s = prd(s, s.pt, T_ROMDATA); s.phase = P_OP2; end
						else begin s.pt = pt_next(s.pt, s.i, op[4]); s.x = s.rom_data; end
					end
					default: s.bad = 1'b1;
				endcase
			end
			P_OP2: begin
				s.phase = P_OP1;
				s = op2_common(s, op);
				if (!s.hd) s.bad = 1'b1;
			end
			P_PREFETCH: ;
			default: s.bad = 1'b1;
		endcase
		if (s.phase == P_PREFETCH) begin
			s.phase = P_OP1;
			if (xpt_op(s.cache[s.cptr])) s = prd(s, s.pt, T_ROMDATA);
			s.stpc = {s.cpcbase[15:12], s.cpcbase[11:0] + {8'd0, s.cptr}};
		end else if (s.phase == P_OP1) begin
			if (lastins) begin
				s.cmode = C_NONE; s.cptr = 4'd0;
				s = prd(s, s.pc, 5'd0);
				s.stpc = s.pc;
			end else begin
				if (at_limit) begin s.cptr = 4'd1; s.citer = s.citer - 8'd1; end
				else s.cptr = s.cptr + 4'd1;
				if (xpt_op(s.cache[s.cptr])) s = prd(s, s.pt, T_ROMDATA);
				s.stpc = {s.cpcbase[15:12], s.cpcbase[11:0] + {8'd0, s.cptr}};
			end
		end
		return s;
	endfunction

	// ── serial I/O (MAME sio_step) ──
	function automatic st_t sio_step(input st_t s0);
		st_t s = s0;
		logic act;
		if (s.sclk_div != 3'd0) s.sclk_div = s.sclk_div - 3'd1;
		else begin
			act = ~s.sclk;
			s.sclk = act;
			if (s.sioc[2] && act) begin                    // ICK active edge
				s.sio_flags[0] = s.sioc[4] ? ~s.sld : 1'b0;
				if (!s.sioc[9]) begin
					if (s.sld_div != 3'd0) s.sld_div = s.sld_div - 3'd1;
					else begin s.sld = ~s.sld; s.sld_div = 3'd7; end
				end
			end
			if (s.sioc[3]) begin
				s.ock_ev[1] = 1'b1; s.ock_lvl[1] = s.sclk;
				s.ock_do[1] = s.do_out; s.ock_ose[1] = s.ose_out; s.ock_psel[1] = s.psel; s.ock_old[1] = s.sioc[5] ? s.sld : 1'b1;
				if (act) begin                              // OCK active edge
					if (s.sioc[5] ? ~s.sld : 1'b0) begin
						if (!s.sio_flags[1] && (s.ofsr == 16'd0) && !s.pioc[3]) begin
							s.osr  = s.sioc[6] ? rev16(s.obuf) : s.obuf;
							s.ofsr = 16'hFFFF;
							if (s.sioc[1]) begin s.osr = s.osr | 16'hFF00; s.ofsr = 16'h00FF; end
							s.pioc[3] = 1'b1;
						end
						s.sio_flags[1] = 1'b1;
					end else s.sio_flags[1] = 1'b0;
					s.do_out  = s.osr[0];
					s.ose_out = ~s.ofsr[0];
					s.osr  = {1'b1, s.osr[15:1]};
					s.ofsr = {1'b0, s.ofsr[15:1]};
					if (s.sioc[9]) begin
						if (s.sld_div != 3'd0) s.sld_div = s.sld_div - 3'd1;
						else begin s.sld = ~s.sld; s.sld_div = 3'd7; end
					end
				end
			end
			s.sclk_div = s.sclk_res;
		end
		return s;
	endfunction

	// ── parallel I/O (MAME pio_step) ──
	function automatic st_t pio_step(input st_t s0, input logic [15:0] din);
		st_t s = s0;
		if (s.pids_cnt != 3'd0) begin
			s.pids_cnt = s.pids_cnt - 3'd1;
			if (s.pids_cnt == 3'd0) begin s.pdx_in = din; s.pio_rd = 1'b1; s.pids_out = 1'b1; end
		end
		if (s.pods_cnt != 3'd0) begin
			s.pods_cnt = s.pods_cnt - 3'd1;
			if (s.pods_cnt == 3'd0) begin s.pio_wr = 1'b1; s.pods_out = 1'b1; end
		end
		return s;
	endfunction

	// ── the registers, the loads in flight, the memories ─────────────────────
	st_t S, B /*verilator public*/, N;   // registers; with the word in flight; after the cycle

	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] rom [0:4095];
	reg  [15:0] rom_q;
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] rom2 [0:4095];         // the copy read ahead
	reg  [15:0] pf_q;
	reg  [11:0] pf_a;                                                      // the address of pf_q
	(* ramstyle = "M10K,no_rw_check" *) reg [15:0] ram [0:2047];
	reg  [15:0] ram_rd;

	reg        ld_int, ext_pend;    // a word of the internal ROM arrives in this clock; an external one is awaited
	reg  [4:0] ld_dst;
	wire       ext_here = ext_pend & ext_valid;
	assign busy  = ext_pend & ~ext_valid;
	wire   n_ext;
	reg    ready;                   // opr and ram_q are the ones of the next cycle
	assign cycle = ce & ~busy & ready;

	// the state with the word that arrives in this clock in its place
	always_comb begin
		B = S;
		if (ld_int || ext_here) begin
			if (ld_dst == T_ROMDATA) B.rom_data = ld_int ? rom_q : ext_data;
			else if (ld_dst != T_NONE) B.cache[ld_dst[3:0]] = ld_int ? rom_q : ext_data;
		end
	end

	// ── the instruction and its RAM word, one clock ahead ──
	reg  [15:0] opr;                // the instruction at cache[cptr]
	reg         fwd;                // the cycle before wrote the very word read ahead
	reg  [15:0] fwd_d;
	wire [15:0] ram_q = fwd ? fwd_d : ram_rd;

	wire        in_exec  = (S.cmode == C_EXEC);
	wire        at_limit = (S.cptr == S.climit);
	wire [15:0] op_loop  = S.cache[(S.phase == P_PREFETCH) ? S.cptr : at_limit ? 4'd1 : S.cptr + 4'd1];   // the next one of the loop
	wire        from_rom = !in_exec || ((S.phase != P_PREFETCH) && at_limit && (S.citer == 8'd1));    // the next one comes from the ROM
	wire [15:0] op_next  = from_rom ? pf_q : op_loop;
	wire [15:0] op_here  = S.cache[S.cptr];
	wire        ld_op    = (ld_dst != T_ROMDATA);                          // the word in flight is an instruction
	wire [15:0] ld_word  = ld_int ? rom_q : ext_data;

	// the R registers after this cycle, for the instructions that change them in their last cycle (a long immediate is not here:
	// after it the next cycle waits)
	logic [3:0][15:0] r_next;
	always_comb begin
		logic [15:0] r, inc;
		r_next = S.r;
		r      = S.r[opr[3:2]];
		inc    = ((S.re != 16'd0) && (S.re == r)) ? S.rb : (r + 16'd1);
		if (S.phase == P_OP1) case (opr[15:11])
			5'h02, 5'h03: if (opr[11]) r_next[opr[10:9]] = {7'd0, opr[8:0]};
			5'h06, 5'h07, 5'h16, 5'h17, 5'h1F:
				r_next[opr[3:2]] = (opr[1:0] == 2'd0) ? r : (opr[1:0] == 2'd1) ? inc : (opr[1:0] == 2'd2) ? r - 16'd1 : r + S.j;
			default: ;
		endcase
		else if (S.phase == P_OP2) case (opr[15:11])
			5'h04, 5'h0C, 5'h14, 5'h1C:
				r_next[opr[3:2]] = (opr[1:0] == 2'd0) ? r : (opr[1:0] == 2'd1) ? inc : (opr[1:0] == 2'd2) ? r - 16'd1 : r + S.j;
			5'h05, 5'h0D, 5'h15, 5'h1D:
				r_next[opr[3:2]] = (opr[1:0] == 2'd0) ? inc : (opr[1:0] == 2'd1) ? r : (opr[1:0] == 2'd2) ? r + 16'd2 : r + S.k;
			default: ;
		endcase
	end
	wire long_imm = (S.phase == P_OP2) && (opr[15:11] == 5'h0A);

	// the RAM address: after a cycle the one of the next instruction, otherwise the one of the instruction that waits
	wire        land   = (ld_int || ext_here) && ld_op;                    // an instruction arrives in this clock
	wire [1:0]  idx    = cycle ? op_next[3:2] : land ? ld_word[3:2] : op_here[3:2];
	wire [10:0] ram_ra = ss_en ? ss_addr[10:0] : cycle ? r_next[idx][10:0] : S.r[idx][10:0];
	// the word the cycle after the next will fetch, if the code goes on in line
	logic [11:0] pf_ra;
	always_comb begin
		if (in_exec)    pf_ra = S.pc[11:0];
		else if (cycle) pf_ra = S.pc[11:0] + (((S.phase == P_OP1) && (N.phase != P_OP2)) ? 12'd2 : 12'd1);
		else            pf_ra = S.pc[11:0] + ((S.phase == P_OP1) ? 12'd1 : 12'd0);
	end
	wire fetch_op = N.rd_en && (N.rd_dst != T_ROMDATA);
	wire pf_hit   = !n_ext && (N.rd_addr[11:0] == pf_a) && !long_imm;

	always @(posedge clk) begin
		fwd   <= cycle && N.we && (N.waddr == ram_ra);
		fwd_d <= N.wdata;
		pf_a  <= pf_ra;
		if (reset || ss_en) begin
			ready <= 1'b0;
			if (ss_en) opr <= op_here;
		end else if (cycle) begin
			if (N.phase == P_OP2) ready <= 1'b1;                           // the same instruction: no RAM read in its second cycle
			else begin
				opr   <= op_next;
				ready <= fetch_op ? pf_hit : in_exec;
			end
		end else begin
			opr   <= land ? ld_word : op_here;
			ready <= !(ext_pend && !ext_valid && ld_op);
		end
	end

	// ── savestate: the state structure and the loads in flight, as words ──
	localparam int SW  = $bits(st_t);
	localparam int SSN = (SW + 31) / 32 + 1;                 // the last word: the loads in flight
	wire [SSN*32-1:0] ss_vec = {9'd0, ld_int, ext_pend, ld_dst, ext_addr, {(SSN*32-32-SW){1'b0}}, S};
	wire   ss_sword = ss_addr[11] && (ss_addr[10:0] < 11'(SSN));            // a word of the state; nothing past them
	assign ss_rdata = !ss_addr[11] ? {16'd0, ram_rd} : ss_sword ? ss_vec[{ss_addr[5:0], 5'd0} +: 32] : 32'd0;

	always_comb begin
		st_t s;
		s = B;
		s.we = 1'b0; s.waddr = 11'd0; s.wdata = 16'd0; s.rd_en = 1'b0; s.rd_addr = 16'd0; s.rd_dst = T_NONE;
		s.pio_rd = 1'b0; s.pio_wr = 1'b0; s.ock_ev = 2'b00; s.ock_lvl = 2'b00; s.ock_do = 2'b00; s.ock_ose = 2'b00;
		s.ock_psel = 2'b00; s.ock_old = 2'b00; s.bad = 1'b0; s.rv = 16'd0; s.res = 36'd0; s.hd = 1'b0;
		if (s.cmode != C_EXEC) s = rom_step(s, opr, ram_q, int_in);
		else                   s = cache_step(s, opr, ram_q);
		s = sio_step(s);
		s = pio_step(s, pio_din);
		N = s;
	end
	assign n_ext = N.rd_en & (N.rd_addr[15:12] != 4'd0);

	assign pio_rd   = cycle & N.pio_rd;
	assign pio_wr   = cycle & N.pio_wr;
	assign pio_dout = N.pdx_out;
	assign psel     = N.psel;
	assign ock_ev   = cycle ? N.ock_ev : 2'b00;
	assign ock_lvl  = N.ock_lvl;
	assign ock_do   = N.ock_do;
	assign ock_ose  = N.ock_ose;
	assign ock_psel = N.ock_psel;
	assign ock_old  = N.ock_old;
	assign dbg_bad  = cycle & N.bad;
	assign dbg_rd_ext  = cycle & n_ext;
	assign dbg_rd_addr = N.rd_addr;


	always @(posedge clk) begin
		if (rom_we) rom[rom_waddr] <= rom_wdata;
		rom_q <= rom[N.rd_addr[11:0]];
		if (rom_we) rom2[rom_waddr] <= rom_wdata;
		pf_q <= rom2[pf_ra];
		ram_rd <= ram[ram_ra];
		if (cycle && N.we)               ram[N.waddr] <= N.wdata;
		else if (ss_we && !ss_addr[11])  ram[ss_addr[10:0]] <= ss_wdata[15:0];
	end

	always @(posedge clk) begin
		ext_go <= 1'b0;
		if (reset) begin
			S <= '0;
			S.iack_out <= 1'b1; S.do_out <= 1'b1; S.ose_out <= 1'b1; S.pids_out <= 1'b1; S.pods_out <= 1'b1;
			S.sclk <= 1'b1; S.sld <= 1'b1; S.pioc <= 16'h0008;
			S.rd_dst <= T_NONE;
			ld_int <= 1'b0; ext_pend <= 1'b0; ld_dst <= T_NONE;
		end else if (ss_we && ss_sword) begin
			// savestate restore, the chip stopped
			if (ss_addr[5:0] == 6'(SSN - 1)) {ld_int, ext_pend, ld_dst, ext_addr} <= ss_wdata[22:0];
			else begin
				logic [SSN*32-1:0] v;
				v = {{(SSN*32-SW){1'b0}}, S};
				v[{ss_addr[5:0], 5'd0} +: 32] = ss_wdata;
				S <= v[SW-1:0];
			end
		end else begin
			// the word in flight goes to its place
			if (ld_int || ext_here) S <= B;
			if (ld_int) ld_int <= 1'b0;
			if (ext_here) ext_pend <= 1'b0;
			if (cycle) begin
				S <= N;
				ld_int <= N.rd_en & ~n_ext;
				ld_dst <= N.rd_en ? N.rd_dst : T_NONE;
				if (n_ext) begin ext_pend <= 1'b1; ext_go <= 1'b1; ext_addr <= N.rd_addr; end
			end
		end
	end

endmodule
