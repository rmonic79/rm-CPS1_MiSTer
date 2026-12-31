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

// rmCPS1 - MiSTer core for the Capcom CP System (CPS1) boards: 68000 at 10 or 12 MHz, CPS-A and CPS-B video,
// Z80 with YM2151 and MSM6295 or, on the QSound boards, with the DL-1425 and an EEPROM (MAME cps1.cpp). The board of each
// game comes from its MRA.
// MiSTer Template by Sorgelig.

module emu
(
	input         CLK_50M,
	input         RESET,
	inout  [45:0] HPS_BUS,
	output        CLK_VIDEO,
	output        CE_PIXEL,
	output [12:0] VIDEO_ARX,
	output [12:0] VIDEO_ARY,
	output  [7:0] VGA_R,
	output  [7:0] VGA_G,
	output  [7:0] VGA_B,
	output        VGA_HS,
	output        VGA_VS,
	output        VGA_DE,
	output        VGA_F1,
	output [1:0]  VGA_SL,
	output        VGA_SCALER,
	output        VGA_DISABLE,
	input  [11:0] HDMI_WIDTH,
	input  [11:0] HDMI_HEIGHT,
	output        HDMI_FREEZE,
	output        HDMI_BLACKOUT,
	output        HDMI_BOB_DEINT,

`ifdef MISTER_FB
	output        FB_EN,
	output  [4:0] FB_FORMAT,
	output [11:0] FB_WIDTH,
	output [11:0] FB_HEIGHT,
	output [31:0] FB_BASE,
	output [13:0] FB_STRIDE,
	input         FB_VBL,
	input         FB_LL,
	output        FB_FORCE_BLANK,
`ifdef MISTER_FB_PALETTE
	output        FB_PAL_CLK,
	output  [7:0] FB_PAL_ADDR,
	output [23:0] FB_PAL_DOUT,
	input  [23:0] FB_PAL_DIN,
	output        FB_PAL_WR,
`endif
`endif

	output        LED_USER,
	output  [1:0] LED_POWER,
	output  [1:0] LED_DISK,
	output  [1:0] BUTTONS,

	input         CLK_AUDIO,
	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R,
	output        AUDIO_S,
	output  [1:0] AUDIO_MIX,

	inout   [3:0] ADC_BUS,

	output        SD_SCK,
	output        SD_MOSI,
	input         SD_MISO,
	output        SD_CS,
	input         SD_CD,

	output        DDRAM_CLK,
	input         DDRAM_BUSY,
	output  [7:0] DDRAM_BURSTCNT,
	output [28:0] DDRAM_ADDR,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output        DDRAM_RD,
	output [63:0] DDRAM_DIN,
	output  [7:0] DDRAM_BE,
	output        DDRAM_WE,

	output        SDRAM_CLK,
	output        SDRAM_CKE,
	output [12:0] SDRAM_A,
	output  [1:0] SDRAM_BA,
	inout  [15:0] SDRAM_DQ,
	output        SDRAM_DQML,
	output        SDRAM_DQMH,
	output        SDRAM_nCS,
	output        SDRAM_nCAS,
	output        SDRAM_nRAS,
	output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
	input         SDRAM2_EN,
	output        SDRAM2_CLK,
	output [12:0] SDRAM2_A,
	output  [1:0] SDRAM2_BA,
	inout  [15:0] SDRAM2_DQ,
	output        SDRAM2_nCS,
	output        SDRAM2_nCAS,
	output        SDRAM2_nRAS,
	output        SDRAM2_nWE,
`endif

	input         UART_CTS,
	output        UART_RTS,
	input         UART_RXD,
	output        UART_TXD,
	output        UART_DTR,
	input         UART_DSR,

	input   [6:0] USER_IN,
	output  [6:0] USER_OUT,

	input         OSD_STATUS,

	// CRT Adjust sys-side: values from the OSD of the core + TRUE native VBlank
	output              CRT_ON,
	output signed [4:0] CRT_HSIZE,
	output signed [8:0] CRT_HPOS,
	output signed [5:0] CRT_VSHIFT,
	output signed [5:0] CRT_VSIZE,
	output              CRT_VSMODE,
	output              CRT_VBL,
	output        [8:0] CRT_RD_BASE,  // base of the read CE in eighths of a clock: 48 = pixel of 6 clocks; 50, 80 CRT Rotate
	output              CRT_HALF      // 480i: the next vertical sync goes out half a line later
);

///////// Unused ports /////////
assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign DDRAM_CLK = clk_sys;   // DDR3: savestate slots and the frame of the HDMI rotation (driven by the game top)
`ifdef MISTER_FB
assign FB_FORCE_BLANK = 0;    // the other FB outputs are driven by screen_rotate, at the end of the file
`endif

assign VGA_SL = 0;
assign VGA_F1 = rot_f1;      // 480i of the CRT Rotate
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
// Pause: toggle on the rising edge of bit 12 of a joystick (Pause in the J1 list)
reg pause_toggle;
reg joy_pause_prev;
wire joy_pause = joy0[12] | joy1[12] | joy2[12] | joy3[12];
always @(posedge clk_sys) begin
	if (reset) begin
		pause_toggle <= 1'b0;
		joy_pause_prev <= 1'b0;
	end else begin
		joy_pause_prev <= joy_pause;
		if (joy_pause && !joy_pause_prev)
			pause_toggle <= ~pause_toggle;
	end
end
wire pause = pause_toggle;
assign HDMI_FREEZE = 1'b0;  // pause overlay rendered in real time, no scaler freeze
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S = 1;  // signed audio
wire signed [15:0] game_audio_l, game_audio_r;
assign AUDIO_L = game_audio_l;
assign AUDIO_R = game_audio_r;
assign AUDIO_MIX = 0;

assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;

//////////////////////////////////////////////////////////////////

wire [1:0] ar = status[122:121];

// OSD audio volumes (Q4.4: 16 = 100%, 32 = 200%, 0 = mute)
wire [2:0] osd_fm_vol  = status[88:86];
wire [2:0] osd_oki_vol = status[91:89];
wire [2:0] osd_qs_vol  = status[94:92];
reg [5:0] fm_vol_q44, oki_vol_q44, qs_vol_q44;
always @(*) begin
	case (osd_fm_vol)
		3'd0: fm_vol_q44 = 6'd16;   // 100%
		3'd1: fm_vol_q44 = 6'd2;    // 12%
		3'd2: fm_vol_q44 = 6'd4;    // 25%
		3'd3: fm_vol_q44 = 6'd8;    // 50%
		3'd4: fm_vol_q44 = 6'd12;   // 75%
		3'd5: fm_vol_q44 = 6'd24;   // 150%
		3'd6: fm_vol_q44 = 6'd32;   // 200%
		3'd7: fm_vol_q44 = 6'd0;    // mute
	endcase
	case (osd_oki_vol)
		3'd0: oki_vol_q44 = 6'd16;
		3'd1: oki_vol_q44 = 6'd2;
		3'd2: oki_vol_q44 = 6'd4;
		3'd3: oki_vol_q44 = 6'd8;
		3'd4: oki_vol_q44 = 6'd12;
		3'd5: oki_vol_q44 = 6'd24;
		3'd6: oki_vol_q44 = 6'd32;
		3'd7: oki_vol_q44 = 6'd0;
	endcase
	case (osd_qs_vol)
		3'd0: qs_vol_q44 = 6'd16;
		3'd1: qs_vol_q44 = 6'd2;
		3'd2: qs_vol_q44 = 6'd4;
		3'd3: qs_vol_q44 = 6'd8;
		3'd4: qs_vol_q44 = 6'd12;
		3'd5: qs_vol_q44 = 6'd24;
		3'd6: qs_vol_q44 = 6'd32;
		3'd7: qs_vol_q44 = 6'd0;
	endcase
end

`include "build_id.v"
localparam CONF_STR = {
	"rmCPS1;SS3E000000:200000;",
	"-;",
	"O[47:44],Savestate Slot,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16;",
	"R[127],Save state (Alt-F1);",
	"R[120],Restore state (F1);",
	"-;",
	"P1,Video;",
	"P1O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"H2P1O[2:1],Rotate,Off,CCW,CW;",
	"H2P1O[3],Flip 180,Off,On;",
	"P1O[7:5],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer,HV-Integer;",
	"P1O[19],Refresh Rate,Original 59.6Hz,60Hz;",
	"P1O[18],Clean Pause,Off,On;",
	"P1O[101],CRT Adjust,Off,On;",
	"H1P1O[100:96],CRT H-Size,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[85:79],CRT H-Position,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,+32,+33,+34,+35,+36,+37,+38,+39,+40,+41,+42,+43,+44,+45,+46,+47,+48,-48,-47,-46,-45,-44,-43,-42,-41,-40,-39,-38,-37,-36,-35,-34,-33,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[13:8],CRT V-Shift,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[42:38],CRT V-Size,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[43],CRT V-Size Mode,PVM,Cabinet;",
	"H1H2P1O[21:20],CRT Rotate,Off,CCW,CW;",
	"H1H2P1O[23:22],CRT Rotate Fit,Fusion,480i,Cut;",
	"H1H2H3P1O[24],CRT Rotate Camera,Fixed,Follow;",
	"H1H2H3P1O[31:25],CRT Rotate Cut Pos,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,+32,+33,+34,+35,+36,-36,-35,-34,-33,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"-;",
	"H6O[34:32],Spinner Speed,100%,200%,400%,25%,50%;",
	"DIP;",
	"-;",
	"P3,Audio;",
	"H4P3O[88:86],FM volume,100%,12%,25%,50%,75%,150%,200%,Mute;",
	"H4P3O[91:89],OKI ADPCM volume,100%,12%,25%,50%,75%,150%,200%,Mute;",
	"H4P3O[36:35],ADPCM filter,New board,Old board,Off;",
	"H5P3O[94:92],QSound volume,100%,12%,25%,50%,75%,150%,200%,Mute;",
	"-;",
	"T[37],Service;",
	"T[0],Reset;",
	"R[0],Reset and close OSD;",
	"-;",
	// J1: bits 4..9 = buttons 1..6, 10 = Start, 11 = Coin, 12 = Pause. The names per game come from the MRA (<buttons names=...>).
	"J1,Button 1,Button 2,Button 3,Button 4,Button 5,Button 6,Start,Coin,Pause;",
	"jn,A,B,X,Y,L,R,Start,Select,;",
	"V,v",`BUILD_DATE
};

wire forced_scandoubler;
wire  [1:0] buttons;
wire [127:0] status;
wire [10:0] ps2_key;
wire [31:0] joy0, joy1, joy2, joy3;
wire  [8:0] spinner_0, spinner_1;     // [8] changes at every move, [7:0] the counts, signed
wire  [4:0] ss_slot;                  // savestate slot and commands (savestate_ui, below)
wire        ss_save_t, ss_load_t;
wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire [15:0] ioctl_dout;   // 16-bit: WIDE=1
wire        ioctl_wait;

// The board of the game, from the MRA (declared here because the menu mask of hps_io needs the orientation)
wire [2175:0] cfg;
wire [1023:0] xcfg;       // the QSound board
wire          cpu_12mhz;
wire    [1:0] extra_inputs;
wire          quiz_inputs;
wire          wheel_inputs;
wire          dial_inputs;
wire          cpsb_high;
wire          pang3;
wire          ganbare;
wire          g_tate;     // vertical game

// HDMI rotation, for the vertical games only (the entries are hidden otherwise, H2): screen_rotate writes the
// rotated frame in the DDR3 and the scaler shows it. The analog output is not touched.
// status[2:1]: 00 = Off, 01 = CCW, 10 = CW. status[3] = Flip 180.
// With the CRT Rotate the picture comes out already turned, towards the HDMI too: nothing to turn there.
wire       rot_act;
wire [1:0] rotate_sel = (g_tate & ~rot_act) ? status[2:1] : 2'd0;
wire       rotate_en  = (rotate_sel != 2'd0);
wire       rotate_ccw = (rotate_sel == 2'd1);
wire       flip_180   = g_tate & ~rot_act & status[3];

// CRT Rotate (CPS1_rot), for the vertical games only, with CRT Adjust on: the game comes out already turned for a
// horizontal 15 kHz CRT. status[21:20]: 00 = Off, 01 = CCW, 10 = CW. Fit, status[23:22]: Fusion = the 384 columns of the
// game in 240 lines; 480i = in 480 lines, on two fields; Cut = 240 of them, one per line. In the cut, Camera
// (status[24]): Fixed, or Follow the players; Cut Pos (status[31:25], index in the list 0, +1..+36, -36..-1): two columns
// per step, it moves the window or, with Follow, the place where the players are kept.
wire [1:0] crt_rot_sel = (status[101] & ~forced_scandoubler & g_tate) ? status[21:20] : 2'd0;
wire       crt_rot_cut = (status[23:22] == 2'd2);
wire signed [7:0] crt_rot_pos = (status[31:25] <= 7'd36) ? {status[31:25], 1'b0} : ({status[31:25], 1'b0} - 8'd146);

hps_io #(.CONF_STR(CONF_STR), .WIDE(1)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),
	.forced_scandoubler(forced_scandoubler),
	.buttons(buttons),
	.status(status),
	.status_menumask({9'd0, ~dial_inputs, ~xcfg[0], xcfg[0], ~crt_rot_cut, ~g_tate, ~status[101], 1'b0}),   // H1: CRT Adjust off; H2: horizontal game; H3: no cut; H4: QSound board; H5: YM2151 board; H6: no dials
	.ps2_key(ps2_key),
	.joystick_0(joy0),
	.joystick_1(joy1),
	.joystick_2(joy2),
	.joystick_3(joy3),
	.spinner_0(spinner_0),
	.spinner_1(spinner_1),
	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait)
);

// --- The board of the game: the bytes of the MRA region index 1 (they arrive before the ROMs) ---
CPS1_config u_config (
	.clk(clk_sys),
	.ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
	.cfg(cfg), .xcfg(xcfg), .cpu_12mhz(cpu_12mhz), .extra_inputs(extra_inputs), .quiz_inputs(quiz_inputs), .wheel_inputs(wheel_inputs),
	.dial_inputs(dial_inputs), .cpsb_high(cpsb_high), .pang3(pang3), .ganbare(ganbare), .tate(g_tate)
);

// --- Inputs of the board, active low ---
// MiSTer joystick bits: 0 right, 1 left, 2 down, 3 up, 4..9 buttons 1..6, 10 Start, 11 Coin.
// Players 1 and 2 ($800000): low byte player 1, high byte player 2; bits 0..3 right, left, down, up,
// bits 4..6 buttons 1..3, bit 7 not connected; on the Slam Masters boards (xcfg[3]) bits 7 and 15 are button 3 of
// players 3 and 4, on the quiz boards button 4 of players 1 and 2; on Magical Pumpkin bits 0 and 1 are the two lines of
// the encoder of the steering wheel (Gray code, not inverted); in Forgotten Worlds buttons 2 and 3 turn the dial and do not
// reach the port.
reg   [1:0] wheel = 2'd0;
wire  [1:0] p1_lr = wheel_inputs ? ~{wheel[1], ^wheel} : joy0[1:0];
wire  [1:0] btn23 = {2{~dial_inputs}};
wire [15:0] in1 = ~{(joy3[6] & xcfg[3]) | (joy1[7] & quiz_inputs), joy1[6:5] & btn23, joy1[4:0],
                    (joy2[6] & xcfg[3]) | (joy0[7] & quiz_inputs), joy0[6:5] & btn23, joy0[4:2], p1_lr};
// System ($800018): bit 0 coin 1, bit 1 coin 2, bit 2 service credit (not used), bit 4 start 1, bit 5 start 2, bit 6 the test
// switch, which opens the service menu of the game: from the OSD, not from a button (service, below)
wire        service;
wire  [7:0] in0 = ~{1'b0, service, joy1[10], joy0[10], 1'b0, 1'b0, joy1[11], joy0[11]};
// Extra ports of the CPS-B, by game: buttons 4..6 of players 1 (bits 0..2) and 2 (bits 4..6); or players 3 and
// 4, one port each (bits 0..3 the directions, 4..5 buttons 1..2, 6 coin, 7 start)
wire  [7:0] in_p3 = ~{joy2[10], joy2[11], joy2[5:0]};
wire  [7:0] in_p4 = ~{joy3[10], joy3[11], joy3[5:0]};
// The QSound boards ($F1C000, $F1C002): players 3 and 4 (extra_inputs 2), player 3 only (3), or none: $FF where MAME
// has no player.
wire  [7:0] in2 = xcfg[0] ? (extra_inputs[1] ? in_p3 : 8'hFF)
                : quiz_inputs ? 8'hFF
                : (extra_inputs == 2'd2) ? in_p3 : ~{1'b0, joy1[9:7], 1'b0, joy0[9:7]};
wire  [7:0] in3 = (extra_inputs == 2'd2) ? in_p4 : 8'hFF;

// DIP switches, from the MRA (ioctl index 254): banks A, B, C, one byte each
reg [23:0] dip_sw = 24'hFFFFFF;
always @(posedge clk_sys) begin
	if (ioctl_wr && (ioctl_index == 16'd254)) begin
		if (ioctl_addr[26:1] == 26'd0) dip_sw[15:0]  <= ioctl_dout;
		if (ioctl_addr[26:1] == 26'd1) dip_sw[23:16] <= ioctl_dout[7:0];
	end
end

///////////////////////   CLOCKS   ///////////////////////////////

wire clk_sys;
wire clk_sdram;   // SDRAM clock: same frequency as clk_sys, phase-shifted, to the SDRAM_CLK pin
wire pll_locked;
pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_sdram),
	.locked(pll_locked)
);

// Game reset: the game is held in reset while the ROMs load and for about 1.4 ms more (65535 clocks at 48 MHz).
wire reset_cause = RESET | status[0] | buttons[1] | ~pll_locked | ioctl_download;
reg [15:0] reset_hold_cnt = 16'hFFFF;
always @(posedge clk_sys) begin
	if (reset_cause)                  reset_hold_cnt <= 16'hFFFF;
	else if (reset_hold_cnt != 16'd0) reset_hold_cnt <= reset_hold_cnt - 16'd1;
end
wire reset = (reset_hold_cnt != 16'd0);
// Bridge reset: only the PLL. The bridge must run during the download, while the game is in reset.
wire bridge_reset = ~pll_locked;
// Video reset: only the PLL. The CRT needs its sync always, also during the reset and the download.
wire video_reset = ~pll_locked;

///////////////////////   SDRAM   ///////////////////////////////

// SDRAM controller: sdrc_mister (rmSdram).
// Toggle ports, through sdram_bridge:
//   0: ROM download
//   1: program ROM of the 68000
//   2: video RAM, the side of the 68000
//   3: phrase ROM of the MSM6295, or sample ROM of the QSound board
// Graphics ports, one per client, no arbiter in front: 0, 1, 2 the three scrolls, 3 and 4 the objects, half a row of
// a tile each, 5 the video RAM (at $400000 in the SDRAM), 6 the stars, or the objects too if the
// game has no stars; with the CRT Rotate the letters of the cut.

wire [24:1] sd_addr0, sd_addr1, sd_addr2, sd_addr3;
wire [15:0] sd_din0, sd_din1, sd_din2, sd_din3;
wire        sd_wrl0, sd_wrh0, sd_wrl1, sd_wrh1, sd_wrl2, sd_wrh2, sd_wrl3, sd_wrh3;
wire        sd_req0, sd_req1, sd_req2, sd_req3;
wire        sd_ack0, sd_ack1, sd_ack2, sd_ack3;
wire [15:0] sd_dout1, sd_dout2, sd_dout3;
wire        sdram_ready;
wire   [6:0] gfx_req;
wire [167:0] gfx_addr;
wire [223:0] gfx_data;
wire   [6:0] gfx_valid;

wire [17:0] oki_rom_addr;
wire  [7:0] oki_rom_data;
wire        oki_rom_ok;
wire        qs_rom_req, qs_rom_valid;
wire [23:0] qs_rom_addr;
wire  [7:0] qs_rom_data;

// Timing parameters for 48 MHz with the SDRAM clock half a period (10417 ps) after clk_sys: TCKO and TSU/TH
// measured on the pins (quartus_sta, report_datasheet). CMD_STAGE 0: at 48 MHz the logic in front of the pins fits
// in one cycle. AGE_MAX 32 = 0.67 us. One chip, 9 column bits: runs on every board (32, 64, 128 MB); tRRD, tWR,
// tMRD of two clocks and eight AUTO REFRESH at power-up also cover the W9825G6KH of the 32 MB boards.
sdrc_mister #(
	.CLK_KHZ     (48000),
	.TCKO_SLOW_PS(13864),
	.TCKO_FAST_PS(6809),
	.TSU_SLOW_PS (-5743),
	.TH_SLOW_PS  (8036),
	.TSU_FAST_PS (-2384),
	.TH_FAST_PS  (3934),
	.CMD_STAGE   (0),
	.AGE_MAX     (32),
	.N_CHIPS     (1),
	.COL_BITS    (9),
	.T_RRD_PS    (41666),
	.T_WR_PS     (41666),
	.T_MRD_PS    (41666),
	.INIT_REFS   (8),
	.NG       (7),
	.GFX_BASE ({24'h000000, 24'h400000, 120'd0}),
	.GFX_ABITS(23)
) sdram_ctrl (
	.clk_ram(clk_sdram),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),

	.init(~pll_locked),
	.clk(clk_sys),
	.prio_mode(2'd0),
	.ready(sdram_ready),

	.addr0(sd_addr0), .wrl0(sd_wrl0), .wrh0(sd_wrh0),
	.din0(sd_din0), .dout0(), .req0(sd_req0), .ack0(sd_ack0),

	.addr1(sd_addr1), .wrl1(sd_wrl1), .wrh1(sd_wrh1),
	.din1(sd_din1), .dout1(sd_dout1), .req1(sd_req1), .ack1(sd_ack1),

	.addr2(sd_addr2), .wrl2(sd_wrl2), .wrh2(sd_wrh2),
	.din2(sd_din2), .dout2(sd_dout2), .req2(sd_req2), .ack2(sd_ack2),

	.addr3(sd_addr3), .wrl3(sd_wrl3), .wrh3(sd_wrh3),
	.din3(sd_din3), .dout3(sd_dout3), .req3(sd_req3), .ack3(sd_ack3),

	.gfx_req(gfx_req), .gfx_addr(gfx_addr), .gfx_data(gfx_data), .gfx_valid(gfx_valid)
);

///////////////////////   BRIDGE   ///////////////////////////////

// Between the game (level protocol) and the toggle ports of the controller, with a cache on the program ROM
wire [23:0] game_main_addr;
wire        game_main_req;
wire [15:0] game_main_data;
wire        game_main_ready, game_main_hit;

wire [23:0] bridge_main_addr;
wire        bridge_main_req;
wire [15:0] bridge_main_data;
wire        bridge_main_ready;

rom_cache #(.CACHE_BITS(9)) u_main_cache (
	.clk(clk_sys), .reset(reset),
	.cpu_addr(game_main_addr), .cpu_req(game_main_req),
	.cpu_data(game_main_data), .cpu_ready(game_main_ready), .cpu_hit(game_main_hit),
	.sdram_addr(bridge_main_addr), .sdram_req(bridge_main_req),
	.sdram_data(bridge_main_data), .sdram_ready(bridge_main_ready)
);

sdram_bridge bridge
(
	.clk(clk_sys),
	.reset(bridge_reset),
	.sdram_ready(sdram_ready),

	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_index(ioctl_index),
	.ioctl_wait(ioctl_wait),

	.main_byte_addr(bridge_main_addr),
	.main_req(bridge_main_req),
	.main_data(bridge_main_data),
	.main_ready(bridge_main_ready),

	.vram_go(vram_go), .vram_we(vram_we), .vram_addr(vram_addr), .vram_wdata(vram_wdata), .vram_be(vram_be),
	.vram_done(vram_done), .vram_rdata(vram_rdata),

	.oki_byte_addr(oki_rom_addr),
	.oki_data(oki_rom_data),
	.oki_ok(oki_rom_ok),

	// the sample ROM of the QSound board: 2 or 4 MB, mirrored over the 24-bit address as in MAME
	.qsound(xcfg[0]),
	.qs_req(qs_rom_req),
	.qs_byte_addr({qs_rom_addr[21] & xcfg[1], qs_rom_addr[20:0]}),
	.qs_data(qs_rom_data),
	.qs_valid(qs_rom_valid),

	.sdram_addr0(sd_addr0), .sdram_din0(sd_din0),
	.sdram_wrl0(sd_wrl0), .sdram_wrh0(sd_wrh0),
	.sdram_req0(sd_req0), .sdram_ack0(sd_ack0),

	.sdram_addr1(sd_addr1), .sdram_din1(sd_din1),
	.sdram_wrl1(sd_wrl1), .sdram_wrh1(sd_wrh1),
	.sdram_req1(sd_req1), .sdram_ack1(sd_ack1), .sdram_dout1(sd_dout1),

	.sdram_addr2(sd_addr2), .sdram_din2(sd_din2),
	.sdram_wrl2(sd_wrl2), .sdram_wrh2(sd_wrh2),
	.sdram_req2(sd_req2), .sdram_ack2(sd_ack2), .sdram_dout2(sd_dout2),

	.sdram_addr3(sd_addr3), .sdram_din3(sd_din3),
	.sdram_wrl3(sd_wrl3), .sdram_wrh3(sd_wrh3),
	.sdram_req3(sd_req3), .sdram_ack3(sd_ack3), .sdram_dout3(sd_dout3)
);

///////////////////////   GAME   ///////////////////////////////

wire [9:0]  render_x;
wire [8:0]  render_y;
wire n_vblank;
wire       ce_pix;
wire [9:0] timing_hpos, timing_vpos;     // the raster (CPS1_video_timing, below)
// The dials of Forgotten Worlds move at line 192 of the picture: the program reads them in the vertical blank.
wire [11:0] dial_x, dial_y;
wire  [1:0] dial_clear;
reg         dial_line = 1'b0;
always @(posedge clk_sys) dial_line <= (render_y == 9'd192);
CPS1_dials u_dials (
	.clk(clk_sys), .reset(reset), .run(dial_inputs & ~pause), .tick((render_y == 9'd192) & ~dial_line), .speed(status[34:32]),
	.spinner_0(spinner_0), .spinner_1(spinner_1), .left({joy1[5], joy0[5]}), .right({joy1[6], joy0[6]}),
	.clear(dial_clear), .x(dial_x), .y(dial_y)
);

// The steering wheel: one step of the encoder per frame while left or right is held (as MAME with a digital control), or while
// the spinner turns; the program measures its speed over four frames, 4 the most.
reg        wheel_vb, wheel_t = 1'b0;
reg  [1:0] wheel_mv = 2'd0;     // the spinner moved in this frame: [0] right, [1] left
always @(posedge clk_sys) begin
	wheel_vb <= n_vblank;
	wheel_t <= spinner_0[8];
	if (n_vblank & ~wheel_vb) begin
		wheel    <= wheel + {1'b0, joy0[0] | wheel_mv[0]} - {1'b0, joy0[1] | wheel_mv[1]};
		wheel_mv <= 2'd0;
	end
	if ((spinner_0[8] != wheel_t) & (spinner_0[7:0] != 8'd0)) wheel_mv <= {spinner_0[7], ~spinner_0[7]};
end

// The Service entry of the OSD closes the test switch of the board for eight frames. The entry flips its bit (T), so every
// change of the bit counts.
reg  [3:0] service_cnt = 4'd0;
reg        service_d, service_vb;
always @(posedge clk_sys) begin
	service_d  <= status[37];
	service_vb <= n_vblank;
	if (reset)                                                        service_cnt <= 4'd0;
	else if (status[37] != service_d)                                 service_cnt <= 4'd8;
	else if ((service_cnt != 4'd0) & n_vblank & ~service_vb & ~pause) service_cnt <= service_cnt - 4'd1;
end
assign service = (service_cnt != 4'd0);

// between the game and the video
wire [511:0] cpsa_regs, cpsb_regs;
wire         raster_irq;
wire         cpsa_wr;
wire   [4:0] cps_wr_reg;
wire         vram_writing, vram_go, vram_we, vram_done;
wire  [16:0] vram_addr;
wire  [15:0] vram_wdata, vram_rdata;
wire   [1:0] vram_be;
wire  [16:0] vm_addr;
assign gfx_addr[143:120] = {6'd0, vm_addr, 1'b0};
wire   [1:0] wram_we;
wire  [14:0] wram_addr;
wire  [15:0] wram_wdata;
wire         pal_we;
wire  [11:0] pal_waddr, pal_raddr;
wire  [15:0] pal_wdata, pal_rdata;

// HDMI rotation: the writes of the rotated frame, through the game side of the savestate gate
wire [28:0] rot_addr, rot_ddr_addr;
wire [63:0] rot_din,  rot_ddr_din;
wire  [7:0] rot_be,   rot_ddr_be;
wire        rot_we,   rot_ddr_we, rot_ddr_busy, rot_ddr_hold;

CPS1_main_top game
(
	.clk(clk_sys),
	.reset(reset),
	.pause(pause),
	.cfg(cfg),
	.xcfg(xcfg),
	.cpu_12mhz(cpu_12mhz),
	.in1(in1), .in0(in0), .in2(in2), .in3(in3),
	.dial_inputs(dial_inputs), .dial_x(dial_x), .dial_y(dial_y), .dial_clear(dial_clear), .cpsb_high(cpsb_high),
	.pang3(pang3), .ganbare(ganbare), .raster_irq(raster_irq),
	.dsw(dip_sw),

	.main_rom_rdata(game_main_data),
	.main_rom_ready(game_main_ready | game_main_hit),
	.main_rom_addr(game_main_addr),
	.main_rom_req(game_main_req),

	.vblank_in(n_vblank),
	.ce_pix(ce_pix), .hpos(timing_hpos), .vpos(timing_vpos),

	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_index(ioctl_index),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),

	.cpsa_regs(cpsa_regs), .cpsb_regs(cpsb_regs),
	.cpsa_wr(cpsa_wr), .cps_wr_reg(cps_wr_reg),
	.vram_writing(vram_writing), .vram_go(vram_go), .vram_m_we(vram_we), .vram_m_addr(vram_addr), .vram_m_wdata(vram_wdata),
	.vram_m_be(vram_be), .vram_done(vram_done), .vram_m_rdata(vram_rdata),
	.pal_we(pal_we), .pal_waddr(pal_waddr), .pal_wdata(pal_wdata), .pal_raddr(pal_raddr), .pal_rdata(pal_rdata),

	.wram_we(wram_we), .wram_addr(wram_addr), .wram_wdata(wram_wdata),

	.oki_rom_addr(oki_rom_addr),
	.oki_rom_data(oki_rom_data),
	.oki_rom_ok(oki_rom_ok),
	.qs_rom_req(qs_rom_req), .qs_rom_addr(qs_rom_addr), .qs_rom_valid(qs_rom_valid), .qs_rom_data(qs_rom_data),
	.fm_vol_q44(fm_vol_q44),
	.oki_vol_q44(oki_vol_q44),
	.qs_vol_q44(qs_vol_q44),
	.oki_board(status[36:35]),
	.audio_l(game_audio_l),
	.audio_r(game_audio_r),

	.ss_save(ss_save_t), .ss_load(ss_load_t), .ss_slot(ss_slot),
	.rot_ddr_addr(rot_ddr_addr), .rot_ddr_din(rot_ddr_din), .rot_ddr_be(rot_ddr_be), .rot_ddr_we(rot_ddr_we),
	.rot_ddr_busy(rot_ddr_busy), .rot_ddr_hold(rot_ddr_hold),
	.DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
	.DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(DDRAM_RD),
	.DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE)
);

// === Savestate UI (16 slots; OSD and keyboard F1 / Alt-F1) ===
// Status bits: slot [47:44], save R[127], restore R[120].
savestate_ui #(.INFO_TIMEOUT_BITS(25)) u_ss_ui (
	.clk         (clk_sys),
	.ps2_key     (ps2_key),
	.allow_ss    (1'b1),
	.joySS       (1'b0),
	.joyRight    (1'b0),
	.joyLeft     (1'b0),
	.joyDown     (1'b0),
	.joyUp       (1'b0),
	.joyStart    (1'b0),
	.joyRewind   (1'b0),
	.rewindEnable(1'b0),
	.status_slot ({1'b0, status[47:44]}),
	.autoincslot (1'b0),
	.OSD_saveload({status[120], status[127]}),   // {restore, save}
	.ss_save     (ss_save_t),
	.ss_load     (ss_load_t),
	.ss_info_req (),
	.ss_info     (),
	.statusUpdate(),
	.selected_slot(ss_slot)
);

///////////////////////   VIDEO   ///////////////////////////////

// Raster: pixel clock 8 MHz = clk_sys / 6, 512 x 262 (59.637 Hz) or, as an option, 512 x 260 (60.096 Hz),
// 384 x 224 visible.
wire n_hblank, HSync, VSync, video_de;
// With the CRT Rotate the raster is the same and only the window changes.
wire rot_hb, rot_vb, rot_f1, rot_half_vs, rot_cut_on;
wire [7:0] rot_x, rot_y;
wire HBlank = rot_act ? rot_hb : n_hblank;
wire VBlank = rot_act ? rot_vb : n_vblank;
// The raster interrupt of the CPS-B-21, for Ganbare! Marine Kun (MAME's raster_scanline): registers $10 and $12 are the lines it
// comes at, counted from 16 before the first visible one, $0E the place in the line, in units of two pixels of its bits 8-1,
// from 64 pixels before the first visible one. The game uses it once a frame, for its coin and medal logic. 0, the value at
// power on, is no line; the counters cannot be read (the game does not).
wire [9:0] ras_line = (timing_vpos >= 10'd10) ? (timing_vpos - 10'd10) : (timing_vpos + 10'd252);
wire       ras_hit  = ((cpsb_regs[16*8 +: 9] != 9'd0) & (ras_line == {1'b0, cpsb_regs[16*8 +: 9]}))
                    | ((cpsb_regs[16*9 +: 9] != 9'd0) & (ras_line == {1'b0, cpsb_regs[16*9 +: 9]}));
wire       ras_at   = ras_hit & (timing_hpos == (10'd36 + {1'b0, cpsb_regs[16*7 + 1 +: 8], 1'b0}));
reg        ras_at_d = 1'b0;
always @(posedge clk_sys) ras_at_d <= ras_at;
assign     raster_irq = ras_at & ~ras_at_d;

CPS1_video_timing u_video_timing (
	.clk        (clk_sys),
	.reset      (video_reset),
	.mode_60hz  (status[19]),
	.ce_pix     (ce_pix),
	.hpos       (timing_hpos),
	.vpos       (timing_vpos),
	.active_x   (render_x),
	.active_y   (render_y),
	.hblank     (n_hblank),
	.vblank     (n_vblank),
	.hsync      (HSync),
	.vsync      (VSync),
	.de         (video_de)
);

wire [7:0] cps_r, cps_g, cps_b;
CPS1_video u_video (
	.clk(clk_sys), .reset(reset), .cfg(cfg),
	.ce_pix(ce_pix), .hpos(timing_hpos), .vpos(timing_vpos), .vblank(n_vblank),
	.cpsa_regs(cpsa_regs), .cpsb_regs(cpsb_regs), .cpsa_wr(cpsa_wr), .cps_wr_reg(cps_wr_reg),
	.vm_req(gfx_req[5]), .vm_addr(vm_addr), .vm_valid(gfx_valid[5]), .vm_data(gfx_data[191:160]), .vram_writing(vram_writing),
	.pal_we(pal_we), .pal_waddr(pal_waddr), .pal_wdata(pal_wdata), .pal_raddr(pal_raddr), .pal_rdata(pal_rdata),
	.gfx_req({gfx_req[6], gfx_req[4:0]}), .gfx_addr({gfx_addr[167:144], gfx_addr[119:0]}),
	.gfx_data({gfx_data[223:192], gfx_data[159:0]}), .gfx_valid({gfx_valid[6], gfx_valid[4:0]}),
	.r(cps_r), .g(cps_g), .b(cps_b), .overrun(),
	.rot_req(crt_rot_sel != 2'd0), .rot_ccw(crt_rot_sel == 2'd1), .rot_ilace(status[23:22] == 2'd1), .rot_act(rot_act),
	.rot_cut(crt_rot_cut), .rot_follow(status[24]), .rot_pos(crt_rot_pos), .ram_we(wram_we), .ram_addr(wram_addr), .ram_wdata(wram_wdata),
	.rot_hb(rot_hb), .rot_vb(rot_vb), .rot_x(rot_x), .rot_y(rot_y), .rot_f1(rot_f1), .rot_half_vs(rot_half_vs), .rot_cut_on(rot_cut_on), .rot_late()
);
wire       video_on = rot_act ? (~rot_hb & ~rot_vb) : video_de;
wire [7:0] video_r = video_on ? cps_r : 8'h00;
wire [7:0] video_g = video_on ? cps_g : 8'h00;
wire [7:0] video_b = video_on ? cps_b : 8'h00;

assign CLK_VIDEO = clk_sys;
assign CE_PIXEL  = ce_pix;

// Pause overlay: dim video + logo + SUPPORTERS + patron scroll.
// Its layout is 320 x 224, for square pixels. Those of the picture are not: 384 in a line on a 4:3 screen, 0.78 as wide as
// they are tall. So along the line the layout is drawn a quarter longer, five pixels for four of its own (pixel p shows
// (4p + 2) / 5 = p - (p + 2) / 5): 400 for 320, centred, its empty ends out of the picture. Outside it a position outside
// every box. In a vertical game it is turned as the game (top of the game = right side of the raster): its x runs down the
// lines, centred in the 224 of the turned picture, its y against the pixels, 280 for 224, centred in the 384. It stays so
// with and without the HDMI rotation, which turns game and overlay together.
// With the CRT Rotate the picture comes out already right side up, 224 x 240: the overlay is drawn straight, centred.
wire [7:0] av_r, av_g, av_b;
wire [9:0]  ovl_p  = g_tate ? (10'd331 - render_x) : (render_x + 10'd8);     // 383 - x - 52; x + (400 - 384) / 2
wire [19:0] ovl_p5 = {10'd0, ovl_p + 10'd2} * 20'd205;                       // / 1024: a fifth, exact up to 500
reg  [9:0]  ovl_s;                                                           // along the line, in the layout
reg         ovl_in;
always @(posedge clk_sys) begin
	ovl_s  <= ovl_p - ovl_p5[19:10];
	ovl_in <= g_tate ? (ovl_p < 10'd280) : (render_x < 10'd384);
end
wire [9:0] ovl_x10 = rot_act ? ({2'b00, rot_x} + 10'd48) : g_tate ? ({1'b0, render_y} + 10'd48) : ovl_s;
wire [8:0] ovl_x   = (rot_act ? video_on : ovl_in) ? ovl_x10[8:0] : 9'd400;
wire [8:0] ovl_y   = rot_act ? ({1'b0, rot_y} - 9'd8) : g_tate ? ovl_s[8:0] : render_y;
pause_overlay u_pause_ovl (
	.clk       (clk_sys),
	.pause     (pause),
	.clean     (status[18]),
	.vblank    (n_vblank),
	.narrow    (g_tate),     // vertical game: the picture is 224 wide, with and without the rotation
	.render_x  (ovl_x),
	.render_y  (ovl_y),
	.rgb_r_in  (video_r),
	.rgb_g_in  (video_g),
	.rgb_b_in  (video_b),
	.rgb_r_out (av_r),
	.rgb_g_out (av_g),
	.rgb_b_out (av_b)
);

// ── CRT Adjust + V-Size, in the framework ───────────────────────────────────
// crt_vsize and crt_adjust_sys live in sys/sys_top.v between scanlines and vga_osd: what stays here is the decode
// of the OSD and the true vertical blank, exported with the CRT_* ports. This way the HDMI stays bit-identical
// while the CRT is adjusted.

// ON/OFF (status[101]). With the scandoubler the pixel enable doubles and the base of the read generator no
// longer holds: only forced_scandoubler counts; Scale (status[7:5]) is the HDMI integer scaling, unrelated.
reg crt_on;
always @(posedge clk_sys) if (ce_pix) crt_on <= status[101] & ~forced_scandoubler;

// Bidirectional H-Size (status[100:96], two's complement -16..+15).
reg signed [4:0] hsize_s;
always @(posedge clk_sys) if (ce_pix) hsize_s <= $signed(status[100:96]);

// H-Position (status[85:79], 7 bits): the menu stores the index in the list of 97 entries (0, +1..+48,
// -48..-1): the wrap is done on the length of the list.
reg [6:0] hpos_d;
always @(posedge clk_sys) if (ce_pix) hpos_d <= status[85:79];
wire signed [8:0] hpos_off = (hpos_d <= 7'd48)
	? $signed({2'b0, hpos_d})
	: $signed({2'b0, hpos_d}) - 9'sd97;

// V-Shift (status[13:8], two's complement -32..+31 lines): the shrink of the V-Size pulls the top edge back and
// the recentring is done by hand.
reg signed [5:0] vshift_off;
always @(posedge clk_sys) if (ce_pix) vshift_off <= $signed(status[13:8]);

// V-Size (status[42:38], two's complement) and mode (status[43]: PVM / Cabinet). The module uses +N = shorter
// picture, so it is negated: the "+" of the OSD means taller, as the H-Size. PVM (retimer): 1 line per step.
// Cabinet (optical): 3 lines per step.
// Range on the raster of the core: a line is 512 pixels x 6 clocks = 3072 clocks, 224 active lines, VSync 3
// lines, frame 262 lines = 804,864 clocks (60 Hz: 260 lines = 798,720).
//  PVM: output lines between ceil(f/3175) = 254 and floor(f/2963) = 271 (60 Hz: 252..269): -8..+9 in both.
//  Cabinet: -14..+14 (RING_LINES 32).
// With the CRT Rotate the picture has 240 lines, from line 16 to line 255: the taller side stops where 255 lines are left
// (PVM: -7, at 60 Hz -5) and at -9 (Cabinet).
wire signed [5:0] vsz_step  = $signed(status[42:38]);
wire signed [7:0] vsz_ext   = {{2{vsz_step[5]}}, vsz_step};
wire signed [7:0] vsz_pvm_r = -vsz_ext;
wire signed [7:0] vsz_cab_r = -(vsz_ext + (vsz_ext <<< 1));
wire signed [7:0] vsz_req   = status[43] ? vsz_cab_r : vsz_pvm_r;
wire signed [7:0] vsz_min   = status[43] ? (rot_act ? -8'sd9 : -8'sd14)
                            : !rot_act ? -8'sd8 : status[19] ? -8'sd5 : -8'sd7;
wire signed [7:0] vsz_max   = status[43] ?  8'sd14 :  8'sd9;
wire signed [7:0] vsz_lim   = (vsz_req < vsz_min) ? vsz_min
                            : (vsz_req > vsz_max) ? vsz_max : vsz_req;
wire signed [5:0] vsz_lines = vsz_lim[5:0];
reg  signed [5:0] crt_vsize_d;
reg               crt_vsmode_d;
always @(posedge clk_sys) if (ce_pix) begin
	crt_vsize_d  <= crt_on ? vsz_lines : 6'sd0;
	crt_vsmode_d <= status[43];
end

assign CRT_ON     = crt_on;
assign CRT_HSIZE  = hsize_s;
assign CRT_HPOS   = hpos_off;
assign CRT_VSHIFT = vshift_off;
assign CRT_VSIZE  = crt_vsize_d;
assign CRT_VSMODE = crt_vsmode_d;
assign CRT_VBL    = VBlank;        // the true vertical blank of the raster that goes out, never the combined blank
// base of the read enable in eighths of a clock: the pixel is 6 clocks. With the CRT Rotate the tube reads the turned
// picture so that it keeps the proportions of the game (CPS1_rot): 6.25 clocks in the Fusion and the 480i, 10 in the Cut.
assign CRT_RD_BASE = !rot_act ? 9'd48 : rot_cut_on ? 9'd80 : 9'd50;
assign CRT_HALF    = rot_half_vs;

// Native outputs: the adjustment happens in sys_top, downstream.
assign VGA_R  = av_r;
assign VGA_G  = av_g;
assign VGA_B  = av_b;
assign VGA_HS = HSync;
assign VGA_VS = VSync;

// Aspect ratio: Original = 4:3 arcade display, Full Screen = 0:0. With the rotations (HDMI or CRT) the picture is
// vertical: 3:4.
// The window of the CRT Rotate Cut: 224 lines of the game by 240 of its 384 columns, 6:5.
wire [11:0] arx = (!ar) ? (rot_cut_on ? 12'd6 : (rotate_en | rot_act) ? 12'd3 : 12'd4) : (ar - 1'd1);
wire [11:0] ary = (!ar) ? (rot_cut_on ? 12'd5 : (rotate_en | rot_act) ? 12'd4 : 12'd3) : 12'd0;

// Integer scaling: video_freak measures the video of the core, not rotated. With the rotation the scaler gets
// the rotated frame, and the integer factor is computed on its size (FB_WIDTH, FB_HEIGHT of screen_rotate).
wire [12:0] vf_arx, vf_ary, rot_arx, rot_ary;
assign VIDEO_ARX = rotate_en ? rot_arx : vf_arx;
assign VIDEO_ARY = rotate_en ? rot_ary : vf_ary;
video_scale_int rot_scale
(
	.CLK_VIDEO  (clk_sys),
	.HDMI_WIDTH (HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.SCALE      (status[7:5]),
	.hsize      (FB_WIDTH),
	.vsize      (FB_HEIGHT),
	.arx_i      (arx),
	.ary_i      (ary),
	.arx_o      (rot_arx),
	.ary_o      (rot_ary)
);

video_freak video_freak
(
	.CLK_VIDEO(clk_sys),
	.CE_PIXEL(ce_pix),
	.VGA_VS(VSync),
	.HDMI_WIDTH(HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.VGA_DE(VGA_DE),
	.VIDEO_ARX(vf_arx),
	.VIDEO_ARY(vf_ary),
	.VGA_DE_IN(~(HBlank | VBlank)),
	.ARX(arx),
	.ARY(ary),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE(status[7:5])    // 0=Normal,1=V-Int,2=Narrower,3=Wider,4=HV-Integer
);

// ── HDMI rotation (vertical games) ──────────────────────────────────────────
// screen_rotate (sys/arcade_video.v) watches the video of the core and writes the rotated frame in the DDR3
// (0x24000000); the scaler reads it from there. Its writes pass through a queue (it has no handshake) and
// through the game side of the savestate gate, inside the game top. With no rotation and no flip FB_EN = 0,
// nothing is written.
wire        video_rotated;

screen_rotate u_screen_rotate
(
	.CLK_VIDEO     (clk_sys),
	.CE_PIXEL      (ce_pix),

	.VGA_R         (VGA_R),
	.VGA_G         (VGA_G),
	.VGA_B         (VGA_B),
	.VGA_HS        (VGA_HS),
	.VGA_VS        (VGA_VS),
	.VGA_DE        (~(HBlank | VBlank)),

	.rotate_ccw    (rotate_ccw),
	.no_rotate     (~rotate_en),
	.flip          (flip_180),
	.video_rotated (video_rotated),

	.FB_EN         (FB_EN),
	.FB_FORMAT     (FB_FORMAT),
	.FB_WIDTH      (FB_WIDTH),
	.FB_HEIGHT     (FB_HEIGHT),
	.FB_BASE       (FB_BASE),
	.FB_STRIDE     (FB_STRIDE),
	.FB_VBL        (FB_VBL),
	.FB_LL         (FB_LL),

	.DDRAM_CLK     (),
	.DDRAM_BUSY    (1'b0),
	.DDRAM_BURSTCNT(),
	.DDRAM_ADDR    (rot_addr),
	.DDRAM_DIN     (rot_din),
	.DDRAM_BE      (rot_be),
	.DDRAM_WE      (rot_we),
	.DDRAM_RD      ()
);

CPS1_rotate_fifo u_rot_fifo (
	.clk      (clk_sys),
	.reset    (reset),
	.rot_addr (rot_addr),
	.rot_din  (rot_din),
	.rot_be   (rot_be),
	.rot_we   (rot_we),
	.ddr_addr (rot_ddr_addr),
	.ddr_din  (rot_ddr_din),
	.ddr_be   (rot_ddr_be),
	.ddr_we   (rot_ddr_we),
	.ddr_busy (rot_ddr_busy),
	.hold     (rot_ddr_hold)
);

// LED: on during the download
assign LED_USER = ioctl_download;

endmodule
