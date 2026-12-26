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

// rom_cache — Direct-mapped cache for the program ROM of the CPU, instructions and data.
// 512 entries × 16-bit: a hit needs no access to the SDRAM.
// It sits between the CPU ROM port and the sdram_bridge. On a miss it fetches from the SDRAM,
// fills the cache and returns the data. It reduces the fetch latency
// of the Main 68K.
//
// 512 entries × (14-bit tag + 16-bit data) = 15 Kbit in 2 M10K, plus 512 valid bits in registers
// Index: byte_addr[9:1]
// Tag:   byte_addr[23:10]

module rom_cache #(
	parameter CACHE_BITS = 9  // 2^9 = 512 entries
)
(
	input  wire        clk,
	input  wire        reset,

	// CPU side (from maincpu_map)
	input  wire [23:0] cpu_addr,     // byte address
	input  wire        cpu_req,      // rising edge = new request
	output reg  [15:0] cpu_data,
	output reg         cpu_ready,    // pulse when data valid
	output wire        cpu_hit,      // the word is in the cache: cpu_data has it from the next clock (one clock after the request)

	// SDRAM side (to sdram_bridge)
	output reg  [23:0] sdram_addr,
	output reg         sdram_req,    // rising edge = new request
	input  wire [15:0] sdram_data,
	input  wire        sdram_ready   // pulse when data valid
);

localparam ENTRIES = 1 << CACHE_BITS;
localparam TAG_BITS = 23 - CACHE_BITS;  // word addr is [23:1], index is [CACHE_BITS:1]

// Cache storage
(* ramstyle = "M10K,no_rw_check" *) reg [15:0]          cache_data [0:ENTRIES-1];
(* ramstyle = "M10K,no_rw_check" *) reg [TAG_BITS-1:0]  cache_tag  [0:ENTRIES-1];
reg [ENTRIES-1:0] cache_valid;

// Address decomposition (word address)
wire [22:0]          word_addr = cpu_addr[23:1];
wire [CACHE_BITS-1:0] idx     = word_addr[CACHE_BITS-1:0];
wire [TAG_BITS-1:0]   tag     = word_addr[22:CACHE_BITS];

// Registered cache read
reg [15:0]         rd_data;
reg [TAG_BITS-1:0] rd_tag;
reg                rd_valid;

always @(posedge clk) begin
	rd_data  <= cache_data[idx];
	rd_tag   <= cache_tag[idx];
	rd_valid <= cache_valid[idx];
end

// FSM
localparam S_IDLE    = 2'd0;
localparam S_CHECK   = 2'd1;
localparam S_MISS    = 2'd2;

reg  [1:0]  state;
reg         req_prev;
reg [22:0]  pending_word_addr;
reg [TAG_BITS-1:0] pending_tag;
reg [CACHE_BITS-1:0] pending_idx;

assign cpu_hit = (state == S_CHECK) && rd_valid && (rd_tag == pending_tag);

always @(posedge clk) begin
	cpu_ready  <= 1'b0;
	sdram_req  <= 1'b0;

	if (reset) begin
		state       <= S_IDLE;
		req_prev    <= 0;
		cache_valid <= {ENTRIES{1'b0}};
	end else begin
		req_prev <= cpu_req;

		case (state)
			S_IDLE: begin
				// Detect rising edge of cpu_req
				if (cpu_req && !req_prev) begin
					// Latch address and start cache lookup
					pending_word_addr <= word_addr;
					pending_tag       <= tag;
					pending_idx       <= idx;
					state             <= S_CHECK;
				end
			end

			S_CHECK: begin
				// Cache read results available (1 cycle BRAM latency)
				if (rd_valid && rd_tag == pending_tag) begin
					// HIT — return cached data immediately
					cpu_data  <= rd_data;
					cpu_ready <= 1'b1;
					state     <= S_IDLE;
				end else begin
					// MISS — fetch from SDRAM
					sdram_addr <= {pending_word_addr, 1'b0};  // back to byte address
					sdram_req  <= 1'b1;
					state      <= S_MISS;
				end
			end

			S_MISS: begin
				// Wait for SDRAM response
				if (sdram_ready) begin
					// Fill cache and return data
					cache_data[pending_idx]  <= sdram_data;
					cache_tag[pending_idx]   <= pending_tag;
					cache_valid[pending_idx] <= 1'b1;
					cpu_data  <= sdram_data;
					cpu_ready <= 1'b1;
					state     <= S_IDLE;
				end
			end

			default: state <= S_IDLE;
		endcase
	end
end

endmodule
