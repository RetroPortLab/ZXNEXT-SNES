# NEXTSNES: Super Nintendo for the ZX Spectrum Next KS3

NEXTSNES turns a ZX Spectrum Next KS3 (board Issue 5) into a Super Nintendo.
It runs as a core of its own, started from the Next's "Select Core" screen,
with its own on-screen menu for choosing games and settings. It is a port of
MiSTer's SNES core (by srg320) to the Next, by Tyke (Retro Port Lab).

![NEXTSNES](assets/core_snes.png)

## What's new in 0.39

- **Picture position:** move the picture left, right, up or down, on its own
  for HDMI (and the VGA connector at 31 kHz) and for 15 kHz RGB. The four
  settings are on the Picture page, as on the Atari 7800 and Atari 800 cores.
- **Ready for core updates:** the core now carries its version number where
  the Next's firmware can read it. With a future Next firmware update the
  Next can tell when the core on your SD card is newer than the installed
  one and offer to update it.

### New in 0.38

- **4 MB games fixed:** 4 MB games work again (0.37 said "reinstall the core
  first" even with the core installed).
- **Quieter audio jack:** less hiss and noise when the game is quiet.

### New in 0.37

- **Super FX turbo:** a menu option for a smoother frame rate in Star Fox,
  Stunt Race FX and the other Super FX games.
- **New menu pages:** Picture and Sound have their own pages, next to
  Controls.
- **Sound page:** a low-pass filter to soften the sound like a real SNES, a
  volume setting for MSU-1 music, and stereo, mono or swapped channels.
- **Autofire** on a button of your choice, on the Controls page.
- **Cleaner sound from the audio jack**, with much less hiss in quiet
  passages.
- **15 kHz RGB fix:** the left edge of the picture no longer shows a sliver
  of the right edge (seen in scrolling games such as Super Mario World).
- **Right-edge fix:** the thin dark line at the right edge over HDMI and VGA
  is gone.
- **New installs start at 720p** over HDMI. For a VGA monitor, choose 480p
  in the menu.

## Contents

- [What's new in 0.39](#whats-new-in-039)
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
- [Credits](#credits)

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

- HDMI at 1280 x 720 (the default) or 720 x 480, at 60 Hz for NTSC games and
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
- Smooth, clean sound over HDMI and from the audio jack.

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

**Accuracy**

- Based on MiSTer's highly accurate SNES core, running at a real SNES's
  speed.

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
| HDMI left-right, HDMI up-down | Moves the picture on HDMI (and VGA at 31 kHz), -50 to +50. + moves it right or down |
| RGB left-right, RGB up-down | Moves the picture on a 15 kHz RGB screen (TV or monitor), -50 to +50. + moves it right or down. Dimmed when the VGA connector isn't giving 15 kHz RGB |

On a position line, left and right move the picture a step, and Enter puts
it back in the middle (0).

The **Sound** page:

| Item | What it does |
| --- | --- |
| HDMI audio | On, or off to send plain DVI for screens that need it |
| Low-pass filter | Off, light or strong: softens the top of the sound, as a real console's output does |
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
  For a smoother frame rate, turn on **Super FX turbo** in the menu, which
  runs the Super FX chip at full speed. Games were written for the real
  chip's speed, so some may run too fast or misbehave; turn it off again if
  so.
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
- Video in a pack needs a reasonably fast SD card. A card that cannot keep up
  shows as a broken picture.
- With an MSU-1 game running, the menu's bottom line shows how the card is
  doing, for example `MSU-1: card fast, late 0`. `slow` means the card had to
  be read at the lower speed; `late` counts the times a video got ahead of
  the card.

## 4 MB games

Games up to 4 MB work. The biggest ones don't fit in the Next's memory
alongside the SNES itself, so the last part of the game is kept in the
Next's flash chip, in the spare space of NEXTSNES's own core slot.

- The first time you load a 4 MB game the menu says "Writing the game's end
  to flash" for a few seconds. Loading the same game again writes nothing;
  another 4 MB game replaces it.
- Nothing outside NEXTSNES's own slot is ever written. `\machines\snes\core3.bit`
  on the card must be the one that was installed; if it is not, the menu says
  "4 MB: reinstall the core first".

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

## Credits

- Ported to the ZX Spectrum Next by **Tyke** (Retro Port Lab).
- SNES core by **srg320**, from the MiSTer project.
- Licence: GPL v3, as the MiSTer core it is ported from.
