#ifndef LIB_H
#define LIB_H

#include <stddef.h>
#include <stdint.h>

#define PATH_LEN 288   // a folder (up to 128) + a long file name (up to 128)

void *memcpy(void *d, const void *s, size_t n);
void *memmove(void *d, const void *s, size_t n);
void *memset(void *d, int c, size_t n);
int   memcmp(const void *a, const void *b, size_t n);
size_t strlen(const char *s);
char *strchr(const char *s, int c);
char *strrchr(const char *s, int c);
int   strcmp(const char *a, const char *b);
int   strcasecmp(const char *a, const char *b);
char *strcpy(char *d, const char *s);
void  strlcpy_(char *d, const char *s, size_t n);
void  strlcat_(char *d, const char *s, size_t n);

static inline int tolower(int c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; }
static inline int toupper(int c) { return (c >= 'a' && c <= 'z') ? c - 32 : c; }

// one 4 KB buffer shared by jobs that never run at the same time:
// the Amiga Forever key while a Kickstart loads, a .cue file being parsed,
// the CD32 save memory being loaded or written
extern uint8_t scratch[3072];

void printf_(const char *fmt, ...);
void snprintf_(char *dst, size_t n, const char *fmt, ...);

#endif
