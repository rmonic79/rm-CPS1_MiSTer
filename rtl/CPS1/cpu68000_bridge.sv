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

// cpu68000_bridge — the MC68000 (rm68000: m68k_cpu_dt_si, processor + DTACK generator in one module) on the
// synchronous bus of the core. The address strobe, data strobes and R/W of the processor become the read strobe and
// the address/data of the core; the interrupt acknowledge is recognised from FC = 111 (autovector: VPAn low in the
// IACK cycle). The CPU phases and DTACK are produced inside m68k_cpu_dt_si from the divider clk_num/clk_den, with the
// recovery of the cycles lost while the memory is busy (bus_cs / bus_busy); the pause (pause_n) is registered there.
// The external-savestate pins of rm68000 are tied off (SS_EXT = 0). Instantiated by CPS1_cpu_node.

module cpu68000_bridge
(
	input  wire        clk,
	input  wire        reset,        // registered in the node; registered again inside the processor
	input  wire  [6:0] clk_num,      // divider of the DTACK generator, inside the processor
	input  wire  [7:0] clk_den,
	input  wire [15:0] bus_rdata,
	input  wire        bus_cs,       // the memory map answers this access
	input  wire        bus_busy,     // memory busy: holds back DTACK
	input  wire        pause_n,      // 1 = the processor runs
	input  wire  [2:0] irq_level,

	output wire [23:0] bus_addr,
	output wire        bus_rd,       // read access in progress (not an interrupt acknowledge)
	output wire [15:0] bus_wdata,
	output wire        bus_asn,      // AS of the processor
	output wire  [1:0] bus_dsn,      // {UDSn, LDSn} of the processor
	output wire  [2:0] fc,           // function code
	output wire        iack,
	output wire        cenb          // phi2 enable of the processor after the pause gate (savestate: hidden sample of level 7)
);

wire [23:1] c_addr;
wire        c_as_n, c_uds_n, c_lds_n, c_rw;

// interrupt acknowledge: FC = 111 during a bus cycle
wire iack_cycle = &fc;
assign iack     = iack_cycle & ~c_as_n;

wire bus_req    = ~c_as_n & (~c_uds_n | ~c_lds_n);
assign bus_rd   = bus_req & c_rw & ~iack_cycle;
assign bus_addr = {c_addr, 1'b0};
assign bus_asn  = c_as_n;
assign bus_dsn  = {c_uds_n, c_lds_n};

// Pace of the writes. A write lowers its data strobes at S4 and samples DTACK one phase later, at S5. DTACK is
// registered and needs 3 clocks from there: with a phase of 2 clocks (every phase of a 12 MHz processor at 48 MHz, part
// of them at 10 MHz) the first sample misses it and the processor takes one wait state (rm68000 docs/clock-dtack.md,
// 4.4). The generator gives back the pulses lost in a wait only if the memory is declared busy while they go by (rules
// R2 and R3), so the bus is declared busy here from the sample that failed to the S4 pulse that repeats it: the wait
// is counted whole and recovered as soon as the bus is free, and the processor keeps its nominal pace.
// The end is taken from the pulse before the pause gate: a pause in the middle must not go on counting.
wire c_cen_raw, c_cenb_raw, c_dtack_n;
wire wr_cycle = bus_req & ~c_rw & ~iack_cycle;
wire wr_miss  = wr_cycle & cenb & c_dtack_n;
reg  wr_hold  = 1'b0;
always @(posedge clk) begin
	if (reset)                      wr_hold <= 1'b0;
	else if (wr_miss)               wr_hold <= 1'b1;
	else if (c_cen_raw | ~wr_cycle) wr_hold <= 1'b0;
end
wire wr_wait = wr_miss | wr_hold;

// Pace of the reads. While a read waits for a late memory the generator counts as lost also its S3 and S4 pulses, which
// would have gone by anyway (rm68000 docs/clock-dtack.md, 4.5): given back, they would make the processor run ahead.
//  - A memory that is ready in the clock after the strobes (block RAM, registers, a hit of the cache) is busy only in the
//    clock of the strobes, which the generator does not count (the cycle is not active yet): nothing is counted.
//  - A read that is late keeps the bus busy, once the word is there, until the clock of the next DTACK sample, and lets it
//    go in that clock: that sample still fails, but is not counted, and its wait state (two pulses) pays for the two.
wire rd_cycle = bus_req & c_rw & ~iack_cycle;
wire mem_wait = bus_cs & bus_busy;
reg  rd_act, rd_late, rd_got, rd_free;
wire rd_ok   = rd_act & ~mem_wait;                               // the word is there (it may be said for one clock only)
wire rd_go   = rd_late & (rd_ok | rd_got) & c_cenb_raw;
always @(posedge clk) begin
	rd_act <= rd_cycle & ~reset;
	if (reset | ~rd_cycle) begin
		rd_late <= 1'b0; rd_got <= 1'b0; rd_free <= 1'b0;
	end else if (rd_act) begin
		if (mem_wait & ~rd_got) rd_late <= 1'b1;
		if (rd_ok)              rd_got  <= 1'b1;
		if (rd_go)              rd_free <= 1'b1;
	end
end
wire rd_wait = rd_cycle & (~rd_act ? 1'b1 : rd_late ? ~(rd_free | rd_go) : ~(rd_ok | rd_got));
// what the generator sees: the writes as the memory says plus their own wait, the reads as shaped above
wire dt_busy = rd_cycle ? rd_wait : (mem_wait | wr_wait);

m68k_cpu_dt_si #(.W(8), .RECOVERY(1), .RST_REG(1'b1), .SS_EXT(1'b0)) u_cpu (
	.clk      (clk),
	.reset    (reset),
	.num      (clk_num),
	.den      (clk_den),
	.bus_cs   (dt_busy),
	.bus_busy (dt_busy),
	.pause_n  (pause_n),
	.cen_o    (), .cenb_o(cenb),
	.dtack_n_o(c_dtack_n),
	.cen_raw_o(c_cen_raw), .cenb_raw_o(c_cenb_raw),
	.cen_ext_i(1'b0), .cenb_ext_i(1'b0),
	.gate_q_i (1'b0), .gate_raw_i(1'b0),
	.ss_ovr_i (1'b0), .ss_word_i(16'd0),
	.ss_ovr_c_i(1'b0), .ss_word_c_i(16'd0),
	.addr     (c_addr),
	.as_n     (c_as_n),
	.uds_n    (c_uds_n),
	.lds_n    (c_lds_n),
	.rw       (c_rw),
	.data_oe  (),
	.bus_rdata(bus_rdata),       // latched inside the module
	.data_out (bus_wdata),
	.fc       (fc),
	.ipl_n    (~irq_level),
	.iack     (),
	.vpa_n    (~iack_cycle),
	.vma_n    (),
	.e        (),
	.berr_n   (1'b1),
	.halt_n   (1'b1),
	.halted_n (),
	.br_n     (1'b1),
	.bg_n     (),
	.bgack_n  (1'b1),
	.bus_tri  (),
	.reset_o  (),
	.dbg_pc   ()
);

endmodule
