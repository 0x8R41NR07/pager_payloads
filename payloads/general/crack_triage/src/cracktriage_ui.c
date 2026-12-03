/* Crack Triage screen: which captured handshakes are worth GPU time.
 *
 *   cracktriage-ui <triage.tsv> <out.txt> <tz_offset_s> <now|0> [view] [splash.raw]
 *
 *   triage.tsv  grade score bssid essid kind hashes clients family class note last flags
 *   out.txt     unused for now (read-only viewer); reserved for future actions
 *
 * Buttons: UP/DOWN select, LEFT/RIGHT switch view, GREEN open detail, RED back/exit.
 */
#include "../../../../lib/pagerkit/pk_screen.h"

#define C_BG     PK_RGB(3, 6, 10)
#define C_GREEN  PK_RGB(90, 230, 255)     /* cyan phosphor: a different bench from Lure Lab */
#define C_MID    PK_RGB(56, 150, 180)
#define C_DIM    PK_RGB(32, 92, 112)
#define C_FAINT  PK_RGB(16, 48, 60)
#define C_SEL    PK_RGB(12, 44, 58)
#define C_AMBER  PK_RGB(255, 181, 71)
#define C_RED    PK_RGB(255, 96, 96)
#define C_LIME   PK_RGB(120, 255, 150)
#define C_VIOLET PK_RGB(190, 150, 255)
#define C_BLACK  PK_RGB(0, 0, 0)
#define C_WHITE  PK_RGB(235, 250, 255)
#define C_GREY   PK_RGB(120, 140, 150)

/* palette for the shared screen scaffold (pk_screen.h): the cyan bench */
static const pks_pal PAL = { C_BG, C_SEL, C_GREEN, C_FAINT, C_WHITE, C_MID, C_DIM, C_FAINT, C_BLACK };

enum { G_QUICK, G_DERIV, G_TRY, G_MAYBE, G_LONG, G_NONE, G_N };
static const char *GNAME[] = { "QUICK", "DERIV", "TRY", "MAYBE", "LONG", "NONE" };
static const pk_color GCOL[] = { C_LIME, C_GREEN, C_AMBER, PK_RGB(210,200,90), C_VIOLET, C_GREY };
static const char *GHELP[] = {
    "short default keyspace: GPU brute force in minutes",
    "default key derives from the BSSID: use KEYSMITH",
    "good hash, key unknown: run a wordlist on it",
    "client challenge only: key may be a wrong guess",
    "long random factory key: wordlists only, low odds",
    "no crackable hash (WPA3/SAE or incomplete)",
};
static int gidx(const char *g) { for (int i = 0; i < G_N; i++) if (pk_eq(g, GNAME[i])) return i; return G_NONE; }

static const char *KHELP(const char *k) {
    if (pk_eq(k, "AUTH"))  return "4-way handshake: the client proved the key";
    if (pk_eq(k, "PMKID")) return "PMKID from the AP: matches the real key";
    if (pk_eq(k, "CHAL"))  return "only the client's M2 answer (challenge)";
    return "no crackable hash";
}

#define MAXN 600
typedef struct {
    char grade[8], bssid[16], essid[72], kind[8], family[40], cls[10], note[80], flags[24];
    int g, hashes, clients;
    long last;
} Net;
static Net N[MAXN];
static int nn;
static int cnt[G_N];

static const char *A_TRI, *A_OUT;
static long TZ, NOW_FIX;
static long now(void) { return NOW_FIX ? NOW_FIX : pk_now(); }
static char big[1 << 18];

static int fields(char *line, char **f, int max) { return pks_fields(line, f, max); }

static void load(void) {
    nn = 0; for (int i = 0; i < G_N; i++) cnt[i] = 0;
    long len = pk_slurp(A_TRI, big, sizeof big);
    if (len <= 0) return;
    char *line = big;
    for (char *q = big; *q && nn < MAXN; q++) {
        if (*q != '\n') continue;
        *q = 0;
        char *f[12];
        if (fields(line, f, 12) >= 11) {
            Net *x = &N[nn];
            pk_cpy(x->grade, f[0], sizeof x->grade);
            pk_cpy(x->bssid, f[2], sizeof x->bssid);
            pk_cpy(x->essid, f[3][0] ? f[3] : "?", sizeof x->essid);
            pk_cpy(x->kind, f[4], sizeof x->kind);
            x->hashes = (int)pk_atol(f[5]); x->clients = (int)pk_atol(f[6]);
            pk_cpy(x->family, f[7], sizeof x->family);
            pk_cpy(x->cls, f[8], sizeof x->cls);
            pk_cpy(x->note, f[9], sizeof x->note);
            x->last = pk_atol(f[10]);
            pk_cpy(x->flags, f[11] ? f[11] : "", sizeof x->flags);
            x->g = gidx(x->grade); cnt[x->g]++;
            nn++;
        }
        line = q + 1;
    }
}

/* ── helpers: thin adapters over the shared scaffold (pk_screen.h) ──────── */
static const char *num(long v) { return pks_num(v); }
static const char *ago(long t) { return pks_ago(now(), t); }
static int key(int x, int y, const char *letter, pk_color c, const char *label) { return pks_keyhint(&PAL, x, y, letter, c, label); }
static int arrows(int x, int y, int vertical, const char *label) { return pks_arrows(&PAL, x, y, vertical, label); }
static void gradepill(int x, int y, int g) { pk_text(x, y, GNAME[g], GCOL[g], 1); }   /* grade: colour alone, no box */

static int view, sel;
enum { V_BOARD, V_DETAIL, V_KEY };

static void topbar(void) {
    static const char *tabs[] = { "LIST", "KEY" };
    int cur = view == V_DETAIL ? V_BOARD : (view == V_KEY ? 1 : 0);
    pks_topbar(&PAL, "CRACK TRIAGE", tabs, 2, cur, "nets", nn);
}

static void stats_strip(int y) {
    int x = 6;
    const int order[] = { G_QUICK, G_DERIV, G_TRY, G_MAYBE, G_LONG, G_NONE };
    for (int i = 0; i < G_N; i++) {
        int g = order[i]; if (!cnt[g]) continue;
        pk_box(x, y, 10, 10, GCOL[g]);
        x += 14;
        x += pk_text(x, y, num(cnt[g]), GCOL[g], 1) + 2;
        x += pk_text(x, y, GNAME[g], C_DIM, 1) + 12;
    }
    int crack = nn - cnt[G_NONE];
    pk_text_r(474, y, "worth GPU:", C_DIM, 1);
    char b[8]; pk_itoa(crack, b);
    pk_text_r(474 - 86, y, b, crack ? C_AMBER : C_DIM, 1);
}

#define ROWS 7
#define ROWH 17
static void board_row(int i, int y, int on) {
    Net *x = &N[i];
    gradepill(6, y, x->g);
    pk_text_n(58, y, x->essid, on ? C_WHITE : (x->g == G_NONE ? C_GREY : C_GREEN), 1, 33);
    pk_color kc = pk_eq(x->kind, "PMKID") ? C_LIME : pk_eq(x->kind, "AUTH") ? C_GREEN : pk_eq(x->kind, "CHAL") ? C_AMBER : C_GREY;
    pk_text_r(330, y, x->kind, kc, 1);
    pk_text_r(388, y, num(x->hashes), C_MID, 1);
    pk_text_r(430, y, num(x->clients), x->clients ? C_MID : C_DIM, 1);
    pk_text_r(474, y, ago(x->last), C_DIM, 1);
}
static void draw_board(void) {
    stats_strip(26);
    if (!nn) {
        pk_text_c(240, 96, "NO CAPTURES YET", C_GREEN, 2);
        pk_text_c(240, 128, "run a handshake capture, then open Crack Triage", C_DIM, 1);
        return;
    }
    pk_text(28, 44, "SSID", C_DIM, 1);
    pk_text_r(330, 44, "KIND", C_DIM, 1); pk_text_r(388, 44, "HS", C_DIM, 1);
    pk_text_r(430, 44, "CL", C_DIM, 1); pk_text_r(474, 44, "SEEN", C_DIM, 1);
    pk_dots(0, 59, PK_W, 2, C_FAINT);
    if (sel >= nn) sel = nn - 1;
    if (sel < 0) sel = 0;
    pks_list(&PAL, 62, ROWS, ROWH, nn, sel, board_row);
}

static void draw_detail(void) {
    Net *x = &N[sel];
    gradepill(6, 30, x->g);
    pk_text_n(58, 24, x->essid, C_WHITE, 2, 24);
    pk_dots(0, 48, PK_W, 2, C_FAINT);

    pk_text(6, 54, "BSSID", C_DIM, 1); pk_text(80, 54, x->bssid, C_MID, 1);
    pk_text(6, 72, "KIND", C_DIM, 1);
    pk_color kc = pk_eq(x->kind, "PMKID") ? C_LIME : pk_eq(x->kind, "AUTH") ? C_GREEN : pk_eq(x->kind, "CHAL") ? C_AMBER : C_GREY;
    pk_text(80, 72, x->kind, kc, 1);
    pk_text(130, 72, KHELP(x->kind), C_DIM, 1);

    pk_text(6, 90, "SEEN", C_DIM, 1);
    pk_text(80, 90, num(x->hashes), C_MID, 1); pk_text(80 + pk_chars(num(x->hashes)) * 8 + 4, 90, x->hashes == 1 ? "hash," : "hashes,", C_DIM, 1);
    int xx = 80 + pk_chars(num(x->hashes)) * 8 + 4 + pk_chars(x->hashes == 1 ? "hash," : "hashes,") * 8 + 8;
    xx += pk_text(xx, 90, num(x->clients), C_MID, 1) + 4;
    pk_text(xx, 90, x->clients == 1 ? "client" : "clients", C_DIM, 1);
    pk_text_r(474, 90, ago(x->last), C_MID, 1); pk_text_r(474 - pk_chars(ago(x->last)) * 8 - 4, 90, "last", C_DIM, 1);

    if (x->flags[0]) {
        int fx = 6;
        char fl[24]; pk_cpy(fl, x->flags, sizeof fl);
        /* draw apless / nc as small tags */
        if (fl[0]) {
            pk_text(6, 108, "FLAGS", C_DIM, 1);
            fx = 80;
            char *p = fl, *s = fl;
            for (; ; p++) {
                if (*p == ' ' || *p == 0) {
                    char save = *p; *p = 0;
                    if (*s) {
                        pk_color fc2 = pk_eq(s, "apless") ? C_LIME : C_AMBER;
                        fx += pk_text(fx, 108, s, fc2, 1) + 12;
                    }
                    if (!save) break;
                    s = p + 1;
                }
            }
        }
    }

    int y = x->flags[0] ? 128 : 112;
    if (x->family[0]) {
        pk_text(6, y, "FAMILY", C_DIM, 1); pk_text(80, y, x->family, C_GREEN, 1);
        if (x->note[0]) pk_text_n(6, y + 16, x->note, C_MID, 1, 58);
        y += 34;
    }

    pk_hline(6, y, 468, C_FAINT); y += 6;
    pk_text(6, y, "DO", C_DIM, 1);
    pk_text_n(42, y, GHELP[x->g], GCOL[x->g], 1, 54);
    if (x->g == G_DERIV) pk_text(42, y + 16, "KEYSMITH: SSID + BSSID -> key, then verify by joining", C_DIM, 1);
    else if (x->g != G_NONE) pk_text(42, y + 16, "hashcat -m 22000 best.22000 <wordlist>", C_DIM, 1);

    pk_hline(0, 203, PK_W, C_FAINT);
    int bx = 6; bx += arrows(bx, 206, 1, "select"); key(bx, 206, "B", C_RED, "list");
}

static void draw_key(void) {
    pk_text(6, 26, "Grade = what to try first (best at the top):", C_MID, 1);
    for (int g = 0; g < G_N; g++) {
        int y = 44 + g * 20;
        gradepill(6, y, g);
        pk_text(58, y, GHELP[g], C_WHITE, 1);
    }
    pk_hline(6, 168, 468, C_FAINT);
    pk_text(6, 174, "HS", C_MID, 1); pk_text(42, 174, "hashes", C_DIM, 1);
    pk_text(96, 174, "CL", C_MID, 1); pk_text(132, 174, "clients that were captured", C_DIM, 1);
    pk_text(6, 188, "apless", C_LIME, 1); pk_text(70, 188, "client used its stored key: a CHAL here is solid", C_DIM, 1);
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6; x += arrows(x, 206, 0, "view"); key(x, 206, "B", C_RED, "list");
}

static void draw(void) {
    pk_clear(C_BG);
    topbar();
    if (view == V_BOARD) {
        draw_board();
        pk_hline(0, 203, PK_W, C_FAINT);
        int x = 6;
        x += arrows(x, 206, 1, "select");
        if (nn) x += key(x, 206, "A", C_GREEN, "detail");
        x += arrows(x, 206, 0, "view");
        key(x, 206, "B", C_RED, "exit");
    }
    else if (view == V_DETAIL) draw_detail();
    else draw_key();
    pk_scanlines(225);
    pk_present();
}

int pk_main(int argc, char **argv) {
    if (argc < 5) { pk_write(2, "usage: cracktriage-ui triage out tz now\n", 40); return 2; }
    A_TRI = argv[1]; A_OUT = argv[2];
    TZ = pk_atol(argv[3]); NOW_FIX = pk_atol(argv[4]);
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
        } else { /* V_KEY */
            if (k == PK_B || k == PK_LEFT || k == PK_RIGHT) view = V_BOARD;
        }
        (void)A_OUT;
    }
}
