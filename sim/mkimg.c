// mkimg: build a FAT32 SD-card image for the AmigaNext simulation
//   mkimg out.img size_mb  dest=src [dest=src ...]
// Uses the firmware's FatFs (with mkfs enabled) on a file-backed disk.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ff.h"
#include "diskio.h"

static FILE *img;
DSTATUS disk_status(BYTE p) { return 0; }
DSTATUS disk_initialize(BYTE p) { return 0; }
DRESULT disk_read(BYTE p, BYTE *b, LBA_t s, UINT n) { fseek(img, (long)s * 512, SEEK_SET); return fread(b, 512, n, img) == n ? RES_OK : RES_ERROR; }
DRESULT disk_write(BYTE p, const BYTE *b, LBA_t s, UINT n) { fseek(img, (long)s * 512, SEEK_SET); return fwrite(b, 512, n, img) == n ? RES_OK : RES_ERROR; }
static long sectors;
DRESULT disk_ioctl(BYTE p, BYTE c, void *b) {
	if (c == GET_SECTOR_COUNT) { *(LBA_t *)b = sectors; return RES_OK; }
	if (c == GET_SECTOR_SIZE) { *(WORD *)b = 512; return RES_OK; }
	if (c == GET_BLOCK_SIZE) { *(DWORD *)b = 1; return RES_OK; }
	return RES_OK;
}

int main(int argc, char **argv)
{
	if (argc < 3) { fprintf(stderr, "usage: mkimg out.img size_mb dest=src...\n"); return 1; }
	sectors = atol(argv[2]) * 2048;
	img = fopen(argv[1], "w+b");
	fseek(img, sectors * 512 - 1, SEEK_SET); fputc(0, img);
	static BYTE work[4096];
	MKFS_PARM opt = { FM_FAT32, 0, 0, 0, 0 };
	if (f_mkfs("", &opt, work, sizeof work) != FR_OK) { fprintf(stderr, "mkfs failed\n"); return 1; }
	FATFS fs; f_mount(&fs, "", 1);
	for (int i = 3; i < argc; i++) {
		char *eq = strchr(argv[i], '='); *eq = 0;
		char dir[256]; strcpy(dir, argv[i]);
		for (char *s = dir + 1; (s = strchr(s, '/')); s++) { *s = 0; f_mkdir(dir); *s = '/'; }
		FILE *in = fopen(eq + 1, "rb"); if (!in) { perror(eq + 1); return 1; }
		FIL f; if (f_open(&f, argv[i], FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) { fprintf(stderr, "open %s\n", argv[i]); return 1; }
		char buf[4096]; size_t n; UINT w;
		while ((n = fread(buf, 1, sizeof buf, in)) > 0) f_write(&f, buf, n, &w);
		f_close(&f); fclose(in);
		printf("  %s <- %s\n", argv[i], eq + 1);
	}
	f_unmount("");
	fclose(img);
	return 0;
}
