/* Client Profile screen: one client, profiled from what it advertises.
 *
 *   clientprofile-ui <profile.kv> <evidence.tsv> <tz_s> <now|0> [view] [splash.raw]
 *
 *   profile.kv    key<TAB>value lines (see clientprofile.sh)
 *   evidence.tsv  ie_id<TAB>name<TAB>len<TAB>value   (the parsed IEs; may be empty)
 *
 * Buttons: UP/DOWN scroll the evidence list, LEFT/RIGHT switch view, B back/exit.
 * Built on the shared scaffold in lib/pagerkit/pk_screen.h.
 */
#include "lib/pagerkit/pk_screen.h"

/* its own bench: a jade profiling desk, distinct from AP Dossier's iris,
 * Grader's amber and Crack Triage's cyan. Confidence uses its own scale. */
#define C_BG     PK_RGB(6, 11, 8)
#define C_JADE   PK_RGB(116, 231, 150)
#define C_MID    PK_RGB(150, 180, 160)
#define C_DIM    PK_RGB(92, 120, 104)
#define C_FAINT  PK_RGB(34, 50, 40)
#define C_SEL    PK_RGB(14, 26, 20)
#define C_WHITE  PK_RGB(236, 244, 238)
#define C_BLACK  PK_RGB(0, 0, 0)
/* confidence scale: how the identity was reached */
#define C_GREEN  PK_RGB(104, 224, 148)   /* exact / learned */
#define C_YEL    PK_RGB(230, 218, 96)    /* heuristic       */
#define C_ORANGE PK_RGB(210, 150, 96)    /* unknown         */
#define C_TEAL   PK_RGB(96, 216, 200)

static const pks_pal PAL = { C_BG, C_SEL, C_JADE, C_FAINT, C_WHITE, C_MID, C_DIM, C_FAINT, C_BLACK };

static int has(const char *h, const char *n) {
    for (; *h; h++) { const char *a = h, *b = n; while (*a && *b && *a == *b) a++, b++; if (!*b) return 1; }
    return 0;
}

/* ---- key/value store from profile.kv ---- */
#define MAXKV 64
static char kvbuf[1 << 14];
static char *KK[MAXKV], *VV[MAXKV];
static int nkv;
static const char *get(const char *k) { for (int i = 0; i < nkv; i++) if (pk_eq(KK[i], k)) return VV[i]; return ""; }
static int geti(const char *k) { return (int)pk_atol(get(k)); }
static int present(const char *k) { const char *v = get(k); return v[0] && !pk_eq(v, "-"); }

static void load_kv(const char *path) {
    nkv = 0;
    long len = pk_slurp(path, kvbuf, sizeof kvbuf);
    if (len <= 0) return;
    char *line = kvbuf;
    for (char *q = kvbuf; *q && nkv < MAXKV; q++) {
        if (*q != '\n') continue;
        *q = 0;
        char *tab = line;
        while (*tab && *tab != '\t') tab++;
        if (*tab == '\t') { *tab = 0; KK[nkv] = line; VV[nkv] = tab + 1; nkv++; }
        line = q + 1;
    }
}

/* ---- evidence.tsv: id<TAB>name<TAB>len<TAB>value ---- */
#define MAXEV 48
typedef struct { char name[22]; char val[132]; } Ev;
static Ev EV[MAXEV]; static int nev;
static char ebuf[1 << 13];

static void load_evidence(const char *path) {
    nev = 0;
    long len = pk_slurp(path, ebuf, sizeof ebuf);
    if (len <= 0) return;
    char *line = ebuf;
    for (char *q = ebuf; *q && nev < MAXEV; q++) {
        if (*q != '\n') continue;
        *q = 0;
        if (line[0]) {
            char *f[4];
            int nf = pks_fields(line, f, 4);
            pk_cpy(EV[nev].name, nf > 1 ? f[1] : f[0], sizeof EV[nev].name);
            pk_cpy(EV[nev].val, nf > 3 ? f[3] : "", sizeof EV[nev].val);
            nev++;
        }
        line = q + 1;
    }
}

static pk_color conf_col(const char *c) {
    if (pk_eq(c, "exact") || pk_eq(c, "learned")) return C_GREEN;
    if (pk_eq(c, "heuristic")) return C_YEL;
    return C_ORANGE;                     /* unknown */
}

static int view;
enum { V_PROFILE, V_EVIDENCE, V_KEY };
static int esel;

static void topbar(void) {
    static const char *tabs[] = { "PROFILE", "EVIDENCE", "KEY" };
    pks_topbar(&PAL, "CLIENT PROFILE", tabs, 3, view, "IEs", geti("ies"));
}

/* one capability badge: lit in colour c when present, faint when absent */
static void badge(int *x, int y, const char *txt, int on, pk_color c) {
    *x += pk_text(*x, y, txt, on ? c : C_FAINT, 1) + 12;
}

static void draw_profile(void) {
    const char *mac = get("mac_c");
    int cap = geti("captured");

    if (!cap) {
        pk_text_c(240, 60, "NO FRAMES CAPTURED", C_JADE, 2);
        pk_text_c(240, 92, "the device stayed idle during the listen window", C_MID, 1);
        pk_text_c(240, 112, "retry while it's active \x2d unlock the phone, rejoin Wi-Fi", C_DIM, 1);
        if (geti("nudged")) pk_text_c(240, 132, "(a deauth nudge was sent, still no reassociation)", C_DIM, 1);
        pk_hline(6, 190, 468, C_FAINT);
        pk_text(6, 194, "client", C_DIM, 1); pk_text(66, 194, mac, C_MID, 1);
        if (present("oui")) pk_text_r(474, 194, get("oui"), C_DIM, 1);
        return;
    }

    const char *label = get("label"); if (!label[0]) label = "unknown";
    const char *conf = get("confidence"); if (!conf[0]) conf = "unknown";
    pk_color cc = conf_col(conf);

    /* headline: identity label + a confidence pill on the right */
    pk_text_n(6, 26, label, C_WHITE, 2, 20);
    int pw = pk_chars(conf) * 8 + 14;
    pk_rect(474 - pw, 27, pw, 16, cc);
    pk_text_c(474 - pw / 2, 29, conf, C_BLACK, 1);
    pk_dots(0, 48, PK_W, 2, C_FAINT);

    pk_text(6, 54, "MAC", C_DIM, 1); pk_text(66, 54, mac, C_MID, 1);
    if (present("oui")) pk_text_n(250, 54, get("oui"), C_MID, 1, 28);

    /* identity: class + OS guess */
    pk_text(6, 72, "CLASS", C_DIM, 1); pk_text_n(66, 72, get("class"), C_JADE, 1, 24);
    pk_text(260, 72, "OS", C_DIM, 1);  pk_text_n(290, 72, get("os"), C_MID, 1, 22);

    /* radio generation */
    pk_text(6, 90, "PHY", C_DIM, 1);   pk_text(66, 90, get("phy"), C_WHITE, 1);

    /* capability badges */
    pk_text(6, 108, "CAPS", C_DIM, 1);
    int cx = 66;
    badge(&cx, 108, "HT",  present("ht"),  C_TEAL);
    badge(&cx, 108, "VHT", present("vht"), C_TEAL);
    badge(&cx, 108, "HE",  geti("he"),     C_JADE);
    badge(&cx, 108, "RSN", geti("rsn"),    C_GREEN);

    /* vendors named from vendor-specific IEs */
    pk_text(6, 126, "VENDOR", C_DIM, 1); pk_text_n(66, 126, get("vendors"), C_MID, 1, 50);

    /* stable fingerprint id */
    pk_text(6, 144, "SIG", C_DIM, 1); pk_text(66, 144, get("sigid"), C_MID, 1);

    /* optional Bluetooth hint */
    int y = 162;
    if (present("bt_hint")) { pk_text(6, y, "BT", C_DIM, 1); pk_text_n(66, y, get("bt_hint"), C_TEAL, 1, 50); y += 18; }

    /* how it was captured */
    pk_hline(6, 190, 468, C_FAINT);
    pk_text(6, 194, "via", C_DIM, 1);
    int sx = 40;
    sx += pk_text(sx, 194, get("subtype"), C_MID, 1) + 8;
    sx += pk_text(sx, 194, get("method"), C_DIM, 1) + 8;
    if (geti("nudged")) pk_text(sx, 194, "(nudged)", C_YEL, 1);
    pk_text_r(474, 194, "passive fingerprint", C_DIM, 1);
}

#define EROWS 7
#define EROWH 18
static void ev_row(int i, int yy, int on) {
    pk_text_n(8, yy, EV[i].name, on ? C_WHITE : C_MID, 1, 16);
    pk_text_n(150, yy, EV[i].val[0] ? EV[i].val : "\x2d", on ? C_MID : C_DIM, 1, 40);
}

static void draw_evidence(void) {
    if (nev <= 0) {
        pk_text_c(240, 84, "NO EVIDENCE", C_JADE, 2);
        pk_text_c(240, 114, "nothing was captured to fingerprint", C_DIM, 1);
        return;
    }
    int sx = 6;
    sx += pk_text(sx, 26, pks_num(nev), C_JADE, 1) + 4;
    pk_text(sx, 26, nev == 1 ? "tagged element it advertised" : "tagged elements it advertised", C_MID, 1);
    pk_text(8, 44, "ELEMENT", C_DIM, 1); pk_text(150, 44, "VALUE", C_DIM, 1);
    pk_dots(0, 59, PK_W, 2, C_FAINT);
    if (esel >= nev) esel = nev - 1; if (esel < 0) esel = 0;
    pks_list(&PAL, 62, EROWS, EROWH, nev, esel, ev_row);
}

static void draw_key(void) {
    pk_text(6, 24, "One client, profiled from the capabilities it advertises:", C_MID, 1);

    pk_text(6, 44, "CONF", C_DIM, 1); pk_text(66, 44, "how the identity was reached", C_WHITE, 1);
    int x = 66;
    x += pk_text(x, 60, "exact", C_GREEN, 1) + 4;
    x += pk_text(x, 60, "learned", C_GREEN, 1) + 6;
    x += pk_text(x, 60, "a device you taught it", C_DIM, 1);
    x = 66;
    x += pk_text(x, 76, "heuristic", C_YEL, 1) + 6;
    pk_text(x, 76, "conservative vendor guess only", C_DIM, 1);
    x = 66;
    x += pk_text(x, 92, "unknown", C_ORANGE, 1) + 6;
    pk_text(x, 92, "no match; evidence only, no made-up OS", C_DIM, 1);

    pk_text(6, 112, "PHY", C_DIM, 1);
    pk_text(66, 112, "legacy / Wi-Fi 4 / 5 / 6, from the HT/VHT/HE caps", C_WHITE, 1);
    pk_text(6, 130, "CAPS", C_DIM, 1);
    int cx = 66;
    badge(&cx, 130, "HT", 1, C_TEAL); badge(&cx, 130, "VHT", 1, C_TEAL);
    badge(&cx, 130, "HE", 1, C_JADE); badge(&cx, 130, "RSN", 1, C_GREEN);
    pk_text(cx, 130, "lit = advertised", C_DIM, 1);

    pk_hline(6, 152, 468, C_FAINT);
    pk_text(6, 158, "Probed SSIDs are NOT profiled (no owner tracking).", C_MID, 1);
    pk_text(6, 176, "report.html = shareable card. Teach your own: CP_LEARN.", C_DIM, 1);
}

static void draw(void) {
    pk_clear(C_BG);
    topbar();
    if (view == V_PROFILE) draw_profile();
    else if (view == V_EVIDENCE) draw_evidence();
    else draw_key();

    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    if (view == V_EVIDENCE && nev) x += pks_arrows(&PAL, x, 206, 1, "scroll");
    x += pks_arrows(&PAL, x, 206, 0, "view");
    pks_keyhint(&PAL, x, 206, "B", C_ORANGE, "exit");

    pk_scanlines(225);
    pk_present();
}

int pk_main(int argc, char **argv) {
    if (argc < 4) { pk_write(2, "usage: clientprofile-ui kv evidence tz now\n", 43); return 2; }
    load_kv(argv[1]);
    load_evidence(argv[2]);
    (void)pk_atol(argv[3]);
    if (argc > 5) view = (int)pk_atol(argv[5]);
    pk_init();
    if (argc > 6 && argv[6][0]) pks_splash(argv[6]);
    int dirty = 1; long last = 0;
    for (;;) {
        long ms = pk_ms();
        if (dirty || ms - last > 1500) { draw(); last = ms; dirty = 0; }
        int k = pk_wait(600);
        if (!k) continue;
        dirty = 1;
        if (view == V_EVIDENCE && nev) {
            if (k == PK_UP && esel > 0) esel--;
            else if (k == PK_DOWN && esel < nev - 1) esel++;
        }
        if (k == PK_LEFT)  { view = (view + V_KEY) % 3; }
        else if (k == PK_RIGHT) { view = (view + 1) % 3; }
        else if (k == PK_B) return 0;
    }
}
