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

// CPS1_main_top — the game side of the core: the 68000 with its memory map, the work RAM and the video RAM,
// the CPS-A and CPS-B registers, the sound board and the savestate.
//
// What changes from game to game (the address of the CPS-B registers, the ID and the multiplier of the chip, the
// extra input ports, the clock of the 68000) comes from the board bytes of the MRA (CPS1_config).

module CPS1_main_top
(
	input  wire          clk,
	input  wire          reset,
	input  wire          pause,
	// the board of the game (CPS1_config)
	input  wire [2175:0] cfg,
	input  wire [1023:0] xcfg,         // the QSound board, bytes 272-399
	input  wire          cpu_12mhz,
	// inputs, active low
	input  wire   [15:0] in1,          // players 1 (low byte) and 2
	input  wire    [7:0] in0,          // coins, start buttons, service, test
	input  wire    [7:0] in2,          // extra port 2
	input  wire    [7:0] in3,          // extra port 3
	input  wire          dial_inputs,  // the two dials of Forgotten Worlds (CPS1_dials)
	input  wire   [11:0] dial_x, dial_y,
	output wire    [1:0] dial_clear,
	input  wire          cpsb_high,    // the CPS-B registers at $8001C0
	input  wire          pang3,        // the board of Pang! 3
	input  wire          ganbare,      // the board of Ganbare! Marine Kun
	input  wire          raster_irq,   // its raster interrupt: one clock
	input  wire   [23:0] dsw,          // DIP switch banks A, B, C
	// program ROM (SDRAM, through the cache)
	input  wire   [15:0] main_rom_rdata,
	input  wire          main_rom_ready,
	output wire   [23:0] main_rom_addr,
	output wire          main_rom_req,
	// vertical blank of the raster: its start is the interrupt of the board
	input  wire          vblank_in,
	// the raster: the CPS-A takes the bus of the 68000 on its lines (CPS1_bus_request)
	input  wire          ce_pix,
	input  wire    [9:0] hpos,
	input  wire    [9:0] vpos,
	// ROM download (the Z80 program goes to the sound board)
	input  wire          ioctl_download,
	input  wire          ioctl_wr,
	input  wire   [15:0] ioctl_index,
	input  wire   [26:0] ioctl_addr,
	input  wire   [15:0] ioctl_dout,
	// to the video: the registers
	output wire  [511:0] cpsa_regs,    // CPS-A register n at [16*n +: 16]
	output wire  [511:0] cpsb_regs,    // CPS-B register n at [16*n +: 16]
	output wire          cpsa_wr,      // a write of the 68000 to CPS-A register cps_wr_reg is in progress
	output wire    [4:0] cps_wr_reg,
	output wire          vram_writing, // a write of the 68000 to the video RAM is still on its way
	// video RAM (SDRAM, through the bridge): one access at a time
	output wire          vram_go,
	output wire          vram_m_we,
	output wire   [16:0] vram_m_addr,
	output wire   [15:0] vram_m_wdata,
	output wire    [1:0] vram_m_be,
	input  wire          vram_done,
	input  wire   [15:0] vram_m_rdata,
	// palette RAM of the CPS-B (3072 words), written and read by the video; here because the savestate keeps it
	input  wire          pal_we,
	input  wire   [11:0] pal_waddr,
	input  wire   [15:0] pal_wdata,
	input  wire   [11:0] pal_raddr,
	output wire   [15:0] pal_rdata,
	// writes to the work RAM {high, low byte}, the program's and a savestate's: for the camera of the CRT Rotate
	output wire    [1:0] wram_we,
	output wire   [14:0] wram_addr,
	output wire   [15:0] wram_wdata,
	// phrase ROM of the MSM6295
	output wire   [17:0] oki_rom_addr,
	input  wire    [7:0] oki_rom_data,
	input  wire          oki_rom_ok,
	// sample ROM of the QSound board, in bytes
	output wire          qs_rom_req,
	output wire   [23:0] qs_rom_addr,
	input  wire          qs_rom_valid,
	input  wire    [7:0] qs_rom_data,
	// OSD volumes (Q4.4)
	input  wire    [5:0] fm_vol_q44,
	input  wire    [5:0] oki_vol_q44,
	input  wire    [5:0] qs_vol_q44,
	input  wire    [1:0] oki_board,
	output wire signed [15:0] audio_l,
	output wire signed [15:0] audio_r,
	// Savestate: commands from savestate_ui, the slot, and the DDR3 that holds the slots
	input  wire          ss_save,      // pulse
	input  wire          ss_load,      // pulse
	input  wire    [4:0] ss_slot,
	// HDMI rotation: the writes of the rotated frame go to the DDR3 through the game side of the savestate gate.
	// rot_ddr_hold: a savestate is in progress, nothing may be emitted
	input  wire   [28:0] rot_ddr_addr,
	input  wire   [63:0] rot_ddr_din,
	input  wire    [7:0] rot_ddr_be,
	input  wire          rot_ddr_we,
	output wire          rot_ddr_busy,
	output wire          rot_ddr_hold,
	input  wire          DDRAM_BUSY,
	output wire    [7:0] DDRAM_BURSTCNT,
	output wire   [28:0] DDRAM_ADDR,
	input  wire   [63:0] DDRAM_DOUT,
	input  wire          DDRAM_DOUT_READY,
	output wire          DDRAM_RD,
	output wire   [63:0] DDRAM_DIN,
	output wire    [7:0] DDRAM_BE,
	output wire          DDRAM_WE
);

// ─── Savestate: one index per block of state on the ssbus ────────────────────
// The 68000 through m68k_ss_seq (stack pointer section), the RAMs through adaptors on their CPU port (CPU stopped
// during the transfer), the registers through auto_save_adaptor, the sound chips with their own savestate.
localparam SS_IDX_GLOBAL = 0;    // section of the 68000 savestate (m68k_ss_seq, one CPU: 2 words)
localparam SS_IDX_RAM    = 1;    // work RAM (32K words)
localparam SS_IDX_VRAM   = 2;    // video RAM (96K words, in the SDRAM)
localparam SS_IDX_REGS   = 3;    // CPS-A and CPS-B registers
localparam SS_IDX_ZRAM   = 4;    // Z80 RAM
localparam SS_IDX_AMISC  = 5;    // registers of the sound board
localparam SS_IDX_Z80    = 6;    // rmZ80 state
localparam SS_IDX_OKI    = 7;    // rmMSM6295 state
localparam SS_IDX_YM     = 8;    // YM2151 state
localparam SS_IDX_PAL    = 9;    // palette RAM
localparam SS_IDX_QRAM   = 10;   // QSound: the RAMs shared by the Z80 and the 68000
localparam SS_IDX_QSND   = 11;   // QSound: the DL-1425 and its board
localparam SS_IDX_EEP    = 12;   // QSound: the EEPROM
localparam SS_NSLAVES    = 13;
localparam SS_MS_COUNT   = 16;   // power of 2 >= SS_NSLAVES

ssbus_if ssbus();
ssbus_if ssb[SS_NSLAVES]();

// ─── Pause at a frame boundary ───────────────────────────────────────────────
// The pause asked by the user is taken at the rising edge of the vertical blank, so that it starts and ends on
// the same clock for the CPU and for the sound. The savestate pause (ss68_pause, from m68k_ss_seq) also rises
// at a frame boundary and is held for the whole savestate.
wire ss68_pause;
reg vblank_in_prev;
reg paused_safe_r;
always @(posedge clk) begin
	if (reset) begin
		vblank_in_prev <= 1'b0;
		paused_safe_r  <= 1'b0;
	end else begin
		vblank_in_prev <= vblank_in;
		if (ss68_pause & paused_safe_r)
			paused_safe_r <= 1'b1;                       // held for the whole savestate
		else if (vblank_in && !vblank_in_prev)
			paused_safe_r <= pause | ss68_pause;         // rise and fall only at a frame boundary
	end
end
wire paused_safe = paused_safe_r;

// end of the savestate pause: one clock, to the clock enables of the sound chips
reg  ss68_pause_d = 1'b0;
always @(posedge clk) ss68_pause_d <= reset ? 1'b0 : ss68_pause;
wire ss_restore_release = ss68_pause_d & ~ss68_pause;

// ─── Sound board ─────────────────────────────────────────────────────────────
wire [1:0] snd_latch_we;
wire [7:0] snd_latch_data;

// The QSound board, from the MRA (CPS1_config, bytes 272-283)
wire        qsound     = xcfg[0];
wire        qs_rom_raw = xcfg[2];
wire [14:0] q_rom_addr;
wire  [7:0] q_rom_q;
wire [12:0] q_ram_addr;
wire        q_ram_we;
wire  [7:0] q_ram_q;
wire        eep_wr, eep_do;
wire        q_access, q_ready, q_busreq_n, q_busack_n;
CPS1_qsound_bus u_qsound_bus (
	.clk(clk), .reset(reset), .paused(paused_safe),
	.access(q_access), .ready(q_ready), .busreq_n(q_busreq_n), .busack_n(q_busack_n)
);

CPS1_audio #(
	.SS_IDX_ZRAM (SS_IDX_ZRAM),
	.SS_IDX_AMISC(SS_IDX_AMISC),
	.SS_IDX_Z80  (SS_IDX_Z80),
	.SS_IDX_OKI  (SS_IDX_OKI),
	.SS_IDX_YM   (SS_IDX_YM),
	.SS_IDX_QRAM (SS_IDX_QRAM),
	.SS_IDX_QSND (SS_IDX_QSND)
) u_audio (
	.clk(clk), .reset(reset),
	.pause(paused_safe),
	.ioctl_download(ioctl_download), .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
	.ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
	.latch_we(snd_latch_we),
	.latch_data(snd_latch_data),
	.oki_rom_addr(oki_rom_addr),
	.oki_rom_data(oki_rom_data),
	.oki_rom_ok(oki_rom_ok),
	.qsound(qsound), .busreq_n(q_busreq_n), .busack_n(q_busack_n),
	.kb_swap_key1(xcfg[8*1 +: 32]), .kb_swap_key2(xcfg[8*5 +: 32]), .kb_addr_key(xcfg[8*9 +: 16]), .kb_xor_key(xcfg[8*11 +: 8]),
	.qs_rom_req(qs_rom_req), .qs_rom_addr(qs_rom_addr), .qs_rom_valid(qs_rom_valid), .qs_rom_data(qs_rom_data),
	.m68_rom_addr(q_rom_addr), .m68_rom_q(q_rom_q),
	.m68_ram_addr(q_ram_addr), .m68_ram_we(q_ram_we), .m68_ram_wdata(mem_wdata[7:0]), .m68_ram_q(q_ram_q),
	.fm_vol_q44(fm_vol_q44),
	.oki_vol_q44(oki_vol_q44),
	.qs_vol_q44(qs_vol_q44),
	.oki_board(oki_board),
	.audio_l(audio_l), .audio_r(audio_r),
	.ss_zram(ssb[SS_IDX_ZRAM]),
	.ss_amisc(ssb[SS_IDX_AMISC]),
	.ss_z80(ssb[SS_IDX_Z80]),
	.ss_oki(ssb[SS_IDX_OKI]),
	.ss_ym(ssb[SS_IDX_YM]),
	.ss_qram(ssb[SS_IDX_QRAM]),
	.ss_qsnd(ssb[SS_IDX_QSND]),
	.ss_restore_release(ss_restore_release)
);

// ─── 68000 ───────────────────────────────────────────────────────────────────
// CPU clock from the 48 MHz: 10 MHz = 5/24, 12 MHz = 6/24
wire [6:0] clk_num = cpu_12mhz ? 7'd6 : 7'd5;
wire [7:0] clk_den = 8'd24;

wire [23:0] cpu_addr;
wire        cpu_asn;
wire        cpu_rnw;
wire [1:0]  cpu_dsn;
wire [15:0] cpu_dout;
wire [15:0] cpu_din;
wire        cpu_cs;
wire        cpu_busy;
wire        cpu_iack;
wire        cpu_own_wait;

// Interrupt: level 2 at the start of the vertical blank, held until its acknowledge (autovector). Only the
// acknowledge of level 2 clears it (the level is on A3..A1 of the acknowledge cycle), so the level 7 of the
// savestate does not lose a pending interrupt.
// Ganbare! Marine Kun has the raster interrupt too, on IPL2: level 4, or 6 together with the vertical blank; the acknowledge of
// any of them clears both (MAME's irqack_r).
localparam [2:0] IRQ_LVL = 3'd2;
reg  vblank_prev;
reg  main_irq_pending;
reg  ras_irq_pending;
always @(posedge clk) begin
	if (reset) begin
		vblank_prev      <= 1'b0;
		main_irq_pending <= 1'b0;
		ras_irq_pending  <= 1'b0;
	end else begin
		vblank_prev <= vblank_in;
		if (vblank_in && !vblank_prev)              main_irq_pending <= 1'b1;
		if (raster_irq & ganbare)                   ras_irq_pending  <= 1'b1;
		if (cpu_iack && ((cpu_addr[3:1] == IRQ_LVL) || (ganbare && (cpu_addr[3:1] != 3'd7)))) begin
			main_irq_pending <= 1'b0;
			ras_irq_pending  <= 1'b0;
		end
	end
end
wire [2:0] ipl_n = ~({3{main_irq_pending}} & IRQ_LVL) & ~{ras_irq_pending, 2'b00};

// Savestate of the 68000: m68k_ss_seq (below) replaces the read data and the IPL of the CPU and drives its pause
// and reset; here the multiplexers.
wire [2:0]  main_fc;
wire        ss68_exec, ss68_ovr, ss68_ssp, ss68_i7, ss68_hide, ss68_srst;
wire [15:0] ss68_word, ss68_sec_word;
wire        main_cenb;   // phi2 of the CPU after the pause: hidden sample of level 7 of the savestate

CPS1_cpu_node u_cpu (
	.clk(clk),
	.reset(reset),
	.soft_reset(ss68_srst),
	.halt_n(~(paused_safe & ~ss68_exec)),
	.clk_num(clk_num),
	.clk_den(clk_den),
	.ipl_n(ss68_i7 ? 3'b000 : (ss68_hide ? 3'b111 : ipl_n)),
	.br_n(cpu_br_n),
	.bgack_n(cpu_bgack_n),
	.bg_n(cpu_bg_n),
	.slip(cpu_slip),
	.late(cpu_late),
	.bus_din(ss68_ovr ? (ss68_ssp ? ss68_sec_word : ss68_word) : cpu_din),
	.bus_cs(cpu_cs),
	.bus_busy(cpu_busy),
	.bus_own_wait(cpu_own_wait),
	.bus_addr(cpu_addr),
	.bus_asn(cpu_asn),
	.bus_rnw(cpu_rnw),
	.bus_dsn(cpu_dsn),
	.bus_dout(cpu_dout),
	.fc(main_fc),
	.iack(cpu_iack),
	.cenb(main_cenb)
);

// ─── The bus of the 68000 taken by the CPS-A ─────────────────────────────────
wire cpu_br_n, cpu_bgack_n, cpu_bg_n;
wire [4:0] cpu_late;
wire       cpu_slip;
CPS1_bus_request u_bus_request (
	.clk(clk), .reset(reset), .run(~paused_safe),
	.ce_pix(ce_pix), .hpos(hpos), .vpos(vpos),
	.layers(cpsa_regs[16*17 +: 4]),
	.pal_wr(cpsa_we & (cps_reg == 5'd5)), .pal_one(cpsa_regs[16*5]),
	.cpu_as_n(cpu_asn), .cpu_bg_n(cpu_bg_n), .cpu_cenb(main_cenb), .cpu_late(cpu_late),
	.br_n(cpu_br_n), .bgack_n(cpu_bgack_n), .cpu_slip(cpu_slip)
);

// ─── Memory map ──────────────────────────────────────────────────────────────
wire [15:0] ram_rdata;
wire        ram_we;
wire [15:0] vram_rdata;
wire        vram_busy, vram_rd, vram_wr;
wire [16:0] mem_addr;
wire [15:0] mem_wdata;
wire  [1:0] mem_be;
wire        cpsa_we, cpsb_we, coin_we;
wire  [4:0] cps_reg;
reg  [15:0] cpsb_rdata;

// The hopper of Ganbare! Marine Kun, the box that pays the medals: while its motor runs a medal goes by the sensor every ten
// frames, and closes it for four. The program counts them, and stops the motor by itself; without them it gives up in half a
// second, with HOPPER JAM ERROR, and stays there. The motor is kept in the last CPS-A register, which no game uses, so the
// savestates have it.
wire      hopper_on = ganbare & cpsa_regs[16*31];
reg [3:0] hopper_cnt;
wire      hopper_n  = (hopper_cnt < 4'd6);
always @(posedge clk) begin
	if (reset)                                          hopper_cnt <= 4'd0;
	else if (vblank_in && !vblank_prev && !paused_safe) hopper_cnt <= (!hopper_on || (hopper_cnt == 4'd9)) ? 4'd0 : hopper_cnt + 4'd1;
end

CPS1_maincpu_map u_map (
	.clk            (clk),
	.reset          (reset),
	.bus_addr       (cpu_addr),
	.bus_asn        (cpu_asn),
	.bus_iack       (cpu_iack),
	.bus_rnw        (cpu_rnw),
	.bus_dsn        (cpu_dsn),
	.bus_wdata      (cpu_dout),
	.bus_rdata      (cpu_din),
	.bus_cs         (cpu_cs),
	.bus_busy       (cpu_busy),
	.in1            (in1),
	.in0            ({in0[7] & hopper_n, in0[6:0]}),
	.dsw            (dsw),
	.dial_inputs    (dial_inputs),
	.dial_x         (dial_x),
	.dial_y         (dial_y),
	.dial_clear     (dial_clear),
	.cpsb_high      (cpsb_high),
	.pang3          (pang3),
	.ganbare        (ganbare),
	.rtc_we         (rtc_we),
	.rtc_q          (rtc_q),
	.main_rom_rdata (main_rom_rdata),
	.main_rom_ready (main_rom_ready),
	.main_rom_addr  (main_rom_addr),
	.main_rom_req   (main_rom_req),
	.ram_rdata      (ram_rdata),
	.ram_we         (ram_we),
	.vram_rdata     (vram_rdata),
	.vram_busy      (vram_busy),
	.vram_rd        (vram_rd),
	.vram_wr        (vram_wr),
	.coin_we        (coin_we),
	.mem_addr       (mem_addr),
	.mem_wdata      (mem_wdata),
	.mem_be         (mem_be),
	.cpsa_we        (cpsa_we),
	.cpsb_we        (cpsb_we),
	.cps_reg        (cps_reg),
	.cpsb_rdata     (cpsb_rdata),
	.snd_latch_we   (snd_latch_we),
	.snd_latch_data (snd_latch_data),
	.qsound         (qsound),
	.qs_rom_raw     (qs_rom_raw),
	.in2            (in2),
	.in3            (in3),
	.q_rom_addr     (q_rom_addr),
	.q_rom_q        (q_rom_q),
	.q_ram_addr     (q_ram_addr),
	.q_ram_we       (q_ram_we),
	.q_access       (q_access),
	.q_ready        (q_ready),
	.tick_4m        (ce_pix & ~hpos[0]),
	.tick_4m_b      (ce_pix &  hpos[0]),
	.bus_own_wait   (cpu_own_wait),
	.q_ram_q        (q_ram_q),
	.eep_wr         (eep_wr),
	.eep_do         (eep_do)
);

// ─── Clock of Ganbare! Marine Kun ────────────────────────────────────────────
wire       rtc_we;
wire [7:0] rtc_q;
CPS1_m48t35 u_rtc (.clk(clk), .addr(mem_addr[2:0]), .we(rtc_we), .wdata(mem_wdata[7:0]), .rdata(rtc_q));

// ─── EEPROM of the QSound boards and of Pang! 3 ──────────────────────────────
// At every reset it gets the image the program of the game expects, with the settings of the OSD (the DIP switches of
// the MRA) in it: CPS1_eeprom_img, from the block the program keeps (its family and address: CPS1_config, bytes 284-287).
wire  [6:0] eep_img_addr;
wire  [7:0] eep_img_data;
wire  [7:0] eep_ss_addr;
wire [31:0] eep_ss_wdata, eep_ss_rdata;
wire        eep_ss_we;
CPS1_eeprom_img u_eep_img (
	.clk(clk), .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
	.xcfg(xcfg), .dsw(dsw), .addr(eep_img_addr), .data(eep_img_data)
);
CPS1_eeprom u_eeprom (
	.clk(clk), .reset(reset), .ce(~paused_safe), .org16(pang3),
	.wr(eep_wr), .di(mem_wdata[0]), .sk(mem_wdata[6]), .cs(mem_wdata[7]), .dout(eep_do),
	.img_addr(eep_img_addr), .img_data(eep_img_data),
	.ss_addr(eep_ss_addr), .ss_wdata(eep_ss_wdata), .ss_we(eep_ss_we), .ss_rdata(eep_ss_rdata)
);
ss_chip_slave #(.SS_IDX(SS_IDX_EEP), .AW(8)) u_ss_eep (
	.clk(clk), .rst(reset),
	.ss_addr(eep_ss_addr), .ss_wdata(eep_ss_wdata), .ss_we(eep_ss_we), .ss_rdata(eep_ss_rdata),
	.ssbus(ssb[SS_IDX_EEP])
);

assign cpsa_wr    = cpsa_we;
assign cps_wr_reg = cps_reg;

// ─── RAMs ────────────────────────────────────────────────────────────────────
// Each RAM has a savestate adaptor in front of its CPU port: during the transfer (CPU stopped) the adaptor drives
// address, data and byte writes and reads the data.

// Work RAM $FF0000-$FFFFFF: 32K words
wire [14:0] ram_a;
wire [15:0] ram_d;
wire        ram_wl, ram_wh;
ss_ram16_adaptor #(.WIDTHAD(15), .SS_IDX(SS_IDX_RAM)) u_ss_ram (
	.clk(clk), .we_lo_in(ram_we & mem_be[0]), .we_hi_in(ram_we & mem_be[1]),
	.addr_in(mem_addr[14:0]), .wdata_in(mem_wdata),
	.we_lo_out(ram_wl), .we_hi_out(ram_wh), .addr_out(ram_a), .wdata_out(ram_d),
	.q_in(ram_rdata), .ssbus(ssb[SS_IDX_RAM])
);
CPS1_ram16 #(.AW(15)) u_main_ram (
	.clk(clk), .addr(ram_a), .din(ram_d), .dout(ram_rdata),
	.we(ram_wl | ram_wh), .be({ram_wh, ram_wl})
);
assign wram_we    = {ram_wh, ram_wl};
assign wram_addr  = ram_a;
assign wram_wdata = ram_d;

// Video RAM $900000-$92FFFF: in the SDRAM, through the bridge
CPS1_vram_port #(.SS_IDX(SS_IDX_VRAM)) u_vram (
	.clk(clk), .reset(reset),
	.active(~cpu_asn), .rd(vram_rd), .wr(vram_wr), .addr(mem_addr), .wdata(mem_wdata), .be(mem_be),
	.rdata(vram_rdata), .busy(vram_busy), .writing(vram_writing),
	.go(vram_go), .m_we(vram_m_we), .m_addr(vram_m_addr), .m_wdata(vram_m_wdata), .m_be(vram_m_be),
	.done(vram_done), .m_rdata(vram_m_rdata),
	.ssbus(ssb[SS_IDX_VRAM])
);

// Palette: one port to the copy from the video RAM (and to the savestate), the other to the mixer
wire [11:0] pal_a;
wire [15:0] pal_d, pal_q;
wire        pal_wl, pal_wh;
ss_ram16_adaptor #(.WIDTHAD(12), .SS_IDX(SS_IDX_PAL)) u_ss_pal (
	.clk(clk), .we_lo_in(pal_we), .we_hi_in(pal_we),
	.addr_in(pal_waddr), .wdata_in(pal_wdata),
	.we_lo_out(pal_wl), .we_hi_out(pal_wh), .addr_out(pal_a), .wdata_out(pal_d),
	.q_in(pal_q), .ssbus(ssb[SS_IDX_PAL])
);
CPS1_vram_dp #(.AW(12)) u_pal_ram (
	.clk(clk), .a_we(pal_wl | pal_wh), .a_be({pal_wh, pal_wl}),
	.a_addr(pal_a), .a_din(pal_d), .a_dout(pal_q),
	.b_addr(pal_raddr), .b_dout(pal_rdata)
);

// ─── CPS-A and CPS-B registers ───────────────────────────────────────────────
// 32 words each. CPS-A is write only; its reset values are the ones the board needs to show something before the
// program sets them (MAME): the bases of the object RAM, of the three scrolls and of the row scroll table.
reg [15:0] cpsa [0:31];
reg [15:0] cpsb [0:31];
wire [1023:0] ss_regs_bits;    // restored registers: CPS-B [1023:512], CPS-A [511:0]
wire          ss_regs_ld;      // high while the last word is written: load them
integer ri;
always @(posedge clk) begin
	if (reset) begin
		for (ri = 0; ri < 32; ri = ri + 1) begin
			cpsa[ri] <= 16'd0;
			cpsb[ri] <= 16'd0;
		end
		cpsa[0] <= 16'h9200;   // object RAM
		cpsa[1] <= 16'h9000;   // scroll 1
		cpsa[2] <= 16'h9040;   // scroll 2
		cpsa[3] <= 16'h9080;   // scroll 3
		cpsa[4] <= 16'h9100;   // row scroll table
	end else if (ss_regs_ld) begin
		for (ri = 0; ri < 32; ri = ri + 1) begin
			cpsa[ri] <= ss_regs_bits[16*ri +: 16];
			cpsb[ri] <= ss_regs_bits[512 + 16*ri +: 16];
		end
	end else begin
		if (cpsa_we & mem_be[1]) cpsa[cps_reg][15:8] <= mem_wdata[15:8];
		if (cpsa_we & mem_be[0]) cpsa[cps_reg][7:0]  <= mem_wdata[7:0];
		if (cpsb_we & mem_be[1]) cpsb[cps_reg][15:8] <= mem_wdata[15:8];
		if (cpsb_we & mem_be[0]) cpsb[cps_reg][7:0]  <= mem_wdata[7:0];
		if (coin_we & ganbare)   cpsa[31][0]         <= mem_wdata[11];    // the motor of the hopper
	end
end
genvar gr;
generate
	for (gr = 0; gr < 32; gr = gr + 1) begin : g_regs
		assign cpsa_regs[16*gr +: 16] = cpsa[gr];
		assign cpsb_regs[16*gr +: 16] = cpsb[gr];
	end
endgenerate

// What the CPS-B chip returns: its ID, the product of its multiplier (some games use it as a protection), the
// extra input ports; everything else reads $FFFF. The addresses are those of the board of the game (CPS1_config).
wire  [7:0] c_id_addr = cfg[8*0  +: 8];
wire [15:0] c_id_val  = cfg[8*1  +: 16];
wire  [7:0] c_mul_f1  = cfg[8*3  +: 8];
wire  [7:0] c_mul_f2  = cfg[8*4  +: 8];
wire  [7:0] c_mul_lo  = cfg[8*5  +: 8];
wire  [7:0] c_mul_hi  = cfg[8*6  +: 8];
wire  [7:0] c_in2     = cfg[8*18 +: 8];
wire  [7:0] c_in3     = cfg[8*19 +: 8];

reg [31:0] mult_q;
always @(posedge clk) mult_q <= cpsb[c_mul_f1[5:1]] * cpsb[c_mul_f2[5:1]];

wire [7:0] cps_off = {2'b00, cps_reg, 1'b0};
always @(*) begin
	if (c_id_addr == cps_off)                           cpsb_rdata = c_id_val;
	else if (c_mul_lo == cps_off)                       cpsb_rdata = mult_q[15:0];
	else if (c_mul_hi == cps_off)                       cpsb_rdata = mult_q[31:16];
	else if ((c_in2 != 8'd0) && (c_in2 == cps_off))     cpsb_rdata = {8'h00, in2};
	else if ((c_in3 != 8'd0) && (c_in3 == cps_off))     cpsb_rdata = {8'h00, in3};
	else                                                cpsb_rdata = 16'hFFFF;
end

// ─── Savestate ───────────────────────────────────────────────────────────────
auto_save_adaptor #(.N_BITS(1024), .SS_IDX(SS_IDX_REGS)) u_ss_regs (
	.clk(clk), .ssbus(ssb[SS_IDX_REGS]),
	.bits_in({cpsb_regs, cpsa_regs}),
	.bits_out(ss_regs_bits),
	.bits_wr(ss_regs_ld)
);

// The 68000: m68k_ss_seq (rm68000 docs/external-savestate.md), one CPU. Handler window at $A00000 and scratch at
// $A00040: outside the map of the board, which answers there at once and drops the writes.
wire        ss_do_save, ss_do_load;
reg         ss_do_save_q = 1'b0, ss_do_load_q = 1'b0;   // start pulses from a flop
always @(posedge clk) begin
	if (reset) begin ss_do_save_q <= 1'b0; ss_do_load_q <= 1'b0; end
	else begin ss_do_save_q <= ss_do_save; ss_do_load_q <= ss_do_load; end
end
wire        ss_busy;
wire        ss_slot_empty;     // slot never written: m68k_ss_seq does not restart the CPU
wire        ss68_sec_rd, ss68_sec_wr;
wire [15:0] ss68_sec_wdata;

m68k_ss_seq #(.N(1), .WIN_BASE(24'hA00000), .H_SCR(24'hA00040)) u_ss68k (
	.clk(clk), .rst(reset),
	.ss_save(ss_save), .ss_load(ss_load), .paused(paused_safe), .ss_busy(ss_busy), .slot_empty(ss_slot_empty),
	.ss_pause(ss68_pause), .ss_mem_write(ss_do_save), .ss_mem_read(ss_do_load),
	.sec_word(ss68_sec_word), .sec_rd(ss68_sec_rd), .sec_wr(ss68_sec_wr), .sec_wdata(ss68_sec_wdata),
	.cpu_as_n(cpu_asn),
	.cpu_rw(cpu_rnw),
	.cpu_fc(main_fc),
	.cpu_dout(cpu_dout),
	.cpu_in_reset(reset),
	.cpu_cenb(main_cenb),
	.cpu_exec(ss68_exec), .cpu_ovr(ss68_ovr), .cpu_sspsel(ss68_ssp),
	.cpu_word(ss68_word), .cpu_ipl7(ss68_i7), .cpu_iplhide(ss68_hide),
	.cpu_soft_reset(ss68_srst),
	.state_o(), .phase_o(), .cpu_sel_o()
);

// section of the 68000 savestate: 2 words (SSP high and low) for one CPU
ss68_sec_slave #(.SS_IDX(SS_IDX_GLOBAL), .N_WORDS(2)) u_ss68k_sec (
	.clk(clk), .ssbus(ssb[SS_IDX_GLOBAL]),
	.word(ss68_sec_word), .rd(ss68_sec_rd), .wr(ss68_sec_wr), .wdata(ss68_sec_wdata)
);

// DDR3: the savestate and, on the game side of the gate, the rotated frame of the HDMI rotation
ddr_if ss_ddr();
wire ss_ddr_grant, ss_ddr_hold;
wire ss_tx_inflight = ss_ddr.read | ss_ddr.write;

ss_ddr_gate #(.AW(29), .DRAIN_TH(3)) u_ss_ddr_gate (
	.clk             (clk),
	.reset           (reset),
	.ss_busy         (ss_busy),
	.ss_tx_inflight  (ss_tx_inflight),
	.game_burstcnt   (8'd1),
	.game_addr       (rot_ddr_addr),
	.game_rd         (1'b0),
	.game_din        (rot_ddr_din),
	.game_be         (rot_ddr_be),
	.game_we         (rot_ddr_we),
	.ss_burstcnt     (ss_ddr.burstcnt),
	.ss_addr         (ss_ddr.addr[31:3]),
	.ss_rd           (ss_ddr.read),
	.ss_din          (ss_ddr.wdata),
	.ss_be           (ss_ddr.byteenable),
	.ss_we           (ss_ddr.write),
	.DDRAM_BUSY      (DDRAM_BUSY),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY),
	.DDRAM_BURSTCNT  (DDRAM_BURSTCNT),
	.DDRAM_ADDR      (DDRAM_ADDR),
	.DDRAM_RD        (DDRAM_RD),
	.DDRAM_DIN       (DDRAM_DIN),
	.DDRAM_BE        (DDRAM_BE),
	.DDRAM_WE        (DDRAM_WE),
	.ss_hold         (ss_ddr_hold),
	.ss_ddr_grant    (ss_ddr_grant)
);
assign rot_ddr_hold = ss_ddr_hold | ss_ddr_grant;
assign rot_ddr_busy = DDRAM_BUSY | rot_ddr_hold;

assign ss_ddr.rdata       = DDRAM_DOUT;
assign ss_ddr.rdata_ready = ss_ddr_grant & DDRAM_DOUT_READY;
assign ss_ddr.busy        = ~ss_ddr_grant | DDRAM_BUSY;

// the slaves on one bus, the master streams them to and from the DDR3
ssbus_mux #(.COUNT(SS_NSLAVES)) ss_mux (
	.clk     (clk),
	.slave   (ssbus),
	.masters (ssb)
);

save_state_data #(.COUNT(SS_MS_COUNT)) u_save_state (
	.clk        (clk),
	.reset      (reset),
	.ddr        (ss_ddr),
	.read_start (ss_do_load_q),
	.write_start(ss_do_save_q),
	.index      (ss_slot),
	.busy       (ss_busy),
	.slot_empty (ss_slot_empty),
	.ssbus      (ssbus)
);

endmodule


// ─── Word RAM with byte writes, one port ─────────────────────────────────────
// The initial block clears the block RAM in simulation only.
module CPS1_ram16 #(parameter AW = 15) (
	input  wire           clk,
	input  wire [AW-1:0]  addr,
	input  wire    [15:0] din,
	output reg     [15:0] dout,
	input  wire           we,
	input  wire     [1:0] be     // be[1] = high byte, be[0] = low byte
);
	localparam DEPTH = 1 << AW;
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_hi [0:DEPTH-1];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_lo [0:DEPTH-1];
	// synthesis translate_off
	integer i;
	initial begin
		for (i = 0; i < DEPTH; i = i + 1) begin
			mem_hi[i] = 8'h00;
			mem_lo[i] = 8'h00;
		end
	end
	// synthesis translate_on
	always @(posedge clk) begin
		if (we & be[1]) mem_hi[addr] <= din[15:8];
		if (we & be[0]) mem_lo[addr] <= din[7:0];
		dout <= {mem_hi[addr], mem_lo[addr]};
	end
endmodule


// ─── Word RAM with byte writes, two ports: A read and write (copy of the palette, savestate), B read (mixer) ─────────
module CPS1_vram_dp #(parameter AW = 15) (
	input  wire           clk,
	// Port A
	input  wire           a_we,
	input  wire     [1:0] a_be,
	input  wire [AW-1:0]  a_addr,
	input  wire    [15:0] a_din,
	output reg     [15:0] a_dout,
	// Port B
	input  wire [AW-1:0]  b_addr,
	output reg     [15:0] b_dout
);
	localparam DEPTH = 1 << AW;
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_hi [0:DEPTH-1];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_lo [0:DEPTH-1];
	// synthesis translate_off
	integer i;
	initial begin
		for (i = 0; i < DEPTH; i = i + 1) begin
			mem_hi[i] = 8'h00;
			mem_lo[i] = 8'h00;
		end
	end
	// synthesis translate_on
	always @(posedge clk) begin
		if (a_we & a_be[1]) mem_hi[a_addr] <= a_din[15:8];
		if (a_we & a_be[0]) mem_lo[a_addr] <= a_din[7:0];
		a_dout <= {mem_hi[a_addr], mem_lo[a_addr]};
		b_dout <= {mem_hi[b_addr], mem_lo[b_addr]};
	end
endmodule
