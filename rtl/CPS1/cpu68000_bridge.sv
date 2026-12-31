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
// IACK cycle). The CPU phases and DTACK are produced inside m68k_cpu_dt_si from the divider clk_num/clk_den; the pace of
// the bus cycles (the wait state of the board, the time of a late memory) is made here, on that divider, so its own recovery
// is off (RECOVERY = 0). The pause (pause_n) is registered inside.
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
	input  wire        bus_own_wait, // the board answers this cycle in its own time: no wait state, and its delay is not made up for
	input  wire        pause_n,      // 1 = the processor runs
	input  wire  [2:0] irq_level,
	input  wire        br_n,         // the CPS-A asks for the bus (CPS1_bus_request)
	input  wire        bgack_n,      // and has it

	output wire [23:0] bus_addr,
	output wire        bus_rd,       // read access in progress (not an interrupt acknowledge)
	output wire [15:0] bus_wdata,
	output wire        bus_asn,      // AS of the processor
	output wire  [1:0] bus_dsn,      // {UDSn, LDSn} of the processor
	output wire  [2:0] fc,           // function code
	output wire        iack,
	output wire        bg_n,         // bus granted, from the end of the cycle in course
	input  wire        slip,         // the processor loses one clock (CPS1_bus_request)
	output wire  [4:0] late,         // clocks the processor is behind the board, still to be made up for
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

// The memory as the DTACK generator sees it: busy until the word is there. A read is busy in the clock of its strobes, too (the
// block RAM and the registers answer in the next one); a memory may say its word is there for one clock only.
wire c_cen, c_dtack_n;
wire rd_cycle = bus_req & c_rw & ~iack_cycle;
wire mem_wait = bus_cs & bus_busy;
reg  rd_act, rd_got;
wire rd_ok    = rd_act & ~mem_wait;
always @(posedge clk) begin
	rd_act <= rd_cycle & ~reset;
	if (reset | ~rd_cycle) rd_got <= 1'b0;
	else if (rd_ok)        rd_got <= 1'b1;
end
wire dt_busy = rd_cycle ? ~(rd_ok | rd_got) : mem_wait;

// The pace of the bus cycles. On the board every bus cycle has one wait state: two flip-flops on the clock of the processor,
// cleared while AS is high, give DTACK (sheet 1 of the schematics of the A board, 88617A; line /ONE WAIT of its PAL). The two
// halves of a read-modify-write are under one AS and wait once; the interrupt acknowledge is ended by VPA and does not wait.
// Here the wait is a stop of the divider between S4 and the phase that samples DTACK: 4 clocks at 12 MHz, 4.8 at 10 MHz (5, 5,
// 5, 5, 4), and longer if DTACK is not there yet. `owed` counts the clocks a cycle has stood still beyond its wait state; the
// next cycles stand still that much less. So a late memory costs nothing as long as the wait states that follow can pay for it.
reg              started;                 // S4 of this bus cycle has gone by
reg              waiting;                 // the divider stands still
reg  signed [9:0] owed;
reg        [2:0] fifth;
wire             cyc    = ~c_as_n & ~iack_cycle;
wire             s4     = cyc & c_cen & ~started;             // first phi1 with AS low
wire             paced  = ~bus_own_wait;                      // the others wait on DTACK like a 68000 does, clock by clock
wire             strobe = ~c_uds_n | ~c_lds_n;
wire             half2  = cyc & started & ~waiting & strobe & c_dtack_n;   // the write of a read-modify-write
wire             at_12mhz = (clk_num == 7'd6);
wire       [2:0] state_len = (at_12mhz | (fifth == 3'd4)) ? 3'd4 : 3'd5;
wire signed [9:0] owed_now = (s4 & paced) ? owed - $signed({7'd0, state_len}) : owed;
// DTACK is waited for only with a data strobe: a write lowers it at S4, a cycle stopped by an address error never does
reg              s4_d;
wire             stand  = paced & (s4 | waiting | half2) & (owed_now[9] | (c_dtack_n & (strobe | s4 | s4_d)));
always @(posedge clk) begin
	if (reset) begin
		started <= 1'b0;
		waiting <= 1'b0;
		s4_d    <= 1'b0;
		owed    <= 10'sd0;
		fifth   <= 3'd0;
	end else begin
		started <= cyc & (started | s4);
		waiting <= cyc & (s4 | waiting) & stand;
		s4_d    <= s4;
		if (s4 & paced) fifth <= (fifth == 3'd4) ? 3'd0 : fifth + 3'd1;
		owed    <= (stand && (owed_now != 10'sd511)) ? owed_now + 10'sd1 : owed_now;
	end
end
reg        slip_q;                       // still to be lost: not while the divider stands still already
always @(posedge clk) slip_q <= ~reset & (slip | (slip_q & stand));
wire [6:0] gen_num = (stand | slip_q) ? 7'd0 : clk_num;

// While it is negative the processor is in the wait state of the board: it is on time.
assign late = owed[9] ? 5'd0 : ((|owed[8:5]) ? 5'd31 : owed[4:0]);

m68k_cpu_dt_si #(.W(8), .RECOVERY(0), .RST_REG(1'b1), .SS_EXT(1'b0)) u_cpu (
	.clk      (clk),
	.reset    (reset),
	.num      (gen_num),
	.den      (clk_den),
	.bus_cs   (dt_busy),
	.bus_busy (dt_busy),
	.pause_n  (pause_n),
	.cen_o    (c_cen), .cenb_o(cenb),
	.dtack_n_o(c_dtack_n),
	.cen_raw_o(), .cenb_raw_o(),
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
	.br_n     (br_n),
	.bg_n     (bg_n),
	.bgack_n  (bgack_n),
	.bus_tri  (),
	.reset_o  (),
	.dbg_pc   ()
);

endmodule
