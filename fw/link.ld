/* SNESNext control CPU: 40 KB block RAM at 0 */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 40K }
SECTIONS {
	.text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > RAM
	.data : { *(.data*) *(.sdata*) } > RAM
	.bss (NOLOAD) : { . = ALIGN(4); __bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > RAM
	__stack_top = ORIGIN(RAM) + LENGTH(RAM);
	/* the stack needs up to ~1 KB (a game loaded from the menu's list); 0.17 and
	   0.18 left less, and it ran into FatFs's data: never again */
	ASSERT(__stack_top - __bss_end >= 1536, "firmware too big: under 1.5 KB left for the stack")
	/DISCARD/ : { *(.comment) *(.riscv.attributes) }
}
