# SNESNext Vivado build (non-project mode)
#
#   Vivado Tcl Shell:   cd C:/snesnext/vivado
#                       source build.tcl
#   Command Prompt:     vivado -mode batch -source build.tcl
#
# Output: build/snesnext.bit.  Needs Vivado 2020.2 or newer (the free edition
# covers the XC7A35T).  The menu firmware comes ready-built (fw/fw_?.hex); a
# newer fw/build/fw_?.hex from your own build is used instead.

set start_dir [pwd]
catch {close_design -quiet}
catch {close_project -quiet}
set part xc7a35tcsg324-2
set root [file normalize [file dirname [info script]]/..]
set out  [file normalize [file dirname [info script]]/build]
set name snesnext
puts "SNESNext: SNES build"
file mkdir $out

# ---- (0.39) the version: one line in ../VERSION, and from there into the
# .bit header (the UserID, which TBBLUE.FW 1.48 reads to offer updates), the
# core.cfg name and the release; the firmware must carry the same one.  The
# shared Tcl is in NextCores/tools_misc/corever.
source [file normalize $root/../../tools_misc/corever/make_version.tcl]
set fwver [nextcore_version $root]

# ---- the Next's cores screen shows the name in core.cfg: keep the version
# on the end of it
set cfgfile $root/sdcard/machines/snes/core.cfg
set fh [open $cfgfile r]; fconfigure $fh -translation binary; set cfgtxt [read $fh]; close $fh
if {[regexp -line {^name=([^\r\n]*)} $cfgtxt -> corename]} {
	regsub {\s+[0-9]+(\.[0-9]+)+\s*$} $corename "" corename
	regsub -line {^name=[^\r\n]*} $cfgtxt "name=$corename $fwver" newtxt
	if {$newtxt ne $cfgtxt} {
		set fh [open $cfgfile w]; fconfigure $fh -translation binary; puts -nonewline $fh $newtxt; close $fh
	}
	puts "core.cfg: name=$corename $fwver"
}

# ---- sources: the SNES and the Super FX (VHDL, from MiSTer's SNES by srg320;
# chip/GSU/GSU.vhd is MiSTer's file through tools/gsu_port.py)
set rtl $root/rtl
read_vhdl [list \
	$rtl/snes_ram.vhd $rtl/CEGen.vhd \
	$rtl/65C816/P65816_pkg.vhd $rtl/65C816/AddrGen.vhd $rtl/65C816/BCDAdder.vhd $rtl/65C816/AddSubBCD.vhd \
	$rtl/65C816/ALU.vhd $rtl/65C816/MCode.vhd $rtl/65C816/P65C816.vhd \
	$rtl/SPC700/SPC700_pkg.vhd $rtl/SPC700/AddrGen.vhd $rtl/SPC700/AddSub.vhd $rtl/SPC700/ALU.vhd \
	$rtl/SPC700/BCDAdj.vhd $rtl/SPC700/MCode.vhd $rtl/SPC700/MulDiv.vhd $rtl/SPC700/SPC700.vhd \
	$rtl/SWRAM.vhd $rtl/SMP.vhd $rtl/PPU_PKG.vhd $rtl/PPU.vhd $rtl/CPU.vhd $rtl/DSP_PKG.vhd $rtl/DSP.vhd $rtl/SNES.vhd \
	$rtl/chip/SRTC.vhd $rtl/chip/DSP/DSPn.vhd $rtl/chip/DSP/OBC1.vhd $rtl/chip/DSP/DSP_LHRomMap.vhd \
	$rtl/chip/GSU/GSU_PKG.vhd $rtl/chip/GSU/GSU.vhd $rtl/chip/GSU/GSUMap.vhd ]

# ---- the Next side
read_verilog [list \
	$root/next/snesnext_top.v \
	$root/next/snesnext_core.v \
	$root/next/clocks_snes.v \
	$root/next/video_snes.v \
	$root/next/next_io.v \
	$root/next/flash_qread.v \
	$root/next/msu1.v \
	$root/next/host_soc.v \
	$root/next/picorv32.v \
	$root/next/osd.v ]
read_verilog -sv [glob $root/next/hdmi/*.sv]

# the firmware: 10 block RAMs of 1K words, fw_a.hex ... (the newer of a
# local fw/build and the committed fw/hex copy)
set fwdir $root/fw/hex
if {[file exists $root/fw/build/fw_a.hex] && [file mtime $root/fw/build/fw_a.hex] > [file mtime $fwdir/fw_a.hex]} {
	set fwdir $root/fw/build
}
puts "firmware: $fwdir/fw_*.hex"
nextcore_check_fw [glob $fwdir/fw_?.hex] "NEXTSNES $fwver"
set mems [list]
foreach f [glob $fwdir/fw_?.hex] { file copy -force $f $out/; lappend mems $out/[file tail $f] }
read_mem $mems

read_xdc $root/vivado/snesnext_ks3.xdc

cd $out

# ---- synthesis
# (0.39: area-first; with the picture position the default settings need
# 21,027 LUTs of 20,800)
synth_design -top snesnext_top -part $part -flatten_hierarchy rebuilt -directive AreaOptimized_medium -verilog_define FW_BANKED
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/utilization_synth.rpt
# (per module too, so a design that won't place can still be read)
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_synth_hier.rpt

# ---- implementation
# (0.39: opt_design -directive ExploreArea stops in Vivado 2026.2 with
# "Param logicopt.resynthRevisedRead is not registered": left at its default)
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp
report_utilization    -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_hier.rpt
report_timing_summary -file $out/timing.rpt -max_paths 20
report_drc            -file $out/drc.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "SNESNext: worst setup slack $wns ns"
if {$wns < 0} { puts "WARNING: timing not met, see build/timing.rpt" }

# ---- bitstream (0.39: the version in the header's UserID; build/version.txt
# for build_all's check)
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
nextcore_set_userid $fwver $out
write_bitstream -force $out/$name.bit
puts "SNESNext: wrote $out/$name.bit"
close_design -quiet

cd $start_dir
