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

/*  The board of the game, as its MRA gives it (ROM index 1, sent before the ROMs): 256 bytes for the CPS-B chip
    and the PAL of the B-board (the fields of MAME's CPS1 configuration table, src/mame/capcom/cps1_v.cpp by Paul Leaman,
    BSD-3-Clause), then 16 more bytes for the core and, on the QSound boards, 128 for that board.

    Byte  Field
       0  address of the CPS-B register that returns the board's ID (FF: none)
     1-2  the ID (low byte first)
     3,4  addresses of the two factors of the CPS-B multiplier (FF: none)
     5,6  addresses of the low and of the high word of the product
       7  address of the layer control register
    8-11  addresses of the four priority mask registers
      12  address of the palette control register
   13-17  the layer enable masks: scroll 1, 2, 3, stars 1, 2 (these two are equal on the boards with stars)
   18,19  addresses of the extra input ports IN2 and IN3 (FF or 00: none)
      20  address of the extra output port (FF: none); the core does not use it
      21  number of tile code ranges of the PAL (up to 18)
      22  68000 clock in MHz: 12, any other value 10
      23  extra input ports: 0 or 1 buttons 4-6 of players 1 and 2, if the board has the port (QSound boards: none),
          2 players 3 and 4, 3 player 3 only (QSound boards),
          4 the quiz boards: button 4 of players 1 and 2 on bits 7 and 15 of the players port, IN2 and IN3 at rest,
          5 the steering wheel of Magical Pumpkin on bits 0 and 1 of the players port,
          6 the two dials of Forgotten Worlds (CPS1_dials)
   24-39  sizes of the four graphics ROM banks (32 bits each, low byte first), in 8 x 8 tiles
   40...  the ranges, 12 bytes each: kind (bit 0 objects, 1-3 scroll 1-3, 4 stars), bank, two unused bytes,
          first and last tile code (32 bits each, low byte first), in 8 x 8 tiles
     256  turn of the picture, as MAME's ROT: 0 none, 3 ROT270
     257  star fields: [0] the board has their ROM, [1] at $200000 of the graphics (otherwise at the start)
 258-264  vertical games, where the program keeps the players (CPS1_rot_cam; addresses in $FF0000-$FFFFFF, low byte first):
 258,259  the column of player 1
 260,261  bytes from a player to the next
 262,263  a byte that is not zero when player 1 is in play
     264  [1:0] players (0: no camera), [7] the column is the one in the level: less the scroll of layer 2
     265  [0] the CPS-B registers are at $8001C0-$8001FF (sf2ee, sf2ue) instead of $800140-$80017F
          [1] the board of Pang! 3: the upper half of its program is encrypted, a settings EEPROM of 16-bit words at $80017A
              (bytes 284-287 give its layout), no DIP switches
          [2] the board of Ganbare! Marine Kun: a clock at the end of the work RAM, the raster interrupt of the CPS-B-21
 266-271  reserved
 The QSound board (xcfg, byte k at xcfg[8*(k-272) +: 8]):
     272  [0] the game has the QSound board (Z80 at 8 MHz with Kabuki, DL-1425, EEPROM) in place of the YM2151 and the MSM6295
          [1] its sample ROM is 4 MB (otherwise 2 MB)
          [2] the 68000 reads the Z80 program at $F00000 (MAME's region audiorom_raw: the Slam Masters sets); otherwise 0
          [3] buttons 3 of players 3 and 4 on bits 7 and 15 of the players port (Slam Masters, Muscle Bomber)
 273-276  Kabuki swap_key1 (low byte first)
 277-280  Kabuki swap_key2
 281,282  Kabuki addr_key
     283  Kabuki xor_key
 284      the family of the settings EEPROM (CPS1_eeprom_img): 0 none, 1 Warriors of Fate, 2 Cadillacs and Dinosaurs,
          3 The Punisher, 4 Slam Masters, 5 Muscle Bomber Duo
 285-287  the address of the block of the EEPROM in the 68000 program (low byte first)
 288-399  reserved

    Addresses are byte offsets inside the CPS-B register block ($00-$3E, even).
    The bytes are written only by the download, never by a reset: byte k is cfg[8*k +: 8].
*/

module CPS1_config
(
	input  wire          clk,
	input  wire          ioctl_wr,
	input  wire   [15:0] ioctl_index,
	input  wire   [26:0] ioctl_addr,
	input  wire   [15:0] ioctl_dout,     // two bytes per write: [7:0] the one at the even address
	output reg  [2175:0] cfg,
	output reg  [1023:0] xcfg,           // bytes 272-399
	output wire          cpu_12mhz,      // 68000 at 12 MHz (10 otherwise)
	output wire    [1:0] extra_inputs,   // byte 23, values 0-3
	output wire          quiz_inputs,    // button 4 on the players port
	output wire          wheel_inputs,   // steering wheel on the players port
	output wire          dial_inputs,    // the two dials
	output wire          cpsb_high,      // CPS-B registers at $8001C0
	output wire          pang3,          // the board of Pang! 3
	output wire          ganbare,        // the board of Ganbare! Marine Kun
	output wire          tate            // vertical game
);

	localparam [26:0] N_BYTES = 27'd272;
	localparam [26:0] X_END   = 27'd400;

	initial cfg  = 2176'd0;
	initial xcfg = 1024'd0;
	always @(posedge clk) begin
		if (ioctl_wr && (ioctl_index == 16'd1) && (ioctl_addr < N_BYTES))
			cfg[{ioctl_addr[8:1], 4'b0000} +: 16] <= ioctl_dout;
		// a new configuration clears the QSound bytes: the MRAs of the YM2151 boards send only the first 272
		if (ioctl_wr && (ioctl_index == 16'd1) && (ioctl_addr == 27'd0))
			xcfg <= 1024'd0;
		if (ioctl_wr && (ioctl_index == 16'd1) && (ioctl_addr >= N_BYTES) && (ioctl_addr < X_END))
			xcfg[{ioctl_addr[8:1] - 8'd136, 4'b0000} +: 16] <= ioctl_dout;
	end

	assign cpu_12mhz    = (cfg[8*22 +: 8] == 8'd12);
	assign quiz_inputs  = (cfg[8*23 +: 8] == 8'd4);
	assign wheel_inputs = (cfg[8*23 +: 8] == 8'd5);
	assign dial_inputs  = (cfg[8*23 +: 8] == 8'd6);
	assign cpsb_high    = cfg[8*265];
	assign pang3        = cfg[8*265 + 1];
	assign ganbare      = cfg[8*265 + 2];
	assign extra_inputs = (cfg[8*23 +: 8] <= 8'd3) ? cfg[8*23 +: 2] : 2'd0;
	assign tate         = (cfg[8*256 +: 8] != 8'd0);

endmodule
