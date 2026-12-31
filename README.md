# rm-CPS1_MiSTer

FPGA core for the **Capcom CPS1** boards — *CP System*, 1988 to 2000 — with
the QSound boards that players call **CPS1.5**, targeting the
[MiSTer FPGA](https://github.com/MiSTer-devel) platform (Terasic DE10-Nano).

**One RBF, 36 games, 163 sets**: from *Ghouls'n Ghosts* and *Final Fight* to
*Street Fighter II*, and the five QSound games — *Warriors of Fate*, *Cadillacs
and Dinosaurs*, *The Punisher*, *Saturday Night Slam Masters* and *Muscle Bomber
Duo*. The QSound games are not a separate core because they are not a separate
machine: the 68000, the two custom video chips and the graphics are the ones of
the CPS1, and what changes is the sound board and the settings memory. The MRA
tells the core which board to be, before the ROMs.

The hardware is reimplemented in SystemVerilog from the MAME drivers
(`capcom/cps1.cpp`, `capcom/cps1_v.cpp`) and, for the pace of the processor, from
the schematics of the A board and of the CPS-A.

**The processors, the sound chips and the SDRAM controller are my own
designs**: [rm68000](https://github.com/rmonic79/rm68000) for the 68000,
[rmZ80](https://github.com/rmonic79/rmZ80) for the Z80,
[rmYamahaFM](https://github.com/rmonic79/rmYamahaFM) for the YM2151,
[rmOKI_MSM_ADPCM](https://github.com/rmonic79/rmOKI_MSM_ADPCM) for the MSM6295,
[rmSdram](https://github.com/rmonic79/rmSdram_MiSTer) for the SDRAM, and
**rmDSP16A**, in this repository, for the DSP inside the QSound chip.

---

# The `rm` version

*This section explains what the `rm` line is and what it adds in this core.
Skip it if you already know.*

**`rm` cores are my own builds, published outside the MiSTer-devel tree.** On
top of the emulation they carry what the official tree cannot host, because it
requires editing the `sys/` framework and MiSTer-devel does not take those
changes.

### 1. CRT geometry that leaves HDMI alone

**CRT Adjust** (H-Size, H-Position, V-Shift) and **CRT V-Size** let you align
and size the picture on a 15 kHz tube from the OSD. They sit on the analog
branch of the framework, after the point where the HDMI scaler takes its
picture: **HDMI stays as it is while you adjust the CRT**.

### 2. CRT Rotate

The three vertical games of the core, *1941*, *Mercs* and *Varth*, come out
**already upright on a horizontal 15 kHz CRT**, with no frame buffer and no
added latency. See [CRT Rotate](#crt-rotate).

### 3. Pause overlay

Logo, supporters list and scrolling credits, shown while the game is paused.
*Clean Pause* in the OSD hides it.

### Naming

| | |
|---|---|
| repository / folder | `rm-CPS1_MiSTer` |
| Quartus project and RBF | `rmCPS1` |
| MRA files | `rm <MAME title>.mra` |

The RBF has its own file name, so it can sit on the same SD card next to other
CPS1 cores without overwriting them, and you choose which one to launch from
the MRA.

---

## Games

All the sets use the same RBF, `rmCPS1`. *Other sets* is the number of regional
versions and revisions in `releases/_alternatives/`.

### CPS1

| Game | Year | Type | Other sets |
|---|---|---|---|
| Forgotten Worlds | 1988 | horizontal shooter, with a dial | 9 |
| Ghouls'n Ghosts | 1988 | platform | 3 |
| Dynasty Wars | 1989 | action, on horseback | 3 |
| Final Fight | 1989 | beat 'em up | 11 |
| Strider | 1989 | action platform | 3 |
| U.N. Squadron | 1989 | horizontal shooter | 2 |
| Willow | 1989 | action platform | 3 |
| 1941 - Counter Attack | 1990 | **vertical** shooter | 3 |
| Carrier Air Wing | 1990 | horizontal shooter | 5 |
| Magic Sword - Heroic Fantasy | 1990 | action platform | 3 |
| Mega Twins | 1990 | platform | 1 |
| Mercs | 1990 | run and gun, **vertical**, up to 3 players | 3 |
| Nemo | 1990 | platform | 3 |
| Captain Commando | 1991 | beat 'em up, up to 4 players | 4 |
| Knights of the Round | 1991 | beat 'em up, up to 3 players | 3 |
| Street Fighter II - The World Warrior | 1991 | fighting | 25 |
| The King of Dragons | 1991 | beat 'em up, up to 3 players | 5 |
| Three Wonders | 1991 | three games in one | 3 |
| Adventure Quiz Capcom World 2 | 1992 | quiz | 2 |
| Quiz & Dragons - Capcom Quiz Game | 1992 | quiz | 1 |
| Street Fighter II' - Champion Edition | 1992 | fighting | 9 |
| Street Fighter II' - Hyper Fighting | 1992 | fighting | 2 |
| Varth - Operation Thunderstorm | 1992 | **vertical** shooter | 4 |
| Gulun.Pa! (prototype) | 1993 | puzzle | — |
| Pnickies | 1994 | puzzle | — |
| Pokonyan! Balloon | 1994 | children's game | — |
| Mega Man - The Power Battle | 1995 | fighting | 2 |
| Pang! 3 | 1995 | shoot the balloons, by Mitchell | 2 |
| Quiz Tonosama no Yabou 2 | 1995 | quiz | — |
| Magical Pumpkin - Puroland de Daibouken | 1996 | children's game | — |
| Ganbare! Marine Kun | 2000 | medal game, shooting | — |

### CPS1.5 (QSound)

| Game | Year | Type | Other sets |
|---|---|---|---|
| Warriors of Fate | 1992 | beat 'em up, up to 3 players | 4 |
| Cadillacs and Dinosaurs | 1993 | beat 'em up, up to 3 players | 3 |
| The Punisher | 1993 | beat 'em up | 3 |
| Saturday Night Slam Masters | 1993 | wrestling, up to 4 players | 2 |
| Muscle Bomber Duo - Ultimate Team Battle | 1993 | wrestling, up to 4 players | 1 |

Not in this core: the bootlegs and the CPS Changer games.

## Status

**Current version: 2.0** (December 2026).

The games run with audio, inputs and savestates on real MiSTer hardware.
Feedback is welcome.

## What's new in 2.0

- **The pace of the board.** In 1.0 the 68000 had more time than on the board, and
  the games that time themselves on it ran too fast. Now every access takes the time
  it takes there, and the CPS-A stops the processor when it should. The QSound board
  has its own waits too. See [Compared with the real board](#compared-with-the-real-board).
- **Three more games**: *Forgotten Worlds*, *Pang! 3* and *Ganbare! Marine Kun*, and
  18 more sets in all. The dial of *Forgotten Worlds*, which turns the player, is on
  two buttons or on a spinner.
- **Sound.** The ADPCM samples go through the filter of the board, with a choice
  between the two A boards. The QSound games play as loud as the others.
- **Service is in the OSD**, no longer on a button of the pad.

The options saved with 1.0 stay as they are.

## Features

### The QSound chip, for real

- **rmDSP16A** — the DL-1425 of the QSound board is a DSP16A, a digital signal
  processor with its own program. The core has the processor in RTL and **runs
  the original program**, `dl-1425.bin`, taken from the standard `qsound.zip`:
  the voices, their filters and the QSound stage come out of the same code as on
  the board.
- **Kabuki** — the sound program of these games is encrypted. It is decrypted
  in the FPGA, byte by byte, while the Z80 reads it: the MRAs use the **MAME
  sets as they are**.
- **The settings are in the OSD** — these boards keep them in an EEPROM that you
  would set from the test menu. Here they are DIP switches of the OSD, which the
  MiSTer remembers. See [Settings of the CPS1.5 games](#settings-of-the-cps15-games).

### The video of the CPS1

- The three scroll layers (8×8, 16×16 and 32×32 tiles) with row scroll, the
  objects, the two star fields of *Forgotten Worlds* and *Strider*, the four
  priority masks and the order of the layers of each CPS-B chip.
- The configuration of the CPS-B and of the PAL of the graphics board is not in
  the bitstream: it comes from the MRA of each set.
- One read port of the SDRAM per graphics client, with no arbiter in front.
- **Screen flip** in every game that has it.

### Rotation, for every kind of screen

*1941*, *Mercs* and *Varth* only.

- **Rotate** (CCW, CW) and **Flip 180** on HDMI, through the frame buffer: the
  analog output is not touched.
- **CRT Rotate** on the analog output: *Fusion*, *480i* or *Cut*, with a camera
  that follows the players.

### For all the games

- **Savestates** (experimental): 16 slots, from the OSD or with the keyboard
  (**Alt-F1** saves, **F1** restores). They hold the QSound chip too.
- **CRT Adjust** and **CRT V-Size** in the framework, with HDMI untouched.
- **Refresh rate** at the original 59.6 Hz or at 60 Hz.
- **48 MHz system clock**, with the CPUs, the sound chips and the pixel clock at
  the frequencies of the boards.
- **The pace of the 68000 of the board**: its wait state on every access and its bus
  taken by the CPS-A, line by line. The games slow down where the original does;
  *Street Fighter II' Hyper Fighting*, which times itself on the processor time
  left, shows it most. See [Compared with the real board](#compared-with-the-real-board).
- Separate volumes for FM, ADPCM and QSound.
- **The sound of the two A boards**: the ADPCM samples (voices, hits, drums) go
  through the filter of the board, with its balance against the music. New board,
  old board or neither, from the OSD.
- Pause button on the pad, with the overlay or a Clean Pause.

## Compared with the real board

**The same test ROM ran on a real 12 MHz board and on this core: the 68000 is 0.011%
away from the board on average, 0.020% at most.** As time, 0.011% is seven
thousandths of a second in a minute. The figures of two real boards are about 0.06%
apart.

It matters because the games of the CPS1 run at the pace of their processor: the time
each access takes, and the time the graphics chip takes away, decide how fast they go
and where they slow down.

The test, the *CPS1 Bus Test*, counts how many times the 68000 completes a small loop
in one frame, averaged over 300 frames:

| Loop | Board | Core | Difference |
|---|---|---|---|
| Plain instructions (NOP ROM) | 1865.47 | 1865.43 | -0.002% |
| Program ROM (ROM READ) | 1022.31 | 1022.13 | -0.018% |
| Palette copy (PAL DMA) | 1771.04 | 1770.97 | -0.004% |
| Graphics (GFX RD VC0A) | 1018.33 | 1018.16 | -0.017% |
| Jumps (JUMP MISS) | 7233.03 | 7234.45 | +0.020% |
| Multiplications (MULT) | 833.72 | 833.76 | +0.005% |

All the checks, in one place:

| What | Against | Result |
|---|---|---|
| 68000 at 12 MHz, the six loops above | a real board, same ROM | 0.011% on average, 0.020% at most |
| 68000 at 12 MHz, all the 37 loops | published figures of another board | 0.07% on average, 0.15% at most |
| 68000 at 10 MHz, nine loops | published figures of a board | 0.020% on average, 0.060% at most |
| When the CPS-A stops the 68000 | the schematics of the chip, in simulation | the same at every clock |
| Z80 of the QSound board, two loops and the interrupt | a real board, same ROM | 0.002% at most |
| Memory shared by the 68000 and the Z80, eight loops | published figures of a board | seven within 1%, one 2.6% |
| Music of *Three Wonders* | a recording of a board | within 0.4 dB from 80 Hz to 10 kHz, same pitch |

| | |
|---|---|
| ![CPS1 Bus Test, page 1](docs/timing/bus_test_1.png) | ![CPS1 Bus Test, page 2](docs/timing/bus_test_2.png) |
| ![CPS1 Bus Test, page 3](docs/timing/bus_test_3.png) | ![CPS1 Bus Test, page 4](docs/timing/bus_test_4.png) |

*The four pages of the test on the released core, 2.0. The BOARD column has the
published figures of the second row of the table, not those of the board above.*

The logic comes from the schematics, not from the test: nothing is slowed down to make
a number come out. Only two delays are on no schematic and were set from measurements:
47 ns on the way from the CPS-A to the 68000, and the wait for the memory shared with
the Z80.

What is still open:

- six of the 37 loops have been read on the real board so far, and it is one board;
- in the QSound games the notes may be up to 0.4% higher than on the board. A
  recording of the real chip will tell.

The method, all the figures and how to repeat the test are in
[docs/timing_method.md](docs/timing_method.md).

## Controls

The button names and the default pad of each game come from its MRA.

| Games | Buttons | Default pad |
|---|---|---|
| Street Fighter II (all) | LP, MP, HP, LK, MK, HK | X, Y, R, A, B, L |
| Capcom World 2, Quiz & Dragons, Quiz Tonosama no Yabou 2 | Answer 1, 2, 3, 4 | X, Y, R, A |
| Captain Commando, Cadillacs and Dinosaurs, Ghouls'n Ghosts, Knights of the Round, Magic Sword, Nemo, Strider, The King of Dragons, The Punisher, Warriors of Fate, Willow | Attack, Jump | A, B |
| Final Fight | Attack, Jump, Escape Grab | A, B, X |
| Dynasty Wars | Attack Left, Attack Right, Tactics | A, B, X |
| Mega Twins | Attack, Jump, Magic Bomb | A, B, X |
| Mega Man - The Power Battle | Fire, Jump, Weapon Change | A, B, X |
| Saturday Night Slam Masters | Attack, Jump, Pin | A, B, X |
| Muscle Bomber Duo | Grab, Attack/Pin, Jump | A, B, X |
| Three Wonders | Attack/Shot, Jump | A, B |
| Carrier Air Wing, U.N. Squadron | Shot, Special Weapon | A, B |
| 1941 | Shot, Loop | A, B |
| Varth | Shot, Bomb | A, B |
| Mercs | Fire, Mega Crush | A, B |
| Ganbare! Marine Kun | Shot, Payout | A, B |
| Gulun.Pa!, Pnickies | Rotate Left, Rotate Right | A, B |
| Pang! 3 | Shot | A |
| Pokonyan! Balloon | Spin, Throw, Button 3 | A, B, X |
| Forgotten Worlds | Shot, Rotate Left, Rotate Right | A, L, R |
| Magical Pumpkin | Kitty, Keroppi, Badtz-Maru; steering wheel on left and right | A, B, X |

Start is on **Start**. Coin and Pause can be placed on any button from the OSD
(*Define joystick buttons*). Players 3 and 4 use the third and the fourth pad.

The **service menu** of the game (screen, sound and input tests) is not on a
button, where it is easy to press by mistake: *Service* in the OSD opens it, and
*Reset* goes back to the game. *1941*, *Dynasty Wars*, *Final Fight*,
*Ghouls'n Ghosts* and *Strider* do not open it that way: set *Game Mode* to
**Test** in the DIP page, then reset. *Forgotten Worlds* has *Service Mode* there.

In *Forgotten Worlds* the cabinet has a stick with a dial on top, which turns the
player. Here two buttons turn it, a whole turn in about a second, and a **spinner**
does too, one per player, together with the buttons. *Spinner Speed*, in the OSD of
this game, sets how far a turn of the spinner goes. The spinner has been checked in
simulation only, not with a real one: reports are welcome.

*Magical Pumpkin* is a ride with a steering wheel: hold left or right to turn it,
let go to stop. A spinner turns it too.

*Ganbare! Marine Kun* is a medal game: a coin is a medal, left and right take aim, a
shot costs a medal, and holding *Payout* gives back those you have. The hopper, the
box that pays them, is simulated. With *Payout Setup* on Payout Mode, in the DIP page,
the medals won are paid at once instead of being added to the credits. Its board has a
memory with a battery and a clock; here nothing is kept, and at every start the game
prepares the memory and sets the clock by itself.

## Settings of the CPS1.5 games

*Warriors of Fate*, *Cadillacs and Dinosaurs*, *The Punisher*, *Slam Masters* and
*Muscle Bomber Duo* have no DIP switches: the board keeps the settings in a
serial EEPROM, written from the test menu of the game.

In this core the same settings are in the **DIP** page of the OSD: coinage,
continue, demo sounds, difficulty, lives, extend, play mode, cabinet, according
to the game. At **every reset** the core writes them into the EEPROM, in the form
the program of the game expects. So:

- change them in the OSD, then **reset**: the game starts with them;
- the MiSTer remembers them, no file is saved for the EEPROM;
- what is changed from the test menu of the game lasts until the next reset.

*Pang! 3* is a CPS1 game with a settings EEPROM too, and works in the same way.

## OSD

| Entry | Values |
|---|---|
| Savestate Slot | 1 … 16 |
| Save state / Restore state | also **Alt-F1** / **F1** on the keyboard |
| Aspect ratio | Original, Full Screen, [ARC1], [ARC2] |
| Rotate | Off, CCW, CW — vertical games |
| Flip 180 | Off, On — vertical games |
| Scale | Normal, V-Integer, Narrower HV-Integer, Wider HV-Integer, HV-Integer |
| Refresh Rate | Original 59.6Hz, 60Hz |
| Clean Pause | Off, On |
| CRT Adjust | Off, On — then H-Size, H-Position, V-Shift, V-Size, V-Size Mode |
| CRT Rotate | Off, CCW, CW — vertical games, with CRT Adjust on and no scandoubler |
| CRT Rotate Fit | Fusion, 480i, Cut |
| CRT Rotate Camera | Fixed, Follow — with Cut |
| CRT Rotate Cut Pos | 0, +1 … +36, −36 … −1 — with Cut |
| Spinner Speed | 100%, 200%, 400%, 25%, 50% — Forgotten Worlds |
| Service | opens the service menu of the game |
| DIP | the DIP switches of the game, or its settings on the CPS1.5 games and *Pang! 3* |
| FM volume / OKI ADPCM volume | 100%, 12%, 25%, 50%, 75%, 150%, 200%, Mute — CPS1 games |
| ADPCM filter | New board, Old board, Off — CPS1 games |
| QSound volume | the same values as the FM — CPS1.5 games |

## CRT Adjust

A set of live controls in the OSD to line the picture up on a real CRT.

| Control | Range | What it does |
|---|---|---|
| **H-Size** | −16 … +15 | Horizontal squeeze / stretch, about 2.1% per step, around the centre of the picture |
| **H-Position** | −48 … +48 | Moves the picture horizontally, in pixels |
| **V-Shift** | −32 … +31 | Moves the picture vertically, in lines |
| **V-Size** | see below | Makes the picture taller (+) or shorter (−) |
| **V-Size Mode** | PVM / Cabinet | How V-Size works |

**V-Size in PVM mode** changes the line rate: the frame is emitted with more or
fewer lines, one per step, from **+8** to **−9**. The line rate stays between
15.1 and 16.2 kHz; a display that does not follow a changing line rate will not
accept the far values.

**V-Size in Cabinet mode** leaves the sync at its native timing and
redistributes the light of the lines instead, three lines per step, up to
**±14** lines. It is meant for displays that cannot follow a changing line rate.

Set **CRT Adjust** to **Off** (default) to leave the analog output untouched as
well. While a scandoubler is forced, CRT Adjust is off.

## CRT Rotate

*1941, Mercs and Varth only.*

On a horizontal tube the picture of a vertical game lies on its side. **CRT
Rotate** turns it upright on the analog output, at 15 kHz, with **no frame
buffer and no added latency**: a second renderer draws the game by columns, from
the video memory and the graphics in SDRAM, a little ahead of the beam. The game
runs as before; only the video is switched.

Upright, the picture is 224 pixels wide and 384 tall, and the tube shows 240
lines. **CRT Rotate Fit** chooses how the 384 go into the 240:

- **Fusion** — the whole picture, one frame at a time. Each line takes the two or
  three rows it falls on, weighted by how much of each it covers and mixed in
  light. No row is lost.
- **480i** — the whole picture on two interlaced fields: 384 rows in 480 lines,
  finer than the Fusion, with the flicker of the interlace. The game still runs
  one frame per field.
- **Cut** — one row of the game per line, sharp, through a window of 240 rows out
  of the 384.
  - **Camera: Fixed** — the window sits where **CRT Rotate Cut Pos** puts it: 0 is
    the centre, two rows per step, 36 steps each way.
  - **Camera: Follow** — the window follows the players in play, or the point
    between them, and keeps them in the lower part of the picture. *Cut Pos* then
    moves the place where it keeps them.
  - Scores, lives and energy stay at the ends of the picture while somebody is
    playing.

The proportions are the ones of the game in all the three, on the tube and on
HDMI. While CRT Rotate is on, HDMI shows the same upright picture, and *Rotate*
and *Flip 180* are not used.

## Screenshots

### CPS1

| | | |
|---|---|---|
| ![Forgotten Worlds](docs/forgottn/gameplay.png) | ![Ghouls'n Ghosts](docs/ghouls/gameplay.png) | ![Dynasty Wars](docs/dynwar/gameplay.png) |
| Forgotten Worlds | Ghouls'n Ghosts | Dynasty Wars |
| ![Final Fight](docs/ffight/gameplay.png) | ![Strider](docs/strider/gameplay.png) | ![U.N. Squadron](docs/unsquad/gameplay.png) |
| Final Fight | Strider | U.N. Squadron |
| ![Willow](docs/willow/gameplay.png) | ![1941 - Counter Attack](docs/1941/gameplay.png) | ![Carrier Air Wing](docs/cawing/gameplay.png) |
| Willow | 1941 - Counter Attack | Carrier Air Wing |
| ![Magic Sword - Heroic Fantasy](docs/msword/gameplay.png) | ![Mega Twins](docs/mtwins/gameplay.png) | ![Mercs](docs/mercs/gameplay.png) |
| Magic Sword - Heroic Fantasy | Mega Twins | Mercs |
| ![Nemo](docs/nemo/gameplay.png) | ![Captain Commando](docs/captcomm/gameplay.png) | ![Knights of the Round](docs/knights/gameplay.png) |
| Nemo | Captain Commando | Knights of the Round |
| ![Street Fighter II - The World Warrior](docs/sf2/gameplay.png) | ![The King of Dragons](docs/kod/gameplay.png) | ![Three Wonders](docs/3wonders/gameplay.png) |
| Street Fighter II - The World Warrior | The King of Dragons | Three Wonders |
| ![Adventure Quiz Capcom World 2](docs/cworld2j/gameplay.png) | ![Quiz & Dragons - Capcom Quiz Game](docs/qad/gameplay.png) | ![Street Fighter II' - Champion Edition](docs/sf2ce/gameplay.png) |
| Adventure Quiz Capcom World 2 | Quiz & Dragons - Capcom Quiz Game | Street Fighter II' - Champion Edition |
| ![Street Fighter II' - Hyper Fighting](docs/sf2hf/gameplay.png) | ![Varth - Operation Thunderstorm](docs/varth/gameplay.png) | ![Gulun.Pa!](docs/gulunpa/gameplay.png) |
| Street Fighter II' - Hyper Fighting | Varth - Operation Thunderstorm | Gulun.Pa! |
| ![Pnickies](docs/pnickj/gameplay.png) | ![Pokonyan! Balloon](docs/pokonyan/gameplay.png) | ![Mega Man - The Power Battle](docs/megaman/gameplay.png) |
| Pnickies | Pokonyan! Balloon | Mega Man - The Power Battle |
| ![Pang! 3](docs/pang3/gameplay.png) | ![Quiz Tonosama no Yabou 2 - Zenkoku-ban](docs/qtono2j/gameplay.png) | ![Magical Pumpkin - Puroland de Daibouken](docs/mpumpkin/gameplay.png) |
| Pang! 3 | Quiz Tonosama no Yabou 2 - Zenkoku-ban | Magical Pumpkin - Puroland de Daibouken |
| ![Ganbare! Marine Kun](docs/ganbare/gameplay.png) |  |  |
| Ganbare! Marine Kun |  |  |

### CPS1.5 (QSound)

| | | |
|---|---|---|
| ![Warriors of Fate](docs/wof/gameplay.png) | ![Cadillacs and Dinosaurs](docs/dino/gameplay.png) | ![Muscle Bomber Duo - Ultimate Team Battle](docs/mbombrd/gameplay.png) |
| Warriors of Fate | Cadillacs and Dinosaurs | Muscle Bomber Duo - Ultimate Team Battle |
| ![Saturday Night Slam Masters](docs/slammast/gameplay.png) | ![The Punisher](docs/punisher/gameplay.png) |  |
| Saturday Night Slam Masters | The Punisher |  |

## Hardware emulated

| | CPS1 | CPS1.5 (QSound) |
|---|---|---|
| MAME driver | `cps1.cpp` | `cps1.cpp` |
| Main CPU | 68000 @ 10 or 12 MHz | 68000 @ 12 MHz |
| Sound CPU | Z80 @ 3.579545 MHz | Z80 @ 8 MHz, Kabuki encryption |
| Sound | YM2151 @ 3.579545 MHz, MSM6295 @ 1 MHz, mono | DL-1425 (DSP16A, 30 million cycles a second), stereo |
| Sample ROM | 256 KB | 2 or 4 MB |
| Settings | DIP switches | 93C46 serial EEPROM |

Common to all the boards:

| Component | Spec |
|---|---|
| Video chips | CPS-A (scrolls, objects, stars) and CPS-B (order and priority of the layers, palette, protection), configured per set |
| Scroll layers | 8×8, 16×16 and 32×32 tiles, 4bpp, 64×64 tiles each; row scroll on the second |
| Objects | 256 entries, blocks of up to 16×16 tiles of 16×16 pixels, 4bpp |
| Video RAM | 192 KB |
| Palette | 3072 colours, 4 bits per component and 4 of brightness |
| Raster | 512 × 262 @ 8 MHz: 15.625 kHz, 59.64 Hz — 260 lines with *Refresh Rate* at 60Hz |
| Visible area | 384 × 224 |

The boards in detail, the layout of the ROMs and the bytes of the MRAs are in
[docs/cps1_boards.md](docs/cps1_boards.md).

## Hardware requirements

- Terasic DE10-Nano
- MiSTer I/O board (recommended)
- SDRAM module (32 MB, 64 MB or 128 MB)
- Works on HDMI displays and on 15 kHz CRTs via the analog video output

## Building from source

Requires **Quartus Prime Lite 17.0.x** for Cyclone V (5CSEBA6U23I7).

```bash
quartus_sh --flow compile rmCPS1
```

Output: `output_files/rmCPS1.rbf`, with a dated copy
`output_files/rmCPS1_YYYYMMDD.rbf`.

## Running on MiSTer

### With Update All (recommended)

All the `rm` cores are published in a custom database for the MiSTer
Downloader, [rmcores](https://github.com/rmonic79/rmcores). Add these two lines
at the end of `downloader.ini`, in the root of the SD card, then run Update All:

```ini
[rmonic79/rmcores]
db_url = https://raw.githubusercontent.com/rmonic79/rmcores/db/db.json.zip
```

Update All then installs this core and keeps it up to date together with the
other `rm` cores: the MRA files go to `_Arcade/_rmCores/`, the cores to
`_Arcade/cores/`. The ROMs are still yours to provide (step 3 below).

### Manually

The [releases/](releases/) folder contains the 36 parent MRAs; the other sets are
in [releases/_alternatives/](releases/_alternatives/), one `_rm <Game>` folder per
game. `rmCPS1_YYYYMMDD.rbf` is the prebuilt bitstream.

Steps:

1. Copy the `.rbf` to `_Arcade/cores/` on the MiSTer SD card, renamed to
   `rmCPS1.rbf` — that is the name the MRAs look for.
2. Copy the `.mra` files to a folder under `_Arcade/` on the MiSTer SD card, and
   the `_alternatives/` folder alongside them if you want the other sets.
3. Provide your legally-owned MAME zips where the MRAs expect them (usually in
   `games/mame/`), one per game: `ghouls.zip`, `ffight.zip`, `sf2.zip` and so on.
   The five CPS1.5 games also need **`qsound.zip`**, with the program of the
   QSound chip.

The MRAs use the standard MAME sets as they are, merged or split: a set in
`_alternatives` looks for its files in the zip of its game and in its own.

**ROMs are NOT included in this repository.** You must provide them yourself.

## Repository layout

```
rm-CPS1_MiSTer/
├── rtl/
│   ├── CPS1/                The boards: memory map, CPU node, video (scrolls,
│   │                        objects, stars, mixer), CRT Rotate, sound board,
│   │                        QSound board, Kabuki, EEPROM, SDRAM bridge
│   │                        (savestate transport in ss/)
│   ├── rm68000/             rm68000: MC68000 core, DTACK generator, savestate
│   │                        sequencer
│   ├── rmZ80/               rmZ80: Z80 core
│   ├── rmDSP16A/            rmDSP16A: the DSP of the QSound chip
│   ├── rmYM2203/            YM2151 (the OPN / OPM / OPL core)
│   ├── rmOKI/               MSM6295 ADPCM
│   ├── rmSdram/             rmSdram: SDRAM controller
│   └── pll/                 Clock PLL
├── sys/                     MiSTer framework, with the CRT geometry modules
├── logo/                    Pause overlay assets (font, logo, supporter list)
├── docs/                    The boards, how the timing is checked, screenshots
├── releases/                Parent MRAs, other sets in _alternatives/
├── rmCPS1.qpf               Quartus project
├── rmCPS1.qsf               Quartus assignments
├── rmCPS1.sv                Top-level wrapper
├── Template.sdc             Timing constraints
├── files.qip                HDL file list
├── build_id.v               Build version stamp
├── LICENSE                  GNU GPL v3
├── AUTHORS.md               Credits and third-party licenses
└── README.md                This file
```

## Acknowledgements

- **Paul Leaman**, author of MAME's CPS1 driver, **Nicola Salmoria** for the
  Kabuki, **Vas Crabb** for the DSP16 and the QSound, **Aaron Giles** for the
  serial EEPROMs, and the **MAMEDev team**: this core is built on their work.
- **Martin Donlon** ([wickerwaka](https://github.com/wickerwaka)) for the
  savestate infrastructure, ported from the Arcade-TaitoF2 core.
- **Sorgelig** and the **MiSTer-devel team** for the framework, the screen
  rotation and Template.
- **Andrea Bogazzi** ([@asturur](https://github.com/asturur)) for help with the
  CRT Adjust module, and for the Power Spikes core, on which CRT Rotate with
  the graphics in SDRAM was first built.
- **Giovanni** of **RetroG** for the CPS1 and QSound test ROMs, and for running them
  on a real board: the pace of the processors is checked against those numbers.
- **Loic Petit** for the schematics of the CPS-A, drawn from its die: when the
  chip stops the 68000 comes from there.
- **Tommy McLeroy** for the published timings of a QSound board
  ([cps2recomp](https://github.com/tmcleroy/cps2recomp)).
- **Artemio Urbina** for the recordings of two CPS1 boards, which gave the
  balance and the filter of the ADPCM samples.
- **Arcades Motionflux** for the
  [video of a repaired *Three Wonders* board](https://www.youtube.com/watch?v=g0bqv7w2gfI):
  its sound confirmed that filter, and completed it.

Full list in [AUTHORS.md](AUTHORS.md).

## Support this project

If you enjoy this core and want to support its development:

- [Ko-fi](https://ko-fi.com/ibecerivideoludici) — one-time support
- [Patreon](https://www.patreon.com/IBeceriVideoludici) — monthly support
- [PayPal](https://www.paypal.me/IBeceriVideoludici) — one-time donation

## Follow

- [GitHub](https://github.com/rmonic79)
- [Twitch](https://twitch.tv/ibecerivideoludici) — live streams
- [YouTube](https://www.youtube.com/c/IBeceriVideoludici) — playlists and videos
- [X / Twitter](https://x.com/rmonic79)

## License

The core as a whole is distributed under **GNU GPL v3 or later** (see
[LICENSE](LICENSE)). Third-party files keep their original copyright and
license, listed in [AUTHORS.md](AUTHORS.md). Original ROM data is not included;
users must provide their own legally obtained copies.

Original arcade hardware and games © Capcom, 1988-2000; *Pang! 3* is by Mitchell.
Characters and titles belong to their respective owners.
