/* pagerkit: a tiny drawing + input kit for the WiFi Pineapple Pager screen.
 *
 * Header-only, one translation unit per program. Two backends:
 *   - Pager (default): freestanding, no libc. Raw MIPS o32 Linux syscalls,
 *     /dev/fb0 (ST7796U, 222x480 portrait, RGB565) and /dev/input/event0.
 *   - Host (-DPK_HOST): libc. Frames go to PPM files ($PK_DUMP/frame_NNN.ppm)
 *     and button presses come from $PK_KEYS (u d l r a b, '.' = idle tick),
 *     so screens can be tested and looked at on a laptop.
 *
 * Coordinates are landscape: 480 x 222, origin top left, as the Pager is held.
 * The program defines   int pk_main(int argc, char **argv);
 *
 * Build for the Pager (see tools/build-native.sh):
 *   clang --target=mipsel-linux-musl -march=mips32r2 -msoft-float -G0 -Os
 *         -ffreestanding -fno-pic -mno-abicalls -nostdlib -static -fuse-ld=lld
 */
#ifndef PAGERKIT_PK_H
#define PAGERKIT_PK_H

#define PK_W 480
#define PK_H 222
#define PK_FB_W 222                      /* panel is portrait */

typedef unsigned short pk_color;
#define PK_RGB(r, g, b) ((pk_color)((((r) >> 3) << 11) | (((g) >> 2) << 5) | ((b) >> 3)))

/* buttons (Linux input codes, measured on the Pager 2026-12-01) */
#define PK_UP 103
#define PK_DOWN 108
#define PK_LEFT 105
#define PK_RIGHT 106
#define PK_A 305                          /* green */
#define PK_B 304                          /* red */

static pk_color pk_fb[PK_W * PK_H];

/* ── platform ─────────────────────────────────────────────────────────── */
#ifdef PK_HOST
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static long pk_now(void) { return (long)time(0); }
static long pk_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000 + t.tv_nsec / 1000000; }
static long pk_open(const char *p, int wr) { return wr ? open(p, O_WRONLY | O_CREAT | O_TRUNC, 0644) : open(p, O_RDONLY); }
static long pk_read(long fd, void *b, long n) { return read((int)fd, b, (size_t)n); }
static long pk_write(long fd, const void *b, long n) { return write((int)fd, b, (size_t)n); }
static long pk_seek(long fd, long off, int wh) { return lseek((int)fd, off, wh); }
static void pk_close(long fd) { close((int)fd); }
static void pk_exit(int c) { exit(c); }
#else
static long pk__sys(long n, long a, long b, long c) {
    register long v0 __asm__("$2") = n;
    register long a0 __asm__("$4") = a, a1 __asm__("$5") = b, a2 __asm__("$6") = c;
    register long a3 __asm__("$7");
    __asm__ volatile("syscall"
                     : "+r"(v0), "=r"(a3)
                     : "r"(a0), "r"(a1), "r"(a2)
                     : "memory", "$1", "$3", "$8", "$9", "$10", "$11", "$12", "$13", "$14", "$15", "$24", "$25", "hi", "lo");
    return a3 ? -v0 : v0;
}
struct pk__ts { long s, ns; };
static long pk_now(void) { struct pk__ts t; pk__sys(4263, 0, (long)&t, 0); return t.s; }            /* clock_gettime REALTIME */
static long pk_ms(void) { struct pk__ts t; pk__sys(4263, 1, (long)&t, 0); return t.s * 1000 + t.ns / 1000000; }
static long pk_open(const char *p, int wr) { return pk__sys(4005, (long)p, wr ? 0x301 : 0, 0644); } /* O_WRONLY|O_CREAT|O_TRUNC */
static long pk_read(long fd, void *b, long n) { return pk__sys(4003, fd, (long)b, n); }
static long pk_write(long fd, const void *b, long n) { return pk__sys(4004, fd, (long)b, n); }
static long pk_seek(long fd, long off, int wh) { return pk__sys(4019, fd, off, wh); }
static void pk_close(long fd) { pk__sys(4006, fd, 0, 0); }
static void pk_exit(int c) { for (;;) pk__sys(4246, c, 0, 0); }                                     /* exit_group */
/* the compiler may emit calls to these */
void *memset(void *d, int c, unsigned long n) { unsigned char *p = d; while (n--) *p++ = (unsigned char)c; return d; }
void *memcpy(void *d, const void *s, unsigned long n) { unsigned char *p = d; const unsigned char *q = s; while (n--) *p++ = *q++; return d; }
void *memmove(void *d, const void *s, unsigned long n) {
    unsigned char *p = d; const unsigned char *q = s;
    if (p < q) while (n--) *p++ = *q++; else { p += n; q += n; while (n--) *--p = *--q; }
    return d;
}
int pk_main(int argc, char **argv);
void pk__entry(long *sp) { pk_exit(pk_main((int)sp[0], (char **)(sp + 1))); }
__asm__(".text\n.globl __start\n.set noreorder\n__start:\n"
        "  move $4, $sp\n  li $8, -8\n  and $sp, $sp, $8\n  addiu $sp, $sp, -16\n"
        "  jal pk__entry\n  nop\n.set reorder\n");
#endif

/* ── small libc stand-ins ─────────────────────────────────────────────── */
static int pk_len(const char *s) { int n = 0; while (s[n]) n++; return n; }
static int pk_eq(const char *a, const char *b) { while (*a && *a == *b) a++, b++; return *a == *b; }
static void pk_cpy(char *d, const char *s, int max) { int i = 0; while (s[i] && i < max - 1) { d[i] = s[i]; i++; } d[i] = 0; }
static long pk_atol(const char *s) { long v = 0; int neg = 0; if (*s == '-') neg = 1, s++; while (*s >= '0' && *s <= '9') v = v * 10 + (*s++ - '0'); return neg ? -v : v; }
/* writes v into b (>= 12 bytes), returns b */
static char *pk_itoa(long v, char *b) {
    char t[12]; int i = 0, j = 0;
    if (v < 0) { b[j++] = '-'; v = -v; }
    do { t[i++] = (char)('0' + v % 10); v /= 10; } while (v);
    while (i) b[j++] = t[--i];
    b[j] = 0; return b;
}
/* appends s to d (size max) */
static void pk_cat(char *d, const char *s, int max) { int n = pk_len(d); pk_cpy(d + n, s, max - n); }

/* whole file into buf (NUL-terminated); returns length or -1 */
static long pk_slurp(const char *path, char *buf, long max) {
    long fd = pk_open(path, 0), n = 0, r;
    if (fd < 0) { buf[0] = 0; return -1; }
    while (n < max - 1 && (r = pk_read(fd, buf + n, max - 1 - n)) > 0) n += r;
    pk_close(fd); buf[n] = 0; return n;
}
static long pk_size(const char *path) { long fd = pk_open(path, 0), n; if (fd < 0) return -1; n = pk_seek(fd, 0, 2); pk_close(fd); return n; }
/* bytes [off, off+max) of a file; returns count */
static long pk_read_at(const char *path, long off, char *buf, long max) {
    long fd = pk_open(path, 0), n = 0, r;
    if (fd < 0) return 0;
    pk_seek(fd, off, 0);
    while (n < max && (r = pk_read(fd, buf + n, max - n)) > 0) n += r;
    pk_close(fd); return n;
}
static int pk_spit(const char *path, const char *s) { long fd = pk_open(path, 1); if (fd < 0) return -1; pk_write(fd, s, pk_len(s)); pk_close(fd); return 0; }

/* ── drawing ──────────────────────────────────────────────────────────── */
#include "font_vga16.h"

static void pk_clear(pk_color c) { for (int i = 0; i < PK_W * PK_H; i++) pk_fb[i] = c; }
static void pk_px(int x, int y, pk_color c) { if ((unsigned)x < PK_W && (unsigned)y < PK_H) pk_fb[y * PK_W + x] = c; }
static void pk_rect(int x, int y, int w, int h, pk_color c) {
    if (x < 0) w += x, x = 0;
    if (y < 0) h += y, y = 0;
    if (x + w > PK_W) w = PK_W - x;
    if (y + h > PK_H) h = PK_H - y;
    for (int j = 0; j < h; j++) { pk_color *p = pk_fb + (y + j) * PK_W + x; for (int i = 0; i < w; i++) p[i] = c; }
}
static void pk_hline(int x, int y, int w, pk_color c) { pk_rect(x, y, w, 1, c); }
static void pk_vline(int x, int y, int h, pk_color c) { pk_rect(x, y, 1, h, c); }
static void pk_box(int x, int y, int w, int h, pk_color c) { pk_hline(x, y, w, c); pk_hline(x, y + h - 1, w, c); pk_vline(x, y, h, c); pk_vline(x + w - 1, y, h, c); }
/* dotted horizontal rule */
static void pk_dots(int x, int y, int w, int gap, pk_color c) { for (int i = 0; i < w; i += gap) pk_px(x + i, y, c); }
static void pk_circle(int cx, int cy, int r, pk_color c) {
    int x = r, y = 0, e = 1 - r;
    while (x >= y) {
        pk_px(cx + x, cy + y, c); pk_px(cx - x, cy + y, c); pk_px(cx + x, cy - y, c); pk_px(cx - x, cy - y, c);
        pk_px(cx + y, cy + x, c); pk_px(cx - y, cy + x, c); pk_px(cx + y, cy - x, c); pk_px(cx - y, cy - x, c);
        y++;
        if (e < 0) e += 2 * y + 1; else { x--; e += 2 * (y - x) + 1; }
    }
}
static void pk_disc(int cx, int cy, int r, pk_color c) {
    for (int y = -r; y <= r; y++) for (int x = -r; x <= r; x++) if (x * x + y * y <= r * r + r) pk_px(cx + x, cy + y, c);
}
/* small solid triangle pointing up/down/left/right, size s */
static void pk_tri(int x, int y, int s, int dir, pk_color c) {
    for (int i = 0; i < s; i++) {
        if (dir == PK_UP) pk_hline(x + s - 1 - i, y + i, 2 * i + 1, c);
        else if (dir == PK_DOWN) pk_hline(x + i, y + i, 2 * (s - i) - 1, c);
        else if (dir == PK_LEFT) pk_vline(x + i, y + s - 1 - i, 2 * i + 1, c);
        else pk_vline(x + i, y + i, 2 * (s - i) - 1, c);
    }
}
/* c scaled towards black: f in 0..256 */
static pk_color pk_shade(pk_color c, int f) {
    int r = (c >> 11) * f >> 8, g = ((c >> 5) & 63) * f >> 8, b = (c & 31) * f >> 8;
    return (pk_color)(r << 11 | g << 5 | b);
}
/* CRT feel: every other row a little darker */
static void pk_scanlines(int f) { for (int y = 1; y < PK_H; y += 2) { pk_color *p = pk_fb + y * PK_W; for (int x = 0; x < PK_W; x++) p[x] = pk_shade(p[x], f); } }

/* next code point from UTF-8 (advances *s); anything outside 32..255 → '?' */
static int pk_utf8(const char **s) {
    const unsigned char *p = (const unsigned char *)*s; int c = *p++;
    if (c >= 0xc0 && c < 0xe0 && (*p & 0xc0) == 0x80) c = (c & 31) << 6 | (*p++ & 63);
    else if (c >= 0xe0) { int n = c >= 0xf0 ? 3 : 2; c = '?'; while (n-- && (*p & 0xc0) == 0x80) p++; }
    else if (c >= 0x80) c = '?';
    *s = (const char *)p;
    return c < 32 ? '?' : c;
}
static int pk_chars(const char *s) { int n = 0; while (*s) { pk_utf8(&s); n++; } return n; }
static void pk_glyph(int x, int y, int cp, int sc, pk_color c) {
    const unsigned char *g = PK_FONT16[(cp < 32 || cp > 255 ? '?' : cp) - 32];
    for (int r = 0; r < 16; r++) for (int b = 0; b < 8; b++)
        if (g[r] & (0x80 >> b)) { if (sc == 1) pk_px(x + b, y + r, c); else pk_rect(x + b * sc, y + r * sc, sc, sc, c); }
}
/* draws at most max chars (0 = all); a cut string ends in '»'. Returns width in px. */
static int pk_text_n(int x, int y, const char *s, pk_color c, int sc, int max) {
    int n = pk_chars(s), i = 0, x0 = x;
    while (*s && (!max || i < max)) {
        int cp = pk_utf8(&s);
        if (max && n > max && i == max - 1) cp = 0xbb;
        pk_glyph(x, y, cp, sc, c); x += 8 * sc; i++;
    }
    return x - x0;
}
static int pk_text(int x, int y, const char *s, pk_color c, int sc) { return pk_text_n(x, y, s, c, sc, 0); }
static int pk_text_r(int xr, int y, const char *s, pk_color c, int sc) { int w = pk_chars(s) * 8 * sc; pk_text(xr - w, y, s, c, sc); return w; }
static int pk_text_c(int xc, int y, const char *s, pk_color c, int sc) { int w = pk_chars(s) * 8 * sc; pk_text(xc - w / 2, y, s, c, sc); return w; }
/* text with a soft phosphor halo */
static void pk_text_glow(int x, int y, const char *s, pk_color c, pk_color halo, int sc) {
    pk_text(x - 1, y, s, halo, sc); pk_text(x + 1, y, s, halo, sc); pk_text(x, y - 1, s, halo, sc); pk_text(x, y + 1, s, halo, sc);
    pk_text(x, y, s, c, sc);
}

/* ── display + input ──────────────────────────────────────────────────── */
static long pk_fbfd = -1, pk_infd = -1;
#ifdef PK_HOST
static int pk__frame;
static const char *pk__keys;
static void pk_init(void) { pk__keys = getenv("PK_KEYS"); if (!pk__keys) pk__keys = ""; }
static void pk_present(void) {
    const char *dir = getenv("PK_DUMP"); char path[512]; FILE *f;
    if (!dir) return;
    snprintf(path, sizeof path, "%s/frame_%03d.ppm", dir, pk__frame++);
    if (!(f = fopen(path, "wb"))) return;
    fprintf(f, "P6\n%d %d\n255\n", PK_W, PK_H);
    for (int i = 0; i < PK_W * PK_H; i++) {
        pk_color c = pk_fb[i];
        fputc((c >> 11) << 3 | (c >> 13), f); fputc(((c >> 5) & 63) << 2 | ((c >> 9) & 3), f); fputc((c & 31) << 3 | ((c >> 2) & 7), f);
    }
    fclose(f);
}
/* next scripted key; the script running out ends the program */
static int pk_wait(int ms) {
    (void)ms;
    if (!*pk__keys) pk_exit(0);
    switch (*pk__keys++) {
    case 'u': return PK_UP; case 'd': return PK_DOWN; case 'l': return PK_LEFT; case 'r': return PK_RIGHT;
    case 'a': return PK_A; case 'b': return PK_B; default: return 0;
    }
}
#else
static unsigned short pk__panel[PK_FB_W * PK_W];
static void pk_init(void) {
    pk_fbfd = pk__sys(4005, (long)"/dev/fb0", 2, 0);                                     /* O_RDWR */
    pk_infd = pk__sys(4005, (long)"/dev/input/event0", 0x80, 0);                         /* O_RDONLY|O_NONBLOCK */
}
/* landscape (x, y) → panel (221 - y, x) */
static void pk_present(void) {
    if (pk_fbfd < 0) return;
    for (int y = 0; y < PK_H; y++) { const pk_color *s = pk_fb + y * PK_W; unsigned short *d = pk__panel + (PK_FB_W - 1 - y); for (int x = 0; x < PK_W; x++) d[x * PK_FB_W] = s[x]; }
    pk_seek(pk_fbfd, 0, 0);
    pk_write(pk_fbfd, pk__panel, sizeof pk__panel);
}
/* waits up to ms for a key press (auto-repeat counts for the arrows); 0 = none */
static int pk_wait(int ms) {
    struct { int fd; short ev, rev; } p = { (int)pk_infd, 1, 0 };
    unsigned char e[16 * 8];
    if (pk_infd < 0) { struct pk__ts t = { ms / 1000, (ms % 1000) * 1000000 }; pk__sys(4166, (long)&t, 0, 0); return 0; }
    if (pk__sys(4188, (long)&p, 1, ms) <= 0) return 0;                                     /* poll */
    long n = pk_read(pk_infd, e, sizeof e);
    for (long i = 0; i + 16 <= n; i += 16) {
        int type = e[i + 8] | e[i + 9] << 8, code = e[i + 10] | e[i + 11] << 8, val = e[i + 12];
        if (type != 1) continue;
        if (val == 1 || (val == 2 && (code == PK_UP || code == PK_DOWN))) return code;
    }
    return 0;
}
#endif

#ifdef PK_HOST
int pk_main(int argc, char **argv);
int main(int argc, char **argv) { return pk_main(argc, argv); }
#endif

#endif
