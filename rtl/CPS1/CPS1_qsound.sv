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

/*  The QSound board: the DL-1425 (a DSP16A with its program, rmDSP16A) and the logic around it, as MAME's
    src/devices/sound/qsound.cpp (Vas Crabb, BSD-3-Clause) describes it.

    The host (the Z80) writes the data word, high then low, at offsets 0 and 1, and the address at offset 2: the address raises
    INT and drops ready (bit 7 of the read). The DSP reads the parallel port three times: the first read ends with the address
    (INT and ready released), the next ones with the data word.

    The DSP reads the sample ROM through its external memory: it writes the offset on PDX0 (PDX1 for ADPCM: the port number is
    bit 15 of the bank), then reads at 0x8000 | bank; the bank of each read is the low 15 bits of the address of the read before.
    The byte comes back in the high half of the word.

    The samples go out on the serial port, MSB first: a word starts at the first rising edge of OCK after OLD fell and OSE is
    low, and PSEL at that moment says the channel.

    The DSP runs one machine cycle every 8/5 clocks on average (30 MHz from the 48): the cycles held by the SDRAM are made up
    afterwards, one per clock.

    Savestate (ss_*, in pause, with the DSP stopped and nothing awaited): words of 32 bits, 0x000-0x83F the DSP (rmDSP16A),
    0x840-0x845 the board.
*/
module CPS1_qsound
(
	input  wire        clk,                 // 48 MHz
	input  wire        reset,
	input  wire        pause,               // the cycles are not counted while paused
	// the DL-1425 program, 4096 words (little endian in the file)
	input  wire        prog_we,
	input  wire [11:0] prog_addr,
	input  wire [15:0] prog_data,
	// host
	input  wire        host_wr,             // one clock
	input  wire  [1:0] host_addr,
	input  wire  [7:0] host_din,
	output wire  [7:0] host_dout,           // bit 7: ready
	// sample ROM, in bytes: the address with rom_req (one clock), the byte with rom_valid (one clock)
	output reg         rom_req,
	output wire [23:0] rom_addr,
	input  wire        rom_valid,
	input  wire  [7:0] rom_data,
	// the two channels, as the DAC gets them
	output wire signed [15:0] left,
	output wire signed [15:0] right,
	output reg         sample,              // one clock per word recovered
	// savestate (ss_chip_slave), in pause
	input  wire [11:0] ss_addr,
	input  wire [31:0] ss_wdata,
	input  wire        ss_we,
	output wire [31:0] ss_rdata
);

	// ── the state of the board ──
	typedef struct packed {
		logic  [2:0] frac;                  // the machine cycle enable: 5 cycles every 8 clocks
		logic  [9:0] owed;                  // cycles due, the late ones made up one per clock
		logic [15:0] new_data, cmd_addr, cmd_data;
		logic        pending, ready, irq;
		logic [15:0] bank, offset;
		logic [15:0] sr, fsr;               // the serial word coming in, the bits still to come
		logic        ock, old_l, rdy, ch;
		logic [15:0] left, right;
		logic [23:0] rom_addr;
	} g_t;                                  // 188 bits: six words

	g_t G;
	assign left     = G.left;
	assign right    = G.right;
	assign rom_addr = G.rom_addr;
	assign host_dout = {G.ready, 7'd0};

	wire       busy, cycle;
	wire       add = !pause && (G.frac >= 3'd3);            // frac counts 0..7: 5 of 8 clocks add a cycle
	wire       ce  = (G.owed != 10'd0);

	wire        pio_rd, pio_wr, psel, ext_go, rd_ext;
	wire [15:0] pio_dout, ext_addr, rd_addr;
	wire  [1:0] ock_ev, ock_lvl, ock_do, ock_ose, ock_psel, ock_old;
	reg         ext_valid;
	reg  [15:0] ext_data;
	wire [31:0] dsp_ss_rdata;

	rmDSP16A u_dsp (
		.clk(clk), .reset(reset), .ce(ce), .busy(busy), .cycle(cycle),
		.rom_we(prog_we), .rom_waddr(prog_addr), .rom_wdata(prog_data),
		.ext_go(ext_go), .ext_addr(ext_addr), .ext_valid(ext_valid), .ext_data(ext_data),
		.int_in(G.irq),
		.pio_rd(pio_rd), .pio_din(G.pending ? G.cmd_addr : G.cmd_data), .pio_wr(pio_wr), .pio_dout(pio_dout), .psel(psel),
		.ock_ev(ock_ev), .ock_lvl(ock_lvl), .ock_do(ock_do), .ock_ose(ock_ose), .ock_psel(ock_psel), .ock_old(ock_old),
		.dbg_bad(), .dbg_rd_ext(rd_ext), .dbg_rd_addr(rd_addr),
		.ss_en(pause && !ce), .ss_addr(ss_addr), .ss_wdata(ss_wdata), .ss_we(ss_we && (ss_addr < 12'h840)), .ss_rdata(dsp_ss_rdata)
	);

	// savestate words of the board
	wire [191:0] g_vec = {4'd0, G};
	wire         g_word = (ss_addr >= 12'h840) && (ss_addr <= 12'h845);       // the six words of the board; nothing past them
	assign ss_rdata = (ss_addr < 12'h840) ? dsp_ss_rdata : g_word ? g_vec[{ss_addr[2:0], 5'd0} +: 32] : 32'd0;

	// the serial word: one OCK change, from the state before it (a word is complete when the bits to come drop to none)
	function automatic g_t ock_change(input g_t g0, input logic lvl, input logic d, input logic ose, input logic ps, input logic ol);
		g_t g = g0;
		if (lvl != g.ock) begin
			g.ock = lvl;
			if (lvl) begin
				if (g.rdy && (g.fsr == 16'd0) && !ose) begin g.ch = ps; g.fsr = 16'hFFFF; end
				if (g.fsr != 16'd0) begin
					g.sr  = {g.sr[14:0], d};
					g.fsr = {1'b0, g.fsr[15:1]};
					if (g.fsr == 16'd0) begin
						if (g.ch) g.right = g.sr; else g.left = g.sr;
					end
				end
				g.rdy   = g.old_l & ~ol;
				g.old_l = ol;
			end
		end
		return g;
	endfunction

	always @(posedge clk) begin
		g_t   g, g1;
		sample    <= 1'b0;
		rom_req   <= 1'b0;
		ext_valid <= 1'b0;
		if (reset) begin
			G <= '0;
			G.ready <= 1'b1; G.ock <= 1'b1; G.old_l <= 1'b1;
		end else if (ss_we) begin
			// savestate restore, in pause
			if (g_word) begin
				logic [191:0] v;
				v = g_vec;
				v[{ss_addr[2:0], 5'd0} +: 32] = ss_wdata;
				G <= v[187:0];
			end
		end else begin
			g = G;
			if (!pause) g.frac = g.frac + 3'd1;
			g.owed = g.owed + ((add && (G.owed != 10'h3FF)) ? 10'd1 : 10'd0) - (cycle ? 10'd1 : 10'd0);
			// host writes (the Z80)
			if (host_wr) case (host_addr)
				2'd0: g.new_data[15:8] = host_din;
				2'd1: g.new_data[7:0]  = host_din;
				2'd2: begin g.ready = 1'b0; g.cmd_addr = {8'd0, host_din}; g.cmd_data = G.new_data; g.pending = 1'b1; g.irq = 1'b1; end
				default: ;
			endcase
			if (cycle) begin
				// in the order of a machine cycle: the external read, OCK, the end of the PIO strobes
				if (rd_ext) begin
					rom_req    <= 1'b1;
					g.rom_addr = {g.bank[7:0], g.offset};
					g.bank     = (g.bank & 16'h8000) | {1'b0, rd_addr[14:0]};
				end
				g1 = g;
				if (ock_ev[0]) g1 = ock_change(g1, ock_lvl[0], ock_do[0], ock_ose[0], ock_psel[0], ock_old[0]);
				sample <= (g.fsr != 16'd0) && (g1.fsr == 16'd0);
				g = g1;
				if (ock_ev[1]) g1 = ock_change(g1, ock_lvl[1], ock_do[1], ock_ose[1], ock_psel[1], ock_old[1]);
				if ((g.fsr != 16'd0) && (g1.fsr == 16'd0)) sample <= 1'b1;
				g = g1;
				if (pio_rd && G.pending && !(host_wr && host_addr == 2'd2)) begin g.pending = 1'b0; g.irq = 1'b0; g.ready = 1'b1; end
				if (pio_wr) begin g.bank = (g.bank & 16'h7FFF) | {psel, 15'd0}; g.offset = pio_dout; end
			end
			G <= g;
			// the byte of the sample ROM, in the high half of the word
			if (rom_valid) begin ext_valid <= 1'b1; ext_data <= {rom_data, 8'd0}; end
		end
	end

endmodule
