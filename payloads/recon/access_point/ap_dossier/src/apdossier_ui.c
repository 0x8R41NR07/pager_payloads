/* AP Dossier screen: one access point, everything already known about it.
 *
 *   apdossier-ui <dossier.kv> <clients.tsv> <siblings.tsv> <tz_s> <now|0> [view] [splash.raw]
 *
 *   dossier.kv    key<TAB>value lines (see apdossier.sh)
 *   clients.tsv   mac<TAB>oui   (one per line, from recon.db; may be empty)
 *   siblings.tsv  bssid<TAB>ssid (same-NIC radios)
 *
 * Buttons: UP/DOWN scroll a list, LEFT/RIGHT switch view, B back/exit.
 * Built on the shared scaffold in lib/pagerkit/pk_screen.h.
 */
#include "lib/pagerkit/pk_screen.h"

/* its own bench: a periwinkle dossier desk, distinct from Grader's amber and
 * Crack Triage's cyan. Grade colours stay the shared traffic light. */
#define C_BG     PK_RGB(7, 8, 12)
#define C_IRIS   PK_RGB(170, 160, 255)
#define C_MID    PK_RGB(150, 150, 190)
#define C_DIM    PK_RGB(96, 98, 130)
#define C_FAINT  PK_RGB(40, 42, 60)
#define C_SEL    PK_RGB(22, 23, 38)
#define C_WHITE  PK_RGB(238, 238, 248)
#define C_BLACK  PK_RGB(0, 0, 0)
/* traffic light for the grades (shared with Grader/Crack Triage) */
#define C_GREEN  PK_RGB(104, 224, 148)
#define C_TEAL   PK_RGB(96, 216, 200)
#define C_YEL    PK_RGB(230, 218, 96)
#define C_AMBER  PK_RGB(255, 181, 71)
#define C_ORANGE PK_RGB(255, 132, 60)
#define C_RED    PK_RGB(255, 96, 96)

static const pks_pal PAL = { C_BG, C_SEL, C_IRIS, C_FAINT, C_WHITE, C_MID, C_DIM, C_FAINT, C_BLACK };

enum { G_TOUGH, G_SOLID, G_FAIR, G_WEAK, G_FLIMSY, G_OPEN, G_N };
static const char *GNAME[] = { "TOUGH", "SOLID", "FAIR", "WEAK", "FLIMSY", "OPEN" };
static const pk_color GCOL[] = { C_GREEN, C_TEAL, C_YEL, C_AMBER, C_ORANGE, C_RED };
static int gidx(const char *g) { for (int i = 0; i < G_N; i++) if (pk_eq(g, GNAME[i])) return i; return -1; }

static int has(const char *h, const char *n) {
    for (; *h; h++) { const char *a = h, *b = n; while (*a && *b && *a == *b) a++, b++; if (!*b) return 1; }
    return 0;
}

/* ---- key/value store from dossier.kv ---- */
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

/* ---- a generic 2-column tsv loader (clients, siblings) ---- */
#define MAXROW 120
typedef struct { char a[20], b[72]; } Row;
static Row CLIENTS[MAXROW]; static int nclients;
static Row SIBS[MAXROW]; static int nsibs;
static char cbuf[1 << 13], sbuf[1 << 13];

static int load_tsv(const char *path, char *buf, long bufsz, Row *out, int max) {
    int n = 0;
    long len = pk_slurp(path, buf, bufsz);
    if (len <= 0) return 0;
    char *line = buf;
    for (char *q = buf; *q && n < max; q++) {
        if (*q != '\n') continue;
        *q = 0;
        if (line[0]) {
            char *f[2];
            int nf = pks_fields(line, f, 2);
            pk_cpy(out[n].a, f[0], sizeof out[n].a);
            pk_cpy(out[n].b, nf > 1 ? f[1] : "", sizeof out[n].b);
            n++;
        }
        line = q + 1;
    }
    return n;
}

/* colon form of a 12-hex mac, into a static buffer */
static const char *macfmt(const char *h) {
    static char b[20]; int j = 0;
    for (int i = 0; h[i] && j < 17; i++) { b[j++] = h[i]; if (i % 2 == 1 && h[i + 1] && j < 17) b[j++] = ':'; }
    b[j] = 0; return b;
}

static pk_color pmf_col(const char *p) { return pk_eq(p, "req") ? C_GREEN : pk_eq(p, "opt") ? C_YEL : pk_eq(p, "no") ? C_RED : C_DIM; }
static pk_color wps_col(const char *w) { return pk_eq(w, "OPEN") ? C_RED : pk_eq(w, "lock") ? C_GREEN : C_DIM; }

static int view;
enum { V_DOSSIER, V_CLIENTS, V_KEY };
static int csel;

static void topbar(void) {
    static const char *tabs[] = { "DOSSIER", "CLIENTS", "KEY" };
    pks_topbar(&PAL, "AP DOSSIER", tabs, 3, view, "clients", geti("clients"));
}

static void draw_dossier(void) {
    const char *ssid = get("ssid"); if (!ssid[0]) ssid = "<hidden>";
    int gi = gidx(get("grade"));
    /* headline: grade word + SSID */
    if (gi >= 0) pk_text(6, 30, GNAME[gi], GCOL[gi], 1);
    pk_text_n(gi >= 0 ? 66 : 6, 24, ssid, C_WHITE, 2, 24);
    pk_dots(0, 48, PK_W, 2, C_FAINT);

    pk_text(6, 54, "BSSID", C_DIM, 1); pk_text(80, 54, get("bssid_c"), C_MID, 1);
    if (present("oui")) pk_text_n(250, 54, get("oui"), C_MID, 1, 28);

    /* AP facts row */
    pk_text(6, 72, "CH", C_DIM, 1);   pk_text(42, 72, present("chan") ? get("chan") : "-", C_MID, 1);
    pk_text(90, 72, "FREQ", C_DIM, 1); pk_text(140, 72, present("freq") ? get("freq") : "-", C_MID, 1);
    pk_text(210, 72, "RSSI", C_DIM, 1); pk_text(260, 72, present("rssi") ? get("rssi") : "-", C_MID, 1);
    pk_text(330, 72, "ENC", C_DIM, 1); pk_text_n(370, 72, present("enc") ? get("enc") : "-", C_MID, 1, 13);

    /* security row */
    if (geti("graded")) {
        pk_text(6, 90, "CRYPTO", C_DIM, 1);
        int cx = 80; cx += pk_text(cx, 90, get("akm"), C_IRIS, 1) + 8;
        cx += pk_text(cx, 90, get("cipher"), C_MID, 1) + 14;
        pk_text(250, 90, "PMF", C_DIM, 1); pk_text(290, 90, get("pmf"), pmf_col(get("pmf")), 1);
        pk_text(340, 90, "WPS", C_DIM, 1); pk_text(380, 90, get("wps"), wps_col(get("wps")), 1);
    } else {
        pk_text(6, 90, "CRYPTO", C_DIM, 1);
        pk_text(80, 90, "run Grader near this AP for a grade", C_DIM, 1);
    }

    int y = 108;
    /* handshake */
    pk_text(6, y, "HSHAKE", C_DIM, 1);
    if (geti("hs")) {
        int hx = 80;
        hx += pk_text(hx, y, get("hs_kind"), C_RED, 1) + 8;
        hx += pk_text(hx, y, "held", C_MID, 1) + 10;
        pk_text(hx, y, get("hs_captures"), C_MID, 1);
        pk_text(hx + pk_chars(get("hs_captures")) * 8 + 4, y, "cap", C_DIM, 1);
    } else {
        pk_text(80, y, "none held yet", C_DIM, 1);
    }
    y += 18;

    if (present("wpsinfo")) { pk_text(6, y, "DEVICE", C_DIM, 1); pk_text_n(80, y, get("wpsinfo"), C_MID, 1, 48); y += 18; }

    if (present("flags")) {
        pk_text(6, y, "FLAGS", C_DIM, 1); int fx = 80;
        if (has(get("flags"), "HASH"))  { pk_disc(fx + 3, y + 7, 3, C_RED); fx += 12; fx += pk_text(fx, y, "HASH", C_RED, 1) + 14; }
        if (has(get("flags"), "TRANS")) { fx += pk_text(fx, y, "TRANS", C_YEL, 1) + 14; }
        if (has(get("flags"), "RSNX"))  { pk_text(fx, y, "RSNX", C_TEAL, 1); }
        y += 18;
    }

    /* siblings */
    if (nsibs > 0) {
        pk_text(6, y, "SIBLING", C_DIM, 1);
        int sx = 80;
        sx += pk_text(sx, y, pks_num(nsibs), C_IRIS, 1) + 4;
        sx += pk_text(sx, y, nsibs == 1 ? "radio:" : "radios:", C_DIM, 1) + 6;
        pk_text_n(sx, y, SIBS[0].b[0] ? SIBS[0].b : macfmt(SIBS[0].a), C_MID, 1, 20);
        y += 18;
    }

    /* sources footer */
    pk_hline(6, 190, 468, C_FAINT);
    pk_text(6, 194, "src", C_DIM, 1);
    pk_text_n(40, 194, get("sources"), C_DIM, 1, 54);
}

#define CROWS 7
#define CROWH 18
static void client_row(int i, int yy, int on) {
    pk_text(8, yy, macfmt(CLIENTS[i].a), on ? C_WHITE : C_MID, 1);
    if (CLIENTS[i].b[0]) pk_text(320, yy, CLIENTS[i].b, C_DIM, 1);
}

static void draw_clients(void) {
    int detected = geti("clients");
    if (nclients <= 0) {
        pk_text_c(240, 84, detected > 0 ? "NO CLIENT HANDSHAKES" : "NO CLIENTS", C_IRIS, 2);
        if (detected > 0) {
            char b[48]; pk_cpy(b, "recon counts ", sizeof b); pk_cat(b, pks_num(detected), sizeof b);
            pk_cat(b, detected == 1 ? " client here" : " clients here", sizeof b);
            pk_text_c(240, 114, b, C_MID, 1);
            pk_text_c(240, 132, "none have a captured handshake yet", C_DIM, 1);
            pk_text_c(240, 150, "(full per-client list needs recon.db association data)", C_DIM, 1);
        }
        return;
    }
    /* summary line: how many of the detected clients we hold a handshake for */
    int sx = 6;
    sx += pk_text(sx, 26, pks_num(nclients), C_IRIS, 1) + 4;
    sx += pk_text(sx, 26, "with handshake", C_MID, 1) + 10;
    if (detected > 0) { pk_text(sx, 26, "/", C_DIM, 1); sx += 12;
        sx += pk_text(sx, 26, pks_num(detected), C_MID, 1) + 4; pk_text(sx, 26, "detected", C_DIM, 1); }
    pk_text(8, 44, "CLIENT MAC", C_DIM, 1); pk_text(320, 44, "VIA", C_DIM, 1);
    pk_dots(0, 59, PK_W, 2, C_FAINT);
    if (csel >= nclients) csel = nclients - 1; if (csel < 0) csel = 0;
    pks_list(&PAL, 62, CROWS, CROWH, nclients, csel, client_row);
}

static void draw_key(void) {
    pk_text(6, 24, "One AP, everything already known about it:", C_MID, 1);
    pk_text(6, 44, "GRADE", C_DIM, 1); pk_text(80, 44, "security, worst word wins (from Grader)", C_WHITE, 1);
    for (int g = 0; g < G_N; g++) { int xx = 80 + g * 66; pk_text(xx, 60, GNAME[g], GCOL[g], 1); }
    pk_text(6, 82, "HSHAKE", C_DIM, 1); pk_text(80, 82, "AUTH/PMKID/CHAL already captured (Crack Triage)", C_WHITE, 1);
    pk_text(6, 100, "SIBLING", C_DIM, 1); pk_text(80, 100, "other SSIDs on the same NIC (BSSID neighbours)", C_WHITE, 1);
    pk_text(6, 118, "FLAGS", C_DIM, 1);
    int fx = 80;
    pk_disc(fx + 3, 125, 3, C_RED); fx += 12; fx += pk_text(fx, 118, "HASH", C_RED, 1) + 6;
    fx += pk_text(fx, 118, "crackable", C_DIM, 1) + 16;
    fx += pk_text(fx, 118, "TRANS", C_YEL, 1) + 6; fx += pk_text(fx, 118, "downgradable", C_DIM, 1) + 16;
    pk_text(fx, 118, "RSNX", C_TEAL, 1);
    pk_hline(6, 150, 468, C_FAINT);
    pk_text(6, 158, "src", C_DIM, 1);
    pk_text(40, 158, "which sources were present when this was built", C_DIM, 1);
    pk_text(6, 176, "report.html in the AP's loot folder = the shareable dossier", C_MID, 1);
}

static void draw(void) {
    pk_clear(C_BG);
    topbar();
    if (view == V_DOSSIER) draw_dossier();
    else if (view == V_CLIENTS) draw_clients();
    else draw_key();

    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    if (view == V_CLIENTS && nclients) x += pks_arrows(&PAL, x, 206, 1, "scroll");
    x += pks_arrows(&PAL, x, 206, 0, "view");
    pks_keyhint(&PAL, x, 206, "B", C_RED, "exit");

    pk_scanlines(225);
    pk_present();
}

int pk_main(int argc, char **argv) {
    if (argc < 5) { pk_write(2, "usage: apdossier-ui kv clients siblings tz now\n", 47); return 2; }
    load_kv(argv[1]);
    nclients = load_tsv(argv[2], cbuf, sizeof cbuf, CLIENTS, MAXROW);
    nsibs = load_tsv(argv[3], sbuf, sizeof sbuf, SIBS, MAXROW);
    (void)pk_atol(argv[4]);
    if (argc > 6) view = (int)pk_atol(argv[6]);
    pk_init();
    if (argc > 7 && argv[7][0]) pks_splash(argv[7]);
    int dirty = 1; long last = 0;
    for (;;) {
        long ms = pk_ms();
        if (dirty || ms - last > 1500) { draw(); last = ms; dirty = 0; }
        int k = pk_wait(600);
        if (!k) continue;
        dirty = 1;
        if (view == V_CLIENTS && nclients) {
            if (k == PK_UP && csel > 0) csel--;
            else if (k == PK_DOWN && csel < nclients - 1) csel++;
        }
        if (k == PK_LEFT)  { view = (view + V_KEY) % 3; }
        else if (k == PK_RIGHT) { view = (view + 1) % 3; }
        else if (k == PK_B) return 0;
    }
}
