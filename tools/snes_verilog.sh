#!/bin/bash
# Convert the SNES core (VHDL) to one Verilog file for Verilator / yosys,
# with GHDL's synthesis.  Vivado reads the VHDL directly.
#   tools/snes_verilog.sh OUT.v
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$(realpath -m "${1:-$ROOT/build/snes.v}")
mkdir -p "$(dirname "$OUT")" "$ROOT/build"
GHDL=$(command -v ghdl || true)
PREFIX_OPT=""
if [ -z "$GHDL" ]; then
  LIB=$(python3 -c "import pyGHDL,os;print(os.path.dirname(pyGHDL.__file__))")/lib
  GHDL=$ROOT/build/ghdl
  if [ ! -x "$GHDL" ]; then
    SO=$(ls $LIB/libghdl-*.so | head -1); SON=$(basename $SO .so); SON=${SON#lib}
    gcc -O1 -o "$GHDL" "$ROOT/tools/ghdl/ghdl_driver.c" -DPREFIX="\"$LIB\"" -L$LIB -l$SON -Wl,-rpath,$LIB
  fi
  PREFIX_OPT="--PREFIX=$LIB/ghdl"
fi
cd "$ROOT/rtl"
VH="snes_ram.vhd CEGen.vhd \
 65C816/P65816_pkg.vhd 65C816/AddrGen.vhd 65C816/BCDAdder.vhd 65C816/AddSubBCD.vhd 65C816/ALU.vhd 65C816/MCode.vhd 65C816/P65C816.vhd \
 SPC700/SPC700_pkg.vhd SPC700/AddrGen.vhd SPC700/AddSub.vhd SPC700/ALU.vhd SPC700/BCDAdj.vhd SPC700/MCode.vhd SPC700/MulDiv.vhd SPC700/SPC700.vhd \
 SWRAM.vhd SMP.vhd PPU_PKG.vhd PPU.vhd CPU.vhd DSP_PKG.vhd DSP.vhd SNES.vhd \
 chip/SRTC.vhd chip/DSP/DSPn.vhd chip/DSP/OBC1.vhd chip/DSP/DSP_LHRomMap.vhd chip/GSU/GSU_PKG.vhd chip/GSU/GSU.vhd chip/GSU/GSUMap.vhd"
W="-Wno-shared --latches"
"$GHDL" --synth $PREFIX_OPT --std=08 -frelaxed -fsynopsys $W --out=verilog $VH -e SNES > "$OUT.a"
"$GHDL" --synth $PREFIX_OPT --std=08 -frelaxed -fsynopsys $W --out=verilog $VH -e GSUMap > "$OUT.b"
"$GHDL" --synth $PREFIX_OPT --std=08 -frelaxed -fsynopsys $W --out=verilog -gUSE_DSPn="'1'" $VH -e DSP_LHRomMap > "$OUT.c"
# one file: the cartridge's modules that the console already has are dropped
python3 - "$OUT.a" "$OUT.b" "$OUT" <<'PY'
import re, sys
a = open(sys.argv[1]).read()
have = set(re.findall(r'^module (\S+)', a, re.M))
out = [a]
for f in (sys.argv[2], sys.argv[2][:-1] + 'c'):
    for m in re.finditer(r'^module (\S+).*?^endmodule\n', open(f).read(), re.M | re.S):
        if m.group(1) not in have: have.add(m.group(1)); out.append(m.group(0))
open(sys.argv[3], 'w').write('\n'.join(out))
PY
rm -f "$OUT.a" "$OUT.b" "$OUT.c"
echo "snes: $(wc -l < "$OUT") lines -> $OUT"
