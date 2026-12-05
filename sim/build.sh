#!/bin/bash
# Build and run the SNESNext Verilator simulation.
#   ROM=game.sfc sim/build.sh [ms]
#   NEXTCFG='scandoubler=0'  writes /machines/next/config.ini
#   CFGEXTRA='hdmi_video=480p'  more lines for /snes/snesnext.cfg
set -e
cd "$(dirname "$0")"
ROOT=..
VR=$(python3 -c "import verilator,os;print(os.path.dirname(verilator.__file__))" 2>/dev/null || true)
VERILATOR=${VERILATOR:-$( [ -n "$VR" ] && echo "$VR/bin/verilator" || echo verilator )}
[ -n "$VR" ] && export VERILATOR_ROOT=$VR
BD=build; FWB=build_sim
mkdir -p $BD
# FLASH=1: the configuration flash is simulated too (slower), the ROM past
# 64 KB goes in it (SIMFLASH), and a made-up core3.bit stands for this core
if [ -n "$FLASH" ]; then FWB=build_simfl; FLDEF=-DSIMFLASH; fi
make -s -C $ROOT/fw B=$FWB EXTRA="-DSIM $FLDEF"
[ -n "$ROM" ] || { echo "ROM=game.sfc needed"; exit 1; }
GAME=/snes/$(basename "$ROM"); EXTRA_FILES="$GAME=$ROM"
# MANY=n: n more (empty) games in /snes, for the file list
if [ -n "$MANY" ]; then mkdir -p $BD/many; for i in $(seq 1 $MANY); do f=$(printf 'Game_%04d_of_the_long_list_(USA).sfc' $i); [ -f "$BD/many/$f" ] || head -c 16 /dev/zero > "$BD/many/$f"; EXTRA_FILES="$EXTRA_FILES /snes/$f=$BD/many/$f"; done; fi
# MSU-1 files next to the ROM go on the card too (<game>.msu, <game>-<n>.pcm)
for f in "${ROM%.*}".msu "${ROM%.*}"-*.pcm; do [ -f "$f" ] && EXTRA_FILES="$EXTRA_FILES /snes/$(basename "$f")=$f"; done
if [ -n "$FLASH" ]; then
  python3 -c "
import random,sys
random.seed(1)
b=bytearray(b'made-up .bit header'+bytes(81))+bytes([0xFF]*32)+bytes.fromhex('000000BB11220044')+bytes([0xFF]*8)+bytes.fromhex('AA995566')
b+=bytes(random.getrandbits(8) for _ in range(300000)); open('$BD/core3.bit','wb').write(b)"
  EXTRA_FILES="$EXTRA_FILES /machines/snes/core3.bit=$BD/core3.bit"; export FLASHBIT=core3.bit
fi
if [ -n "$NEXTCFG" ]; then printf '%s\r\n' "$NEXTCFG" > $BD/next_config.ini; EXTRA_FILES="$EXTRA_FILES /machines/next/config.ini=$BD/next_config.ini"; fi
printf 'rom=%s\nautoload=%s\n%s\n' "$GAME" "${AUTOLOAD:-1}" "$CFGEXTRA" > $BD/snesnext.cfg
if [ ! -x $BD/mkimg ]; then
  mkdir -p $BD/hostfat
  cp $ROOT/fw/fatfs/{ff.c,ff.h,diskio.h,ffunicode.c,ffconf.h} $BD/hostfat/
  sed -i 's/^#define FF_USE_MKFS\t\t0/#define FF_USE_MKFS\t\t1/; s/^#define FF_FS_TINY\t\t1/#define FF_FS_TINY\t\t0/' $BD/hostfat/ffconf.h
  gcc -O1 -I$BD/hostfat -o $BD/mkimg mkimg.c $BD/hostfat/ff.c $BD/hostfat/ffunicode.c
fi
./$BD/mkimg $BD/sd.img 64 /snes/snesnext.cfg=$BD/snesnext.cfg $EXTRA_FILES >/dev/null
if [ ! -f $BD/snes.v ] || [ -n "$(find $ROOT/rtl $ROOT/tools/snes_verilog.sh -newer $BD/snes.v)" ]; then $ROOT/tools/snes_verilog.sh $BD/snes.v; fi
NEXT="$ROOT/next/snesnext_core.v $ROOT/next/video_snes.v $ROOT/next/next_io.v $ROOT/next/flash_qread.v $ROOT/next/msu1.v $ROOT/next/host_soc.v \
      $ROOT/next/picorv32.v $ROOT/next/osd.v \
      $ROOT/next/hdmi/packet_assembler.sv $ROOT/next/hdmi/packet_picker.sv $ROOT/next/hdmi/audio_clock_regeneration_packet.sv \
      $ROOT/next/hdmi/audio_sample_packet.sv $ROOT/next/hdmi/audio_info_frame.sv \
      $ROOT/next/hdmi/auxiliary_video_information_info_frame.sv $ROOT/next/hdmi/source_product_description_info_frame.sv \
      $ROOT/next/hdmi/tmds_channel.sv $ROOT/next/hdmi/hdmi_tx.sv"
$VERILATOR --cc --exe --build -j 8 -O3 --top-module tb -Mdir $BD/obj -DSIM $FLDEF $VDEF -DFW_BANKED \
  -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-TIMESCALEMOD \
  -Wno-INITIALDLY -Wno-BLKANDNBLK -Wno-CASEINCOMPLETE -Wno-SYMRSVDWORD -Wno-PINMISSING -Wno-IMPLICIT \
  --no-timing --no-assert --x-assign unique --x-initial unique \
  tb.sv $NEXT $BD/snes.v $PWD/main.cpp -CFLAGS -O2 -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include > $BD/verilator.log 2>&1 || { tail -30 $BD/verilator.log; exit 1; }
cp $ROOT/fw/$FWB/fw_?.hex $BD/
[ -n "$NORUN" ] && exit 0
cd $BD && ./obj/Vtb sd.img ${1:-300}
