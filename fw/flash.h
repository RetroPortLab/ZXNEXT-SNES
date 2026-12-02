#ifndef FLASH_H
#define FLASH_H
// read-only look at the Next's configuration flash (see flash.c)
#define FLASH_LINES 13
#define FLASH_COLS  32
extern char (*const flash_lines)[FLASH_COLS];
extern int  flash_nlines;
void flash_test(void (*progress)(const char *));
#endif
