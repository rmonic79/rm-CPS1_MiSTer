# Capcom CPS1 and CPS1.5 — the boards in this core

Reference: MAME `capcom/cps1.cpp`, `capcom/cps1_v.cpp`, `capcom/kabuki.cpp`, `devices/sound/qsound.cpp`,
`devices/cpu/dsp16`, `devices/machine/eepromser.cpp`. The headers of the RTL files in `rtl/CPS1/` have the details.

## 1. Clocks

Everything runs on one clock, 48 MHz, with clock enables.

| Part | CPS1 | CPS1.5 | Enable |
|---|---|---|---|
| 68000 | 10 or 12 MHz | 12 MHz | 5/24, 6/24 |
| Z80 | 3.579545 MHz | 8 MHz | half T-states: 210/1408, 1/3 |
| YM2151 | 3.579545 MHz | — | 105/1408 |
| MSM6295 | 1 MHz | — | 1/48 |
| DL-1425 | — | 30 M machine cycles/s (60 MHz / 2) | 5/8 |
| pixel | 8 MHz | 8 MHz | 1/6 |

Interrupts: 68000 level 2 at the start of the vertical blank. Z80: the IRQ of the YM2151; on the CPS1.5 a 250 Hz timer.

### The wait state of the 68000

Every bus cycle of the 68000 has one wait state, 5 clocks instead of 4: DTACK comes from two flip-flops on the clock of the
processor (sheet 1 of Capcom's schematics of the A board, 88617A), enabled by the line /ONE WAIT of the PAL PRG1, which
covers every address the games use (`cpu68000_bridge.sv`).

The program ROM and the video RAM are in the SDRAM and may answer late. The time a bus cycle loses beyond its wait state is
taken from the wait states of the next ones, so the pace stays that of the board; the cache of the program ROM reads one word
ahead (`rom_cache.sv`).

### The QSound board

It answers the 68000 in its own time, without the wait state of the A board:

- **The memory shared with the Z80** (`$F18000`, `$F1E000`, and its program at `$F00000`): the 68000 asks the Z80 for its bus
  (BUSREQ) and gets it at the end of the machine cycle in course, about 12 clocks an access (`CPS1_qsound_bus.sv`).
- **The controls and the EEPROM** (`$F1C000`): the access is seen at one edge of the 4 MHz and ends at the other, 6 to 8 clocks.
- **The Z80** has one wait state in every opcode fetch, as measured on a board.

There are no schematics of this board. The mechanism is checked, and the three delays of the first are set, on the timings of a
board of *Cadillacs and Dinosaurs* published in the cps2recomp project.

### The bus taken by the CPS-A

At the start of a line the CPS-A asks the 68000 for its bus and reads the video RAM, one word every 4 MHz cycle; the
processor stands still meanwhile (`CPS1_bus_request.sv`). Lines are counted from -3 to 258, the picture is on 16-239. In the
order they are served:

| Reads | 4 MHz cycles | Lines | When |
|---|---|---|---|
| objects | 5 | all but 239-244 | always |
| row scroll | 1 | 15-238 | bit 0 of VIDEO-CONTROL (`$22`) |
| scroll 1 | 98 | 9, 17 ... 233 | bit 1 |
| scroll 2 | 96 | 0, 16 ... 224 | bit 2 |
| scroll 3 | 26 | 0, 32 ... 224 and -2 | bit 3 |
| palette | 3072 (512 with bit 0 of the base) | 240 to 15 | after a write of PALETTE-BASE (`$0A`) |

With the three scrolls on and the palette copied at every frame it is about 14% of the time of the processor. Lines, order
and lengths come from the schematics of the chip (DL-0311) drawn by Loic Petit from its die; the logic
between the chip and the processor is that of the schematics of the A board, with BGACK 47 ns late. *Street Fighter II' Hyper
Fighting* depends on it: its extra logic steps come from a counter that runs while the processor has nothing else to do
(`$0B800E`, one step every 117 turns).

How these timings are checked, and how close they are to a real board, is in [timing_method.md](timing_method.md).

## 2. Memory map of the 68000

| Address | |
|---|---|
| `$000000-$3FFFFF` | program ROM |
| `$800000-$800007` | players 1 and 2 |
| `$800018-$80001F` | system inputs and DIP switch banks A, B, C, in the high byte (CPS1.5: of the three banks only Freeze, bit 3 of C) |
| `$800040-$80005F` | *Forgotten Worlds*: the two dials (uPD4701A). `$800052`, `$800054` read the low 8 bits and the high 4 of player 1, `$80005A`, `$80005C` of player 2; a write of `$800041`, `$800049` clears them |
| `$800100-$80013F` | CPS-A registers |
| `$800140-$80017F` | CPS-B registers: the use of each one changes with the board (at `$8001C0-$8001FF` in the *Street Fighter II* sets `sf2ee` and `sf2ue`) |
| `$800180`, `$800188` | sound command, fade timer (CPS1) |
| `$900000-$92FFFF` | video RAM, 192 KB |
| `$F00000-$F0FFFF` | Z80 program, one byte per word (Slam Masters sets, a protection check) |
| `$F18000-$F19FFF`, `$F1E000-$F1FFFF` | RAM shared with the Z80, low bytes (CPS1.5) |
| `$F1C000`, `$F1C002` | players 3 and 4 (CPS1.5) |
| `$F1C006` | EEPROM: DI bit 0, CLK bit 6, CS bit 7; DO bit 0 (CPS1.5) |
| `$FF0000-$FFFFFF` | work RAM, 64 KB |

## 3. Memory map of the Z80

| CPS1 | | CPS1.5 | |
|---|---|---|---|
| `$0000-$7FFF` | ROM | `$0000-$7FFF` | ROM, Kabuki |
| `$8000-$BFFF` | ROM, 2 banks (`$F004`) | `$8000-$BFFF` | ROM, 6 banks (`$D003`), not encrypted |
| `$D000-$D7FF` | RAM | `$C000-$CFFF` | RAM shared with the 68000 |
| `$F000-$F001` | YM2151 | `$D000-$D002` | DL-1425: data high, data low, address |
| `$F002`, `$F006` | MSM6295, its pin 7 | `$D007` | DL-1425 ready, bit 7 |
| `$F008`, `$F00A` | command, fade timer | `$F000-$FFFF` | RAM shared with the 68000 |

**Kabuki.** A byte is decrypted with bit swaps, rotations and an XOR that depend on its address and on four keys of the
game. An opcode fetch (M1) and a data read of the same address decrypt differently. `CPS1_kabuki` does it on the way from
the ROM to the Z80.

### The mix and the filter of the CPS1

The YM2151 and the MSM6295 end in one mono channel. The music goes through as it is; the MSM6295 has a low-pass of its own, and
Capcom made two A boards that differ in it (`CPS1_mixer.sv`, *ADPCM filter* in the OSD):

| | Low-pass on the MSM6295 | YM2151, each side | MSM6295 |
|---|---|---|---|
| New board (89626A) | 4 kHz, third order: light | 28% | 33.5% |
| Old board (88617A) | -3 dB at 720 Hz: dark | 20% | 36.8% |
| Off (the mix of MAME) | none | 35% | 30% |

The two boards are set so that the loudness stays about that of *Off*: what changes is the balance.

The filter of the old board is the network on sheet 8 of Capcom's schematics. The balance of both, and the filter of the new one,
come from recordings of real boards playing a test ROM, up to 3.4 kHz; from there to 8 kHz the filter of the new one comes from the demo
of *Three Wonders* recorded from a board (89626A-3) and compared with the same demo on these chips. In that recording the music is
within 0.4 dB of the core from 80 Hz to 10 kHz, and the pitch of music and samples is the same.

## 4. The QSound chip

The DL-1425 is a WE DSP16A with a program of 4096 words. `rmDSP16A` runs that program; `CPS1_qsound` is the logic around it.

- The Z80 writes a data word and an address; the address raises INT and drops *ready*. The DSP reads the address, then the data
  word, through its parallel port.
- The sample ROM is the external memory of the DSP: 16 bits of offset on the parallel port, the bank from the address of
  the read before.
- The two channels leave on the serial port, about 24,000 samples a second each. The core plays them 5.2 dB louder than the chip
  gives them, level with the CPS1 games: on the boards that is the volume knob of the cabinet.

The machine cycles run one per clock, five every eight clocks on average. A read of the sample ROM (SDRAM) stops the DSP
until the byte is there, and the cycles lost are made up afterwards. The instruction and the RAM word of a cycle are read
one clock ahead, from a second copy of the program ROM and from block RAM; after a jump the next cycle waits one clock. None
of this changes the order or the content of the machine cycles.

## 5. The settings EEPROM of the CPS1.5 games

A 93C46 with 8-bit organisation, 128 bytes. Each game has in its program a block of 128 bytes that it writes into a blank
EEPROM; at boot it only checks the marks of the block (a header, a trailer, or the second copy in Muscle Bomber Duo). There
is no checksum.

At every reset `CPS1_eeprom` is filled with that block, in which `CPS1_eeprom_img` puts the settings of the OSD. The block is taken
from the program of the game while it is loaded: the MRA has only its address.

DIP switch bits (bank A is 0-7, B 8-15, C 16-23) and the bytes they go to:

| Setting | Warriors of Fate | Cadillacs and Dinosaurs | The Punisher | Slam Masters, Muscle Bomber Duo |
|---|---|---|---|---|
| Coinage | 0-3 → `$08` | 0-3 → `$08`, `$11` | 0-3 → `$0C` | 0-3 → `$06`, `$08` |
| Continue | 4 → `$09` | 4 → `$09` | 4 → `$0D` | 4 → `$08` bit 6 |
| Flip screen | 5 → `$0B` | 5 → `$0B` | 5 → `$0E` | 5 → `$08` bit 4 |
| Demo sounds | 6 → `$0A` | 6 → `$0A` | 6 → `$0F` | 6 → `$08` bit 5 |
| Sound | 7 → `$0C` | 7 → `$0C` | 7 → `$10` | 7 → `$07` bit 4, `$09` |
| Play mode / Cabinet | 8-9 → `$0D` | 8-9 → `$0D` | — | 8-9 → `$07` bits 7-6 |
| Coin slots | — | — | — | 10 → `$06` bit 7 |
| Difficulty | 10-12 → `$0E` | 10-12 → `$0E` | 8-10 → `$11` | 11-13 → `$07` bits 2-0 |
| Difficulty 2 | — | 13-14 → `$12` | — | — |
| Lives | 13-15 → `$0F` | 15-16 → `$0F` | 11-12 → `$12` | — |
| Extend | 16-17 → `$10` | 17-18 → `$10` | 13-14 → `$13` | — |
| Player select | — | — | 15 → `$14` | — |
| Join in, Game mode | — | — | — | 14 → `$07` bit 5, 15 → `$08` bit 1 |
| Freeze (a real DIP switch) | 19 | 19 | 19 | 19 |

In Muscle Bomber Duo the 64 bytes are stored twice.

### Pang! 3

It is a CPS1 board with a Mach215 chip that does two things:

- the low byte of each word of the program from `$080000` to `$0FFFFF` is encrypted. The MRA has the files of the set as they
  are; `CPS1_maincpu_map` puts the byte right while the 68000 reads it;
- `$80017A`, in place of a CPS-B register, is a 93C46 with **16-bit** organisation: DI bit 0, clock bit 6, CS bit 7, DO read in
  bit 0. It holds 64 bytes twice, with `PAN3` at the end, and no checksum. The program has the 64 bytes at `$23B3C`
  (`$23B46`, `$23B38` in the other sets).

DIP switch bits: coinage 0-3 → `$10`; game level 4-6, extend 7-8 → `$11`; lives 9-10, free play 11, flip screen 12, demo sounds
13, continue 14 → `$12`. The three DIP switch banks of the board have nothing on them.

### Ganbare! Marine Kun

It has its settings on DIP switches, as most CPS1 games. What it has more:

- the low bytes of the work RAM are an **M48T35**: 32 KB with a battery, and a clock in the last eight (`$FFFFF1-$FFFFFF`,
  `CPS1_m48t35`). The battery is not in the core: the game finds the RAM blank, writes its mark (`MARINE99`) and sets the clock
  to the first of January 1999. At every boot it wants to see the seconds move, or it stops with *RAM ERROR*;
- it uses the **raster interrupt** of the CPS-B-21, level 4 (6 together with the vertical blank), once per frame at the middle
  of the picture, for its coin and medal logic. The picture does not depend on it;
- it pays with medals, from a **hopper**: bit 11 of `$800030` runs the motor, bit 15 of `$800018` is the sensor the medals go by,
  active low. The program wants to see the sensor close and open again for each medal, or after about half a second it stops with
  *HOPPER JAM ERROR*. The core simulates it (`CPS1_main_top`): while the motor runs the sensor is closed for four frames out of ten.

## 6. The MRA

**Index 1**, sent first: the board. 272 bytes on the CPS1, 400 on the CPS1.5.

| Bytes | |
|---|---|
| 0-255 | CPS-B registers, 68000 clock, inputs, and the ranges of the PAL of the graphics board (MAME's CPS1 configuration table) |
| 256 | turn of the picture (3: ROT270) |
| 257 | star fields |
| 258-264 | vertical games: where the program keeps the players, for the camera of CRT Rotate |
| 265 | the CPS-B registers are at `$8001C0`; the board of Pang! 3; the board of Ganbare! Marine Kun |
| 272 | QSound board; 4 MB of samples; Z80 program at `$F00000`; buttons 3 of players 3 and 4 |
| 273-283 | Kabuki keys |
| 284-287 | family of the EEPROM and address of its block in the program (Pang! 3 too) |

`CPS1_config` has the list byte by byte.

**Index 0**, the ROMs, one region after the other:

| File | Size | | SDRAM (16-bit words) |
|---|---|---|---|
| `$000000` | 4 MB | 68000 program, high byte first | `$800000` |
| `$400000` | 8 MB | graphics | `$000000` |
| `$C00000` | 64 KB / 128 KB | Z80 program (used from block RAM) | `$C00000` |
| `$C10000` | 256 KB | MSM6295 samples (CPS1) | `$C08000` |
| `$C20000` | 8 KB | DL-1425 program, from `qsound.zip` (CPS1.5; block RAM) | |
| `$C40000` | 2 or 4 MB | QSound samples (CPS1.5) | `$C20000` |

The video RAM is in the SDRAM too, at word `$400000`. All of it fits in 32 MB.

**Index 254**: the DIP switches, banks A, B and C.
