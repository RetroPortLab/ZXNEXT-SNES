# SNESNext control CPU firmware (RV32IMC, PicoRV32)
# Needs clang + ld.lld (any recent LLVM) or set CC/LD to a riscv32 GCC.
CC      := clang
LD      := ld.lld
OBJCOPY := llvm-objcopy
TARGET  := --target=riscv32-unknown-elf -march=rv32imc -mabi=ilp32
CFLAGS  = $(TARGET) -Oz -ffreestanding -fno-common -fno-strict-aliasing -ffunction-sections -fdata-sections \
           $(SR) $(EXTRA) -Wall -Wno-unused-function -Wno-initializer-overrides -Wno-empty-body -I. -Ifatfs -Iinclude -I$(B)
SRCS    := main.c lib.c sd.c flash.c osd.c input.c fatfs/ff.c fatfs/ffunicode.c
B       ?= build
# 40 KB in 10 block RAMs of 1K x 32 (fw_a.hex ... fw_j.hex)
FWWORDS := 10240
LDS     := link.ld
OBJS    := $(patsubst %.c,$(B)/%.o,$(SRCS)) $(B)/start.o $(B)/saverestore.o
# (0.39) registers saved and restored by shared helpers (saverestore.S)
# instead of each function's own code: about 1.3 KB smaller, which keeps the
# stack's 1.4 KB with the picture position added.  Not sd.c: its block reads
# carry the MSU-1 stream, and stay exactly as they were.
SR      := -msave-restore
$(B)/sd.o: SR :=

all: $(B)/fw.hex

# (0.39) the version comes from ../VERSION, the one place it is written; the
# build (vivado/build.tcl) puts the same number in the .bit header and core.cfg
$(B)/version.h: ../VERSION
	@mkdir -p $(B)
	printf '#define CORE_VERSION "%s"\n' "$$(tr -d ' \r\n' < ../VERSION)" > $@

$(B)/%.o: %.c $(wildcard *.h fatfs/*.h) $(B)/version.h
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

# (lib.c at -Os: -Oz calls libgcc helpers for its 64-bit shifts; input.c
# has none since 0.18 and builds at -Oz with the rest)
$(B)/lib.o: $(B)/%.o: %.c $(wildcard *.h)
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -Os -c $< -o $@

$(B)/start.o: start.S
	@mkdir -p $(B)
	$(CC) $(TARGET) -c $< -o $@

$(B)/saverestore.o: saverestore.S
	@mkdir -p $(B)
	$(CC) $(TARGET) -c $< -o $@

$(B)/fw.elf: $(OBJS) $(LDS)
	$(LD) -T $(LDS) --gc-sections -o $@ $(OBJS)

$(B)/fw.bin: $(B)/fw.elf
	$(OBJCOPY) -O binary $< $@

# one 32-bit little-endian word per line for $readmemh, padded to the RAM
# size, then split into the 1K-word banks
$(B)/fw.hex: $(B)/fw.bin
	python3 tools/bin2hex.py $< $@ $(FWWORDS)
	python3 -c "import sys; w=open('$@').read().split(); [open('$(B)/fw_%c.hex' % (97+i),'w').write('\\n'.join(w[i*1024:(i+1)*1024])+'\\n') for i in range(len(w)//1024)]"
	@echo "firmware: $$(stat -c %s $<) bytes of $$(($(FWWORDS) * 4))"

clean:
	rm -rf build build_sim
