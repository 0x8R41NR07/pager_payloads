/* PEEPING TOM HUNTER screen: nearby wireless cameras, and a live locate meter.
 *
 *   peepingtomhunter-ui <cameras_found.tsv> <locate.val> <tz_s> <now|0> [view] [splash.raw]
 *
 *   cameras_found.tsv  kind<TAB>mac<TAB>vendor<TAB>conf<TAB>signals<TAB>band<TAB>
 *                      chan<TAB>signal<TAB>name<TAB>evidence   (the engine's output)
 *   locate.val         rssi<TAB>peak<TAB>mac   (the locate sampler; re-read live;
 *                      rssi empty = searching, absent file = no sampler running)
 *
 * Buttons: UP/DOWN pick a camera, A locate the selected one, LEFT/RIGHT switch
 * view, B back/exit. Built on the shared scaffold in lib/pagerkit/pk_screen.h.
 */
#include "lib/pagerkit/pk_screen.h"

/* its own bench: a crimson hunter's desk, distinct from Client Profile's jade,
 * AP Dossier's iris, Grader's amber and Crack Triage's cyan. */
#define C_BG     PK_RGB(14, 9, 12)
#define C_RED    PK_RGB(255, 90, 122)      /* accent / STRONG   */
#define C_AMBER  PK_RGB(255, 181, 71)      /* MAYBE             */
#define C_SLATE  PK_RGB(120, 140, 160)     /* WEAK              */
#define C_MID    PK_RGB(176, 150, 162)
#define C_DIM    PK_RGB(112, 94, 104)
#define C_FAINT  PK_RGB(46, 30, 40)
#define C_SEL    PK_RGB(32, 16, 24)
#define C_WHITE  PK_RGB(240, 234, 238)
#define C_CYAN   PK_RGB(79, 214, 230)      /* cold end of the meter */
#define C_BLACK  PK_RGB(0, 0, 0)

static const pks_pal PAL = { C_BG, C_SEL, C_RED, C_FAINT, C_WHITE, C_MID, C_DIM, C_FAINT, C_BLACK };

/* ---- cameras_found.tsv ---- */
#define MAXC 64
typedef struct {
    char kind[6], mac[20], vendor[26], conf[8], band[6], chan[6], name[28];
    int sig, hassig;
} Cam;
static Cam C[MAXC];
static int nc;
static char cbuf[1 << 14];

static void load_found(const char *path) {
    nc = 0;
    long len = pk_slurp(path, cbuf, sizeof cbuf);
    if (len <= 0) return;
    char *line = cbuf;
    for (char *q = cbuf; *q && nc < MAXC; q++) {
        if (*q != '\n') continue;
        *q = 0;
        if (line[0]) {
            char *f[10];
            int nf = pks_fields(line, f, 10);
            Cam *c = &C[nc];
            pk_cpy(c->kind,   nf > 0 ? f[0] : "", sizeof c->kind);
            pk_cpy(c->mac,    nf > 1 ? f[1] : "", sizeof c->mac);
            pk_cpy(c->vendor, nf > 2 ? f[2] : "", sizeof c->vendor);
            pk_cpy(c->conf,   nf > 3 ? f[3] : "", sizeof c->conf);
            pk_cpy(c->band,   nf > 5 ? f[5] : "", sizeof c->band);
            pk_cpy(c->chan,   nf > 6 ? f[6] : "", sizeof c->chan);
            const char *s = nf > 7 ? f[7] : "?";
            c->hassig = !(s[0] == '?' || s[0] == 0);
            c->sig = c->hassig ? (int)pk_atol(s) : 0;
            pk_cpy(c->name,   nf > 8 ? f[8] : "", sizeof c->name);
            nc++;
        }
        line = q + 1;
    }
}

/* ---- locate.val (live): rssi, peak, mac ---- */
static char lbuf[128];
static int loc_have, loc_rssi, loc_peak;
static char loc_mac[20];
static void load_locate(const char *path) {
    loc_have = 0; loc_mac[0] = 0;
    long len = pk_slurp(path, lbuf, sizeof lbuf);
    if (len <= 0) return;
    char *nl = lbuf;
    while (*nl && *nl != '\n') nl++;
    *nl = 0;
    char *f[3]; int nf = pks_fields(lbuf, f, 3);
    if (nf > 2) pk_cpy(loc_mac, f[2], sizeof loc_mac);
    if (nf > 0 && f[0][0]) { loc_rssi = (int)pk_atol(f[0]); loc_have = 1; }
    if (nf > 1 && f[1][0]) loc_peak = (int)pk_atol(f[1]);
}

static pk_color conf_col(const char *c) {
    if (pk_eq(c, "STRONG")) return C_RED;
    if (pk_eq(c, "MAYBE"))  return C_AMBER;
    return C_SLATE;
}
/* signal -> colour, cold cyan (far) to hot red (near) */
static pk_color sig_col(int r) {
    int t = r + 90; if (t < 0) t = 0; if (t > 60) t = 60;
    int rr = 79  + (176 * t / 60);
    int gg = 214 - (184 * t / 60);
    int bb = 230 - (190 * t / 60);
    return PK_RGB(rr, gg, bb);
}
static int sig_pct(int r) { int t = r + 90; if (t < 0) t = 0; if (t > 60) t = 60; return t * 100 / 60; }

static int view, sel, last_shown = 1;      /* last_shown: sentinel so first read sets trend */
enum { V_FOUND, V_LOCATE, V_KEY };
static const char *LOCPATH;

static long nstrong(void) { long n = 0; for (int i = 0; i < nc; i++) if (pk_eq(C[i].conf, "STRONG")) n++; return n; }

static void topbar(void) {
    static const char *tabs[] = { "FOUND", "LOCATE", "KEY" };
    pks_topbar(&PAL, "PEEPING TOM HUNTER", tabs, 3, view, "cams", nc);
}

/* ---- FOUND list ---- */
#define FROWS 6
#define FROWH 26
static void found_row(int i, int y, int on) {
    Cam *c = &C[i];
    pk_color pc = conf_col(c->conf);
    const char *who = c->vendor[0] ? c->vendor : (c->name[0] ? c->name : "unknown");
    /* line 1: kind tag + vendor, confidence pill on the right */
    pk_text(8, y + 1, pk_eq(c->kind, "bt") ? "BT" : "WiFi", on ? C_WHITE : C_DIM, 1);
    pk_text_n(44, y + 1, who, on ? C_WHITE : C_MID, 1, 26);
    int pw = pk_chars(c->conf) * 8 + 10;
    pk_rect(474 - pw, y + 1, pw, 11, pc);
    pk_text_c(474 - pw / 2, y + 2, c->conf, C_BLACK, 1);
    /* line 2: mac, band/ch, signal bar */
    pk_text_n(8, y + 14, c->mac, on ? C_MID : C_DIM, 1, 17);
    int x = 150;
    if (c->band[0]) { x += pk_text(x, y + 14, c->band, C_DIM, 1); if (!pk_eq(c->band, "BT")) x += pk_text(x, y + 14, "G", C_DIM, 1); x += 6; }
    if (c->chan[0] && !pk_eq(c->chan, "-") && !pk_eq(c->chan, "?")) { x += pk_text(x, y + 14, "ch", C_DIM, 1); x += pk_text(x + 2, y + 14, c->chan, C_DIM, 1); }
    if (c->hassig) {
        pk_rect(360, y + 15, 80, 6, C_SEL);
        pk_rect(360, y + 15, 80 * sig_pct(c->sig) / 100, 6, sig_col(c->sig));
        pk_text_r(474, y + 14, pks_num(c->sig), C_MID, 1);
    }
}
static void draw_found(void) {
    if (nc <= 0) {
        pk_text_c(240, 78, "NO CAMERAS DETECTED", C_RED, 2);
        pk_text_c(240, 108, "let Recon scan a while, then sweep again", C_DIM, 1);
        pk_text_c(240, 126, "passive \x2d nothing is transmitted", C_FAINT, 1);
        return;
    }
    int sx = 6;
    sx += pk_text(sx, 24, pks_num(nc), C_RED, 1) + 4;
    sx += pk_text(sx, 24, nc == 1 ? "candidate" : "candidates", C_MID, 1) + 8;
    pk_text(sx, 24, "\x2d", C_FAINT, 1);
    pk_text(sx + 12, 24, pks_num(nstrong()), C_RED, 1);
    pk_text(sx + 12 + 10, 24, "strong", C_DIM, 1);
    pk_dots(0, 40, PK_W, 2, C_FAINT);
    if (sel >= nc) sel = nc - 1; if (sel < 0) sel = 0;
    pks_list(&PAL, 44, FROWS, FROWH, nc, sel, found_row);
}

/* ---- LOCATE meter ---- */
static void draw_locate(void) {
    if (nc <= 0) { pk_text_c(240, 100, "nothing to locate", C_DIM, 1); return; }
    if (sel >= nc) sel = nc - 1; if (sel < 0) sel = 0;
    Cam *c = &C[sel];
    const char *who = c->vendor[0] ? c->vendor : (c->name[0] ? c->name : "camera");

    pk_text_n(6, 24, who, C_WHITE, 2, 22);
    pk_text_r(474, 30, c->mac, C_DIM, 1);
    pk_dots(0, 46, PK_W, 2, C_FAINT);

    /* is the sampler live on THIS camera? compare its mac (colonless) */
    char cm[20]; int j = 0; for (int i = 0; c->mac[i] && j < 19; i++) if (c->mac[i] != ':') cm[j++] = c->mac[i]; cm[j] = 0;
    char lm[20]; j = 0; for (int i = 0; loc_mac[i] && j < 19; i++) if (loc_mac[i] != ':') lm[j++] = loc_mac[i]; lm[j] = 0;
    int live = (loc_have && pk_eq(cm, lm));

    int r, pk_v, searching = 0;
    if (live) { r = loc_rssi; pk_v = loc_peak; }
    else if (pk_eq(lm, cm) && !loc_have) { r = 0; searching = 1; pk_v = loc_peak; }
    else if (c->hassig) { r = c->sig; pk_v = c->sig; }     /* fall back to the sweep reading */
    else { r = 0; searching = 1; pk_v = 0; }

    if (searching) {
        pk_text_c(240, 96, "SEARCHING\x85", C_AMBER, 2);
        pk_text_c(240, 126, "move around \x2d hold still a moment at each spot", C_DIM, 1);
    } else {
        /* big dBm */
        char num[8]; pk_itoa(r, num);
        int w = pk_chars(num) * 8 * 5;
        pk_text_glow(240 - w / 2, 60, num, sig_col(r), C_FAINT, 5);
        pk_text(240 + w / 2 + 4, 92, "dBm", C_DIM, 1);

        /* meter bar + peak marker */
        int bx = 40, bw = 400, by = 120;
        pk_rect(bx, by, bw, 18, C_SEL);
        pk_rect(bx, by, bw * sig_pct(r) / 100, 18, sig_col(r));
        int px = bx + bw * sig_pct(pk_v) / 100; if (px > bx + bw - 2) px = bx + bw - 2;
        pk_rect(px, by - 3, 2, 24, C_WHITE);
        pk_text(bx, by + 22, "far", C_FAINT, 1);
        pk_text_r(bx + bw, by + 22, "near", C_FAINT, 1);
        pk_text_c(240, by + 22, live ? "live" : "last sweep", live ? C_RED : C_DIM, 1);

        /* warmer / colder */
        if (live && last_shown <= 0) {
            int d = r - last_shown;
            if (d >= 2)      pk_text_c(240, 158, "\x1e WARMER \x2d closer", C_RED, 1);
            else if (d <= -2) pk_text_c(240, 158, "\x1f colder \x2d moving away", C_CYAN, 1);
            else              pk_text_c(240, 158, "holding", C_DIM, 1);
        }
        if (live) last_shown = r;
    }

    pk_hline(6, 182, 468, C_FAINT);
    pk_text(6, 186, "Turn slowly: a dip = the camera is behind you.", C_DIM, 1);
    if (!live && !searching) pk_text_r(474, 186, "press A to locate", C_AMBER, 1);
}

static void draw_key(void) {
    pk_text(6, 24, "Nearby wireless cameras, found passively (Wi-Fi + BT).", C_MID, 1);

    pk_text(6, 46, "CONF", C_DIM, 1);
    int x = 66;
    x += pk_text(x, 46, "STRONG", C_RED, 1) + 8;
    x += pk_text(x, 46, "MAYBE", C_AMBER, 1) + 8;
    pk_text(x, 46, "WEAK", C_SLATE, 1);
    pk_text(66, 62, "brand hit / generic word / chipset-only guess", C_DIM, 1);

    pk_text(6, 84, "METER", C_DIM, 1);
    pk_rect(66, 85, 120, 8, C_SEL);
    for (int i = 0; i < 120; i++) pk_rect(66 + i, 85, 1, 8, sig_col(-90 + i * 60 / 120));
    pk_text(192, 84, "far \x7f near (relative, not distance)", C_DIM, 1);

    pk_text(6, 104, "LOCATE", C_DIM, 1);
    pk_text(66, 104, "pick a camera, press A, walk until it reads WARMER", C_WHITE, 1);
    pk_text(66, 120, "the live meter needs the locate sampler running", C_DIM, 1);

    pk_hline(6, 142, 468, C_FAINT);
    pk_text(6, 148, "A camera recording to SD with radios off can't be seen.", C_MID, 1);
    pk_text(6, 166, "Phone: http://172.16.52.1:8053/  (bigger meter + map)", C_DIM, 1);
    pk_text(6, 184, "Passive / receive-only. Authorized use only.", C_FAINT, 1);
}

static void draw(void) {
    load_locate(LOCPATH);                   /* live each frame */
    pk_clear(C_BG);
    topbar();
    if (view == V_FOUND) draw_found();
    else if (view == V_LOCATE) draw_locate();
    else draw_key();

    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    if (view == V_FOUND && nc) {
        x += pks_arrows(&PAL, x, 206, 1, "pick");
        x += pks_keyhint(&PAL, x, 206, "A", C_RED, "locate");
    }
    x += pks_arrows(&PAL, x, 206, 0, "view");
    pks_keyhint(&PAL, x, 206, "B", C_AMBER, "exit");

    pk_scanlines(225);
    pk_present();
}

int pk_main(int argc, char **argv) {
    if (argc < 3) { pk_write(2, "usage: peepingtomhunter-ui found locate tz now\n", 47); return 2; }
    load_found(argv[1]);
    LOCPATH = argv[2];
    if (argc > 5) view = (int)pk_atol(argv[5]);
    if (argc > 7) sel = (int)pk_atol(argv[7]);      /* start on a chosen camera */
    pk_init();
    if (argc > 6 && argv[6][0]) pks_splash(argv[6]);
    if (view == 9) return 0;                 /* splash-only: show the splash and return */
    int dirty = 1; long last = 0;
    for (;;) {
        long ms = pk_ms();
        if (dirty || ms - last > 700) { draw(); last = ms; dirty = 0; }   /* refresh ~1.4Hz for the live meter */
        int k = pk_wait(500);
        if (!k) continue;
        dirty = 1;
        if (view == V_FOUND && nc) {
            if (k == PK_UP && sel > 0) sel--;
            else if (k == PK_DOWN && sel < nc - 1) sel++;
            else if (k == PK_A) { view = V_LOCATE; last_shown = 1; }
        }
        if (k == PK_LEFT)  view = (view + V_KEY) % 3;
        else if (k == PK_RIGHT) view = (view + 1) % 3;
        else if (k == PK_B) {
            if (view == V_LOCATE) { view = V_FOUND; }
            else return 0;
        }
    }
}
