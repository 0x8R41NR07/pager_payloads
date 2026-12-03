/* pagerkit screen kit: the shared scaffold for "grade list" payloads.
 *
 * Crack Triage, Grader and AP Dossier are the same shape: parse data, grade
 * each network into a labelled class, and show a ranked LIST with a per-item
 * DETAIL page and a KEY legend. This header holds the parts that are identical
 * across all three so each payload's <name>_ui.c only draws its own rows,
 * detail and legend.
 *
 * It builds on pk.h (same directory) and inherits both backends: the Pager
 * (freestanding) and the host (-DPK_HOST, frames to PPM) for tests.
 *
 *   #include "../../../../lib/pagerkit/pk_screen.h"   // pulls in pk.h too
 *
 * A payload fills a pks_pal with its phosphor palette and calls:
 *   pks_topbar(&PAL, title, tabs, ntabs, cur, count_label, count);
 *   pks_list (&PAL, y0, rows, rowh, total, sel, draw_one_row);
 * plus the small widgets (pks_pill / pks_keyhint / pks_arrows) and pks_splash.
 */
#ifndef PAGERKIT_PK_SCREEN_H
#define PAGERKIT_PK_SCREEN_H

#include "pk.h"

/* One palette drives the shared chrome. A payload keeps its own extra colours
 * (grade pills, per-column accents) for the parts it draws itself. */
typedef struct {
    pk_color bg;        /* screen background            */
    pk_color bar;       /* top bar / selected-row fill  */
    pk_color accent;    /* title glow, tab underline, selection bar, scrollbar */
    pk_color halo;      /* soft glow behind the title   */
    pk_color white;     /* active text                  */
    pk_color mid;       /* numbers / secondary text     */
    pk_color dim;       /* labels                       */
    pk_color faint;     /* rules, dots, scrollbar track */
    pk_color black;     /* text on a bright pill        */
} pks_pal;

/* split a line on tabs in place; returns field count (<= max) */
static int pks_fields(char *line, char **f, int max) {
    int n = 0; f[n++] = line;
    for (char *p = line; *p && n < max; p++) if (*p == '\t') { *p = 0; f[n++] = p + 1; }
    return n;
}

/* long -> text in a rotating static buffer (fine for one draw pass) */
static const char *pks_num(long v) { static char b[24]; return pk_itoa(v, b); }

/* relative age: "-", "7m", "3h", "2d". now is the reference epoch. */
static const char *pks_ago(long now, long t) {
    static char b[16]; char x[12];
    if (!t) return "-";
    long d = now - t; if (d < 0) d = 0;
    if (d < 3600) { pk_cpy(b, pk_itoa(d / 60, x), 16); pk_cat(b, "m", 16); }
    else if (d < 86400) { pk_cpy(b, pk_itoa(d / 3600, x), 16); pk_cat(b, "h", 16); }
    else { pk_cpy(b, pk_itoa(d / 86400, x), 16); pk_cat(b, "d", 16); }
    return b;
}

/* a button hint: coloured disc with a letter, then a label. Returns width. */
static int pks_keyhint(const pks_pal *p, int x, int y, const char *letter, pk_color c, const char *label) {
    pk_disc(x + 7, y + 7, 7, c); pk_text_c(x + 7, y, letter, p->black, 1);
    pk_text(x + 20, y, label, p->dim, 1);
    return 20 + pk_chars(label) * 8 + 14;
}

/* up/down (vertical) or left/right (horizontal) arrows + label. Returns width. */
static int pks_arrows(const pks_pal *p, int x, int y, int vertical, const char *label) {
    if (vertical) { pk_tri(x, y + 2, 4, PK_UP, p->mid); pk_tri(x, y + 9, 4, PK_DOWN, p->mid); }
    else { pk_tri(x, y + 4, 4, PK_LEFT, p->mid); pk_tri(x + 6, y + 4, 4, PK_RIGHT, p->mid); }
    return 14 + pk_text(x + 14, y, label, p->dim, 1) + 14;
}

/* a filled rounded-ish grade pill: box + centred label, both in colour c */
static void pks_pill(int x, int y, int w, int h, const char *txt, pk_color c) {
    pk_box(x, y, w, h, c);
    pk_text_c(x + w / 2, y, txt, c, 1);
}

/* the top bar: glowing title, a row of tabs (cur highlighted + underlined),
 * and a right-aligned count with its label. */
static void pks_topbar(const pks_pal *p, const char *title, const char **tabs, int ntabs,
                       int cur, const char *count_label, long count) {
    pk_rect(0, 0, PK_W, 20, p->bar);
    pk_text_glow(6, 2, title, p->accent, p->halo, 1);
    int x = 150;
    for (int i = 0; i < ntabs; i++) {
        pk_text(x, 2, tabs[i], i == cur ? p->white : p->dim, 1);
        if (i == cur) pk_hline(x, 17, pk_chars(tabs[i]) * 8, p->accent);
        x += pk_chars(tabs[i]) * 8 + 18;
    }
    const char *cn = pks_num(count);
    pk_text_r(474, 2, cn, p->mid, 1);
    pk_text_r(474 - pk_chars(cn) * 8 - 2, 2, count_label, p->dim, 1);
}

/* the scrolling list frame: selection fill + accent bar, a row callback per
 * visible line, and a scrollbar when the list is longer than the window.
 * row(i, y, selected) draws one row's content at top y. Returns first index. */
static int pks_list(const pks_pal *p, int y0, int rows, int rowh, int total, int sel,
                    void (*row)(int i, int y, int on)) {
    if (total <= 0) return 0;
    int first = sel < rows ? 0 : sel - rows + 1;
    for (int r = 0; r < rows && first + r < total; r++) {
        int i = first + r, y = y0 + r * rowh, on = (i == sel);
        if (on) { pk_rect(0, y - 1, PK_W, rowh, p->bar); pk_rect(0, y - 1, 3, rowh, p->accent); }
        row(i, y, on);
    }
    if (total > rows) {
        int bh = PK_H - y0 - 20, th = bh * rows / total, ty = y0 + bh * first / total;
        pk_rect(477, y0, 2, bh, p->faint);
        pk_rect(477, ty, 2, th < 6 ? 6 : th, p->mid);
    }
    return first;
}

/* fade a full-screen RGB565 splash in, then hold ~2.5s; any key skips. */
static void pks_splash(const char *path) {
    static pk_color img[PK_W * PK_H];
    if (pk_read_at(path, 0, (char *)img, sizeof img) != (long)sizeof img) return;
    for (int f = 32; f <= 256; f += 32) {
        for (int i = 0; i < PK_W * PK_H; i++) pk_fb[i] = pk_shade(img[i], f > 256 ? 256 : f);
        pk_present();
        if (pk_wait(40)) return;
    }
    for (int i = 0; i < PK_W * PK_H; i++) pk_fb[i] = img[i];
    pk_present();
    long until = pk_ms() + 2500;
    while (pk_ms() < until) if (pk_wait(100)) return;
}

#endif
