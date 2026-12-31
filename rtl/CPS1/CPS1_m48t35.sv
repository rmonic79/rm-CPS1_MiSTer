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

/*  The clock of the M48T35 of Ganbare! Marine Kun: the eight registers at the end of its RAM (MAME's
    src/devices/machine/timekpr.cpp, Aaron Giles and smf, BSD-3-Clause).

      0  control: bit 7 W, bit 6 R      4  day of the week, 1-7
      1  seconds, bit 7 stops the clock 5  date
      2  minutes                        6  month
      3  hours                          7  year         (all BCD)

    What the program reads and writes is a copy (reg_f). The clock counts apart (cnt), and at every second goes into the copy,
    unless W or R is set: R holds the copy still while the program reads it, W while it writes a new time, which the clock
    takes when W goes back to 0.
    Ganbare sets the clock by itself when it finds its RAM blank, and at every boot wants to see the seconds move. The clock
    does not stop in the pause or with the reset.
*/
module CPS1_m48t35 #(parameter [25:0] SECOND = 26'd47_999_999)     // clocks of a second, less one
(
	input  wire       clk,             // 48 MHz
	input  wire [2:0] addr,
	input  wire       we,              // held for the whole write
	input  wire [7:0] wdata,
	output wire [7:0] rdata
);

	reg  [7:0] reg_f [0:7];
	reg  [7:0] cnt   [1:7];
	reg [25:0] div = 26'd0;
	reg  [2:0] st  = 3'd0;             // the field that counts now, one per clock; 0 none
	reg        carry = 1'b0;
	reg        show  = 1'b0;           // the new time goes into the copy
	integer i;
	initial begin
		for (i = 0; i < 8; i = i + 1) reg_f[i] = 8'h00;
		for (i = 1; i < 8; i = i + 1) cnt[i]   = 8'h00;
	end

	assign rdata = reg_f[addr];

	wire second = (div == SECOND);

	// the field: its bits, its first and its last value
	reg [7:0] mask, first, last;
	wire leap = (cnt[7][4] ? (cnt[7][1:0] == 2'd2) : (cnt[7][1:0] == 2'd0));   // the year divided by 4, from its BCD digits
	always @(*) begin
		mask  = 8'h7F;
		first = 8'h00;
		last  = 8'h59;
		case (st)
			3'd3: begin mask = 8'h3F; last = 8'h23; end
			3'd4: begin mask = 8'h07; first = 8'h01; last = 8'h07; end
			3'd5: begin
				mask  = 8'h3F;
				first = 8'h01;
				case (cnt[6][4:0])
					5'h02:                      last = leap ? 8'h29 : 8'h28;
					5'h04, 5'h06, 5'h09, 5'h11: last = 8'h30;
					default:                    last = 8'h31;
				endcase
			end
			3'd6: begin mask = 8'h1F; first = 8'h01; last = 8'h12; end
			3'd7: begin mask = 8'hFF; last = 8'h99; end
			default: ;
		endcase
	end
	wire [7:0] v    = (st == 3'd0) ? 8'h00 : cnt[st];
	wire [7:0] val  = v & mask;
	wire [8:0] inc  = (val[3:0] >= 4'd9) ? ({1'b0, val[7:4], 4'h0} + 9'h010) : ({1'b0, val} + 9'h001);
	wire       over = (inc > {1'b0, last});

	always @(posedge clk) begin
		div  <= second ? 26'd0 : div + 26'd1;
		show <= 1'b0;
		if (second & ~cnt[1][7]) begin
			st    <= 3'd1;
			carry <= 1'b1;
		end else if (st != 3'd0) begin
			if (carry) cnt[st] <= (v & ~mask) | (over ? first : inc[7:0]);
			if (st != 3'd4) carry <= carry & over;      // the date follows the hours, not the day of the week
			st   <= st + 3'd1;                          // after the year, 0
			show <= (st == 3'd7);
		end
		if (show & ~reg_f[0][7] & ~reg_f[0][6])
			for (i = 1; i < 8; i = i + 1) reg_f[i] <= cnt[i];
		if (we) begin
			reg_f[addr] <= wdata;
			if (addr == 3'd0) begin
				if (reg_f[0][7] & ~wdata[7])
					for (i = 1; i < 8; i = i + 1) cnt[i] <= reg_f[i];
				if (reg_f[0][6] & ~wdata[7])
					for (i = 1; i < 8; i = i + 1) reg_f[i] <= cnt[i];
			end
		end
	end

endmodule
