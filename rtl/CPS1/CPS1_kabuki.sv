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

/*  Kabuki: the Z80 of the QSound board runs encrypted code from $0000-$7FFF. A byte is decrypted on the way from the ROM to
    the Z80, as MAME's src/mame/capcom/kabuki.cpp (Nicola Salmoria, BSD-3-Clause) describes it: bit swaps of adjacent pairs,
    rotations and an XOR, chosen by a select word that comes from the address. An opcode fetch (M1) and a data read of the same
    address decrypt differently:
      opcode: select = address + addr_key
      data:   select = (address ^ $1FC0) + addr_key + 1
    The four keys of the game come from the MRA (CPS1_config). The ROM itself is the one of MAME, as it is.
*/
module CPS1_kabuki
(
	input  wire [31:0] swap_key1,
	input  wire [31:0] swap_key2,
	input  wire [15:0] addr_key,
	input  wire  [7:0] xor_key,
	input  wire [15:0] addr,
	input  wire        opcode,      // M1 fetch
	input  wire  [7:0] din,
	output wire  [7:0] dout
);

	// swap the pair p (bits 2p, 2p+1) when the select bit chosen by the key nibble is set
	function automatic logic [7:0] swap_pair(input logic [7:0] v, input logic [1:0] p, input logic do_it);
		logic [7:0] r; r = v;
		if (do_it) begin r[2*p] = v[2*p + 1]; r[2*p + 1] = v[2*p]; end
		return r;
	endfunction

	// bitswap1: pairs 0, 1, 2, 3 by key nibbles 0, 1, 2, 3; bitswap2: pairs 0, 1, 2, 3 by key nibbles 3, 2, 1, 0
	function automatic logic [7:0] bitswap1(input logic [7:0] v, input logic [15:0] key, input logic [7:0] sel);
		logic [7:0] r; r = v;
		r = swap_pair(r, 2'd0, sel[key[2:0]]);
		r = swap_pair(r, 2'd1, sel[key[6:4]]);
		r = swap_pair(r, 2'd2, sel[key[10:8]]);
		r = swap_pair(r, 2'd3, sel[key[14:12]]);
		return r;
	endfunction
	function automatic logic [7:0] bitswap2(input logic [7:0] v, input logic [15:0] key, input logic [7:0] sel);
		logic [7:0] r; r = v;
		r = swap_pair(r, 2'd0, sel[key[14:12]]);
		r = swap_pair(r, 2'd1, sel[key[10:8]]);
		r = swap_pair(r, 2'd2, sel[key[6:4]]);
		r = swap_pair(r, 2'd3, sel[key[2:0]]);
		return r;
	endfunction
	function automatic logic [7:0] rol1(input logic [7:0] v); return {v[6:0], v[7]}; endfunction

	wire [15:0] sel = opcode ? (addr + addr_key) : ((addr ^ 16'h1FC0) + addr_key + 16'd1);

	logic [7:0] b;
	always_comb begin
		b = bitswap1(din, swap_key1[15:0], sel[7:0]);
		b = rol1(b);
		b = bitswap2(b, swap_key1[31:16], sel[7:0]);
		b = b ^ xor_key;
		b = rol1(b);
		b = bitswap2(b, swap_key2[15:0], sel[15:8]);
		b = rol1(b);
		b = bitswap1(b, swap_key2[31:16], sel[15:8]);
	end
	assign dout = b;

endmodule
