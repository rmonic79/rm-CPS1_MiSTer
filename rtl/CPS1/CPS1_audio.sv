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

/*  The sound board of the CPS1 (MAME cps1.cpp by Paul Leaman, BSD-3-Clause; sub_map): a Z80, a YM2151 and an MSM6295.

      Z80 (rmZ80) and YM2151 (rmYM2151) at 3.579545 MHz, MSM6295 (rmMSM6295) at 1 MHz.

    Z80 memory map:
      $0000-$7FFF  ROM, the first 32 KB of the file
      $8000-$BFFF  ROM, one of two banks of 16 KB (the bank is bit 0 of $F004)
      $D000-$D7FF  RAM, 2 KB
      $F000-$F001  YM2151
      $F002        MSM6295
      $F004        ROM bank (write)
      $F006        pin 7 of the MSM6295 (write, bit 0): 1 = 7575 Hz samples, 0 = 6061 Hz
      $F008        sound command from the 68000 (read)
      $F00A        fade timer from the 68000 (read)

    The interrupt of the Z80 is the IRQ line of the YM2151; the bus reads $FF in the acknowledge cycle.
    The output is mono: the two sides of the YM2151 at 0.35 each and the MSM6295 at 0.30, as MAME mixes them.

    The QSound board (qsound high; MAME cps1.cpp, qsound_sub_map): the Z80 at 8 MHz, with the Kabuki decryption on
    $0000-$7FFF (CPS1_kabuki: opcode fetches and data reads decrypted differently; the opcode fetches elsewhere read $00, as
    MAME's opcode map has nothing there), and the DL-1425 (CPS1_qsound) in place of the YM2151 and the MSM6295.
      $0000-$7FFF  ROM, the first 32 KB of the file
      $8000-$BFFF  ROM, one of six banks of 16 KB from $8000 of the file ($D003, bits 3-0; 6 and up select bank 0)
      $C000-$CFFF  RAM shared with the 68000 ($F18000-$F19FFF, low bytes)
      $D000-$D002  DL-1425: data high, data low, address (write)
      $D003        ROM bank (write)
      $D007        DL-1425 ready, bit 7 (read)
      $F000-$FFFF  RAM shared with the 68000 ($F1E000-$F1FFFF, low bytes)
    Unmapped reads give $00, as in MAME. The interrupt is a 250 Hz timer (8 MHz / 32000), held until the acknowledge.
    The output is stereo, the two channels of the DL-1425 as they are.
*/

module CPS1_audio #(
	// savestate: indices of the sections on the ssbus
	parameter SS_IDX_ZRAM  = -1,
	parameter SS_IDX_AMISC = -1,
	parameter SS_IDX_Z80   = -1,
	parameter SS_IDX_OKI   = -1,
	parameter SS_IDX_YM    = -1,
	parameter SS_IDX_QRAM  = -1,
	parameter SS_IDX_QSND  = -1
) (
	input  wire        clk,
	input  wire        reset,
	input  wire        pause,

	// ROM download (ioctl): the Z80 program is kept here, in block RAM
	input  wire        ioctl_download,
	input  wire        ioctl_wr,
	input  wire [15:0] ioctl_index,
	input  wire [26:0] ioctl_addr,
	input  wire [15:0] ioctl_dout,

	// The two latches written by the 68000: [0] the sound command, [1] the fade timer
	input  wire  [1:0] latch_we,
	input  wire  [7:0] latch_data,

	// Phrase ROM of the MSM6295 (SDRAM)
	output wire [17:0] oki_rom_addr,
	input  wire  [7:0] oki_rom_data,
	input  wire        oki_rom_ok,

	// The QSound board
	input  wire        qsound,
	input  wire        busreq_n,           // the 68000 wants the memory shared with the Z80 (CPS1_qsound_bus)
	output wire        busack_n,
	input  wire [31:0] kb_swap_key1,
	input  wire [31:0] kb_swap_key2,
	input  wire [15:0] kb_addr_key,
	input  wire  [7:0] kb_xor_key,
	// its sample ROM (SDRAM), in bytes: the address with qs_rom_req (one clock), the byte with qs_rom_valid (one clock)
	output wire        qs_rom_req,
	output wire [23:0] qs_rom_addr,
	input  wire        qs_rom_valid,
	input  wire  [7:0] qs_rom_data,
	// the side of the 68000: the Z80 program as it is in the file ($F00000, bytes 0-$7FFF), the shared RAMs
	input  wire [14:0] m68_rom_addr,
	output wire  [7:0] m68_rom_q,          // one clock after the address
	input  wire [12:0] m68_ram_addr,       // [12]: 0 the RAM at $C000 of the Z80, 1 the one at $F000
	input  wire        m68_ram_we,
	input  wire  [7:0] m68_ram_wdata,
	output reg   [7:0] m68_ram_q,          // one clock after the address

	// OSD volumes (Q4.4: 16 = 100%, 32 = 200%, 0 = mute)
	input  wire  [5:0] fm_vol_q44,
	input  wire  [5:0] oki_vol_q44,
	input  wire  [5:0] qs_vol_q44,
	input  wire  [1:0] oki_board,          // whose filter on the MSM6295 (CPS1_mixer): 0 new board, 1 old board, 2 none

	// Audio output, signed 16 bits: the same on the two sides, the two channels of the QSound board
	output reg signed [15:0] audio_l,
	output reg signed [15:0] audio_r,

	// Savestate: Z80 RAM, registers of the board, rmZ80, rmMSM6295 and YM2151 states; on the QSound boards the shared RAMs
	// and the DL-1425 with its board.
	// The transfer happens in the savestate pause, chips stopped.
	ssbus_if.slave     ss_zram,
	ssbus_if.slave     ss_amisc,
	ssbus_if.slave     ss_z80,
	ssbus_if.slave     ss_oki,
	ssbus_if.slave     ss_ym,
	ssbus_if.slave     ss_qram,
	ssbus_if.slave     ss_qsnd,
	input  wire        ss_restore_release   // one clock at the end of the savestate pause
);

	// ─── Clock enables from the 48 MHz, fractional, exact on average ─────────
	// Z80 at 3.579545 MHz = 315/88 MHz. rmZ80 advances half a T-state per pulse: (2 x 315/88) / 48 = 210/1408,
	// one pulse every 6 or 7 clocks (its contract: at least 2). The first pulse after reset is the middle of a
	// T-state, the second its end. The end-of-T-state pulses are cen_t (3.579545 MHz): the clock of the YM2151
	// and of the writes of the Z80 to the registers.
	// In pause the accumulator stops: no pulse is lost, so the half T-state of the Z80 and the clock of the
	// YM2151 stay in step across a pause.
	// QSound: the Z80 at 8 MHz, a half T-state every 3 clocks exactly.
	reg [10:0] cen_z80_acc = 11'd0;   // 0..1407 (QSound: 0..2)
	reg        cen_z80     = 1'b0;    // half T-state, to rmZ80
	reg        z80_half    = 1'b0;    // 0: the next pulse is the middle of a T-state, 1: its end
	reg        cen_t       = 1'b0;    // end of a T-state
	wire [11:0] cen_z80_nxt = {1'b0, cen_z80_acc} + 12'd210;
	wire [273:0] z80_ss_dout;         // rmZ80 state; [273] = half T-state (0: first half, 1: second)
	always @(posedge clk) begin
		if (reset) begin
			cen_z80_acc <= 11'd0;
			cen_z80     <= 1'b0;
			z80_half    <= 1'b0;
			cen_t       <= 1'b0;
		end else if (ss_restore_release) begin
			// savestate: continue from the half T-state of the restored rmZ80; the accumulator restarts from 0
			cen_z80_acc <= 11'd0;
			z80_half    <= z80_ss_dout[273];
			cen_z80     <= 1'b0;
			cen_t       <= 1'b0;
		end else begin
			cen_z80 <= 1'b0;
			cen_t   <= 1'b0;
			if (!pause && qsound) begin
				if (cen_z80_acc == 11'd2) begin
					cen_z80_acc <= 11'd0;
					cen_z80     <= 1'b1;
					z80_half    <= ~z80_half;
					if (z80_half) cen_t <= 1'b1;
				end else begin
					cen_z80_acc <= cen_z80_acc + 11'd1;
				end
			end else if (!pause) begin
				if (cen_z80_nxt >= 12'd1408) begin
					cen_z80_acc <= cen_z80_nxt[10:0] - 11'd1408;
					cen_z80     <= 1'b1;
					z80_half    <= ~z80_half;
					if (z80_half) cen_t <= 1'b1;
				end else begin
					cen_z80_acc <= cen_z80_nxt[10:0];
				end
			end
		end
	end

	// MSM6295 at 1 MHz: one pulse every 48 clocks
	reg [5:0] cen_oki_cnt = 6'd0;
	reg       cen_oki     = 1'b0;
	always @(posedge clk) begin
		if (reset || ss_restore_release) begin
			cen_oki_cnt <= 6'd0;
			cen_oki     <= 1'b0;
		end else begin
			cen_oki <= 1'b0;
			if (!pause) begin
				if (cen_oki_cnt == 6'd47) begin
					cen_oki_cnt <= 6'd0;
					cen_oki     <= 1'b1;
				end else begin
					cen_oki_cnt <= cen_oki_cnt + 6'd1;
				end
			end
		end
	end

	// ─── Z80 signals and address decode ──────────────────────────────────────
	wire [15:0] z80_addr;
	wire  [7:0] z80_dout;
	reg   [7:0] z80_din;
	wire        z80_mreq_n, z80_iorq_n, z80_rd_n, z80_wr_n, z80_m1_n;

	// QSound: one wait state in every opcode fetch. The loops measured on a board come out only with it: the idle loop of the
	// sound program lasts 44 clocks, not 40. WAIT is low until the end of T2: the sample in the wait state finds it high.
	reg  [1:0] m1_t;
	always @(posedge clk)
		if (reset | z80_m1_n)              m1_t <= 2'd0;
		else if (cen_t && (m1_t != 2'd2))  m1_t <= m1_t + 2'd1;
	wire z80_wait_n = ~(qsound & ~z80_m1_n & (m1_t != 2'd2));

	wire rom_cs = ~z80_mreq_n && (z80_addr[15:14] != 2'b11);        // $0000-$BFFF
	wire ram_cs = ~z80_mreq_n && (z80_addr[15:11] == 5'b11010) && !qsound;   // $D000-$D7FF
	wire io_cs  = ~z80_mreq_n && (z80_addr[15:4] == 12'hF00) && !qsound;     // $F000-$F00F
	// QSound
	wire qram_cs  = ~z80_mreq_n && qsound && ((z80_addr[15:12] == 4'hC) || (z80_addr[15:12] == 4'hF));
	wire qhost_cs = ~z80_mreq_n && qsound && (z80_addr[15:2] == 14'h3400) && (z80_addr[1:0] != 2'd3);   // $D000-$D002
	wire qbank_wr = ~z80_mreq_n && qsound && (z80_addr == 16'hD003) && !z80_wr_n;
	wire qrdy_cs  = ~z80_mreq_n && qsound && (z80_addr == 16'hD007);
	wire ym_cs      = io_cs && (z80_addr[3:1] == 3'b000);           // $F000, $F001
	wire oki_cs     = io_cs && (z80_addr[3:0] == 4'h2);
	wire bank_wr    = io_cs && (z80_addr[3:0] == 4'h4) && !z80_wr_n;
	wire pin7_wr    = io_cs && (z80_addr[3:0] == 4'h6) && !z80_wr_n;
	wire latch0_cs  = io_cs && (z80_addr[3:0] == 4'h8);
	wire latch1_cs  = io_cs && (z80_addr[3:0] == 4'hA);

	// ─── Registers of the board ──────────────────────────────────────────────
	wire [38:0] ss_am_out;   // values to restore
	wire        ss_am_ld;    // one clock: load them

	reg       rom_bank;      // bit 0 of $F004
	reg       oki_pin7;      // bit 0 of $F006
	reg [7:0] latch [0:1];   // written by the 68000
	// QSound: the ROM bank, the 250 Hz interrupt, the write to the DL-1425 already passed on in this WR
	reg  [2:0] q_bank;
	reg [14:0] q_irq_cnt;    // T-states, 0..31999
	reg        q_irq;
	reg        q_wr_seen;
	wire       iack_active = ~z80_m1_n && ~z80_iorq_n;
	always @(posedge clk) begin
		if (reset) begin
			rom_bank  <= 1'b0;
			oki_pin7  <= 1'b1;
			latch[0]  <= 8'd0;
			latch[1]  <= 8'd0;
			q_bank    <= 3'd0;
			q_irq_cnt <= 15'd0;
			q_irq     <= 1'b0;
		end else if (ss_am_ld) begin
			rom_bank  <= ss_am_out[0];
			oki_pin7  <= ss_am_out[1];
			latch[0]  <= ss_am_out[9:2];
			latch[1]  <= ss_am_out[17:10];
			q_bank    <= ss_am_out[21:19];
			q_irq_cnt <= ss_am_out[36:22];
			q_irq     <= ss_am_out[37];
		end else begin
			if (cen_t && bank_wr) rom_bank <= z80_dout[0];
			if (cen_t && pin7_wr) oki_pin7 <= z80_dout[0];
			if (latch_we[0]) latch[0] <= latch_data;
			if (latch_we[1]) latch[1] <= latch_data;
			// MAME's qsound_banksw_w: banks 6 and up are past the end of the ROM and select bank 0
			if (cen_t && qbank_wr) q_bank <= (z80_dout[3:0] < 4'd6) ? z80_dout[2:0] : 3'd0;
			if (qsound && cen_t) begin
				if (q_irq_cnt == 15'd31999) begin q_irq_cnt <= 15'd0; q_irq <= 1'b1; end
				else q_irq_cnt <= q_irq_cnt + 15'd1;
			end
			if (iack_active) q_irq <= 1'b0;                 // HOLD_LINE: released by the acknowledge
		end
	end

	// ─── Z80 ROM, 128 KB, in two block RAMs of 64K bytes (even and odd addresses of the file) ─────────
	// The file has the first 32 KB at $0000 and the banks from $8000: two of 16 KB (YM2151 boards, 64 KB in all), six on the
	// QSound boards (128 KB). Port A: the Z80. Port B: the download, then the 68000 of the QSound boards ($F00000).
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_rom_lo [0:65535];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_rom_hi [0:65535];
	reg [7:0] z80_rom_lo_q, z80_rom_hi_q, m68_rom_lo_q, m68_rom_hi_q;

	// the words of the download taken in one clock (address, data and strobe together), written in the next
	reg        z80_rom_dl_wr, qs_prog_we;
	reg [26:0] dl_a;
	reg [15:0] dl_d;
	always @(posedge clk) begin
		z80_rom_dl_wr <= ioctl_download && ioctl_wr && (ioctl_index == 16'd0) && (ioctl_addr >= 27'hC00000) && (ioctl_addr < 27'hC20000);
		qs_prog_we    <= ioctl_download && ioctl_wr && (ioctl_index == 16'd0) && (ioctl_addr >= 27'hC20000) && (ioctl_addr < 27'hC22000);
		dl_a          <= ioctl_addr;
		dl_d          <= ioctl_dout;
	end

	wire [16:0] z80_rom_byte_addr = !z80_addr[15] ? {1'b0, z80_addr}
	                              : qsound ? {3'd2 + q_bank, z80_addr[13:0]}
	                              :          {2'b01, rom_bank, z80_addr[13:0]};
	wire [15:0] rom_b_addr = z80_rom_dl_wr ? dl_a[16:1] : {2'b00, m68_rom_addr[14:1]};

	reg z80_addr_lsb_d, m68_addr_lsb_d;
	always @(posedge clk) begin
		z80_rom_lo_q   <= z80_rom_lo[z80_rom_byte_addr[16:1]];
		z80_rom_hi_q   <= z80_rom_hi[z80_rom_byte_addr[16:1]];
		z80_addr_lsb_d <= z80_rom_byte_addr[0];
	end
	always @(posedge clk) begin
		if (z80_rom_dl_wr) begin
			z80_rom_lo[rom_b_addr] <= dl_d[7:0];
			z80_rom_hi[rom_b_addr] <= dl_d[15:8];
		end
		m68_rom_lo_q   <= z80_rom_lo[rom_b_addr];
		m68_rom_hi_q   <= z80_rom_hi[rom_b_addr];
		m68_addr_lsb_d <= m68_rom_addr[0];
	end
	assign m68_rom_q = m68_addr_lsb_d ? m68_rom_hi_q : m68_rom_lo_q;

	wire [7:0] z80_rom_raw = z80_addr_lsb_d ? z80_rom_hi_q : z80_rom_lo_q;

	// Kabuki: the first 32 KB of the QSound boards; an opcode fetch elsewhere reads $00 (MAME's opcode map)
	wire [7:0] z80_rom_dec;
	CPS1_kabuki u_kabuki (
		.swap_key1(kb_swap_key1), .swap_key2(kb_swap_key2), .addr_key(kb_addr_key), .xor_key(kb_xor_key),
		.addr(z80_addr), .opcode(~z80_m1_n), .din(z80_rom_raw), .dout(z80_rom_dec)
	);
	wire [7:0] z80_rom_q = !qsound ? z80_rom_raw : !z80_addr[15] ? z80_rom_dec : z80_rom_raw;
	wire       q_op_unmapped = qsound && ~z80_m1_n && z80_addr[15];

	// The DL-1425 program: the first 8 KB of dl-1425.bin, at $C20000 of the file (qs_prog_we, dl_a, dl_d above)

	// ─── Z80 RAM, 2 KB ───────────────────────────────────────────────────────
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_ram [0:2047];
	reg [7:0] z80_ram_q;

	// synthesis translate_off
	integer z80_ram_init_i;
	initial begin
		for (z80_ram_init_i = 0; z80_ram_init_i < 2048; z80_ram_init_i = z80_ram_init_i + 1)
			z80_ram[z80_ram_init_i] = 8'h00;
	end
	// synthesis translate_on

	// savestate: the adaptor takes the RAM port during the transfer (Z80 stopped)
	wire        zram_we;
	wire [10:0] zram_addr;
	wire  [7:0] zram_wdata;
	ss_ram_adaptor #(.WIDTH(8), .WIDTHAD(11), .SS_IDX(SS_IDX_ZRAM)) u_ss_zram (
		.clk(clk),
		.wren_in(ram_cs && !z80_wr_n), .addr_in(z80_addr[10:0]), .wdata_in(z80_dout),
		.wren_out(zram_we), .addr_out(zram_addr), .wdata_out(zram_wdata),
		.q_in(z80_ram_q),
		.ssbus(ss_zram)
	);

	always @(posedge clk) begin
		if (zram_we) z80_ram[zram_addr] <= zram_wdata;
		z80_ram_q <= z80_ram[zram_addr];
	end

	// ─── QSound: the RAMs shared with the 68000, 2 x 4 KB in one block RAM of 8 KB ─────────────
	// Port A: the Z80 ($C000 -> 0, $F000 -> $1000), with the savestate adaptor in front (Z80 stopped during the transfer).
	// Port B: the 68000 (low bytes of $F18000-$F19FFF and $F1E000-$F1FFFF).
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] qram [0:8191];
	reg  [7:0]  qram_q;
	wire        qram_we_a;
	wire [12:0] qram_addr_a;
	wire  [7:0] qram_wdata_a;
	// synthesis translate_off
	integer qram_init_i;
	initial begin
		for (qram_init_i = 0; qram_init_i < 8192; qram_init_i = qram_init_i + 1)
			qram[qram_init_i] = 8'h00;
	end
	// synthesis translate_on
	ss_ram_adaptor #(.WIDTH(8), .WIDTHAD(13), .SS_IDX(SS_IDX_QRAM)) u_ss_qram (
		.clk(clk),
		.wren_in(qram_cs && !z80_wr_n), .addr_in({z80_addr[13], z80_addr[11:0]}), .wdata_in(z80_dout),
		.wren_out(qram_we_a), .addr_out(qram_addr_a), .wdata_out(qram_wdata_a),
		.q_in(qram_q),
		.ssbus(ss_qram)
	);
	always @(posedge clk) begin
		if (qram_we_a) qram[qram_addr_a] <= qram_wdata_a;
		qram_q <= qram[qram_addr_a];
	end
	always @(posedge clk) begin
		if (m68_ram_we) qram[m68_ram_addr] <= m68_ram_wdata;
		m68_ram_q <= qram[m68_ram_addr];
	end

	// ─── QSound: the DL-1425 ─────────────────────────────────────────────────
	// The Z80 writes it once per WR: at the first clock of the window, not again in the same window.
	always @(posedge clk) begin
		if (reset)                               q_wr_seen <= 1'b0;
		else if (ss_am_ld)                       q_wr_seen <= ss_am_out[38];
		else if (z80_wr_n)                       q_wr_seen <= 1'b0;
		else if (qhost_cs)                       q_wr_seen <= 1'b1;
	end
	wire        qs_host_wr = qhost_cs & ~z80_wr_n & ~q_wr_seen;
	wire  [7:0] qs_host_dout;
	wire signed [15:0] qs_left, qs_right;

	// savestate of the DL-1425 and of its board: one ssbus slave, 32-bit words
	wire [11:0] qs_ss_addr;
	wire [31:0] qs_ss_wdata, qs_ss_rdata;
	wire        qs_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_QSND), .AW(12)) u_ss_qsnd (
		.clk(clk), .rst(reset),
		.ss_addr(qs_ss_addr), .ss_wdata(qs_ss_wdata), .ss_we(qs_ss_we), .ss_rdata(qs_ss_rdata),
		.ssbus(ss_qsnd)
	);

	CPS1_qsound u_qsound (
		.clk(clk), .reset(reset | ~qsound), .pause(pause),
		.prog_we(qs_prog_we), .prog_addr(dl_a[12:1]), .prog_data(dl_d),
		.host_wr(qs_host_wr), .host_addr(z80_addr[1:0]), .host_din(z80_dout), .host_dout(qs_host_dout),
		.rom_req(qs_rom_req), .rom_addr(qs_rom_addr), .rom_valid(qs_rom_valid), .rom_data(qs_rom_data),
		.left(qs_left), .right(qs_right), .sample(),
		.ss_addr(qs_ss_addr), .ss_wdata(qs_ss_wdata), .ss_we(qs_ss_we), .ss_rdata(qs_ss_rdata)
	);

	// ─── YM2151 (rmYM2151) ───────────────────────────────────────────────────
	// The chip takes a write at the first cen_t of the WR window and not again in the same window.
	reg ym_wr_seen = 1'b0;
	always @(posedge clk) begin
		if (reset)                           ym_wr_seen <= 1'b0;
		else if (ss_am_ld)                   ym_wr_seen <= ss_am_out[18];
		else if (z80_wr_n)                   ym_wr_seen <= 1'b0;   // WR released: armed again
		else if (cen_t & ym_cs & ~z80_wr_n)  ym_wr_seen <= 1'b1;   // the YM2151 has just taken it
	end
	wire ym_wr_n = z80_wr_n | ym_wr_seen;

	// savestate of the chip: its own words (32 bits), one ssbus slave
	wire  [9:0] ym_ss_addr;
	wire [31:0] ym_ss_wdata, ym_ss_rdata;
	wire        ym_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_YM), .AW(10)) u_ss_ym (
		.clk(clk), .rst(reset),
		.ss_addr(ym_ss_addr), .ss_wdata(ym_ss_wdata), .ss_we(ym_ss_we), .ss_rdata(ym_ss_rdata),
		.ssbus(ss_ym)
	);

	// cen = the clock of the chip; the two sides have the scale of the chip (16 bits, saturated)
	wire  [7:0] ym_dout;
	wire        ym_irq_n;
	wire [15:0] ym_left, ym_right;
	rmYM2151 #(.MODEL("YM2151"), .HAS_SSG(1'b0), .HAS_SS(1'b1)) u_ym (
		.clk         (clk),
		.rst         (reset),
		.cen         (cen_t & ~qsound),   // stopped on the QSound boards
		.din         (z80_dout),
		.addr        ({1'b0, z80_addr[0]}),
		.cs_n        (~ym_cs),
		.wr_n        (ym_wr_n),
		.dout        (ym_dout),
		.irq_n       (ym_irq_n),
		.ct1         (),
		.ct2         (),
		.ioa_in      (8'h00),
		.iob_in      (8'h00),
		.ioa_out     (),
		.iob_out     (),
		.ioa_oe      (),
		.iob_oe      (),
		.psg_a       (),
		.psg_b       (),
		.psg_c       (),
		.psg_lvl_a   (),
		.psg_lvl_b   (),
		.psg_lvl_c   (),
		.psg_snd     (),
		.fm_snd      (),
		.snd         (),
		.snd_left    (ym_left),
		.snd_right   (ym_right),
		.snd_sample  (),
		.adpcma_addr (),
		.adpcma_bank (),
		.adpcma_roe_n(),
		.adpcma_data (8'h00),
		.rhy_start   (144'd0),
		.rhy_end     (144'd0),
		.adpcmb_addr (),
		.adpcmb_roe_n(),
		.adpcmb_data (8'h00),
		.ch_vol      (112'd0),
		.ss_addr     (ym_ss_addr),
		.ss_wdata    (ym_ss_wdata),
		.ss_we       (ym_ss_we),
		.ss_rdata    (ym_ss_rdata)
	);

	// ─── MSM6295 (rmMSM6295) ─────────────────────────────────────────────────
	// Parameters: the predictor saturates, attenuations 9..15 are silent.
	localparam rmOKIADPCM_pkg::att_tbl_t OKI_ATT_MAME = rmOKIADPCM_pkg::P6295_ATT_NUM_DFLT &
		{{(7*rmOKIADPCM_pkg::ATT_VW){1'b0}}, {(9*rmOKIADPCM_pkg::ATT_VW){1'b1}}};
	wire  [3:0] oki_busy;              // bit 0 = channel 1
	// the sum of the four voices before the 12-bit limit of the DAC output: signed, 0 at rest, 12 bits per voice
	// on 14 bits, so voices that play together are not clipped
	wire signed [13:0] oki_sound;
	wire  [7:0] oki_dout = {4'hF, oki_busy};

	// savestate of the chip: its own words (32 bits), one ssbus slave
	localparam int OKI_SS_AW = rmOKIADPCM_pkg::ss_aw(rmOKIADPCM_pkg::ss_nwords(rmOKIADPCM_pkg::ss_build(
		rmOKIADPCM_pkg::V6295, 4, rmOKIADPCM_pkg::w_acc_of(rmOKIADPCM_pkg::M4), 0, 1'b0, 1'b0, 1'b0)));
	wire [OKI_SS_AW-1:0] oki_ss_addr;
	wire          [31:0] oki_ss_wdata, oki_ss_rdata;
	wire                 oki_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_OKI), .AW(OKI_SS_AW)) u_ss_oki (
		.clk(clk), .rst(reset),
		.ss_addr(oki_ss_addr), .ss_wdata(oki_ss_wdata), .ss_we(oki_ss_we), .ss_rdata(oki_ss_rdata),
		.ssbus(ss_oki)
	);

	// Chip select from the address only: the chip takes a write at the rising edge of WR with CS still low. In
	// rmZ80 MREQ rises in the same clock as WR, so a CS with MREQ in it would rise together with WR and every write
	// would be lost. The address stays until the next cycle; the write strobe keeps MREQ.
	wire oki_sel = (z80_addr == 16'hF002) && !qsound;

	rmMSM6295 #(.P_OVF(rmOKIADPCM_pkg::SAT), .P6295_ATT_NUM(OKI_ATT_MAME)) u_oki (
		.clk(clk), .cen(cen_oki & ~qsound), .rst(reset),
		.ss(oki_pin7),
		.ibus_in(z80_dout), .ibus_out(oki_busy), .ibus_oe(),
		.cs_n(~oki_sel), .wr_n(~(oki_cs & ~z80_wr_n)), .rd_n(~(oki_cs & ~z80_rd_n)),
		.res_pin(1'b1),
		.rom_addr(oki_rom_addr), .rom_data(oki_rom_data), .rom_ok(oki_rom_ok),
		.snd(), .snd_mix(oki_sound), .snd_sample(),
		.ss_addr(oki_ss_addr), .ss_wdata(oki_ss_wdata), .ss_we(oki_ss_we), .ss_rdata(oki_ss_rdata),
		.tap_pred(), .tap_idx(), .tap_scur(), .tap_nib(), .tap_stb()
	);

	// savestate of the registers of the board: ROM bank [0], pin 7 [1], the two latches [17:2], YM write seen [18];
	// QSound: ROM bank [21:19], interrupt timer [36:22] and line [37], DL-1425 write seen [38]
	auto_save_adaptor #(.N_BITS(39), .SS_IDX(SS_IDX_AMISC)) u_ss_amisc (
		.clk(clk), .ssbus(ss_amisc),
		.bits_in({q_wr_seen, q_irq, q_irq_cnt, q_bank, ym_wr_seen, latch[1], latch[0], oki_pin7, rom_bank}),
		.bits_out(ss_am_out),
		.bits_wr(ss_am_ld)
	);

	// ─── Z80 data in ─────────────────────────────────────────────────────────
	always @(*) begin
		if (iack_active)        z80_din = 8'hFF;
		else if (q_op_unmapped) z80_din = 8'h00;
		else if (rom_cs)        z80_din = z80_rom_q;
		else if (ram_cs)        z80_din = z80_ram_q;
		else if (ym_cs)         z80_din = ym_dout;
		else if (oki_cs)        z80_din = oki_dout;
		else if (latch0_cs)     z80_din = latch[0];
		else if (latch1_cs)     z80_din = latch[1];
		else if (qram_cs)       z80_din = qram_q;
		else if (qrdy_cs)       z80_din = qs_host_dout;
		else                    z80_din = qsound ? 8'h00 : 8'hFF;
	end

	// ─── Z80 (rmZ80) ─────────────────────────────────────────────────────────
	// cen = one pulse per half T-state; in pause no pulse arrives. Savestate: the whole state in one clock
	// (ss_load, with cen = 0 around it: the savestate pause), through an auto_save_adaptor of 274 bits.
	wire [273:0] z80_ss_din;
	wire         z80_ss_load;
	auto_save_adaptor #(.N_BITS(274), .SS_IDX(SS_IDX_Z80)) u_ss_z80 (
		.clk(clk), .ssbus(ss_z80),
		.bits_in(z80_ss_dout), .bits_out(z80_ss_din), .bits_wr(z80_ss_load)
	);

	rmZ80 u_z80 (
		.clk      (clk),
		.cen      (cen_z80),
		.rst      (reset),   // asynchronous, active high
		.addr     (z80_addr),
		.data_in  (z80_din),
		.data_out (z80_dout),
		.data_oe  (),
		.mreq_n   (z80_mreq_n),
		.iorq_n   (z80_iorq_n),
		.rd_n     (z80_rd_n),
		.wr_n     (z80_wr_n),
		.rfsh_n   (),
		.m1_n     (z80_m1_n),
		.halt_n   (),
		.wait_n   (z80_wait_n),
		.busreq_n (busreq_n | ~qsound),
		.busack_n (busack_n),
		.int_n    (qsound ? ~q_irq : ym_irq_n),
		.nmi_n    (1'b1),
		.ss_load  (z80_ss_load),
		.ss_din   (z80_ss_din),
		.ss_dout  (z80_ss_dout)
	);

	// ─── Mixer ───────────────────────────────────────────────────────────────
	wire signed [15:0] mono;
	CPS1_mixer u_mixer (
		.clk(clk), .reset(reset), .ym_left(ym_left), .ym_right(ym_right), .oki(oki_sound), .board(oki_board),
		.fm_vol(fm_vol_q44), .oki_vol(oki_vol_q44), .mono(mono)
	);

	// QSound: each channel through its OSD volume (Q4.4). The DL-1425 keeps room for its 16 voices and plays 5.2 dB below the CPS1
	// games (the median of fifteen, in their loud parts, against Cadillacs and Dinosaurs): x 29/16 puts it level with them.
	reg         [10:0] qs_gain;            // Q3.8
	reg  signed [27:0] qs_l_v, qs_r_v;
	always @(posedge clk) begin
		qs_gain <= qs_vol_q44 * 5'd29;
		qs_l_v  <= qs_left  * $signed({1'b0, qs_gain});
		qs_r_v  <= qs_right * $signed({1'b0, qs_gain});
	end
	wire signed [19:0] qs_l = qs_l_v[27:8];
	wire signed [19:0] qs_r = qs_r_v[27:8];

	always @(posedge clk) begin
		if (reset) begin
			audio_l <= 16'sd0;
			audio_r <= 16'sd0;
		end else if (qsound) begin
			audio_l <= (qs_l > 20'sd32767) ? 16'sh7FFF : (qs_l < -20'sd32768) ? 16'sh8000 : qs_l[15:0];
			audio_r <= (qs_r > 20'sd32767) ? 16'sh7FFF : (qs_r < -20'sd32768) ? 16'sh8000 : qs_r[15:0];
		end else begin
			audio_l <= mono;
			audio_r <= mono;
		end
	end

endmodule
