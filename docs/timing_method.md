# How the timing of this core is checked

The games of the CPS1 run at the pace of their processor. *Street Fighter II' Hyper Fighting* shows it best: its turbo comes from
a counter that runs while the processor has nothing else to do, so with a processor too fast the whole match is too fast. The
time each access takes, and the time the graphics chip takes away, have to be those of the board. This page says where the numbers come from, how they are checked, how close the core is, and what is
still open.

## 1. Where the numbers come from

| What | Source | |
|---|---|---|
| One wait state on every access of the 68000 | Capcom's schematics of the A board (88617A) | read |
| Which lines the CPS-A stops the 68000 on, in which order, for how long | the schematics of the chip (DL-0311) that Loic Petit drew from its die | read |
| The bus request logic between the chip and the processor | the schematics of the A board | read |
| The delay of BGACK through the gates of the board, 47 ns | loops timed on real boards | **fitted** |
| One wait state in every opcode fetch of the Z80, QSound board | worked out from published timings, then confirmed on a real board | measured |
| How long the 68000 waits for the memory it shares with the Z80 | published timings of a *Cadillacs and Dinosaurs* board (cps2recomp, Tommy McLeroy) | **fitted** |

*Read* means that the number is in a schematic and the core has the same logic. *Fitted* means that the mechanism is known but
its exact delay is not on any schematic, so it is set on measurements. There are only two of those.

## 2. The method

1. **The mechanism first.** Nothing is slowed down to make a number come out. If a loop is too fast, the question is what the
   board does in that time that the core does not.
2. **The module against the chip.** `CPS1_bus_request` runs in simulation side by side with the netlist of the DL-0311, with
   random registers, random palette writes and a processor that answers after random delays: 5 runs of 15 frames, no difference at any
   clock.
3. **The real program on the real RTL.** The loops of the test ROM run in simulation on the 68000, the bus and the ROM cache of the
   core, and their turns are counted for whole frames, down to a fraction of a turn.
4. **An invariant.** The SDRAM of the MiSTer answers later than the memories of the board. The same loop has to take the same time
   with a memory that answers at once and with one as late as the SDRAM. When it did not, the fault was in the core: the lost
   clocks were made up twice around a stop of the CPS-A.
5. **The same ROM on both.** The **CPS1 Bus Test** counts how many turns of 37 small loops the 68000 does in a frame, averaged over 300
   frames. It runs on a real board and on the MiSTer, and the two screens are compared.
6. **Side effects.** After every change: savestates (saved and restored state compared byte by byte), pause, every word read by the
   processor compared with the right one.

## 3. Two crystals

On the board the processor and the picture have a crystal each, and one slides on the other all the time. In the core both clocks
come from the same 48 MHz: they would stay aligned as they were at the reset, in one of four ways, and each way has a pace of its own, up
to 0.16% apart. The same build could give two different results in two different runs.

So the processor loses one clock of the 48 MHz every 8 lines: 33 a frame, 41 parts per million, about what a crystal may be off. The stops
fall on every point of its clock, as on the board, and the results no longer depend on how the core started: two runs, with the
core loaded again in between, gave the same 37 figures.

With this in place, the delay of BGACK can be read from the measurements. The six loops timed on a 12 MHz board ask for 47.5 ns, and four
loops timed on another board, at 10 MHz, ask for 47.3 ns. In clocks of 48 MHz it is two and a quarter: two, and three one time
out of four.

## 4. Results

CPS1 Bus Test, turns per frame. The 12 MHz figures are of the released core, 2.0 (31 December 2026); the 10 MHz and the Z80 ones of the
build of 29 December, with the same processors and the same bus.

**12 MHz, against a real board running the same ROM**

| Loop | Board | Core | Difference |
|---|---|---|---|
| NOP ROM | 1865.47 | 1865.43 | -0.002% |
| ROM READ | 1022.31 | 1022.13 | -0.018% |
| PAL DMA | 1771.04 | 1770.97 | -0.004% |
| GFX RD VC0A | 1018.33 | 1018.16 | -0.017% |
| JUMP MISS | 7233.03 | 7234.45 | +0.020% |
| MULT | 833.72 | 833.76 | +0.005% |
| **Average distance** | | | **0.011%** |

**10 MHz, against published figures of a board, in whole turns**

| Loop | Board | Core | Difference |
|---|---|---|---|
| IDLE LOOP | 7757 | 7755.75 | -0.016% |
| PAL DMA (two loops) | 7393 | 7392.31 | -0.009% |
| ALU LOOP | 3960 | 3960.50 | +0.013% |
| ROM, WRAM and GFX READ | 2660 | 2660.12 | +0.005% |
| SCROLL1 (two loops) | 7428 | 7423.56 | -0.060% |
| **Average distance, nine loops** | | | **0.020%** |

**The Z80 of the QSound board, against a real board running the same ROM** (CPS1.5 QSound Test)

| | Board | Core |
|---|---|---|
| Loop of 33 T-states | 7134.61 kHz | 7134.77 kHz |
| Loop of 113 T-states | 6598.06 kHz | 6598.06 kHz |
| Interrupt | 250.22 Hz | 250.22 Hz |

An 8 MHz Z80 with one wait state in every opcode fetch gives 7135 and 6598.

## 5. How to read the screen of the test

The BOARD column of the CPS1 Bus Test 1.1 has published figures of another board, not those of the board in the first table. The two
boards differ by about 0.06%, nearly the same on every loop. A core that matches the first one shows about -0.06% in the DIFF column, and
so does that board itself.

Once that is taken away, the two boards still differ by 0.007% on average. A distance below that says nothing about a core.

![The first page of the CPS1 Bus Test on the core](timing/bus_test_1.png)

*The released core, 2.0. NOP ROM and ROM READ are the first two rows of the 12 MHz table; the BOARD column here is the
published one. Over the 37 loops the distance from it is 0.07% on average and 0.15% at most, and 0.06% of it is between the two
boards.*

## 6. What is still open

- Six of the 37 loops have been read on the real board so far. The other 31 are compared with the published figures only.
- The two SCROLL1 loops at 10 MHz are the farthest, 0.06% slow.
- Of the eight loops that read the memory shared with the Z80, seven are within 1% of the published timings and one is 2.6% off.
- The program of the DL-1425 takes 1245 machine cycles a turn in the core, with or without commands from the Z80. It is what the
  instruction times of the DSP16A manual give, and what MAME's DSP16 core does. A real chip takes 24000.57 commands a second: at one
  a turn, that would be 1250 cycles. A recording of the chip will tell the length of its turn from the pitch of the notes.

## 7. Repeating it

1. Load the CPS1 Bus Test on the MiSTer and wait about three and a half minutes: 37 loops, 310 frames each. The four pages then turn by
   themselves.
2. Read the MEASURED column and compare it with the board figures of section 4.
3. Load the core again and repeat. The MEASURED figures should not change by more than a few
   hundredths of a turn.
