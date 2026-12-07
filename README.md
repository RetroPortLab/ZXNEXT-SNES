# NEXTSNES: Super Nintendo for the ZX Spectrum Next KS3

NEXTSNES turns a ZX Spectrum Next KS3 (board Issue 5) into a Super Nintendo.
It runs as a core of its own, started from the Next's "Select Core" screen,
with its own on-screen menu for choosing games and settings. It is a port of
MiSTer's SNES core (by srg320) to the Next, by Tyke (Retro Port Lab).

![NEXTSNES](assets/core_snes.png)

## Contents

- [What it does](#what-it-does)
- [What you need](#what-you-need)
- [Installing](#installing)
- [Using it](#using-it)
- [The menu](#the-menu)
- [Controls](#controls)
- [Special-chip games](#special-chip-games)
- [MSU-1](#msu-1)
- [4 MB games](#4-mb-games)
- [Troubleshooting](#troubleshooting)
- [Building from source](#building-from-source)
- [How it works](#how-it-works)
- [Licence](#licence)

## What it does

**Games**

- LoROM, HiROM and ExHiROM cartridges, `.sfc` and `.smc` (a 512-byte copier
  header is skipped), up to 4 MB.
- Battery saves, kept as `<game>.srm` next to the game and written
  automatically a second or so after the game saves.
- NTSC and PAL games, picked automatically from the cartridge or set by hand.

**Special chips**

- Super FX: Star Fox, Stunt Race FX, Vortex, Dirt Trax FX, Yoshi's Island,
  Doom, Winter Gold, Star Fox 2 and the rest.
- DSP-1, DSP-1B, DSP-2, DSP-3 and DSP-4: Super Mario Kart, Pilotwings and
  others (these need the chip's ROM file, see
  [Special-chip games](#special-chip-games)).
- OBC1 and the S-RTC clock.
- MSU-1: CD-quality music, data, and full-motion video streamed from the SD
  card (see [MSU-1](#msu-1)).
- Not built, because there is no room left in the KS3's FPGA: SA-1, CX4,
  S-DD1, SPC7110, ST010/ST011. The menu says so if you load one.

**Picture**

- HDMI at 720 x 480 (the default) or 1280 x 720, at 60 Hz for NTSC games and
  50 Hz for PAL games.
- VGA at 31 kHz, or 15 kHz RGB for a SCART television (480p mode only).
- Aspect ratio 4:3, or a sharper, wider picture at 720p where every SNES dot
  is exactly 4 pixels.
- Scanlines at 25, 50 or 75 %.
- High-resolution modes shown in full, with optional blending for games that
  use them for transparency, or forced to 256 pixels.

**Sound**

- Over HDMI (48 kHz) and from the Next's audio jack.
- An optional low-pass filter, an MSU-1 volume setting, and stereo, mono or
  swapped channels.
- The console's sound and MSU-1 tracks are smoothed between samples before
  they are mixed.

**Controls**

- Two joystick ports: Atari-style sticks or Mega Drive 3- and 6-button pads,
  including wireless receivers such as the 8BitDo M30 2.4G.
- The Next's keyboard, or a PS/2 keyboard.
- Every SNES button can be remapped to any pad button from the menu.
- Autofire on a button of your choice.

**Menu**

- A game list for both SD cards that shows every game in a folder, however
  many, in alphabetical order with folders first.
- Settings are remembered, and the last game can start by itself at
  power-on.

**Accuracy and speed**

- The console logic is MiSTer's cycle-accurate core.
- It runs within 0.07 % of a real SNES's speed.

## What you need

- A ZX Spectrum Next KS3, board Issue 5, with 4 MB of RAM.
- An SD card with the Next's system on it, as you already use.
- An HDMI or VGA screen.
- A Mega Drive pad (6-button is best) or a joystick; the keyboard also works.
- Your own game files. None are included.

## Installing

1. Download the latest zip from the
   [Releases page](https://github.com/RetroPortLab/ZXNEXT-SNES/releases) and
   unzip it.
2. Copy the zip's `machines\snes` folder to `\machines\snes` on the Next's SD
   card. It holds three files: `core3.bit`, `core.cfg` and `core.nxi`.
3. Copy the zip's `snes` folder to the root of the card, as `\snes`.
   **This folder must exist.** The core keeps its settings there and does not
   create it; without it nothing you set in the menu is remembered.
4. Put your games in `\snes`. Subfolders are fine.
5. Put the card back in the Next, open its **Select Core** screen and choose
   **Super Nintendo**. The first time, the Next writes the core to its flash,
   which takes a little while.

The card should end up like this:

| Path | What it is |
| --- | --- |
| `\machines\snes\core3.bit`, `core.cfg`, `core.nxi` | The core, its name and its picture for the cores screen |
| `\snes\` | Your games (`.sfc`, `.smc`), in subfolders if you like |
| `\snes\snesnext.cfg` | Settings, written by the core |
| `\snes\dsp1.rom` etc. | Chip ROMs for DSP games (not included) |
| `<game>.srm` | A game's save, next to the game |
| `<game>.msu`, `<game>-1.pcm` ... | An MSU-1 pack, next to the game |

`\snes` can be on either of the Next's SD cards.

**Updating:** copy the new `core3.bit` and `core.cfg` over the old ones and
start the core again from the Select Core screen. Your settings, games and
saves are untouched.

## Using it

1. Start **Super Nintendo** from the Select Core screen. The menu opens (or
   your last game starts, if you have turned that on).
2. Choose **Game**, move to a game and press Enter or fire. It starts
   straight away.
3. To get back to the menu at any time, press the Next's **Drive** button,
   **Extend + Enter**, **F12** on a PS/2 keyboard, or **Start + Z** on a
   6-button Mega Drive pad. The same again closes it.
4. To play another game, open the menu and choose **Game** again. To restart
   the current one, choose **Reset console**.
5. To go back to the Spectrum, switch the Next off and on or reset it.

In the game list: up and down move a line, left and right move a page, and a
letter key jumps to the first game starting with that letter. The list opens
at the game you last played. File names longer than 128 characters are not
supported.

Game saves need nothing from you: when a game writes to its battery RAM the
core writes `<game>.srm` a moment later.

## The menu

Move with the cursor keys or a joystick; Enter or fire 1 chooses, fire 2 goes
back.

| Item | What it does |
| --- | --- |
| Game | Opens the game list |
| Reset console | Restarts the current game |
| Controls | Opens the Controls page |
| Picture | Opens the Picture page |
| Sound | Opens the Sound page |
| Video region | Auto (as the cartridge says), NTSC 60 Hz or PAL 50 Hz. NTSC 60 Hz also runs a PAL game at 60 Hz |
| Super FX turbo | Runs the Super FX chip at full speed for a smoother frame rate (off by default) |
| HDMI video | 480p, or 720p (the VGA connector is off at 720p) |
| VGA | As the Next is set up, 31 kHz, or 15 kHz RGB |
| Start last game | Starts the last game at power-on instead of the menu |
| Exit menu | Back to the game |

The **Picture** page:

| Item | What it does |
| --- | --- |
| Force 256px | Shows high-resolution lines as 256 pixels |
| Aspect ratio | At 720p: 4:3, or "sharp, wider" (every dot 4 pixels). 480p is always 4:3 |
| Hires blend | Blends pseudo-high-resolution lines, which some games use for transparency |
| Scanlines | Off, 25 %, 50 % or 75 % |

The **Sound** page:

| Item | What it does |
| --- | --- |
| HDMI audio | On, or off to send plain DVI for screens that need it |
| Low-pass filter | Off, light (13 kHz) or strong (6.7 kHz): rounds off the top of the sound, as a real console's output does |
| MSU-1 volume | An MSU-1 track at 100, 75, 50 or 25 % of the level the game sets, to balance it against the game's own sound |
| Channels | Stereo, mono, or left and right swapped |

The **Controls** page:

| Item | What it does |
| --- | --- |
| Mega Drive pads | On to read 3- and 6-button pads (the default); off for plain joysticks |
| Player 1 | Which joystick port is player 1 |
| Autofire | Off, or one SNES button (A, B, X, Y, L or R) that fires 15 times a second while held |
| B, A, Y, X, L, R, Select, Start | The pad button each SNES button uses |
| Default buttons | Puts the usual layout back |

To remap a button, move to its line and press Enter or fire, then press the
pad button you want for it (on either port; any key cancels). Left and right
on the line step through the choices instead.

A first start with no settings file uses 720p HDMI (the VGA connector is
off: choose 480p in the menu for a VGA monitor) and Auto region.

## Controls

Default pad layout (Mega Drive 6-button pad):

| SNES | Pad |
| --- | --- |
| B | B (fire 1) |
| A | C (fire 2) |
| Y | A |
| X | Y |
| L | X |
| R | Z |
| Start | Start |
| Select | Mode |

Keyboard:

| SNES | Key |
| --- | --- |
| D-pad | Cursor keys |
| B | Z |
| A | X |
| Y | A |
| X | S |
| L | Q |
| R | W |
| Select | Space |
| Start | Enter |

## Special-chip games

- **Super FX** games need nothing extra. Just load them.
  For a smoother frame rate, turn on **Super FX turbo** in the menu: the
  Super FX chip then runs at its full speed whatever the game asks for, with
  no waits in its multiplier. Games were written for the real chip's speed,
  so some may run too fast or misbehave; turn it off again if so.
- **DSP** games need the chip's own ROM in `\snes`: `dsp1.rom` or `dsp1b.rom`
  (either works for both), `dsp2.rom`, `dsp3.rom`, `dsp4.rom`. They are 8192
  bytes each, the same files other emulators use, and are not included. The
  menu tells you which file is missing.
- **OBC1** and **S-RTC** games need nothing extra.

## MSU-1

MSU-1 adds CD-quality music, and sometimes video, to patched games.

1. Patch the game as the pack's instructions say.
2. Put the pack next to the game, named to match it:
   `Game.sfc`, `Game.msu` (needed even if it is empty) and the tracks
   `Game-1.pcm`, `Game-2.pcm` and so on.
3. Load the game as usual.

Things to know:

- The game's save RAM must be 64 KB or less.
- Video in a pack is read from the card at about 1.2 MB a second, so it needs
  a reasonably fast card. A card that cannot keep up shows as a broken
  picture.
- With an MSU-1 game running, the menu's bottom line shows how the card is
  doing, for example `MSU-1: card fast, late 0`. `slow` means the card had to
  be read at the lower speed; `late` counts the times a video got ahead of
  the card.

## 4 MB games

The Next has 4 MB of RAM and the SNES needs 256 KB of it for itself, so a
game can have 3.75 MB in RAM. A 4 MB game's last 256 KB goes into the Next's
flash chip instead, in the unused end of NEXTSNES's own core slot, and is
read from there as the game runs.

- The first time you load a 4 MB game the menu says "Writing the game's end
  to flash" for a few seconds. Loading the same game again writes nothing;
  another 4 MB game replaces it.
- Nothing outside NEXTSNES's own slot is ever written. The core finds its
  slot by matching the flash against `\machines\snes\core3.bit`, so that file
  must be the one that was flashed. If it is not, the menu says "4 MB:
  reinstall the core first".
- Super FX games are all 2 MB or less and never use the flash.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Settings are forgotten | Make sure `\snes` exists on the card |
| "Put dsp1.rom in /snes" or similar | The game needs that chip ROM; see [Special-chip games](#special-chip-games) |
| The menu says a chip is not supported | The game uses SA-1, CX4, S-DD1, SPC7110 or ST010/ST011 |
| No picture at 720p, or a black screen after choosing 720p | Some screens do not take the change well: set 720p, then restart the core. If it never works, stay on 480p |
| A screen shows nothing with HDMI audio on | Turn **HDMI audio** off (plain DVI) |
| The pad's buttons do nothing | Check **Mega Drive pads** is on, and **Player 1** is the port you are using |
| "4 MB: reinstall the core first" | Copy the release's `core3.bit` to the card again and re-flash the core |
| MSU-1 video breaks up | Try a faster SD card, and note what the menu's `MSU-1:` line says |
| A real NTSC SNES's exact frame timing is wanted | Add `ntsc_short_line=1` to `\snes\snesnext.cfg` (some screens go black with it) |

When reporting a problem, please give your screen's make, the video mode
(480p or 720p), and the game.

## Building from source

You only need this to change the core. It needs a Windows PC with AMD Vivado
(the free edition covers the Next's XC7A35T).

Double-click `build_all_<version>.bat`. It finds Vivado, builds the core,
copies it to any Next SD card it sees, and makes a `release` folder with the
files laid out as they go on the card, plus `release\ZXNEXT-SNES v<version>.zip`. Or, in the Vivado Tcl
Shell:

```
cd C:/snesnext/vivado
source build.tcl
```

The menu firmware comes ready-built (`fw/hex/fw_?.hex`); `make` in `fw/`
(clang/LLVM) rebuilds it. `sim/` holds a Verilator simulation of the whole
core (`ROM=game.sfc sim/build.sh 600`), with small test cartridges made by
the Python scripts beside it.

## How it works

**Specifications**

| | |
| --- | --- |
| FPGA | Xilinx Artix-7 XC7A35T: about 97 % of its logic and all 50 block RAMs used |
| Console logic | MiSTer's SNES core: 65C816 CPU, PPU, SPC700 and sound DSP |
| Memory | Game ROM, work RAM and save RAM in the Next's 4 MB SRAM; video RAM and sound RAM in block RAM |
| Master clock | 21.4615 MHz (a real NTSC SNES: 21.4773 MHz) |
| Video out | 720 x 480 at 27.000 MHz or 1280 x 720 at 74.25 MHz, HDMI with 48 kHz audio |
| Menu processor | PicoRV32 (RISC-V) with FatFs, 40 KB of RAM |

**Source layout**

- `rtl/`: MiSTer's SNES VHDL (CPU, PPU, SMP, DSP, cartridge maps), with
  vendor-neutral RAM wrappers and no Game Genie. `rtl/chip/GSU/` is the
  Super FX, passed through `tools/gsu_port.py` so that Vivado accepts it and
  so that it waits for the shared memory.
- `next/snesnext_core.v`: the console, the menu processor, the SRAM
  controller, the pads, and the MSU-1 player and mixer.
- `next/host_soc.v`: the menu processor's hardware: SD card, flash, and the
  path that streams MSU-1 data straight into memory.
- `next/clocks_snes.v`: the clocks. A SNES line (1364 master clocks) is
  exactly two 858-clock 480p lines or three 1573-clock 720p lines, so the
  output stays in step with the console without adjustment.
- `next/video_snes.v`: the line buffer and scaler (each line shown twice at
  480p, three times at 720p), the menu overlay and the HDMI output.
- `next/msu1.v`: the MSU-1's registers.
- `next/flash_qread.v`: the fast flash reader used by 4 MB games.
- `fw/`: the menu firmware.

The game's ROM, the Super FX's RAM and the SNES's work RAM all share the
Next's one SRAM, so the core gives the Super FX the memory whenever the SNES
is not about to use it. For 4 MB games the flash is left in its continuous
read mode while the game runs (a byte takes 194 ns, inside the SNES's
shortest 278 ns cycle), and the hardware itself refuses any erase or write
below the first core slot, whatever the firmware asks.

## Licence

GPL v3, as the MiSTer core it is ported from.
