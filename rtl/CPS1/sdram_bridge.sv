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

// sdram_bridge -- the ROM download and the ROM readers on the four toggle ports of sdrc_mister.
//   Port 0: ROM download (writes)
//   Port 1: program ROM of the 68000
//   Port 2: video RAM, the side of the 68000 (the video reads it on a graphics port)
//   Port 3: phrase ROM of the MSM6295, or the sample ROM of the QSound board
// The graphics ROM is read on the graphics ports of sdrc_mister, not here.
//
// Toggle protocol of the controller: a request is pending while req != ack; ack follows req when the access
// is done, with the read word in dout. The 68000 side asks with a rising edge and gets a one-cycle ready.
//
// The ROM file of a game (MRA, index 0) is the regions one after the other, bytes in the order of the memory:
//   $000000  program of the 68000, 4 MB (high byte of each word first)
//   $400000  graphics, 8 MB
//   $C00000  program of the Z80, 64 KB (kept in block RAM by the sound board, and written here too)
//   $C10000  phrases of the MSM6295, 256 KB
// The QSound boards, from $C00000:
//   $C00000  program of the Z80, 128 KB (block RAM of the sound board)
//   $C20000  program of the DL-1425, 8 KB (block RAM of the sound board)
//   $C40000  sample ROM, 2 or 4 MB
// In the SDRAM (32 MB, word addresses):
//   $000000  graphics
//   $400000  video RAM, 96K words (not part of the file)
//   $800000  program of the 68000
//   $C00000  the file from $C00000 (8 MB of it at most): Z80 program, then the phrases at word $C08000, or the
//            QSound samples at word $C20000
// The controller spreads consecutive blocks of 512 words over the four banks of the chip by itself.
// A word of the SDRAM holds two bytes of the file: [7:0] the one at the even address, [15:8] the next.

module sdram_bridge (
	input         clk,
	input         reset,
	input         sdram_ready,   // high when the controller has finished its power-up sequence

	// ==================== Download from HPS ====================
	input         ioctl_download,
	input         ioctl_wr,
	input  [26:0] ioctl_addr,
	input  [15:0] ioctl_dout,    // 16 bits: WIDE = 1
	input  [15:0] ioctl_index,
	output        ioctl_wait,

	// ==================== Program ROM of the 68000 (port 1) ====================
	input  [23:0] main_byte_addr,
	input         main_req,        // rising edge: one read
	output [15:0] main_data,       // the word as the 68000 reads it
	output reg    main_ready,      // one cycle when it is there

	// ==================== Video RAM (port 2) ====================
	// vram_go: one clock, with the rest; vram_done: one clock when the access is over, with the word read
	input         vram_go,
	input         vram_we,
	input  [16:0] vram_addr,
	input  [15:0] vram_wdata,
	input   [1:0] vram_be,
	output reg    vram_done,
	output reg [15:0] vram_rdata,

	// ==================== Phrase ROM of the MSM6295 (port 3) ====================
	// oki_ok = oki_data is the byte of oki_byte_addr
	input  [17:0] oki_byte_addr,
	output reg [7:0] oki_data,
	output reg    oki_ok,

	// ==================== Sample ROM of the QSound board (port 3, in its place) ====================
	// one read per qs_req (one clock, at most one in flight): qs_valid (one clock) with the byte
	input         qsound,
	input         qs_req,
	input  [21:0] qs_byte_addr,
	output reg [7:0] qs_data,
	output reg    qs_valid,

	// ==================== Toggle ports of the controller ====================
	output     [24:1] sdram_addr0,
	output     [15:0] sdram_din0,
	output            sdram_wrl0,
	output            sdram_wrh0,
	output            sdram_req0,
	input             sdram_ack0,

	output     [24:1] sdram_addr1,
	output     [15:0] sdram_din1,
	output            sdram_wrl1,
	output            sdram_wrh1,
	output reg        sdram_req1,
	input             sdram_ack1,
	input      [15:0] sdram_dout1,

	output reg [24:1] sdram_addr2,
	output reg [15:0] sdram_din2,
	output reg        sdram_wrl2,
	output reg        sdram_wrh2,
	output reg        sdram_req2,
	input             sdram_ack2,
	input      [15:0] sdram_dout2,

	output     [24:1] sdram_addr3,
	output     [15:0] sdram_din3,
	output            sdram_wrl3,
	output            sdram_wrh3,
	output reg        sdram_req3,
	input             sdram_ack3,
	input      [15:0] sdram_dout3
);

// the ROM ports never write
assign sdram_din1  = 16'd0;
assign sdram_wrl1  = 1'b0;
assign sdram_wrh1  = 1'b0;
assign sdram_din3  = 16'd0;
assign sdram_wrl3  = 1'b0;
assign sdram_wrh3  = 1'b0;

// ================================================================
// PORT 0: the download
// ================================================================
// Each word of the file is written once.
reg [15:0] dl_word;
reg [26:0] dl_addr;
reg        dl_toggle;
reg        dl_wait_r;     // a word is being written

wire dl_idle = (sdram_ack0 == dl_toggle);

// where the word goes: the region from the top bits of its address in the file
wire        dl_prg = (dl_addr < 27'h0400000);
wire        dl_aud = (dl_addr >= 27'h0C00000);
wire [22:0] dl_gfx_off = {~dl_addr[22], dl_addr[21:0]};   // file address - $400000, 0..$7FFFFF
wire [26:0] dl_aud_off = dl_addr - 27'h0C00000;           // 0..$7FFFFF

always @(posedge clk) begin
	if (reset) begin
		dl_toggle <= 1'b0;
		dl_wait_r <= 1'b0;
	end else begin
		if (~ioctl_download) dl_wait_r <= 1'b0;

		if (ioctl_download && ioctl_wr && ioctl_index == 16'd0) begin
			dl_word   <= ioctl_dout;
			dl_addr   <= ioctl_addr;
			dl_wait_r <= 1'b1;
			dl_toggle <= ~dl_toggle;
		end
		else if (dl_wait_r && dl_idle) begin
			dl_wait_r <= 1'b0;
		end
	end
end

assign ioctl_wait = dl_wait_r | (ioctl_download & ~sdram_ready);

assign sdram_addr0 = dl_prg ? {2'b10, 1'b0, dl_addr[21:1]}
                   : dl_aud ? {2'b11, dl_aud_off[22:1]}
                   :          {2'b00, dl_gfx_off[22:1]};
assign sdram_din0  = dl_word;
assign sdram_wrl0  = 1'b1;
assign sdram_wrh0  = 1'b1;
assign sdram_req0  = dl_toggle;

// ================================================================
// PORT 1: program ROM of the 68000
// ================================================================
// The rising edge of main_req starts one read; main_ready pulses when the word is there.
reg        main_req_prev;
reg        main_pending;
reg [15:0] main_data_reg;

always @(posedge clk) begin
	if (reset) begin
		sdram_req1    <= 1'b0;
		main_pending  <= 1'b0;
		main_ready    <= 1'b0;
		main_req_prev <= 1'b0;
		main_data_reg <= 16'd0;
	end else begin
		main_ready    <= 1'b0;
		main_req_prev <= main_req;

		if (main_req && !main_req_prev && !main_pending) begin
			sdram_req1   <= ~sdram_req1;
			main_pending <= 1'b1;
		end

		if (main_pending && (sdram_ack1 == sdram_req1)) begin
			main_data_reg <= sdram_dout1;
			main_ready    <= 1'b1;
			main_pending  <= 1'b0;
		end
	end
end

// the 68000 has its high byte at the even address: the first of the two bytes of the word of the SDRAM
assign main_data   = {main_data_reg[7:0], main_data_reg[15:8]};
assign sdram_addr1 = {2'b10, 1'b0, main_byte_addr[21:1]};

// ================================================================
// PORT 2: video RAM, the side of the 68000
// ================================================================
reg vram_pending;
always @(posedge clk) begin
	vram_done <= 1'b0;
	if (reset) begin
		sdram_req2   <= 1'b0;
		sdram_wrl2   <= 1'b0;
		sdram_wrh2   <= 1'b0;
		vram_pending <= 1'b0;
	end else if (!vram_pending) begin
		if (vram_go) begin
			sdram_addr2  <= {2'b01, 5'd0, vram_addr};
			sdram_din2   <= vram_wdata;
			sdram_wrl2   <= vram_we & vram_be[0];
			sdram_wrh2   <= vram_we & vram_be[1];
			sdram_req2   <= ~sdram_req2;
			vram_pending <= 1'b1;
		end
	end else if (sdram_ack2 == sdram_req2) begin
		vram_rdata   <= sdram_dout2;
		vram_done    <= 1'b1;
		vram_pending <= 1'b0;
	end
end

// ================================================================
// PORT 3: phrase ROM of the MSM6295 (256 KB), or the sample ROM of the QSound board
// ================================================================
// MSM6295: a new address starts a read; the byte asked for is the low or the high half of the word.
// QSound: each qs_req starts a read (the DL-1425 waits for it).
localparam [21:0] OKI_BASE = 22'h008000;
localparam [21:0] QS_BASE  = 22'h020000;

reg [17:0] oki_addr_prev;
reg        oki_pending;
reg        oki_byte_lsb_d;
reg        qs_pending;
reg [21:0] qs_addr_r;

wire oki_addr_changed = (oki_byte_addr != oki_addr_prev);

always @(posedge clk) begin
	qs_valid <= 1'b0;
	if (reset) begin
		sdram_req3     <= 1'b0;
		oki_addr_prev  <= 18'h3FFFF;
		oki_pending    <= 1'b0;
		oki_byte_lsb_d <= 1'b0;
		oki_data       <= 8'd0;
		oki_ok         <= 1'b0;
		qs_pending     <= 1'b0;
		qs_addr_r      <= 22'd0;
		qs_data        <= 8'd0;
	end else if (qsound) begin
		if (qs_req && !qs_pending) begin
			sdram_req3 <= ~sdram_req3;
			qs_addr_r  <= qs_byte_addr;
			qs_pending <= 1'b1;
		end
		if (qs_pending && (sdram_ack3 == sdram_req3)) begin
			qs_data    <= qs_addr_r[0] ? sdram_dout3[15:8] : sdram_dout3[7:0];
			qs_valid   <= 1'b1;
			qs_pending <= 1'b0;
		end
	end else begin
		if (oki_addr_changed && !oki_pending && !ioctl_download) begin
			sdram_req3     <= ~sdram_req3;
			oki_addr_prev  <= oki_byte_addr;
			oki_byte_lsb_d <= oki_byte_addr[0];
			oki_pending    <= 1'b1;
			oki_ok         <= 1'b0;
		end
		if (oki_pending && (sdram_ack3 == sdram_req3)) begin
			oki_data       <= oki_byte_lsb_d ? sdram_dout3[15:8] : sdram_dout3[7:0];
			oki_ok         <= 1'b1;
			oki_pending    <= 1'b0;
		end
		// A download rewrites the SDRAM: the byte held is dropped, and asked again after it. This bridge is reset
		// only with the PLL, and the game runs on an empty SDRAM before the ROMs arrive.
		if (ioctl_download) begin
			oki_ok        <= 1'b0;
			oki_addr_prev <= 18'h3FFFF;
		end
	end
end

assign sdram_addr3 = qsound ? {2'b11, QS_BASE + {1'b0, qs_addr_r[21:1]}}
                            : {2'b11, OKI_BASE + {5'd0, oki_addr_prev[17:1]}};

endmodule
