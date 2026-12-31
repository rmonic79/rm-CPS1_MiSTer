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

/*  The image of the settings EEPROM of the QSound games and of Pang! 3, written into CPS1_eeprom at every reset.

    Each game keeps in its 68000 program a block of 128 bytes that it copies into the EEPROM when the EEPROM does not hold its
    marks (a blank EEPROM), and again when the test menu saves the settings. The image is that block, taken from the program
    as the download brings it (the address of the block comes from the MRA), with the bytes of the settings put in from the
    DIP switches of the OSD. None of these games keeps a checksum: at boot they check only the marks of the block (a header,
    a trailer, and the second copy of Muscle Bomber Duo), which come from the program itself.

    xcfg byte 12 (configuration byte 284): the family of the game; bytes 13-15: the address of the block in the program.

    The DIP switches (dsw), one field per setting of the test menu, its value the index of the menu entry (0 the first):
      Warriors of Fate     coin 3-0, continue 4, flip 5, demo sound 6, sound 7, play mode 9-8, difficulty 12-10, lives 15-13,
                           extend 17-16                               -> bytes $08-$10
      Cadillacs and Dino.  coin 3-0, continue 4, flip 5, demo sound 6, sound 7, play mode 9-8, difficulty 12-10,
                           difficulty 2 14-13, lives 16-15, extend 18-17 -> bytes $08-$12 ($11 free play: coin 9; continue
                           on with coin 8, as the menu sets them)
      The Punisher         coin 3-0, continue 4, flip 5, demo sound 6, sound 7, difficulty 10-8, lives 12-11, extend 14-13,
                           player select 15                           -> bytes $0C-$14
      Slam Masters,        coin 3-0, continue 4, flip 5, demo sound 6, sound 7, cabinet 9-8, chuter 10, difficulty 13-11,
      Muscle Bomber Duo    join in 14, game mode 15                   -> bit fields of bytes $06-$08, $09 the copy of the sound
                           choice, $0A and $0B zero; Muscle Bomber Duo has the 64 bytes twice
      Pang! 3              coin 3-0, level 6-4, extend 8-7, lives 10-9, free play 11, flip 12, demo sound 13, continue 14
                           -> bit fields of bytes $10-$12 (coin 8, 2 coins to start and 1 to continue: with continue on, as
                           the menu sets it); 64 bytes twice, the second time too from the one block the program has
    A field value past the last entry of its menu reads as the first entry.
*/
module CPS1_eeprom_img
(
	input  wire          clk,
	// the download: the block is taken from the 68000 program as it arrives
	input  wire          ioctl_wr,
	input  wire   [15:0] ioctl_index,
	input  wire   [26:0] ioctl_addr,
	input  wire   [15:0] ioctl_dout,
	input  wire [1023:0] xcfg,
	input  wire   [23:0] dsw,
	input  wire    [6:0] addr,
	output reg     [7:0] data           // the byte of the addr of the clock before
);

	localparam [2:0] F_NONE = 3'd0, F_WOF = 3'd1, F_DINO = 3'd2, F_PUN = 3'd3, F_SLAM = 3'd4, F_MBD = 3'd5, F_PANG = 3'd6;
	wire  [2:0] fam = xcfg[8*12 +: 3];
	wire [23:0] blk = xcfg[8*13 +: 24];

	// ── the block of the program: the word of the download taken in one clock (address, data and strobe together), written
	//    in the next ──
	(* ramstyle = "MLAB,no_rw_check" *) reg [15:0] dflt [0:63];
	reg         c_wr;
	reg  [26:0] c_addr;
	reg  [15:0] c_dout;
	wire [26:0] rel = c_addr - {3'd0, blk};
	always @(posedge clk) begin
		c_wr   <= ioctl_wr && (ioctl_index == 16'd0);
		c_addr <= ioctl_addr;
		c_dout <= ioctl_dout;
		if (c_wr && (rel < 27'd128)) dflt[rel[6:1]] <= c_dout;
	end

	// ── the settings ──
	wire [3:0] coin  = dsw[3:0];
	wire       cont  = dsw[4], flip = dsw[5], demo = dsw[6], sound = dsw[7];
	wire [3:0] coin10 = (coin > 4'd9) ? 4'd0 : coin;                      // ten entries
	wire [3:0] coin9  = (coin > 4'd8) ? 4'd0 : coin;                      // nine (Muscle Bomber Duo)
	wire [1:0] play   = (dsw[9:8] == 2'd3) ? 2'd0 : dsw[9:8];             // three entries
	wire [1:0] cab    = (dsw[9:8] == 2'd3) ? 2'd0 : dsw[9:8];

	// Slam Masters and Muscle Bomber Duo: bytes 6, 7, 8 from the tables of the menu
	wire [3:0] smc    = (fam == F_MBD) ? coin9 : coin10;
	wire       sm_2cs = (fam == F_MBD) ? (smc == 4'd8) : (smc == 4'd9);   // 2 coins start
	wire       sm_fp  = (fam == F_SLAM) && (smc == 4'd8);                  // free play
	wire [7:0] sm6 = {~dsw[10], sm_2cs, 3'b000, (smc < 4'd8) ? smc[2:0] : 3'd0};
	wire [7:0] sm7 = {(cab == 2'd0) ? 2'b10 : (cab == 2'd1) ? 2'b00 : 2'b11, dsw[14], sound, 1'b0, dsw[13:11] + 3'd3};
	wire [7:0] sm8 = {1'b0, cont, ~demo, flip, 1'b0, sm_fp, dsw[15], 1'b0};

	reg       ovr;
	reg [7:0] val;
	always @(*) begin
		ovr = 1'b1;
		val = 8'h00;
		case (fam)
			F_WOF: case (addr)
				7'h08: val = {4'd0, coin10};
				7'h09: val = {7'd0, cont};
				7'h0A: val = {7'd0, demo};
				7'h0B: val = {7'd0, flip};
				7'h0C: val = {7'd0, sound};
				7'h0D: val = {6'd0, play};
				7'h0E: val = {5'd0, dsw[12:10]};
				7'h0F: val = {5'd0, dsw[15:13]};
				7'h10: val = {6'd0, dsw[17:16]};
				default: ovr = 1'b0;
			endcase
			F_DINO: case (addr)
				7'h08: val = {4'd0, coin10};
				7'h09: val = {7'd0, cont | (coin10 == 4'd8)};
				7'h0A: val = {7'd0, demo};
				7'h0B: val = {7'd0, flip};
				7'h0C: val = {7'd0, sound};
				7'h0D: val = {6'd0, play};
				7'h0E: val = {5'd0, dsw[12:10]};
				7'h0F: val = {6'd0, dsw[16:15]};
				7'h10: val = {6'd0, dsw[18:17]};
				7'h11: val = {7'd0, coin10 == 4'd9};
				7'h12: val = {6'd0, dsw[14:13]};
				default: ovr = 1'b0;
			endcase
			F_PUN: case (addr)
				7'h0C: val = {4'd0, coin10};
				7'h0D: val = {7'd0, cont};
				7'h0E: val = {7'd0, flip};
				7'h0F: val = {7'd0, demo};
				7'h10: val = {7'd0, sound};
				7'h11: val = {5'd0, dsw[10:8]};
				7'h12: val = {6'd0, dsw[12:11]};
				7'h13: val = {6'd0, dsw[14:13]};
				7'h14: val = {7'd0, dsw[15]};
				default: ovr = 1'b0;
			endcase
			F_SLAM, F_MBD: begin
				ovr = (fam == F_MBD || !addr[6]) && (addr[5:0] >= 6'h06) && (addr[5:0] <= 6'h0B);
				case (addr[5:0])
					6'h06:   val = sm6;
					6'h07:   val = sm7;
					6'h08:   val = sm8;
					6'h09:   val = sound ? 8'h00 : 8'hFF;
					default: val = 8'h00;
				endcase
			end
			F_PANG: case (addr[5:0])
				6'h10:   val = (coin9 == 4'd8) ? 8'h40 : {5'd0, coin9[2:0]};
				6'h11:   val = {3'd0, dsw[8:7], dsw[6:4]};
				6'h12:   val = {1'b0, dsw[14] | (coin9 == 4'd8), dsw[13], dsw[12], 1'b0, dsw[11], dsw[10:9]};
				default: ovr = 1'b0;
			endcase
			default: ovr = 1'b0;
		endcase
	end

	wire [15:0] w = dflt[{addr[6] & (fam != F_PANG), addr[5:1]}];
	always @(posedge clk)
		data <= (fam == F_NONE) ? 8'hFF : ovr ? val : addr[0] ? w[15:8] : w[7:0];

endmodule
