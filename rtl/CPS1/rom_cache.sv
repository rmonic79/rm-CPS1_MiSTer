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
// Read ahead: when a word has been served, the one after it is looked up and, if it is not there, fetched while the
// 68000 is busy with the first. Straight code finds every word in the cache, however long it is.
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
	output wire        cpu_hit,      // the word is in the cache, or just in from the SDRAM: cpu_data has it from the next clock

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
wire [22:0]           word_addr = cpu_addr[23:1];

// Registered cache read: the word the 68000 has on its bus, or the one being looked at (look)
reg  [22:0]           look_addr;
reg                   look;
wire [22:0]           rd_addr = look ? look_addr : word_addr;
wire [CACHE_BITS-1:0] rd_idx  = rd_addr[CACHE_BITS-1:0];
reg  [15:0]           rd_data;
reg  [TAG_BITS-1:0]   rd_tag;
reg                   rd_valid;

always @(posedge clk) begin
	rd_data  <= cache_data[rd_idx];
	rd_tag   <= cache_tag[rd_idx];
	rd_valid <= cache_valid[rd_idx];
end

// FSM
localparam S_IDLE    = 3'd0;    // waits for a request of the 68000
localparam S_CHECK   = 3'd1;    // its word, from the cache or to be fetched
localparam S_MISS    = 3'd2;    // fetching it
localparam S_AHEAD   = 3'd3;    // the word after it is being read from the cache
localparam S_AHEAD_C = 3'd4;    // is it there?
localparam S_AHEAD_M = 3'd5;    // fetching it
localparam S_AGAIN   = 3'd6;    // a request that came meanwhile: its word is being read from the cache

reg  [2:0]  state;
reg         req_prev;
reg         waiting;             // a request of the 68000 came while the word ahead was being looked up or fetched
reg [22:0]  pend_addr;           // the word of the 68000
reg [22:0]  fetch_addr;          // the word asked to the SDRAM
wire        req_new  = cpu_req && !req_prev;
wire        rd_hit   = rd_valid && (rd_tag == look_addr[22:CACHE_BITS]);
wire        want_now = waiting | req_new;
wire [22:0] want_addr = req_new ? word_addr : pend_addr;

// a word from the SDRAM goes into the cache, and to the 68000 if it is the one it is waiting for
wire fill = sdram_ready && ((state == S_MISS) || (state == S_AHEAD_M));
assign cpu_hit = ((state == S_CHECK) && rd_hit) || (fill && ((state == S_MISS) || (want_now && (want_addr == fetch_addr))));
always @(posedge clk) begin
	if (fill) begin
		cache_data[fetch_addr[CACHE_BITS-1:0]] <= sdram_data;
		cache_tag[fetch_addr[CACHE_BITS-1:0]]  <= fetch_addr[22:CACHE_BITS];
	end
end

always @(posedge clk) begin
	cpu_ready  <= 1'b0;
	sdram_req  <= 1'b0;
	look       <= 1'b0;

	if (reset) begin
		state       <= S_IDLE;
		req_prev    <= 1'b0;
		waiting     <= 1'b0;
		cache_valid <= {ENTRIES{1'b0}};
	end else begin
		req_prev <= cpu_req;
		if (req_new) pend_addr <= word_addr;
		if (fill) cache_valid[fetch_addr[CACHE_BITS-1:0]] <= 1'b1;

		case (state)
			S_IDLE: if (req_new) begin
				look_addr <= word_addr;
				state     <= S_CHECK;
			end

			// rd_* have the word of look_addr
			S_CHECK: if (rd_hit) begin
				cpu_data  <= rd_data;
				cpu_ready <= 1'b1;
				look      <= 1'b1;
				look_addr <= look_addr + 23'd1;
				state     <= S_AHEAD;
			end else begin
				sdram_addr <= {look_addr, 1'b0};  // back to byte address
				sdram_req  <= 1'b1;
				fetch_addr <= look_addr;
				state      <= S_MISS;
			end

			S_MISS: if (sdram_ready) begin
				cpu_data  <= sdram_data;
				cpu_ready <= 1'b1;
				look      <= 1'b1;
				look_addr <= fetch_addr + 23'd1;
				state     <= S_AHEAD;
			end

			S_AHEAD: begin
				if (req_new) waiting <= 1'b1;
				state <= S_AHEAD_C;
			end

			S_AHEAD_C: if (want_now) begin
				// the 68000 comes first
				waiting   <= 1'b0;
				look      <= 1'b1;
				look_addr <= want_addr;
				state     <= S_AGAIN;
			end else if (rd_hit) begin
				state <= S_IDLE;
			end else begin
				sdram_addr <= {look_addr, 1'b0};
				sdram_req  <= 1'b1;
				fetch_addr <= look_addr;
				state      <= S_AHEAD_M;
			end

			S_AHEAD_M: begin
				if (req_new) waiting <= 1'b1;
				if (sdram_ready) begin
					waiting <= 1'b0;
					if (want_now && (want_addr == fetch_addr)) begin
						// the very word the 68000 is waiting for: serve it and go on
						cpu_data  <= sdram_data;
						cpu_ready <= 1'b1;
						look      <= 1'b1;
						look_addr <= fetch_addr + 23'd1;
						state     <= S_AHEAD;
					end else if (want_now) begin
						look      <= 1'b1;
						look_addr <= want_addr;
						state     <= S_AGAIN;
					end else begin
						state     <= S_IDLE;
					end
				end
			end

			S_AGAIN: state <= S_CHECK;

			default: state <= S_IDLE;
		endcase
	end
end

endmodule
