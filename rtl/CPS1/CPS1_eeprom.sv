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

/*  The serial EEPROM of the QSound boards and of Pang! 3: a 93C46, 128 bytes, with 8-bit organisation, as MAME's
    src/devices/machine/eepromser.cpp and eeprom.cpp (Aaron Giles, BSD-3-Clause) model it (EEPROM_93C46_8BIT, no streaming):
      - after CS rises, a start bit (DI high at a rising CLK, only when the chip is ready), then 2 bits of opcode and 7 of address;
        opcode 0 takes the operation from the two top address bits: 0 lock, 1 write all, 2 erase all, 3 unlock;
      - READ: DO is the dummy 0, then the 8 bits MSB first, one per rising CLK, then 1s;
      - WRITE: 8 bits MSB first, then the write; ERASE sets the byte to $FF; WRITE ALL ANDs every byte with the data;
        nothing is written while locked (the chip starts locked);
      - while waiting for the start bit DO is the ready line: 0 for 1.75 ms after a write, 1 ms after an erase, 8 ms after
        the operations on all bytes; elsewhere DO is 1;
      - CS falling ends any command.
    With 16-bit organisation (org16, Pang! 3: EEPROM_93C46_16BIT) the address has 6 bits and the data 16, MSB first; the bytes
    here are the words, high byte first. A write or an erase puts the high byte, and the low one a clock later (S_LOW).
    The 68000 writes DI, CLK and CS in one word ($F1C006, $80017A in Pang! 3: bits 0, 6, 7): DI is taken first, then the CLK edge, then the CS
    edge, as MAME's port writes them.

    The settings: at every reset the 128 bytes are written from img_data, the image the program of the game expects with the
    settings of the OSD in it (CPS1_eeprom_img). Nothing is kept across a power cycle: the settings live in the OSD.
*/
module CPS1_eeprom
(
	input  wire        clk,
	input  wire        reset,
	input  wire        ce,             // the game runs (not in pause): the timers advance
	input  wire        org16,          // 64 words of 16 bits instead of 128 bytes
	// the 68000 port
	input  wire        wr,             // a write of the low byte of $F1C006, high for the whole write
	input  wire        di,
	input  wire        sk,
	input  wire        cs,
	output wire        dout,
	// the image written at reset: img_data is the byte of the img_addr of the clock before
	output wire  [6:0] img_addr,
	input  wire  [7:0] img_data,
	// savestate (ss_chip_slave): 0-127 the bytes, 128-130 the state; only in pause (ce low)
	input  wire  [7:0] ss_addr,
	input  wire [31:0] ss_wdata,
	input  wire        ss_we,
	output reg  [31:0] ss_rdata
);

	localparam [2:0] S_RESET = 3'd0, S_START = 3'd1, S_CMD = 3'd2, S_READ = 3'd3, S_DATA = 3'd4, S_DONE = 3'd5, S_LOW = 3'd6;

	typedef struct packed {
		logic        l_cs, l_sk, l_di;   // the lines, as last written
		logic        sw_ph;              // sweep: 0 read the byte, 1 write it
		logic        sweep_and;          // write all: AND with the byte (erase all: $FF)
		logic  [7:0] sweep_d;            // the data of a write all; of 16 bits, the high byte (the low one is in sh)
		logic  [7:0] sweep;              // [7] a sweep over all the bytes runs; [6:0] the byte
		logic [18:0] busy;               // clocks until ready
		logic        locked;
		logic  [7:0] sh;                 // the byte going out (READ) or coming in (WRITE)
		logic  [6:0] addr;
		logic  [1:0] sop;                // opcode 0: 0 lock, 1 write all, 2 erase all, 3 unlock
		logic  [1:0] op;                 // 0 special, 1 write, 2 read, 3 erase
		logic  [8:0] cmd;                // opcode and address, as they come in
		logic  [3:0] nbits;
		logic  [2:0] st;
	} r_t;                               // 76 bits: three savestate words

	r_t R;
	wire ready = (R.busy == 19'd0);
	assign dout = (R.st == S_START) ? ready : (R.st == S_READ) ? R.sh[7] : 1'b1;

	// ── the bytes ──
	(* ramstyle = "MLAB,no_rw_check" *) reg [7:0] mem [0:127];
	reg  [7:0]  mem_q;
	reg         m_we;
	reg  [6:0]  m_wa;
	reg  [7:0]  m_wd;
	// the read address: the savestate in pause, the sweep, the address of the command
	wire [6:0]  rd_a = !ce ? ss_addr[6:0] : R.sweep[7] ? R.sweep[6:0] : R.addr;
	always @(posedge clk) begin
		if (m_we) mem[m_wa] <= m_wd;
		mem_q <= mem[rd_a];
	end

	// reset: the image, one byte per clock, over and over for the whole reset: the last pass, before the reset ends, has the
	// configuration, the program and the switches of the download that the reset came with
	reg  [6:0]  ini;
	reg  [6:0]  ini_a_d;
	reg         ini_v_d;
	assign img_addr = ini;

	// ── a rising edge of CLK, MAME's handle_event; w*: a byte to write ──
	typedef struct packed { r_t r; logic we; logic [6:0] wa; logic [7:0] wd; } e_t;

	function automatic e_t ev_clk_rise(input e_t e0, input logic d, input logic [7:0] q, input logic w16);
		e_t e = e0;
		logic [8:0] c;                   // the command as with 8-bit organisation: opcode, 7 bits of address
		c = 9'd0;
		case (e.r.st)
			S_START: if (d && (e.r.busy == 19'd0)) begin e.r.st = S_CMD; e.r.nbits = 4'd0; e.r.cmd = 9'd0; end
			S_CMD: begin
				e.r.cmd   = {e.r.cmd[7:0], d};
				e.r.nbits = e.r.nbits + 4'd1;
				if (e.r.nbits == (w16 ? 4'd8 : 4'd9)) begin
					c = w16 ? {e.r.cmd[7:0], 1'b0} : e.r.cmd;
					e.r.nbits = 4'd0;
					e.r.op    = c[8:7];
					e.r.addr  = c[6:0];
					e.r.sop   = c[6:5];
					case (c[8:7])
						2'd2: begin e.r.sh = 8'd0; e.r.st = S_READ; end                 // the dummy 0 goes out
						2'd1: begin e.r.sh = 8'd0; e.r.st = S_DATA; end
						2'd3: begin                                                      // erase
							if (e.r.locked) e.r.st = S_RESET;
							else begin e.we = 1'b1; e.wa = c[6:0]; e.wd = 8'hFF; if (w16) e.r.sh = 8'hFF; e.r.busy = 19'd48000; e.r.st = w16 ? S_LOW : S_DONE; end
						end
						default: begin
							e.r.addr = 7'd0;
							case (c[6:5])
								2'd0: begin e.r.locked = 1'b1; e.r.st = S_RESET; end
								2'd3: begin e.r.locked = 1'b0; e.r.st = S_RESET; end
								2'd1: begin e.r.sh = 8'd0; e.r.st = S_DATA; end            // write all: its data
								default: begin                                             // erase all
									if (e.r.locked) e.r.st = S_RESET;
									else begin
										e.r.sweep = 8'h80; e.r.sweep_d = 8'hFF; e.r.sweep_and = 1'b0; e.r.sw_ph = 1'b0;
										e.r.busy = 19'd384000; e.r.st = S_DONE;
									end
								end
							endcase
						end
					endcase
				end
			end
			S_READ: begin
				// the first rising edge loads the byte, the next ones shift: 1s come in (no streaming)
				// (of 16 bits, the ninth loads the low byte)
				if ((e.r.nbits == 4'd0) || (w16 && (e.r.nbits == 4'd8))) e.r.sh = q;
				else                                                    e.r.sh = {e.r.sh[6:0], 1'b1};
				if (w16) e.r.addr[0] = 1'b1;
				if (e.r.nbits != 4'd15) e.r.nbits = e.r.nbits + 4'd1;
			end
			S_DATA: begin
				e.r.sh    = {e.r.sh[6:0], d};
				e.r.nbits = e.r.nbits + 4'd1;
				if (w16 && (e.r.nbits == 4'd8)) e.r.sweep_d = e.r.sh;                      // the high byte waits for the low one
				else if (e.r.nbits == (w16 ? 4'd0 : 4'd8)) begin
					if (e.r.locked) e.r.st = S_RESET;
					else if (e.r.op == 2'd1) begin
						e.we = 1'b1; e.wa = e.r.addr; e.wd = w16 ? e.r.sweep_d : e.r.sh; e.r.busy = 19'd84000; e.r.st = w16 ? S_LOW : S_DONE;
					end else begin                                                       // write all
						if (!w16) e.r.sweep_d = e.r.sh;
						e.r.sweep = 8'h80; e.r.sweep_and = 1'b1; e.r.sw_ph = 1'b0;
						e.r.busy = 19'd384000; e.r.st = S_DONE;
					end
				end
			end
			default: ;
		endcase
		return e;
	endfunction

	// ── savestate words ──
	wire [95:0] ss_state = {20'd0, R};
	always @(*) begin
		if (!ss_addr[7])            ss_rdata = {24'd0, mem_q};
		else if (ss_addr == 8'd128) ss_rdata = ss_state[31:0];
		else if (ss_addr == 8'd129) ss_rdata = ss_state[63:32];
		else if (ss_addr == 8'd130) ss_rdata = ss_state[95:64];
		else                        ss_rdata = 32'd0;
	end

	always @(posedge clk) begin
		e_t e;
		m_we <= 1'b0;
		if (reset) begin
			R <= '0;
			R.locked <= 1'b1;
			// the image of the settings
			ini     <= ini + 7'd1;
			ini_a_d <= ini;
			ini_v_d <= 1'b1;
			if (ini_v_d) begin m_we <= 1'b1; m_wa <= ini_a_d; m_wd <= img_data; end
		end else begin
			ini     <= 7'd0;
			ini_v_d <= 1'b0;
			if (ss_we) begin
				// savestate restore, in pause: the 68000 does not write
				// 0-127 the bytes, 128-130 the state; the addresses past them carry nothing
				if (!ss_addr[7]) begin m_we <= 1'b1; m_wa <= ss_addr[6:0]; m_wd <= ss_wdata[7:0]; end
				else if (ss_addr == 8'd128) R[31:0]  <= ss_wdata;
				else if (ss_addr == 8'd129) R[63:32] <= ss_wdata;
				else if (ss_addr == 8'd130) R[75:64] <= ss_wdata[11:0];
			end else if (ce) begin
				e = '{r: R, we: 1'b0, wa: 7'd0, wd: 8'd0};
				if (e.r.busy != 19'd0) e.r.busy = e.r.busy - 19'd1;
				// the operations on all bytes: read a byte, write it back, 128 times
				if (e.r.sweep[7]) begin
					if (!e.r.sw_ph) e.r.sw_ph = 1'b1;
					else begin
						e.we = 1'b1; e.wa = e.r.sweep[6:0]; e.wd = e.r.sweep_and ? (mem_q & ((org16 & e.r.sweep[0]) ? e.r.sh : e.r.sweep_d)) : 8'hFF;
						e.r.sw_ph = 1'b0;
						e.r.sweep = (e.r.sweep[6:0] == 7'h7F) ? 8'd0 : e.r.sweep + 8'd1;
					end
				end
				// the low byte of a write or of an erase of 16 bits
				if (e.r.st == S_LOW) begin
					e.we = 1'b1; e.wa = {e.r.addr[6:1], 1'b1}; e.wd = e.r.sh; e.r.st = S_DONE;
				end
				// a write of the 68000: DI, then the CLK edge, then the CS edge
				if (wr) begin
					if (sk && !e.r.l_sk) e = ev_clk_rise(e, di, mem_q, org16);
					if (cs && !e.r.l_cs && (e.r.st == S_RESET)) e.r.st = S_START;
					if (!cs && e.r.l_cs) e.r.st = S_RESET;
					e.r.l_di = di; e.r.l_sk = sk; e.r.l_cs = cs;
				end
				R <= e.r;
				if (e.we) begin m_we <= 1'b1; m_wa <= e.wa; m_wd <= e.wd; end
			end
		end
	end

endmodule
