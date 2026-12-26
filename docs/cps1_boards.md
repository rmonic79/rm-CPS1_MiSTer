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

## 2. Memory map of the 68000

| Address | |
|---|---|
| `$000000-$3FFFFF` | program ROM |
| `$800000-$800007` | players 1 and 2 |
| `$800018-$80001F` | system inputs and DIP switch banks A, B, C, in the high byte (CPS1.5: of the three banks only Freeze, bit 3 of C) |
| `$800100-$80013F` | CPS-A registers |
| `$800140-$80017F` | CPS-B registers: the use of each one changes with the board |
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

## 4. The QSound chip

The DL-1425 is a WE DSP16A with a program of 4096 words. `rmDSP16A` runs that program; `CPS1_qsound` is the logic around it.

- The Z80 writes a data word and an address; the address raises INT and drops *ready*. The DSP reads the address, then the data
  word, through its parallel port.
- The sample ROM is the external memory of the DSP: 16 bits of offset on the parallel port, the bank from the address of
  the read before.
- The two channels leave on the serial port, about 24,000 samples a second each.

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

## 6. The MRA

**Index 1**, sent first: the board. 272 bytes on the CPS1, 400 on the CPS1.5.

| Bytes | |
|---|---|
| 0-255 | CPS-B registers, 68000 clock, inputs, and the ranges of the PAL of the graphics board (MAME's CPS1 configuration table) |
| 256 | turn of the picture (3: ROT270) |
| 257 | star fields |
| 258-264 | vertical games: where the program keeps the players, for the camera of CRT Rotate |
| 272 | QSound board; 4 MB of samples; Z80 program at `$F00000`; buttons 3 of players 3 and 4 |
| 273-283 | Kabuki keys |
| 284-287 | family of the EEPROM and address of its block in the program |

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
