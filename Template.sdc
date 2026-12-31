# This file is part of rm-CPS1_MiSTer.
#
# rm-CPS1_MiSTer is free software: you can redistribute it and/or modify it under the terms of the GNU General
# Public License as published by the Free Software Foundation, either version 3 of the License, or (at your
# option) any later version. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
# without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General
# Public License for more details: LICENSE in the root of the repository, or <https://www.gnu.org/licenses/>.
#
# Author: Umberto Parisi (rmonic79)

derive_pll_clocks
derive_clock_uncertainty

# core specific constraints

# ============================================================
# Reset release -> sound board: the reset counter (reset_hold_cnt) runs on every
# clock but its release is a one-shot, so these paths need not close in a single
# cycle.
# ============================================================
set_multicycle_path -setup -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*CPS1_audio*}] 4
set_multicycle_path -hold  -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*CPS1_audio*}] 3

# The scaler: o_vacpt, the line of the picture being shown, changes once a line, at the start of the horizontal sync. The pixels
# that depend on it (o_vpixq_pre) are used many clocks later, when the line starts: it has all the time it wants, two clocks are enough.
set_multicycle_path -setup -from {ascal|o_vacpt*} -to {ascal|o_vpixq_pre*} 2
set_multicycle_path -hold  -from {ascal|o_vacpt*} -to {ascal|o_vpixq_pre*} 1
