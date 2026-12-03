#ifndef FLASH_H
#define FLASH_H
// the end of a 4 MB ROM, kept in the Next's configuration flash (see flash.c)
#include "fatfs/ff.h"
#ifdef SIMFLASH
#define ROM_SRAM   0x010000u     // (the simulation's test ROM is small)
#else
#define ROM_SRAM   0x3C0000u     // the SRAM holds this much of a ROM
#endif
#define ROM_FLASH  0x040000u     // and the flash at most this much more
// f: the ROM file, at the first byte that goes in the flash; len: how many.
// Returns 0 with the reason in *why, or 1 with the SNES reading the flash.
int  flash_rom_tail(FIL *f, uint32_t len, const char **why, void (*progress)(const char *));
// back to a flash that takes commands (before another ROM, or leaving the core)
void flash_play_off(void);
void flash_guard_test(void);   // (simulation only)
#endif
