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

/*  Memory map of the 68000 of the CPS1 boards (MAME cps1.cpp, main_map).

      $000000-$3FFFFF  program ROM (SDRAM, through the cache)
      $800000-$800007  players 1 and 2 (read)
      $800018-$80001F  system inputs and the three DIP switch banks (read, in the high byte)
      $800030-$800037  coin counters and lockouts (write, not connected here, but for the motor of the hopper of Ganbare! Marine Kun)
      $800040-$80005F  the two dials of Forgotten Worlds (forgottn_map, uPD4701A), only with dial_inputs: a write of $800041
                       clears the counter of player 1, of $800049 the one of player 2; $800052 and $800054 read the low
                       8 bits and the high 4 of player 1, $80005A and $80005C of player 2 (low byte; the high one reads $FF)
      $800100-$80013F  CPS-A registers (write)
      $800140-$80017F  CPS-B registers (read and write); at $8001C0-$8001FF on two Street Fighter II boards (cpsb_high)
      $800180-$800187  sound command (write)
      $800188-$80018F  sound fade timer (write)
      $900000-$92FFFF  video RAM, 192 KB, three pages of 64 KB
      $FF0000-$FFFFFF  work RAM, 64 KB

    The QSound boards (MAME cps1.cpp, qsound_main_map) have no sound latches, and add:
      $F00000-$F0FFFF  the Z80 program, one byte per word ($FF in the high byte): the Slam Masters sets; 0 on the others
      $F18000-$F19FFF  RAM shared with the Z80 ($C000-$CFFF there), low bytes; the high byte reads $FF
      $F1C000          players 3 (low byte; the high byte reads 0)
      $F1C002          players 4
      $F1C004          coin counters and lockouts of players 3 and 4 (write, not connected here)
      $F1C006          EEPROM: write DI bit 0, CLK bit 6, CS bit 7 (low byte); read DO in bit 0
      $F1E000-$F1FFFF  RAM shared with the Z80 ($F000-$FFFF there)
    Their DIP switch banks A and B are not read by the program (the settings are in the EEPROM): they read $FF; of bank C only
    bit 3 (Freeze) is a switch, the other bits read 1 (MAME). The switches of the OSD hold the settings (CPS1_eeprom_img).

    The board of Pang! 3 (MAME's init_pang3, Mach215 on the B-board):
      $080000-$0FFFFF  the low byte of each word of the program is encrypted: put right here, as the 68000 reads it
      $80017A          EEPROM, in place of the CPS-B register: the same bits as $F1C006
    Its three DIP switch banks have nothing on them: they read $FF.

    The board of Ganbare! Marine Kun (MAME's ganbare_ram_r, ganbare_ram_w): the low bytes of the work RAM are an M48T35, a RAM of
    32 KB with a battery and a clock. The last eight of them, $FFFFF1-$FFFFFF, are the registers of the clock (CPS1_m48t35).
    The battery is not here: the program finds the RAM blank at power on, and prepares it by itself. It pays with medals: bit 11 of
    $800030 runs the motor of the hopper, bit 15 of $800018 is the sensor that sees the medals go by (hopper, in CPS1_main_top).

    Everything else reads $FFFF and drops the writes, with an immediate acknowledge.
    The work RAM, in block RAM, has its word one clock after the address and never holds the bus; the program ROM and the
    video RAM, both in the SDRAM, hold it until they are ready (cpu68000_bridge turns that into wait states).
    The write strobes are levels, held for the whole write cycle of the 68000.
*/
module CPS1_maincpu_map (
	input  wire        clk,
	input  wire        reset,
	// CPU bus (from the cpu_node)
	input  wire [23:0] bus_addr,
	input  wire        bus_asn,
	input  wire        bus_iack,      // interrupt acknowledge cycle: not a memory access
	input  wire        bus_rnw,
	input  wire  [1:0] bus_dsn,       // [1] upper byte, [0] lower byte
	input  wire [15:0] bus_wdata,
	output reg  [15:0] bus_rdata,
	output reg         bus_cs,
	output reg         bus_busy,
	// Inputs, active low
	input  wire [15:0] in1,           // players: low byte player 1, high byte player 2
	input  wire  [7:0] in0,           // coins, start buttons, service, test
	input  wire [23:0] dsw,           // DIP switch banks A [7:0], B [15:8], C [23:16]
	// the two dials (CPS1_dials)
	input  wire        dial_inputs,
	input  wire [11:0] dial_x,
	input  wire [11:0] dial_y,
	output wire  [1:0] dial_clear,    // [0] player 1, [1] player 2 (levels)
	input  wire        cpsb_high,     // the CPS-B registers at $8001C0
	input  wire        pang3,         // the board of Pang! 3
	// the clock of Ganbare! Marine Kun
	input  wire        ganbare,
	output wire        rtc_we,        // a level for the whole write; the register is mem_addr[2:0]
	input  wire  [7:0] rtc_q,
	// Program ROM (SDRAM bridge)
	input  wire [15:0] main_rom_rdata,
	input  wire        main_rom_ready,
	output wire [23:0] main_rom_addr,
	output wire        main_rom_req,
	// Work RAM, 32K words
	input  wire [15:0] ram_rdata,
	output wire        ram_we,
	// Video RAM, 96K words in the SDRAM (CPS1_vram_port)
	input  wire [15:0] vram_rdata,
	input  wire        vram_busy,
	output wire        vram_rd,
	output wire        vram_wr,
	// common to the two RAMs
	output wire [16:0] mem_addr,      // word address: [14:0] in the work RAM, all of it in the video RAM
	output wire [15:0] mem_wdata,
	output wire  [1:0] mem_be,
	// CPS-A and CPS-B registers
	output wire        coin_we,       // the high byte of $800030 is being written
	output wire        cpsa_we,
	output wire        cpsb_we,
	output wire  [4:0] cps_reg,       // register number (word)
	input  wire [15:0] cpsb_rdata,
	// Sound latches: [0] the command, [1] the fade timer
	output wire  [1:0] snd_latch_we,
	output wire  [7:0] snd_latch_data,
	// The QSound board
	input  wire        qsound,
	input  wire        qs_rom_raw,    // $F00000 reads the Z80 program (otherwise 0)
	input  wire  [7:0] in2,           // players 3 and 4
	input  wire  [7:0] in3,
	output wire [14:0] q_rom_addr,    // the byte of the Z80 program
	input  wire  [7:0] q_rom_q,       // one clock after the address
	output wire [12:0] q_ram_addr,    // [12]: 0 $F18000, 1 $F1E000
	output wire        q_ram_we,
	output wire        q_access,      // the memory shared with the Z80 is on the bus (CPS1_qsound_bus)
	input  wire        q_ready,
	input  wire        tick_4m,       // the two edges of the 4 MHz of the video chip, one clock each
	input  wire        tick_4m_b,
	output wire        bus_own_wait,  // the QSound board answers this cycle, in its own time
	input  wire  [7:0] q_ram_q,       // one clock after the address
	output wire        eep_wr,        // one write of the low byte of $F1C006, or $80017A (a level for the whole write)
	input  wire        eep_do
);

	// ─── Region detect ───────────────────────────────────────────────────────
	// The acknowledge cycle puts $FFFFFx on the address bus, where this board has its work RAM: it must not be decoded.
	wire        bus_active = ~bus_asn & ~bus_iack;
	wire  [7:0] page = bus_addr[23:16];
	wire [15:0] off  = {bus_addr[15:1], 1'b0};

	wire is_rom  = bus_active && (page[7:6] == 2'b00);
	wire is_io   = bus_active && (page == 8'h80);
	wire is_vram = bus_active && (page >= 8'h90) && (page <= 8'h92);
	wire is_ram  = bus_active && (page == 8'hFF);
	// QSound
	wire is_qrom = bus_active && qsound && (page == 8'hF0);
	wire is_qram = bus_active && qsound && (page == 8'hF1) && ((off[15:13] == 3'b100) || (off[15:13] == 3'b111));
	wire is_qio  = bus_active && qsound && (page == 8'hF1) && (off[15:3] == 13'h1800);   // $F1C000-$F1C007

	wire is_in1  = is_io && (off <  16'h0008);
	wire is_sys  = is_io && (off >= 16'h0018) && (off < 16'h0020);
	wire is_cpsa = is_io && (off >= 16'h0100) && (off < 16'h0140);
	wire is_cpsb = is_io && (off[15:6] == (cpsb_high ? 10'h007 : 10'h005));
	wire is_eep3 = is_cpsb && pang3 && (off[5:1] == 5'h1D);              // $80017A
	wire is_dial = is_io && dial_inputs && (off[15:5] == 11'h002);      // $800040-$80005F
	wire is_snd0 = is_io && (off >= 16'h0180) && (off < 16'h0188);
	wire is_snd1 = is_io && (off >= 16'h0188) && (off < 16'h0190);

	// ─── Program ROM ─────────────────────────────────────────────────────────
	assign main_rom_addr = {2'b00, bus_addr[21:1], 1'b0};
	assign main_rom_req  = is_rom & bus_rnw;
	// Pang! 3: each bit of the byte turns some bits of the result (MAME's init_pang3)
	wire [7:0] s = main_rom_rdata[7:0];
	wire [7:0] main_rom_low = (pang3 && (bus_addr[23:19] == 5'b00001))
		? {~s[7], ~s[3] ^ s[4], s[1], ~s[3], s[6] ^ ~s[7], s[0] ^ s[5], s[5], s[1] ^ s[2]} : s;

	// ─── Writes ──────────────────────────────────────────────────────────────
	wire write = bus_active & ~bus_rnw & (|(~bus_dsn));
	assign mem_addr  = bus_addr[17:1];
	assign mem_wdata = bus_wdata;
	assign mem_be    = ~bus_dsn;
	assign ram_we    = is_ram & write;
	wire   is_rtc    = is_ram & ganbare & (off[15:4] == 12'hFFF);
	assign rtc_we    = is_rtc & write & ~bus_dsn[0];
	assign vram_wr   = is_vram & write;
	assign vram_rd   = is_vram & bus_rnw;

	assign coin_we   = is_io & (off[15:3] == 13'h0006) & write & ~bus_dsn[1];
	assign cpsa_we   = is_cpsa & write;
	assign cpsb_we   = is_cpsb & ~is_eep3 & write;
	assign cps_reg   = bus_addr[5:1];
	assign dial_clear = {is_dial & (off[4:0] == 5'h08) & write & ~bus_dsn[0], is_dial & (off[4:0] == 5'h00) & write & ~bus_dsn[0]};

	// The sound command takes the low byte of the word, or the high one when only that is written; the fade
	// timer takes the low byte only.
	assign snd_latch_we   = {is_snd1 & write & ~bus_dsn[0] & ~qsound, is_snd0 & write & ~qsound};
	assign snd_latch_data = ~bus_dsn[0] ? bus_wdata[7:0] : bus_wdata[15:8];

	// QSound: the Z80 program and the shared RAMs (one byte per word), the EEPROM
	assign q_rom_addr = bus_addr[15:1];
	assign q_ram_addr = {off[13], bus_addr[12:1]};
	assign q_ram_we   = is_qram & write & ~bus_dsn[0] & q_ready;
	assign q_access   = is_qrom | is_qram;
	assign bus_own_wait = is_qrom | is_qram | is_qio;
	// The controls and the EEPROM: the access is seen at one edge of the 4 MHz and ends at the other. (Measured on a board: a
	// loop of sixteen reads takes 207 clocks, 69 whole cycles of 4 MHz. Seen at the edge it ends at, it would take 210.)
	reg  qio_seen, qio_ready;
	always @(posedge clk)
		if (reset | ~is_qio) begin
			qio_seen  <= 1'b0;
			qio_ready <= 1'b0;
		end else begin
			if (tick_4m_b)          qio_seen  <= 1'b1;
			if (tick_4m & qio_seen) qio_ready <= 1'b1;
		end
	assign eep_wr     = ((is_qio & (bus_addr[2:1] == 2'd3)) | is_eep3) & write & ~bus_dsn[0];

	// ─── Read mux, chip select, busy ─────────────────────────────────────────
	// system inputs and DIP switches: one byte per word, in the high byte
	reg [7:0] sys_byte;
	always @(*) begin
		case (bus_addr[2:1])
			2'd0:    sys_byte = in0;
			2'd1:    sys_byte = (qsound | pang3) ? 8'hFF : dsw[7:0];
			2'd2:    sys_byte = (qsound | pang3) ? 8'hFF : dsw[15:8];
			default: sys_byte = pang3 ? 8'hFF : qsound ? {4'hF, dsw[19], 3'h7} : dsw[23:16];   // QSound: only Freeze (bit 3) is a switch
		endcase
	end

	always @(*) begin
		bus_rdata = 16'hFFFF;
		bus_cs    = 1'b0;
		bus_busy  = 1'b0;

		if (is_rom) begin
			bus_rdata = {main_rom_rdata[15:8], main_rom_low};
			bus_cs    = 1'b1;
			bus_busy  = bus_rnw & ~main_rom_ready;
		end
		else if (is_vram) begin
			bus_rdata = vram_rdata;
			bus_cs    = 1'b1;
			bus_busy  = vram_busy;
		end
		else if (is_ram) begin
			bus_rdata = {ram_rdata[15:8], is_rtc ? rtc_q : ram_rdata[7:0]};
			bus_cs    = 1'b1;
		end
		else if (is_qrom) begin
			bus_rdata = qs_rom_raw ? {8'hFF, q_rom_q} : 16'h0000;
			bus_cs    = 1'b1;
			bus_busy  = ~q_ready;
		end
		else if (is_qram) begin
			bus_rdata = {8'hFF, q_ram_q};
			bus_cs    = 1'b1;
			bus_busy  = ~q_ready;
		end
		else if (is_qio) begin
			bus_cs   = 1'b1;
			bus_busy = ~qio_ready;
			case (bus_addr[2:1])
				2'd0:    bus_rdata = {8'h00, in2};
				2'd1:    bus_rdata = {8'h00, in3};
				2'd3:    bus_rdata = {15'd0, eep_do};
				default: bus_rdata = 16'hFFFF;
			endcase
		end
		else if (bus_active) begin
			bus_cs = 1'b1;
			if (is_in1)       bus_rdata = in1;
			else if (is_sys)  bus_rdata = {sys_byte, 8'hFF};
			else if (is_eep3) bus_rdata = {15'd0, eep_do};
			else if (is_cpsb) bus_rdata = cpsb_rdata;
			else if (is_dial)
				case (off[4:0])
					5'h12:   bus_rdata = {8'hFF, dial_x[7:0]};
					5'h14:   bus_rdata = {8'hFF, 4'h0, dial_x[11:8]};
					5'h1A:   bus_rdata = {8'hFF, dial_y[7:0]};
					5'h1C:   bus_rdata = {8'hFF, 4'h0, dial_y[11:8]};
					default: bus_rdata = 16'hFFFF;
				endcase
		end
	end

endmodule
