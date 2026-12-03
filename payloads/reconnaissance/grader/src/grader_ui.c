/* Grader screen: a passive per-AP security grade from beacon IEs.
 *
 *   grader-ui <grades.tsv> <out.txt> <tz_offset_s> <now|0> [view] [splash.raw]
 *
 *   grades.tsv  grade score bssid essid chan akm cipher pmf wps attacks flags device last beacons
 *
 * Buttons: UP/DOWN select, LEFT/RIGHT switch view, GREEN detail, RED back/exit.
 * Built on the shared scaffold in lib/pagerkit/pk_screen.h.
 */
#include "../../../../lib/pagerkit/pk_screen.h"

#define C_BG     PK_RGB(6, 8, 6)
#define C_GOLD   PK_RGB(255, 193, 94)      /* amber bench: a different desk from Crack Triage's cyan */
#define C_MID    PK_RGB(172, 156, 116)
#define C_DIM    PK_RGB(112, 102, 78)
#define C_FAINT  PK_RGB(50, 46, 34)
#define C_SEL    PK_RGB(30, 27, 16)
#define C_WHITE  PK_RGB(240, 240, 234)
#define C_BLACK  PK_RGB(0, 0, 0)
/* traffic light for the grades */
#define C_GREEN  PK_RGB(104, 224, 148)
#define C_TEAL   PK_RGB(96, 216, 200)
#define C_YEL    PK_RGB(230, 218, 96)
#define C_AMBER  PK_RGB(255, 181, 71)
#define C_ORANGE PK_RGB(255, 132, 60)
#define C_RED    PK_RGB(255, 96, 96)

static const pks_pal PAL = { C_BG, C_SEL, C_GOLD, C_FAINT, C_WHITE, C_MID, C_DIM, C_FAINT, C_BLACK };

enum { G_TOUGH, G_SOLID, G_FAIR, G_WEAK, G_FLIMSY, G_OPEN, G_N };
static const char *GNAME[] = { "TOUGH", "SOLID", "FAIR", "WEAK", "FLIMSY", "OPEN" };
static const pk_color GCOL[] = { C_GREEN, C_TEAL, C_YEL, C_AMBER, C_ORANGE, C_RED };
static const char *GHELP[] = {
    "WPA3-SAE, PMF required, no WPS - nothing to do",
    "transition / enterprise + PMF - needs active work",
    "WPA2-PSK, PMF required - capture is harder",
    "WPA2-PSK no PMF, or TKIP - deauth + capture easy",
    "WPS unlocked - Pixie-Dust / PIN can pop it",
    "open or WEP - no real protection",
};
static int gidx(const char *g) { for (int i = 0; i < G_N; i++) if (pk_eq(g, GNAME[i])) return i; return G_OPEN; }

/* substring test (no libc) */
static int has(const char *h, const char *n) {
    for (; *h; h++) { const char *a = h, *b = n; while (*a && *b && *a == *b) a++, b++; if (!*b) return 1; }
    return 0;
}

#define MAXN 600
typedef struct {
    char grade[8], bssid[16], essid[72], akm[12], cipher[12], pmf[6], wps[8], attacks[88], flags[24], device[52];
    int g, chan, beacons;
} Net;
static Net N[MAXN];
static int nn, cnt[G_N];
static const char *A_TSV, *A_OUT;
static char big[1 << 18];

static void load(void) {
    nn = 0; for (int i = 0; i < G_N; i++) cnt[i] = 0;
    long len = pk_slurp(A_TSV, big, sizeof big);
    if (len <= 0) return;
    char *line = big;
    for (char *q = big; *q && nn < MAXN; q++) {
        if (*q != '\n') continue;
        *q = 0;
        char *f[14];
        if (pks_fields(line, f, 14) >= 12) {
            Net *x = &N[nn];
            pk_cpy(x->grade, f[0], sizeof x->grade);
            pk_cpy(x->bssid, f[2], sizeof x->bssid);
            pk_cpy(x->essid, f[3][0] ? f[3] : "?", sizeof x->essid);
            x->chan = (int)pk_atol(f[4]);
            pk_cpy(x->akm, f[5], sizeof x->akm);
            pk_cpy(x->cipher, f[6], sizeof x->cipher);
            pk_cpy(x->pmf, f[7], sizeof x->pmf);
            pk_cpy(x->wps, f[8], sizeof x->wps);
            pk_cpy(x->attacks, f[9], sizeof x->attacks);
            pk_cpy(x->flags, f[10], sizeof x->flags);
            pk_cpy(x->device, f[11], sizeof x->device);
            x->beacons = f[13] ? (int)pk_atol(f[13]) : 0;
            x->g = gidx(x->grade); cnt[x->g]++;
            nn++;
        }
        line = q + 1;
    }
}

static pk_color pmf_col(const char *p) { return pk_eq(p, "req") ? C_GREEN : pk_eq(p, "opt") ? C_YEL : pk_eq(p, "no") ? C_RED : C_DIM; }
static pk_color wps_col(const char *w) { return pk_eq(w, "OPEN") ? C_RED : pk_eq(w, "lock") ? C_GREEN : C_DIM; }
static int hashf(Net *x) { return has(x->flags, "HASH"); }

static int view, sel;
enum { V_BOARD, V_DETAIL, V_KEY };

static void topbar(void) {
    static const char *tabs[] = { "LIST", "KEY" };
    int cur = view == V_DETAIL ? V_BOARD : (view == V_KEY ? 1 : 0);
    pks_topbar(&PAL, "GRADER", tabs, 2, cur, "APs", nn);
}

static void stats_strip(int y) {
    int x = 6;
    for (int g = 0; g < G_N; g++) {
        if (!cnt[g]) continue;
        pk_box(x, y, 10, 10, GCOL[g]); x += 14;
        x += pk_text(x, y, pks_num(cnt[g]), GCOL[g], 1) + 2;
        x += pk_text(x, y, GNAME[g], C_DIM, 1) + 12;
    }
}

#define ROWS 7
#define ROWH 17
static void board_row(int i, int y, int on) {
    Net *x = &N[i];
    pk_text(6, y, GNAME[x->g], GCOL[x->g], 1);                         /* grade: colour alone, no box */
    if (hashf(x)) pk_disc(55, y + 8, 3, C_RED);                        /* crackable-handshake marker */
    pk_text_n(62, y, x->essid, on ? C_WHITE : (x->g >= G_WEAK ? GCOL[x->g] : C_MID), 1, 24);
    pk_text_r(330, y, x->akm, C_MID, 1);
    pk_text_r(384, y, x->pmf, pmf_col(x->pmf), 1);
    pk_text_r(430, y, x->wps, wps_col(x->wps), 1);
    pk_text_r(474, y, x->chan ? pks_num(x->chan) : "-", C_DIM, 1);
}

static void draw_board(void) {
    stats_strip(26);
    if (!nn) {
        pk_text_c(240, 96, "NO APs YET", C_GOLD, 2);
        pk_text_c(240, 128, "run a scan near some access points, then open Grader", C_DIM, 1);
        return;
    }
    pk_text(28, 44, "SSID", C_DIM, 1);
    pk_text_r(330, 44, "AKM", C_DIM, 1); pk_text_r(384, 44, "PMF", C_DIM, 1);
    pk_text_r(430, 44, "WPS", C_DIM, 1); pk_text_r(474, 44, "CH", C_DIM, 1);
    pk_dots(0, 59, PK_W, 2, C_FAINT);
    if (sel >= nn) sel = nn - 1;
    if (sel < 0) sel = 0;
    pks_list(&PAL, 62, ROWS, ROWH, nn, sel, board_row);
}

static void draw_detail(void) {
    Net *x = &N[sel];
    pk_text(6, 30, GNAME[x->g], GCOL[x->g], 1);                        /* grade: colour alone, no box */
    pk_text_n(60, 24, x->essid, C_WHITE, 2, 24);
    pk_dots(0, 48, PK_W, 2, C_FAINT);

    pk_text(6, 54, "BSSID", C_DIM, 1); pk_text(80, 54, x->bssid, C_MID, 1);
    pk_text(260, 54, "CH", C_DIM, 1);  pk_text(290, 54, x->chan ? pks_num(x->chan) : "-", C_MID, 1);
    pk_text_r(474, 54, pks_num(x->beacons), C_MID, 1);
    pk_text_r(474 - pk_chars(pks_num(x->beacons)) * 8 - 4, 54, "beacons", C_DIM, 1);

    pk_text(6, 72, "CRYPTO", C_DIM, 1);
    int cx = 80; cx += pk_text(cx, 72, x->akm, C_GOLD, 1) + 8;
    cx += pk_text(cx, 72, x->cipher, C_MID, 1) + 12;
    pk_text(6, 90, "PMF", C_DIM, 1);  pk_text(80, 90, x->pmf, pmf_col(x->pmf), 1);
    pk_text(160, 90, "WPS", C_DIM, 1); pk_text(210, 90, x->wps, wps_col(x->wps), 1);

    int y = 108;
    if (x->device[0] && !pk_eq(x->device, "-")) { pk_text(6, y, "WPS INFO", C_DIM, 1); pk_text_n(80, y, x->device, C_MID, 1, 48); y += 18; }
    if (x->flags[0] && !pk_eq(x->flags, "-")) {
        pk_text(6, y, "FLAGS", C_DIM, 1); int fx = 80;
        if (hashf(x))              { fx += pk_text(fx, y, "HASH", C_RED, 1) + 16; }
        if (has(x->flags,"TRANS")) { fx += pk_text(fx, y, "TRANS", C_YEL, 1) + 16; }
        if (has(x->flags,"RSNX"))  { pk_text(fx, y, "RSNX", C_TEAL, 1); }
        y += 20;
    }

    pk_hline(6, y, 468, C_FAINT); y += 6;
    pk_text(6, y, "WHY", C_DIM, 1); pk_text_n(42, y, GHELP[x->g], GCOL[x->g], 1, 54); y += 18;
    pk_text(6, y, "DO", C_DIM, 1);  pk_text_n(42, y, pk_eq(x->attacks, "-") ? "nothing worth your time" : x->attacks, C_WHITE, 1, 54);

    pk_hline(0, 203, PK_W, C_FAINT);
    int bx = 6; bx += pks_arrows(&PAL, bx, 206, 1, "select"); pks_keyhint(&PAL, bx, 206, "B", C_RED, "list");
}

static void draw_key(void) {
    pk_text(6, 24, "Grade = how hard to break in (safest at top):", C_MID, 1);
    for (int g = 0; g < G_N; g++) {
        int yy = 40 + g * 20;
        pk_text(6, yy, GNAME[g], GCOL[g], 1);                          /* grade: colour alone, no box */
        pk_text(60, yy, GHELP[g], C_WHITE, 1);
    }
    pk_hline(6, 164, 468, C_FAINT);
    pk_disc(10, 176, 3, C_RED); pk_text(20, 170, "HASH", C_RED, 1); pk_text(70, 170, "Crack Triage already has a crackable handshake", C_DIM, 1);
    pk_text(6, 186, "TRANS", C_YEL, 1); pk_text(70, 186, "WPA2/WPA3 transition: downgradable", C_DIM, 1);
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6; x += pks_arrows(&PAL, x, 206, 0, "view"); pks_keyhint(&PAL, x, 206, "B", C_RED, "list");
}

static void draw(void) {
    pk_clear(C_BG);
    topbar();
    if (view == V_BOARD) {
        draw_board();
        pk_hline(0, 203, PK_W, C_FAINT);
        int x = 6;
        x += pks_arrows(&PAL, x, 206, 1, "select");
        if (nn) x += pks_keyhint(&PAL, x, 206, "A", C_GOLD, "detail");
        x += pks_arrows(&PAL, x, 206, 0, "view");
        pks_keyhint(&PAL, x, 206, "B", C_RED, "exit");
    }
    else if (view == V_DETAIL) draw_detail();
    else draw_key();
    pk_scanlines(225);
    pk_present();
}

int pk_main(int argc, char **argv) {
    if (argc < 5) { pk_write(2, "usage: grader-ui grades out tz now\n", 35); return 2; }
    A_TSV = argv[1]; A_OUT = argv[2];
    (void)pk_atol(argv[3]);
    if (argc > 5) view = (int)pk_atol(argv[5]);
    pk_init();
    if (argc > 6 && argv[6][0]) pks_splash(argv[6]);
    load();
    int dirty = 1; long last_draw = 0;
    for (;;) {
        long ms = pk_ms();
        if (dirty || ms - last_draw > 1500) { draw(); last_draw = ms; dirty = 0; }
        int k = pk_wait(600);
        if (!k) continue;
        dirty = 1;
        if (view == V_BOARD) {
            if (k == PK_UP && sel > 0) sel--;
            else if (k == PK_DOWN && sel < nn - 1) sel++;
            else if (k == PK_A && nn) view = V_DETAIL;
            else if (k == PK_RIGHT || k == PK_LEFT) view = V_KEY;
            else if (k == PK_B) return 0;
        } else if (view == V_DETAIL) {
            if (k == PK_UP && sel > 0) sel--;
            else if (k == PK_DOWN && sel < nn - 1) sel++;
            else if (k == PK_B || k == PK_A) view = V_BOARD;
        } else {
            if (k == PK_B || k == PK_LEFT || k == PK_RIGHT) view = V_BOARD;
        }
        (void)A_OUT;
    }
}
