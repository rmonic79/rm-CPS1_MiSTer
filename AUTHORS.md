# Authors and Credits

## rm CPS1 core

**Author**: Umberto Parisi ([rmonic79](https://github.com/rmonic79))

The original RTL source files of the boards (under `rtl/CPS1/`, except the
third-party files listed below) are copyright Umberto Parisi and distributed
under GNU GPL v3 or later. The project wrapper `rmCPS1.sv` is by Umberto Parisi,
derived from the MiSTer core template by Sorgelig (MiSTer-devel).

## Own components

The processors, the sound chips and the SDRAM controller are by the same author,
each a project of its own.

| Component | Folder | Repository |
|-----------|--------|------------|
| **rm68000** — MC68000 core, DTACK generator, external savestate | `rtl/rm68000/` | [rmonic79/rm68000](https://github.com/rmonic79/rm68000) |
| **rmZ80** — Z80 core | `rtl/rmZ80/` | [rmonic79/rmZ80](https://github.com/rmonic79/rmZ80) |
| **rmDSP16A** — WE DSP16A, the processor of the DL-1425 QSound chip | `rtl/rmDSP16A/` | in this repository |
| **rmSdram** — SDRAM controller | `rtl/rmSdram/` | [rmonic79/rmSdram_MiSTer](https://github.com/rmonic79/rmSdram_MiSTer) |
| **YM2151** — FM synthesizer (OPN / OPM / OPL core) | `rtl/rmYM2203/` | [rmonic79/rmYamahaFM](https://github.com/rmonic79/rmYamahaFM) |
| **MSM6295** — ADPCM sample player | `rtl/rmOKI/` | [rmonic79/rmOKI_MSM_ADPCM](https://github.com/rmonic79/rmOKI_MSM_ADPCM) |
| **CRT Adjust / CRT V-Size** — analog geometry modules | `sys/crt_adjust_sys.sv`, `sys/crt_vsize.sv` | — |
| **CRT Rotate** — column renderer and camera for the vertical games | `rtl/CPS1/CPS1_rot.sv`, `rtl/CPS1/CPS1_rot_cam.sv` | — |

`rtl/rmYM2203/rmYM2149.sv`, the PSG of the same family, belongs to the sources of
the FM core and is switched off here.

## Third-party components

All third-party sources retain their original copyright and license. The core
as a whole is distributed under **GNU GPL v3 or later**.

| Component | Author | Project | License |
|-----------|--------|---------|---------|
| **Savestate infrastructure** — ssbus, memory_stream, save state adaptors (`rtl/CPS1/ss/savestate.sv`, `savestate_ddr.sv`, `savestate_ram.sv`, `savestate_ui.sv`, `memory_stream.sv`; adapted by Umberto Parisi) | Martin Donlon ([wickerwaka](https://github.com/wickerwaka)) | [wickerwaka/Arcade-TaitoF2_MiSTer](https://github.com/wickerwaka/Arcade-TaitoF2_MiSTer) | GPL-3 |
| **sys/ framework** — MiSTer HPS/IO, OSD, video scaler, screen rotation, audio (with the CRT modules above added by Umberto Parisi) | Sorgelig (Alexey Melnikov) / MiSTer-devel, with files by Till Harbaum, Ludvig Strigeus, TEMLIB (`ascal.vhd`), Ultra-Embedded (`spdif.v`), bellwood420, Kitrinx, Grabulosaure, Mike Simone; Intel/Altera generated PLL files | [MiSTer-devel/Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer) | per file: GPL-2.0-or-later, GPL-3.0-or-later, LGPL-3.0-or-later (`sd_card.sv`), TEMLIB free-use notice (`ascal.vhd`), Intel license (`pll_cfg/`) |

## Contributors

- **Andrea Bogazzi** ([@asturur](https://github.com/asturur)) — help with the CRT
  Adjust implementation (`sys/crt_adjust_sys.sv`). CRT Rotate with the graphics
  in SDRAM was first built on his Power Spikes core.

## Reference

- **The arcade boards** — Capcom CP System, 1988-1996. This FPGA core is a
  reimplementation from the MAME source code. ROMs are **not** included and must
  be provided by the user. The program of the QSound chip (`dl-1425.bin`) is a ROM
  like the others: it is loaded from the user's `qsound.zip` and is not in the
  bitstream.
- **MAME project** — [mamedev/mame](https://github.com/mamedev/mame).
- **Capcom** — the schematics of the CPS A board (88617A), printed for *Forgotten
  Worlds*: the wait state of the 68000 and the logic of its bus arbitration.
- **Tommy McLeroy** — [cps2recomp](https://github.com/tmcleroy/cps2recomp), the
  table of timings of a *Cadillacs and Dinosaurs* board used for the delays of
  `rtl/CPS1/CPS1_qsound_bus.sv`; no code is taken from it.
- **CPS1 Bus Test** — the test ROM, run on a real CPS1 board, against which the
  pace of the 68000 is checked.
- **Loic Petit** — [cps2-reverse](https://gitlab.com/loic.petit/cps2-reverse), the
  reverse engineering of the CPS custom chips. The lines and the lengths of the bus
  requests of the CPS-A (`rtl/CPS1/CPS1_bus_request.sv`) come from its description
  and schematics of the DL-0311; no code is taken from it.

These modules follow the behaviour of the MAME source files listed here, which
are under the BSD 3-Clause license:

| Module | MAME source | Copyright |
|--------|-------------|-----------|
| `rtl/CPS1/` (memory maps, video, configuration of the boards) | `capcom/cps1.cpp`, `capcom/cps1_v.cpp` | Paul Leaman |
| `rtl/CPS1/CPS1_kabuki.sv` | `capcom/kabuki.cpp` | Nicola Salmoria |
| `rtl/rmDSP16A/rmDSP16A.sv` | `devices/cpu/dsp16/` | Vas Crabb |
| `rtl/CPS1/CPS1_qsound.sv` | `devices/sound/qsound.cpp` | Vas Crabb |
| `rtl/CPS1/CPS1_dials.sv` | `devices/machine/upd4701.cpp` | smf, AJR |
| `rtl/CPS1/CPS1_m48t35.sv` | `devices/machine/timekpr.cpp` | Aaron Giles, smf |
| `rtl/CPS1/CPS1_eeprom.sv` | `devices/machine/eepromser.cpp`, `eeprom.cpp` | Aaron Giles |

> Redistribution and use in source and binary forms, with or without
> modification, are permitted provided that the following conditions are met:
>
> 1. Redistributions of source code must retain the above copyright notice, this
>    list of conditions and the following disclaimer.
> 2. Redistributions in binary form must reproduce the above copyright notice,
>    this list of conditions and the following disclaimer in the documentation
>    and/or other materials provided with the distribution.
> 3. Neither the name of the copyright holder nor the names of its contributors
>    may be used to endorse or promote products derived from this software
>    without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
> ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
> WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
> DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
> ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
> (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS
> OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
> THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
> NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN
> IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
