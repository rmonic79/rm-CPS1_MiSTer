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

/*  The way of the 68000 (and of the savestate) to the video RAM, 96K words in the SDRAM.

    One access at a time goes to the bridge: `go` for one clock with address, data and byte enables, `done` for one clock
    when it is over, with the word read. A read holds the 68000 until its word is there. A write is taken at once and goes
    on by itself; only the next access, if it comes before the end of it, waits. `writing` tells the video that a write
    is still on its way: the palette copy that follows it must wait to see it.
    After a read, when the 68000 leaves the bus, the next word is read ahead and kept: programs read the video RAM in
    sequence, and the word is then there at once. The last word read is kept too: read again, it is there at once. A write
    to a word kept drops it.
    Savestate: with the 68000 stopped the bus of the savestate reads or writes the 96K words through the same way.
*/
module CPS1_vram_port #(parameter SS_IDX = -1)
(
	input  wire        clk,
	input  wire        reset,
	// 68000 (levels, for the whole cycle)
	input  wire        active,        // a bus cycle is in progress (on any address)
	input  wire        rd,
	input  wire        wr,
	input  wire [16:0] addr,          // word address
	input  wire [15:0] wdata,
	input  wire  [1:0] be,
	output wire [15:0] rdata,
	output wire        busy,          // the access of this cycle is not finished
	output wire        writing,
	// bridge
	output reg         go,
	output reg         m_we,
	output reg  [16:0] m_addr,
	output reg  [15:0] m_wdata,
	output reg   [1:0] m_be,
	input  wire        done,
	input  wire [15:0] m_rdata,
	ssbus_if.slave     ssbus
);

	localparam [31:0] WORDS = 32'd98304;

	reg pend;                 // an access is in progress
	reg rd_done, wr_done;     // the access of this bus cycle has been served (read) or taken (write)
	reg ss_run, ss_rsp;       // savestate: its access is in progress, answered

	reg [15:0] word;                // the word read for this bus cycle
	reg        pf_want, pf_run;     // the word ahead: to be read, being read
	reg        pf_v;                // kept
	reg [16:0] pf_addr;
	reg [15:0] pf_data;
	wire       pf_hit = pf_v && (pf_addr == addr);
	reg        last_v;              // word is the last one read by the 68000, from last_addr, and still good
	reg [16:0] last_addr;
	wire       last_hit = last_v && (last_addr == addr);
	wire       rd_in  = done & ~m_we & ~pf_run & ~ss_run;   // the word of this read is in: in `word` from the next clock

	assign rdata   = (rd_done | last_hit) ? word : pf_data;
	assign busy    = (rd & ~rd_done & ~pf_hit & ~last_hit & ~rd_in) | (wr & ~wr_done);
	assign writing = pend & m_we;
	wire   ss_sel  = ssbus.access(SS_IDX);

	always @(posedge clk) begin
		go <= 1'b0;
		ssbus.setup(SS_IDX, WORDS, 1);
		if (reset) begin
			pend    <= 1'b0;
			rd_done <= 1'b0;
			wr_done <= 1'b0;
			ss_run  <= 1'b0;
			ss_rsp  <= 1'b0;
			pf_want <= 1'b0;
			pf_run  <= 1'b0;
			pf_v    <= 1'b0;
			last_v  <= 1'b0;
		end else begin
			if (done) pend <= 1'b0;
			if (!active) begin rd_done <= 1'b0; wr_done <= 1'b0; end
			if (!ss_sel) ss_rsp <= 1'b0;

			if (ss_sel) begin
				pf_want <= 1'b0;
				pf_v    <= 1'b0;
				last_v  <= 1'b0;
				if (!ss_run && !ss_rsp && !pend) begin
					go <= 1'b1; pend <= 1'b1; ss_run <= 1'b1;
					m_we <= ssbus.write; m_addr <= ssbus.addr[16:0]; m_wdata <= ssbus.data[15:0]; m_be <= 2'b11;
				end
			end else if (!pend) begin
				if (rd && !rd_done && last_hit) begin
					rd_done <= 1'b1;
				end else if (rd && !rd_done && pf_hit) begin
					word <= pf_data; rd_done <= 1'b1; pf_want <= 1'b1;
					last_v <= 1'b1; last_addr <= addr;
				end else if (rd && !rd_done) begin
					last_v <= 1'b0; last_addr <= addr;
					go <= 1'b1; pend <= 1'b1; m_we <= 1'b0; m_addr <= addr; m_be <= 2'b11;
					pf_addr <= addr; pf_v <= 1'b0; pf_want <= 1'b1;
				end else if (wr && !wr_done) begin
					go <= 1'b1; pend <= 1'b1; m_we <= 1'b1; m_addr <= addr; m_wdata <= wdata; m_be <= be;
					wr_done <= 1'b1;
					if (pf_addr == addr) pf_v <= 1'b0;
					if (last_addr == addr) last_v <= 1'b0;
				end else if (pf_want && !active) begin
					go <= 1'b1; pend <= 1'b1; m_we <= 1'b0; m_addr <= pf_addr + 17'd1; m_be <= 2'b11;
					pf_addr <= pf_addr + 17'd1; pf_v <= 1'b0; pf_want <= 1'b0; pf_run <= 1'b1;
				end
			end

			if (done && pf_run) begin
				pf_run  <= 1'b0;
				pf_data <= m_rdata;
				pf_v    <= 1'b1;
			end else if (done && !m_we) begin
				word <= m_rdata;
				if (!ss_run) begin rd_done <= 1'b1; last_v <= 1'b1; end
			end
			if (done && ss_run) begin ss_run <= 1'b0; ss_rsp <= 1'b1; end
			if (ss_sel && ss_rsp) begin
				if (ssbus.write) ssbus.write_ack(SS_IDX);
				else             ssbus.read_response(SS_IDX, {48'd0, word});
			end
		end
	end

endmodule
