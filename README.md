# NEXTSNES: Super Nintendo for the ZX Spectrum Next KS3

NEXTSNES turns a ZX Spectrum Next KS3 (board Issue 5) into a Super Nintendo.
It is a port of MiSTer's SNES core (srg320), by Mike Cottrell. This is
version 0.29.

**New in 0.29:** two more attempts at the KOORUI staying black when 720p is
chosen in the menu after 480p (neither confirmed yet). The HDMI signal is
taken away for 2.3 s at a change of mode (0.27 tried 0.4 s, which made no
difference), and the output shift register now takes each word at a fixed,
safe moment instead of wherever it stood after the clocks changed over.

**New in 0.28:** 0.27's change to the HDMI output is taken out again: with
it a KOORUI monitor showed no picture at all. The HDMI output is 0.26's
once more, so going from 480p to 720p in the menu can still leave that
monitor black (restart the core in 720p). 0.27's MSU-1 change stays.

**New in 0.27:** MSU-1 video without the glitches, and 480p to 720p in the
menu. With 0.25 the Zelda intro played but broke up in places: the core
kept only 32 KB of the `.msu` ahead of the game, one frame of video, so any
pause in the card's reading showed. It now keeps 256 KB ahead (a quarter of
a second), in the memory above the ROM, for any game of 3.5 MB or less.
Going from 480p to 720p in the menu left a KOORUI monitor black with the
sound still playing; the HDMI signal is now taken away for 0.4 s at a
change of mode, so the monitor starts again on the new one (a guess at the
cause, to be confirmed on the monitor). `build_all.bat` is now named for
the version (`build_all_0.27.bat`) and is renamed with each one.

**New in 0.26:** smoother sound. The console makes 32,000 samples a second
and an MSU-1 track 44,100; HDMI wants 48,000, and until 0.25 it was simply
given the last sample to arrive, so the console's samples went out once and
twice in turn (a slight roughness on high notes), and the jack put out
stair-steps. Each
stream is now drawn as straight lines between its samples before the two
are mixed, for HDMI and the jack alike. The very top of the range is a
little softer for it, as it is on a real SNES's output.

**New in 0.25:** the SD card is read with more timing margin, which is the
likely cause of MSU-1 video showing as garbage (not yet confirmed on a real
board). A video in a `.msu` (Zelda's intro: 990 KB a second, plus its
sound) needs the card read at 21 MHz, twice the usual rate. The core took
each bit from the card half a clock period after asking for it, 23 ns at
that rate, and a card with the board's delays can be later than that. When
it is, the first block fails its check, the core falls back to 10.7 MHz,
and that is about 800 KB a second: too slow, so the picture is made of
stale data. The bit is now taken a whole period after it was asked for, at
every speed. MSU-1 sound is also fed before the video data, and goes on
being fed while a game's save is written to the card (its buffer holds
0.19 s of sound). With an MSU-1 game running, the menu's bottom line says
how the card is doing: `MSU-1: card fast, late 0` is right; `slow` means a
block failed at 21 MHz, and `late` counts the times a video got ahead of
the card.

**New in 0.24:** the game list shows every game in a folder, however many.
Until 0.23 a folder showed only as many names as fitted in 3 KB (60 to 70
games, 160 at most) and the rest were missing. The list now keeps just the
lines on the screen and reads the folder again as it moves, still in
alphabetical order, folders first; a very big folder (a thousand games)
takes a moment per step. Left and right move a page; a letter key goes to
the first game from that letter on; the list opens at the current game.
Names longer than 128 characters are not supported.

**New in 0.23:** NTSC games on screens that showed nothing. A real NTSC SNES
makes one line of every second frame a hair short (4 of 1364 master clocks),
and the core passed that on as one odd line in the HDMI signal; some screens
answered with a black picture (PAL games, which have no such line, were
fine). Every NTSC frame is now the same length, as PAL's are. To have the
real console's timing back, put `ntsc_short_line=1` in `/snes/snesnext.cfg`.

**New in 0.22:** MSU-1 video. A video in a pack's `.msu` file (an intro
film, say) was garbage in 0.18 to 0.21: the game reads it far faster than
the menu's CPU could fetch it. Whole SD card blocks now go straight into the
core's memory by hardware, at twice the card's usual clock (it drops back if
a block arrives damaged), about 1 MB/s and more; the audio tracks go the same
way. A card too slow for a video still shows as broken picture.

**New in 0.21:** ordinary games' sound: 0.18 to 0.20 could have noise in it at
times (the MSU-1 mixer sat where the sound crosses between the core's two
clocks); it is taken across first and mixed after, as before 0.18.

**New in 0.20:** on the Controls page, Enter (or fire) on a SNES button's line
listens for a pad button: press the one you want for it (either port; any key
cancels). Left/right still steps through the pad buttons.

**New in 0.19:** fixes 0.17 and 0.18, where loading a game from the menu's
list could fail with "Can't open the file" and then lose the SD card until
the core was restarted (the control CPU ran out of stack). The settings file
is no longer given a new `/snes` folder if the card has none: make the folder
(build_all_<version>.bat does).

**New in 0.18:** MSU-1. Put a game's MSU-1 pack next to its ROM, named as the
ROM: `Game.sfc`, `Game.msu` (the data file, needed even if it is empty) and
`Game-1.pcm`, `Game-2.pcm`... (the audio tracks, 44.1 kHz 16-bit stereo with
the usual `MSU1` header and loop point). The core then answers as an MSU-1
($2000-$2007): the data port, CD-quality tracks with volume, repeat (from the
loop point) and play/stop, mixed into the console's sound over HDMI and the
Next's audio out. Limits: the game's save RAM must be 64 KB or less (the
pack is streamed into the SRAM past it; every MSU-1 pack we know of is), and
packs that stream video through the data port need a card that keeps up
(see 0.22). To make room the PS/2 mouse support carried over from AmigaNext (it
drove nothing on the SNES) is gone; PS/2 keyboards are unchanged.

**New in 0.17:** button remapping. The menu's new **Controls** page (it also
holds "Mega Drive pads" and "Player 1") sets which pad button each SNES button
takes, for both ports: B / fire 1, C / fire 2, A, X, Y, Z, Start or Mode.
"Default buttons" puts back the usual layout. It is saved in
`/snes/snesnext.cfg` (`buttons=`).

**New in 0.16:** no more band of jittering lines near the top at 720p in NTSC
games (0.15's fix put a clock-short line among the picture lines). Every
720p picture line is 1573 clocks again; the SNES's short line goes into one
blanking line, and the HDMI transmitter now re-anchors each blanking line
on its hsync so that line moves none of its data packets.

**New in 0.15:** 720p over HDMI works again while a game runs (0.12 to 0.14
gave no signal). The SNES's short line is now taken up by one clock on a
few picture lines at 720p, rather than one short blanking line, which had
pushed the HDMI data packets into the next picture line's start. 480p is
unchanged.

**New in 0.14:** 720p over HDMI works again (0.12 and 0.13 gave no signal at
720p): the HDMI serialiser is now the Next core's own (ODDR, as PCENext 0.9
and AmigaNext) in place of OSERDESE2.

**New in 0.13:** 0.12 gave no picture over HDMI at 720p until a game ran
(the frame was left at its 480p length); fixed.

**New in 0.12:** clean HDMI clocks and near-true console speed. 480p is
exactly 27.000 MHz with every line 858 clocks (some screens read 0.11's
uneven lines as 721 x 480), and 720p is a standard 74.25 MHz with 1573-clock
lines (was 70.66 MHz). The SNES runs at 21.4615 MHz, 0.07 % slower than a real
one (0.11 was 0.5 % fast), and the sound chip at its real rate.

**New in 0.11:** fussy SD cards (retries, a CRC check on what is read, and an
automatic slower clock for a card that fails); **Start + Z** on a 6-button Mega Drive
pad opens and closes the menu; "Mega Drive pads" is on by default, so wireless
receivers such as the 8BitDo M30 2.4G work as plugged in; and the Next's cores screen shows the version after the core's name.

| | |
| --- | --- |
| Games | LoROM, HiROM and ExHiROM cartridges (`.sfc`, `.smc`; a 512-byte copier header is skipped) up to 4 MB, with battery saves (`.srm`). A 4 MB game keeps its last 256 KB in the Next's flash: see "4 MB games" |
| Special chips | DSP-1, DSP-1B, DSP-2, DSP-3, DSP-4 (Super Mario Kart, Pilotwings ...) and OBC1. The DSP games need the chip's own ROM in `/snes`: `dsp1.rom` or `dsp1b.rom` (either works for both), `dsp2.rom`, `dsp3.rom`, `dsp4.rom` (8192 bytes each, the files other emulators use) |
| Super FX | Star Fox, Stunt Race FX, Vortex, Dirt Trax FX, Yoshi's Island, Doom, Winter Gold, Star Fox 2 ... (from 0.9; it was a separate Super FX core before) |
| Not built | SA-1, CX4, S-DD1, SPC7110, ST010/ST011 (no room in the KS3's FPGA); the menu says so when you load one |
| Video | HDMI at 720 x 480 (default) or 1280 x 720, 60 Hz (50 Hz for PAL games), with sound; VGA at 31 kHz, or 15 kHz RGB for SCART |
| Controls | Two Next joystick ports (Atari 2-button sticks or Mega Drive 3/6-button pads), Next keyboard, PS/2 keyboard |

## Installing

1. Copy `sdcard/machines/snes` (`core3.bit`, `core.cfg`, `core.nxi`) to
   `/machines/snes` on the Next's SD card, and `sdcard/snes` to `/snes`.
   **The `/snes` folder must exist:** the core keeps its settings there
   (`snesnext.cfg`) and does not make the folder itself (from 0.19). Without
   it nothing set in the menu is kept, and the core starts at its defaults
   (480p, region Auto) every time.
2. Put your games in `/snes` (subfolders are fine). `/snes` can be on either
   of the Next's SD cards.
3. On the Next's cores screen choose **Super Nintendo** and flash it.

Settings are saved in `/snes/snesnext.cfg`; each game's save RAM in
`<game>.srm` next to it, a second or so after the game writes it.

## Menu

Open and close it with the Next's **Drive** button, **Extend + Enter**, or
**F12** on a PS/2 keyboard. A joystick works in it too (fire 1 = choose,
fire 2 = back). The menu opens at power-on, or the last game starts.

| Item | Choices |
| --- | --- |
| Game | the file list (both SD cards) |
| Reset console | |
| Mega Drive pads | on: scan 3/6-button pads |
| Player 1 | right or left joystick port |
| Video region | Auto (as the game says), NTSC 60 Hz, PAL 50 Hz |
| Force 256px | on: hires and pseudo-hires lines are shown as 256 pixels |
| Aspect ratio | 720p: 4:3 (896 wide, the default) or sharp (1024 wide, every dot 4 pixels). 480p is always 4:3 and says so to the display |
| Hires blend | blend pseudo-hires (some games' transparency effects) |
| Scanlines | off, 25 %, 50 %, 75 % |
| HDMI audio | off sends plain DVI |
| HDMI video | 480p (the default) or 720p (VGA off) |
| VGA | as the Next is set up, 31 kHz, 15 kHz RGB |
| Start last game | at power-on |

Pads: B = fire 1 (Mega Drive B), A = fire 2 (C), Y = A, X = Y, L = X,
R = Z, Start, Select = Mode. Keyboard: cursor keys, Z = B, X = A, A = Y,
S = X, Q = L, W = R, Space = Select, Enter = Start.

## Building (Windows)

Double-click `build_all_<version>.bat` (for example `build_all_0.29.bat`; it finds Vivado, builds, and copies the core to
any Next SD card it sees), or in the Vivado Tcl Shell:

```
cd C:/snesnext/vivado
source build.tcl
```

The menu firmware comes ready-built (`fw/hex/fw_?.hex`); `make` in `fw/`
(clang/LLVM) rebuilds it.

## How it works

- `rtl/`: MiSTer's SNES VHDL (CPU, PPU, SMP, DSP, cartridge map), with
  vendor-neutral RAM wrappers (`snes_ram.vhd`) and no Game Genie.
- `next/snesnext_core.v`: the console, the control CPU (PicoRV32: SD card,
  menu, ROM loading), the SRAM controller and the pads. Video RAM and sound
  RAM are block RAM; ROM, work RAM and save RAM are in the 4 MB SRAM, read at
  each bus cycle's SYSCLKR_CE (as MiSTer's SDRAM) and ready 2 master clocks
  later.
- `next/clocks_snes.v`: an integer PLL off the 50 MHz oscillator for 480p
  (27.000 / 135 MHz); from that, an MMCM for the console (master clock
  27 x 31/39 = 21.4615 MHz, and twice it for the control CPU and SRAM) and a
  PLL for 720p (74.25 / 371.25 MHz) and the flash (82.5 MHz). A SNES line
  (1364 master clocks) is then exactly two 858-clock 480p lines or three
  1573-clock 720p lines.
- `next/video_snes.v`: a 4-line buffer; 720p shows each line three times and
  each dot as 4 pixels (2 in hires), 1024 pixels wide; 480p twice, 704 wide.
  Every line is 858 (480p) or 1573 (720p) clocks, and a frame is 2 or 3
  lines per SNES line, taken from the last frame of the same field, so the
  output runs in step without adjusting. One line in the vertical blanking
  takes up the SNES's short line (4 master clocks, every second NTSC frame).
- `sim/`: Verilator simulation (`ROM=game.sfc sim/build.sh 600`).

## Licence

GPL v3, as the MiSTer core.

## The Super FX

`rtl/chip/GSU/` is MiSTer's GSU. `GSU.vhd` is MiSTer's file passed through
`tools/gsu_port.py`, which splits the three processes clocked on both edges
into one per edge (Vivado needs that) and makes each ROM and RAM access wait
for a "ready" from the memory. The game's ROM, the Super FX's 64 KB of RAM
and the SNES's work RAM are all in the Next's one SRAM, so
`next/snesnext_core.v` gives the Super FX the SRAM whenever the SNES is not
about to use it. Both cartridges (the ordinary one with the DSP chips, and
the Super FX one) are built; the game's type picks one.

`python3 sim/fxtest.py 1` and `python3 sim/lotest.py` make small test
cartridges for the simulation (the screen goes green when all is well).

## 4 MB games

The Next has 4 MB of RAM and the SNES needs 256 KB of it for itself, so a
game can have 3.75 MB. A 4 MB game's last 256 KB goes into the Next's flash
chip instead (the chip the cores are kept in), in the unused end of
NEXTSNES's own core slot, and is read from there as the game runs.

- The first time you load a 4 MB game the menu says "Writing the
  game's end to flash" for a few seconds. Loading the same game again writes nothing.
  Another 4 MB game replaces it.
- Nothing outside NEXTSNES's slot is ever written. The firmware finds the
  slot by matching the flash against `/machines/snes/core3.bit`, so that
  file must be the one that was flashed ("4 MB: reinstall the core first"
  if not); it only writes an area that is blank or carries its own mark;
  and the hardware itself (`next/host_soc.v`) refuses any erase or program
  below the first core slot, whatever the firmware asks.
- While a 4 MB game runs the flash is left in its "continuous read" mode
  (`next/flash_qread.v`): a byte takes 16 clocks at 82.5 MHz, 194 ns, inside
  the SNES's shortest 278 ns cycle. Going back to the Next from the menu
  takes it out of that mode. Switching the Next off does too.
- Super FX games are all 2 MB or less and never use the flash.

`python3 sim/fltest.py` makes the test cartridge and
`FLASH=1 ROM=fltest.sfc sim/build.sh` runs it against a model of the flash
chip (`sim/main.cpp`), which also counts any write outside the slot.
