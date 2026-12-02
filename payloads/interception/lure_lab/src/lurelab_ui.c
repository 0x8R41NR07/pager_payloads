/* Lure Lab screen: which bait SSIDs actually catch clients.
 *
 *   lurelab-ui <history.tsv> <live.tsv> <pool.tsv> <out.txt> <tz_offset_s> <now_override|0> [view] [splash.raw] [lab_dir] [bye.raw]
 *
 *   bye.raw      shown when leaving Lure Lab; stays on screen while payload.sh restores
 *
 *   lab_dir      /root/loot/lurelab: lists.tsv (file \t names) and test/ (see lurelab_test.sh)
 *
 *   history.tsv  epoch \t mac(12 hex) \t ssid    PineAP's past catches (recon.db)
 *   live.tsv     same, appended by the Lure Lab alert while the screen is up
 *   pool.tsv     ssid \t first_seen_in_pool      current SSID pool
 *   out.txt      written when an action is chosen:
 *                  "DROP\n<ssid>\n..."  exit 10     "ADD\n<ssid>\n"  exit 11
 *                  "START\n<list file>\n<0|1 on air only>\n<all|rounds>\n" exit 12   "STOP\n" exit 13
 *
 * Buttons: UP/DOWN select, LEFT/RIGHT switch view, GREEN open/act, RED back/exit.
 */
#include "../../../../lib/pagerkit/pk.h"

/* palette: green phosphor, amber for catches, red for drops */
#define C_BG     PK_RGB(2, 8, 5)
#define C_GREEN  PK_RGB(64, 255, 140)
#define C_MID    PK_RGB(40, 170, 95)
#define C_DIM    PK_RGB(24, 96, 56)
#define C_FAINT  PK_RGB(12, 44, 28)
#define C_SEL    PK_RGB(10, 52, 30)
#define C_AMBER  PK_RGB(255, 181, 71)
#define C_RED    PK_RGB(255, 90, 90)
#define C_CYAN   PK_RGB(90, 215, 255)
#define C_VIOLET PK_RGB(205, 130, 255)
#define C_BLACK  PK_RGB(0, 0, 0)
#define C_WHITE  PK_RGB(230, 255, 240)

#define MAXS 400
#define MAXM 4096
#define MAXC 24000
#define PAIRS 65536

enum { T_HOT, T_KEEP, T_WILD, T_NEW, T_DROP };
static const char *TAGS[] = { "HOT", "KEEP", "WILD", "NEW", "DROP" };
static const pk_color TAGC[] = { C_AMBER, C_GREEN, C_VIOLET, C_CYAN, C_RED };
static const char *TAGHELP[] = {
    "in your pool, top quarter at catching clients",
    "in your pool and catching clients",
    "caught clients but isn't in your pool",
    "in your pool < 24 h, no catch yet: too early",
    "in your pool 24 h+, never caught anyone",
};

typedef struct {
    char name[72];
    int inpool, catches, uniq, tag, pick;
    long pool_since, first, last, rate10;   /* rate10 = clients per day x10 */
    int byhour[24];                          /* catches by local hour of day */
    int last24[24];                          /* catches per hour, [23] = this hour */
} Ssid;
static Ssid S[MAXS];
static int ns;
static char M[MAXM][13];
static int nm;
static struct { long t; short s, m; } C[MAXC];
static int nc;
static unsigned P[PAIRS];                   /* (s, m) pairs seen, +1 encoded */

static const char *A_HIST, *A_LIVE, *A_POOL, *A_OUT;
static long TZ, NOW_FIX, live_off;
static long now(void) { return NOW_FIX ? NOW_FIX : pk_now(); }

static char big[1 << 20];

static int find_ssid(const char *name, int add) {
    for (int i = 0; i < ns; i++) if (pk_eq(S[i].name, name)) return i;
    if (!add || ns >= MAXS) return -1;
    Ssid *s = &S[ns]; pk_cpy(s->name, name, sizeof s->name); s->first = 0; s->pool_since = 0;
    return ns++;
}
static int find_mac(const char *mac) {
    char m[13]; int j = 0;
    for (const char *p = mac; *p && j < 12; p++) {
        char c = *p;
        if (c >= 'A' && c <= 'F') c += 32;
        if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) m[j++] = c;
    }
    m[j] = 0;
    for (int i = 0; i < nm; i++) if (pk_eq(M[i], m)) return i;
    if (nm >= MAXM) return -1;
    pk_cpy(M[nm], m, 13); return nm++;
}
static int pair_add(int s, int m) {        /* 1 if new */
    unsigned k = (unsigned)s * MAXM + (unsigned)m + 1, h = (k * 2654435761u) & (PAIRS - 1);
    while (P[h]) { if (P[h] == k) return 0; h = (h + 1) & (PAIRS - 1); }
    P[h] = k; return 1;
}

/* splits a line into up to 3 tab fields (in place) */
static int fields(char *line, char **f) {
    int n = 0; f[n++] = line;
    for (char *p = line; *p && n < 3; p++) if (*p == '\t') { *p = 0; f[n++] = p + 1; }
    return n;
}

static int recent_dup(long t, int s, int m) {
    for (int i = nc - 1; i >= 0; i--) {
        long d = C[i].t - t;
        if (C[i].s == s && C[i].m == m && d < 30 && d > -30) return 1;
    }
    return 0;
}
static int add_catch(long t, const char *mac, const char *name, int dedupe) {
    int s = find_ssid(name, 1), m = find_mac(mac);
    if (s < 0 || m < 0 || nc >= MAXC || t <= 0) return 0;
    if (dedupe && recent_dup(t, s, m)) return 0;
    C[nc].t = t; C[nc].s = (short)s; C[nc].m = (short)m; nc++;
    return 1;
}
static int load_catches(char *buf, long len, int dedupe, long *consumed) {
    int added = 0; char *line = buf, *end = buf + len;
    for (char *p = buf; p < end; p++) {
        if (*p != '\n') continue;
        *p = 0;
        char *f[3];
        if (fields(line, f) == 3 && f[2][0]) added += add_catch(pk_atol(f[0]), f[1], f[2], dedupe);
        line = p + 1;
    }
    if (consumed) *consumed = line - buf;      /* a half-written last line waits */
    return added;
}
static void load_pool(void) {
    long n = pk_slurp(A_POOL, big, sizeof big); char *line = big;
    if (n <= 0) return;
    for (char *p = big; p < big + n; p++) {
        if (*p != '\n') continue;
        *p = 0; char *f[3];
        int nf = fields(line, f);
        if (f[0][0]) {
            int s = find_ssid(f[0], 1);
            if (s >= 0) { S[s].inpool = 1; S[s].pool_since = nf >= 2 && pk_atol(f[1]) > 0 ? pk_atol(f[1]) : now(); }
        }
        line = p + 1;
    }
}
/* new lines in live.tsv since last look; returns how many catches were new */
static int poll_live(void) {
    long sz = pk_size(A_LIVE), n, used = 0;
    if (sz < 0) return 0;
    if (sz < live_off) live_off = 0;           /* file was rotated */
    if (sz == live_off) return 0;
    n = pk_read_at(A_LIVE, live_off, big, sz - live_off < (long)sizeof big - 1 ? sz - live_off : (long)sizeof big - 1);
    big[n] = 0;
    int added = load_catches(big, n, 1, &used);
    live_off += used;
    return added;
}

static int order[MAXS], nord;
static long tot_uniq;
static void score(void) {
    long t = now(), hour0 = (t / 3600) * 3600;
    for (int i = 0; i < ns; i++) {
        Ssid *s = &S[i];
        s->catches = s->uniq = 0; s->first = s->last = 0;
        for (int h = 0; h < 24; h++) s->byhour[h] = s->last24[h] = 0;
    }
    for (int i = 0; i < PAIRS; i++) P[i] = 0;
    tot_uniq = 0;
    static unsigned char seen[MAXM];
    for (int i = 0; i < nm; i++) seen[i] = 0;
    for (int i = 0; i < nc; i++) {
        Ssid *s = &S[C[i].s];
        s->catches++;
        s->uniq += pair_add(C[i].s, C[i].m);
        if (!seen[C[i].m]) seen[C[i].m] = 1, tot_uniq++;
        if (!s->first || C[i].t < s->first) s->first = C[i].t;
        if (C[i].t > s->last) s->last = C[i].t;
        s->byhour[((C[i].t + TZ) / 3600) % 24]++;
        long ago = (hour0 - (C[i].t / 3600) * 3600) / 3600;
        if (ago >= 0 && ago < 24) s->last24[23 - ago]++;
    }
    /* rates and tags */
    long best[MAXS]; int nb = 0;
    for (int i = 0; i < ns; i++) {
        Ssid *s = &S[i];
        long since = s->inpool ? s->pool_since : s->first;
        if (s->inpool && s->first && s->first < since) since = s->first;
        long exp = t - since; if (exp < 3600) exp = 3600;
        s->rate10 = s->uniq * 864000L / exp;
        if (!s->inpool) s->tag = T_WILD;
        else if (!s->uniq) s->tag = exp < 86400 ? T_NEW : T_DROP;
        else { s->tag = T_KEEP; best[nb++] = s->rate10; }
    }
    /* HOT = top quarter of the pool SSIDs that catch (needs at least 2) */
    if (nb >= 2) {
        for (int i = 1; i < nb; i++) { long v = best[i]; int j = i; while (j && best[j - 1] < v) best[j] = best[j - 1], j--; best[j] = v; }
        long cut = best[(nb - 1) / 4];
        for (int i = 0; i < ns; i++) if (S[i].tag == T_KEEP && S[i].rate10 >= cut && S[i].rate10 > 0) S[i].tag = T_HOT;
    }
    /* board order: most clients, then most catches, then pool before wild, then name */
    nord = 0;
    for (int i = 0; i < ns; i++) if (S[i].inpool || S[i].catches) order[nord++] = i;
    for (int i = 1; i < nord; i++) {
        int v = order[i], j = i;
        while (j) {
            Ssid *a = &S[order[j - 1]], *b = &S[v];
            int before = b->uniq != a->uniq ? b->uniq > a->uniq : b->catches != a->catches ? b->catches > a->catches
                       : b->tag != a->tag ? b->tag < a->tag : 0;
            if (!before) break;
            order[j] = order[j - 1]; j--;
        }
        order[j] = v;
    }
}

/* ── drawing helpers ─────────────────────────────────────────────────── */
static char nb[24];
static const char *num(long v) { return pk_itoa(v, nb); }
static const char *rate(long r10) { static char b[16]; char t[12]; pk_itoa(r10 / 10, b); pk_cat(b, ".", 16); pk_cat(b, pk_itoa(r10 % 10, t), 16); return b; }
static const char *hhmm(long t) {
    static char b[8]; long m = ((t + TZ) / 60) % 1440; if (m < 0) m += 1440;
    b[0] = (char)('0' + m / 600); b[1] = (char)('0' + m / 60 % 10); b[2] = ':'; b[3] = (char)('0' + m % 60 / 10); b[4] = (char)('0' + m % 10); b[5] = 0;
    return b;
}
static const char *ago(long t) {
    static char b[24]; long d = now() - t; char x[12];
    if (d < 60) pk_cpy(b, "just now", 24);
    else if (d < 3600) { pk_cpy(b, pk_itoa(d / 60, x), 24); pk_cat(b, " min ago", 24); }
    else if (d < 86400) { pk_cpy(b, pk_itoa(d / 3600, x), 24); pk_cat(b, " h ago", 24); }
    else { pk_cpy(b, pk_itoa(d / 86400, x), 24); pk_cat(b, " d ago", 24); }
    return b;
}
static const char *span(long d) {
    static char b[24]; char x[12];
    if (d < 3600) { pk_cpy(b, pk_itoa(d / 60, x), 24); pk_cat(b, " min", 24); }
    else if (d < 86400) { pk_cpy(b, pk_itoa(d / 3600, x), 24); pk_cat(b, " h", 24); }
    else { pk_cpy(b, pk_itoa(d / 86400, x), 24); pk_cat(b, " d ", 24); pk_cat(b, pk_itoa(d % 86400 / 3600, x), 24); pk_cat(b, " h", 24); }
    return b;
}
static void pill(int x, int y, const char *t, pk_color c) {
    int w = pk_chars(t) * 8 + 6;
    pk_rect(x, y, w, 15, c);
    pk_text(x + 3, y, t, C_BLACK, 1);
}
static void tagpill(int x, int y, int tag) {        /* fixed width so columns line up */
    pk_box(x, y, 38, 16, pk_shade(TAGC[tag], 150));
    pk_text_c(x + 19, y, TAGS[tag], TAGC[tag], 1);
}
/* a round "button" icon with a letter, like the Pager's green/red keys */
static int key(int x, int y, const char *letter, pk_color c, const char *label) {
    pk_disc(x + 7, y + 8, 7, c);
    pk_text(x + 3, y, letter, C_BLACK, 1);
    return 20 + pk_text(x + 20, y, label, C_MID, 1) + 14;
}
static int arrows(int x, int y, int vertical, const char *label) {
    if (vertical) { pk_tri(x, y + 2, 4, PK_UP, C_MID); pk_tri(x, y + 9, 4, PK_DOWN, C_MID); }
    else { pk_tri(x, y + 4, 4, PK_LEFT, C_MID); pk_tri(x + 6, y + 4, 4, PK_RIGHT, C_MID); }
    return 14 + pk_text(x + 14, y, label, C_MID, 1) + 14;
}
static void spark(int x, int y, int h, const int *v, int n, int bw, pk_color c, pk_color hi) {
    int mx = 1; for (int i = 0; i < n; i++) if (v[i] > mx) mx = v[i];
    for (int i = 0; i < n; i++) {
        int bh = v[i] ? 1 + (v[i] * (h - 1) + mx - 1) / mx : 0;
        if (bh) pk_rect(x + i * bw, y + h - bh, bw - 1, bh, i == n - 1 ? hi : c);
        else pk_rect(x + i * bw, y + h - 1, bw - 1, 1, C_FAINT);
    }
}

enum { V_BOARD, V_LIVE, V_TEST, V_PRUNE, V_KEY, V_DETAIL };
#define V_PICK 9            /* start argument: TEST tab with the list picker open */
static int trunning;        /* a test is on air: leaving Lure Lab ends it */
#define NTABS 5
static int view, sel, top_row, psel, pick_init;
static long flash_until, flash_t; static int flash_s = -1, flash_m;

static void topbar(void) {
    pk_rect(0, 0, 92, 20, C_GREEN);
    pk_text(6, 2, "LURE LAB", C_BLACK, 1);
    pk_tri(80, 6, 4, PK_RIGHT, C_BLACK);
    static const char *tabs[] = { "BOARD", "LIVE", "TEST", "PRUNE", "KEY" };
    int x = 104, cur = view == V_DETAIL ? V_BOARD : view;
    for (int i = 0; i < NTABS; i++) {
        int w = pk_chars(tabs[i]) * 8;
        if (i == cur) { pk_text(x, 2, tabs[i], C_GREEN, 1); pk_hline(x, 18, w, C_GREEN); }
        else pk_text(x, 2, tabs[i], C_DIM, 1);
        x += w + 16;
    }
    /* clock + live dot (blinks while a catch is fresh) */
    int fresh = flash_until && pk_ms() < flash_until;
    pk_text_r(472, 2, hhmm(now()), C_GREEN, 1);
    pk_disc(420, 10, 3, fresh && (pk_ms() / 250) % 2 ? C_AMBER : C_MID);
    pk_hline(0, 21, PK_W, C_DIM);
}
static void bottombar(int which) {
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6, y = 206;
    if (which == V_BOARD) { x += arrows(x, y, 1, "select"); x += key(x, y, "A", C_GREEN, "open"); x += arrows(x, y, 0, "view"); key(x, y, "B", C_RED, trunning ? "exit + end test" : "exit"); }
    else if (which == V_LIVE) { x += arrows(x, y, 0, "view"); key(x, y, "B", C_RED, "board"); pk_text_r(474, y, "alert must be on", C_DIM, 1); }
    else if (which == V_PRUNE) { x += arrows(x, y, 1, "select"); x += key(x, y, "A", C_GREEN, "toggle / drop"); x += arrows(x, y, 0, "view"); key(x, y, "B", C_RED, "board"); }
}
static void stats_strip(int y) {
    int pool = 0, c24 = 0;
    for (int i = 0; i < ns; i++) pool += S[i].inpool;
    long t = now();
    for (int i = 0; i < nc; i++) if (t - C[i].t < 86400) c24++;
    int x = 6;
    x += pk_text(x, y, "POOL ", C_DIM, 1); x += pk_text(x, y, num(pool), C_GREEN, 1) + 18;
    x += pk_text(x, y, "CATCHES ", C_DIM, 1); x += pk_text(x, y, num(nc), C_GREEN, 1) + 18;
    x += pk_text(x, y, "CLIENTS ", C_DIM, 1); x += pk_text(x, y, num(tot_uniq), C_GREEN, 1) + 18;
    x += pk_text(x, y, "LAST 24H ", C_DIM, 1); pk_text(x, y, num(c24), c24 ? C_AMBER : C_GREEN, 1);
}

#define ROWS 7
#define ROWH 17
static void draw_board(void) {
    stats_strip(25);
    int y = 45;
    pk_text(6, y, "#", C_DIM, 1); pk_text(28, y, "TAG", C_DIM, 1); pk_text(70, y, "SSID", C_DIM, 1);
    pk_text_r(282, y, "CLNT", C_DIM, 1); pk_text_r(322, y, "HITS", C_DIM, 1); pk_text_r(370, y, "/DAY", C_DIM, 1);
    pk_text(380, y, "LAST 24H", C_DIM, 1);
    pk_dots(0, 62, PK_W, 2, C_FAINT);
    if (!nord) { pk_text_c(240, 110, "No SSIDs in the pool and no catches yet.", C_MID, 1); pk_text_c(240, 130, "Fill the SSID pool and turn on the Open AP.", C_DIM, 1); return; }
    if (sel >= nord) sel = nord - 1;
    if (sel < top_row) top_row = sel;
    if (sel >= top_row + ROWS) top_row = sel - ROWS + 1;
    for (int r = 0; r < ROWS && top_row + r < nord; r++) {
        int i = order[top_row + r], yy = 65 + r * ROWH;
        Ssid *s = &S[i];
        int on = top_row + r == sel;
        if (on) { pk_rect(0, yy - 1, PK_W, ROWH, C_SEL); pk_rect(0, yy - 1, 3, ROWH, C_GREEN); }
        pk_color fg = on ? C_WHITE : (s->tag == T_DROP ? C_MID : C_GREEN);
        pk_text_r(22, yy, num(top_row + r + 1), on ? C_GREEN : C_DIM, 1);
        tagpill(28, yy, s->tag);
        pk_text_n(72, yy, s->name, fg, 1, 23);
        pk_text_r(282, yy, num(s->uniq), s->uniq ? fg : C_DIM, 1);
        pk_text_r(322, yy, num(s->catches), s->catches ? fg : C_DIM, 1);
        pk_text_r(370, yy, s->uniq ? rate(s->rate10) : "-", s->uniq ? (s->tag == T_HOT ? C_AMBER : fg) : C_DIM, 1);
        spark(380, yy + 1, 13, s->last24, 24, 4, s->tag == T_HOT ? C_AMBER : C_MID, C_AMBER);
        if (flash_s == i && pk_ms() < flash_until) pk_box(0, yy - 1, PK_W, ROWH, (pk_ms() / 200) % 2 ? C_AMBER : C_SEL);
    }
    /* what the selected row's tag means */
    {
        Ssid *s = &S[order[sel]];
        pk_dots(0, 186, PK_W, 2, C_FAINT);
        int w = pk_text(6, 188, TAGS[s->tag], TAGC[s->tag], 1);
        pk_text(6 + w + 8, 188, TAGHELP[s->tag], C_MID, 1);
    }
    /* scroll bar */
    if (nord > ROWS) {
        int h = ROWS * ROWH, bh = h * ROWS / nord; if (bh < 8) bh = 8;
        int by = 64 + (h - bh) * top_row / (nord - ROWS);
        pk_vline(477, 64, h, C_FAINT); pk_rect(476, by, 3, bh, C_MID);
    }
}

static void draw_detail(void) {
    if (!nord) { view = V_BOARD; return; }
    Ssid *s = &S[order[sel]];
    tagpill(6, 30, s->tag);
    pk_text_n(52, 26, s->name, C_WHITE, 2, 26);
    pk_hline(6, 60, 468, C_FAINT);
    /* four stat tiles */
    const char *lab[4] = { "CLIENTS", "CATCHES", "PER DAY", s->inpool ? "IN POOL" : "POOL" };
    char v3[24]; pk_cpy(v3, s->inpool ? span(now() - s->pool_since) : "not in pool", 24);
    const char *val[4] = { 0, 0, 0, v3 };
    char v0[12], v1[12]; pk_itoa(s->uniq, v0); pk_itoa(s->catches, v1);
    val[0] = v0; val[1] = v1; val[2] = s->uniq ? rate(s->rate10) : "-";
    for (int k = 0; k < 4; k++) {
        int x = 6 + k * 118;
        pk_vline(x, 66, 38, k == 0 ? C_GREEN : C_FAINT);
        pk_text(x + 8, 66, lab[k], C_DIM, 1);
        if (k < 3) pk_text(x + 8, 84, val[k], k == 2 && s->tag == T_HOT ? C_AMBER : C_GREEN, 2);
        else pk_text(x + 8, 88, val[k], s->inpool ? C_GREEN : C_VIOLET, 1);
    }
    /* bites by hour of day */
    pk_text(6, 112, "CATCHES BY HOUR OF DAY", C_DIM, 1);
    if (s->last) { int w = pk_text_r(474, 112, ago(s->last), C_MID, 1); pk_text_r(474 - w - 8, 112, "last catch", C_DIM, 1); }
    int mx = 1, hnow = (int)(((now() + TZ) / 3600) % 24);
    for (int h = 0; h < 24; h++) if (s->byhour[h] > mx) mx = s->byhour[h];
    for (int h = 0; h < 24; h++) {
        int x = 6 + h * 19, bh = s->byhour[h] ? 2 + s->byhour[h] * 50 / mx : 0;
        pk_rect(x, 182 - 1, 17, 1, C_FAINT);
        if (bh) pk_rect(x, 182 - bh, 17, bh, h == hnow ? C_AMBER : C_MID);
        if (h % 6 == 0) { char t[4] = { (char)('0' + h / 10), (char)('0' + h % 10), 0 }; pk_text(x, 185, t, C_DIM, 1); }
    }
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    x += key(x, 206, "B", C_RED, "back");
    if (s->inpool) key(x, 206, "A", C_RED, "drop from pool");
    else if (s->catches) key(x, 206, "A", C_GREEN, "add to pool");
}

static void draw_live(void) {
    long t = now();
    int fresh = flash_s >= 0 && pk_ms() < flash_until;
    /* left: the hook */
    int cx = 92, cy = 112;
    if (fresh) {
        long ph = (pk_ms() - (flash_until - 4000)) % 1200;
        for (int k = 0; k < 4; k++) { int r = (int)((ph + k * 300) % 1200) * 70 / 1200 + 6; pk_circle(cx, cy, r, r < 30 ? C_AMBER : r < 50 ? PK_RGB(160, 110, 40) : PK_RGB(80, 55, 20)); }
        pk_disc(cx, cy, 6, C_AMBER);
        pk_text_glow(cx - 48, 30, "HOOKED", C_AMBER, PK_RGB(90, 60, 20), 2);
    } else {
        int bob = (int)((pk_ms() / 120) % 16); bob = bob < 8 ? bob : 15 - bob;
        pk_hline(cx - 70, cy + 6, 140, C_FAINT);
        for (int k = 0; k < 3; k++) pk_circle(cx, cy + 6, 14 + k * 18, k ? C_FAINT : C_DIM);
        pk_disc(cx, cy - 4 + bob / 2, 7, C_RED); pk_rect(cx - 7, cy - 4 + bob / 2, 15, 7, C_WHITE);
        pk_vline(cx, cy - 26 + bob / 2, 15, C_DIM);
        pk_text_c(cx, 30, "WAITING", C_MID, 2);
    }
    if (nc) {
        int i = 0; long lt = 0;
        for (int k = 0; k < nc; k++) if (C[k].t >= lt) lt = C[k].t, i = k;
        if (fresh) {
            char nm[24]; pk_cpy(nm, S[flash_s].name, 24);
            if (pk_chars(S[flash_s].name) > 21) { int k = 0; const char *q = nm; while (*q && k < 20) { pk_utf8(&q); k++; } ((char *)q)[0] = 0; }
            pk_text_c(cx, 166, nm, C_WHITE, 1);
            char who[16] = "client #"; char x[12]; pk_cat(who, pk_itoa(flash_m + 1, x), 16);
            pk_text_c(cx, 182, who, C_AMBER, 1);
        } else {
            pk_text_c(cx, 160, "last catch", C_DIM, 1);
            pk_text_c(cx, 176, ago(lt), C_GREEN, 1);
        }
        (void)i;
    }
    pk_vline(186, 26, 172, C_FAINT);
    /* right: feed of the latest catches */
    pk_text(198, 26, "LATEST CATCHES", C_DIM, 1);
    int hour = 0; for (int k = 0; k < nc; k++) if (t - C[k].t < 3600) hour++;
    int hw = pk_text_r(474, 26, num(hour), hour ? C_AMBER : C_MID, 1);
    pk_text_r(474 - hw - 8, 26, "last hour", C_DIM, 1);
    pk_dots(198, 46, 276, 2, C_FAINT);
    /* newest first: collect up to 8 by time */
    int idx[8], n = 0;
    static unsigned char used[MAXC];
    for (int k = 0; k < nc; k++) used[k] = 0;
    while (n < 8) {
        int b = -1; for (int k = 0; k < nc; k++) if (!used[k] && (b < 0 || C[k].t > C[b].t)) b = k;
        if (b < 0) break;
        used[b] = 1; idx[n++] = b;
    }
    if (!n) pk_text(198, 70, "Nothing caught yet.", C_MID, 1);
    for (int r = 0; r < n; r++) {
        int k = idx[r], y = 62 + r * 17;
        int newest = r == 0 && fresh;
        if (newest) pk_rect(190, y - 1, 290, 17, C_SEL);
        pk_text(198, y, hhmm(C[k].t), newest ? C_AMBER : C_DIM, 1);
        pk_text_n(248, y, S[C[k].s].name, newest ? C_WHITE : C_GREEN, 1, 22);
        char tag[8] = "#"; char x[12]; pk_cat(tag, pk_itoa(C[k].m + 1, x), 8);
        pk_text_r(474, y, tag, newest ? C_AMBER : C_MID, 1);
    }
    bottombar(V_LIVE);
}

static int cand[MAXS], ncand;
static void draw_prune(void) {
    ncand = 0;
    for (int k = 0; k < nord; k++) if (S[order[k]].tag == T_DROP) cand[ncand++] = order[k];
    if (!pick_init) { for (int k = 0; k < ncand; k++) S[cand[k]].pick = 1; pick_init = 1; }
    pk_text(6, 26, "Pool SSIDs that never caught a client in 24 h+", C_MID, 1);
    if (!ncand) {
        pk_text_c(240, 96, "NOTHING TO PRUNE", C_GREEN, 2);
        pk_text_c(240, 136, "Every pool SSID caught a client or is still new.", C_DIM, 1);
        bottombar(V_PRUNE); return;
    }
    int picked = 0; for (int k = 0; k < ncand; k++) picked += S[cand[k]].pick;
    int rows = 7, n = ncand + 1;
    if (psel >= n) psel = n - 1;
    int first = psel < rows - 1 ? 0 : psel - rows + 2;
    for (int r = 0; r < rows - 1 && first + r < ncand; r++) {
        int k = first + r, y = 48 + r * 18; Ssid *s = &S[cand[k]];
        int on = psel == k;
        if (on) { pk_rect(0, y - 1, PK_W, 17, C_SEL); pk_rect(0, y - 1, 3, 17, C_GREEN); }
        pk_box(10, y + 2, 12, 12, s->pick ? C_RED : C_DIM);
        if (s->pick) pk_rect(13, y + 5, 6, 6, C_RED);
        pk_text_n(32, y, s->name, s->pick ? (on ? C_WHITE : C_GREEN) : C_DIM, 1, 34);
        pk_text_r(474, y, span(now() - s->pool_since), C_DIM, 1);
    }
    /* action button */
    int y = 172, on = psel == ncand;
    char lab[40] = "DROP "; char x[12]; pk_cat(lab, pk_itoa(picked, x), 40); pk_cat(lab, picked == 1 ? " SSID FROM POOL" : " SSIDS FROM POOL", 40);
    int w = pk_chars(lab) * 8 + 24;
    if (on) pk_rect(240 - w / 2, y - 3, w, 22, picked ? C_RED : C_DIM);
    else pk_box(240 - w / 2, y - 3, w, 22, picked ? C_RED : C_DIM);
    pk_text_c(240, y, lab, on ? C_BLACK : (picked ? C_RED : C_DIM), 1);
    bottombar(V_PRUNE);
}

/* splash: a 480x222 RGB565 image, faded in, held ~2.5 s; any button skips */
static void splash(const char *path) {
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

/* ── A/B test ─────────────────────────────────────────────────────────── */
static const char *A_LAB, *A_BYE;
#define MAXT 200
#define MAXR 2400
static struct { int s; long air, clients10; int clients, asked; } TN[MAXT];
static int ntn, trank[MAXT];
static struct { long a, b; short t; } TR[MAXR];
static int ntr;
static char tstatus[16], tlist[64], tmimic[8], tjoin[8], tmode[8];
static int nomimic;          /* JOINABLE: on air only */
static int allmode = 1;      /* MODE: all at once (default) or rounds */
#define NSW 2                /* switch rows above the lists in the picker */
static long tstart, tends, tround, trounds;
static char lists[32][64]; static int listn[32], nlists;
static int tsel, lsel, picking;

static long kv(const char *buf, const char *key, char *out, int max) {
    int kl = pk_len(key);
    for (const char *p = buf; *p; ) {
        const char *e = p; while (*e && *e != '\n') e++;
        if (e - p > kl && p[kl] == '=') {
            int m = 1; for (int i = 0; i < kl; i++) if (p[i] != key[i]) { m = 0; break; }
            if (m) { int n = (int)(e - p - kl - 1); if (out) { if (n > max - 1) n = max - 1; for (int i = 0; i < n; i++) out[i] = p[kl + 1 + i]; out[n] = 0; } char nb2[24]; int q = 0; for (const char *c = p + kl + 1; c < e && q < 23; c++) nb2[q++] = *c; nb2[q] = 0; return pk_atol(nb2); }
        }
        p = *e ? e + 1 : e;
    }
    if (out) out[0] = 0;
    return 0;
}
static int tname(const char *name) { for (int i = 0; i < ntn; i++) if (pk_eq(S[TN[i].s].name, name)) return i; return -1; }
static void load_test(void) {
    char path[160], tmp[160];
    ntn = ntr = nlists = 0; tstatus[0] = 0;
    if (!A_LAB) return;
    /* lists */
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/lists.tsv", 160);
    if (pk_slurp(path, big, sizeof big) > 0) {
        char *line = big;
        for (char *q = big; *q && nlists < 32; q++) if (*q == '\n') {
            *q = 0; char *f[3];
            if (fields(line, f) >= 2 && f[0][0]) { pk_cpy(lists[nlists], f[0], 64); listn[nlists++] = (int)pk_atol(f[1]); }
            line = q + 1;
        }
    }
    /* state */
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/test/state", 160);
    if (pk_slurp(path, big, sizeof big) <= 0) return;
    trunning = 0;
    kv(big, "status", tstatus, 16); kv(big, "list", tlist, 64); kv(big, "mimic", tmimic, 8); kv(big, "joinable", tjoin, 8); kv(big, "mode", tmode, 8);
    tstart = kv(big, "started", 0, 0); tends = kv(big, "ends", 0, 0);
    tround = kv(big, "round", 0, 0); trounds = kv(big, "rounds", 0, 0);
    trunning = pk_eq(tstatus, "running");
    if (pk_eq(tstatus, "running") || pk_eq(tstatus, "done") || pk_eq(tstatus, "stopped")) {} else { tstatus[0] = 0; return; }
    /* names */
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/test/names.txt", 160);
    if (pk_slurp(path, big, sizeof big) > 0) {
        char *line = big;
        for (char *q = big; *q && ntn < MAXT; q++) if (*q == '\n') {
            *q = 0;
            if (*line) { int s = find_ssid(line, 1); if (s >= 0) { TN[ntn].s = s; TN[ntn].air = 0; TN[ntn].clients = 0; TN[ntn].asked = 0; ntn++; } }
            line = q + 1;
        }
    }
    /* rounds */
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/test/rounds.tsv", 160);
    if (pk_slurp(path, big, sizeof big) > 0) {
        char *line = big;
        for (char *q = big; *q && ntr < MAXR; q++) if (*q == '\n') {
            *q = 0; char *f[3];
            if (fields(line, f) == 3) {
                int i = tname(f[2]);
                if (i >= 0) { TR[ntr].a = pk_atol(f[0]); TR[ntr].b = f[1][0] ? pk_atol(f[1]) : 0; TR[ntr].t = (short)i; ntr++; }
            }
            line = q + 1;
        }
    }
    /* probers */
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/test/probers.tsv", 160);
    if (pk_slurp(path, big, sizeof big) > 0) {
        char *line = big;
        for (char *q = big; *q; q++) if (*q == '\n') {
            *q = 0; char *f[3];
            if (fields(line, f) >= 2) { int i = tname(f[0]); if (i >= 0) TN[i].asked = (int)pk_atol(f[1]); }
            line = q + 1;
        }
    }
    (void)tmp;
}
/* a catch counts for a test name while that name was on air (+2 min grace) */
static void score_test(void) {
    long t = now();
    for (int i = 0; i < ntn; i++) { TN[i].air = 0; TN[i].clients = 0; }
    for (int r = 0; r < ntr; r++) TN[TR[r].t].air += (TR[r].b ? TR[r].b : t) - TR[r].a;
    static unsigned char hit[MAXT][MAXM / 8];
    for (int i = 0; i < ntn; i++) for (int j = 0; j < MAXM / 8; j++) hit[i][j] = 0;
    for (int c = 0; c < nc; c++) {
        for (int r = 0; r < ntr; r++) {
            if (TN[TR[r].t].s != C[c].s) continue;
            long b = TR[r].b ? TR[r].b + 120 : t + 120;
            if (C[c].t >= TR[r].a && C[c].t <= b) {
                int i = TR[r].t, m = C[c].m;
                if (!(hit[i][m >> 3] & (1 << (m & 7)))) { hit[i][m >> 3] |= (unsigned char)(1 << (m & 7)); TN[i].clients++; }
                break;
            }
        }
    }
    for (int i = 0; i < ntn; i++) { TN[i].clients10 = TN[i].air > 0 ? TN[i].clients * 36000L / TN[i].air : 0; trank[i] = i; }
    for (int i = 1; i < ntn; i++) {
        int v = trank[i], j = i;
        while (j) {
            int a = trank[j - 1];
            int before = TN[v].clients10 != TN[a].clients10 ? TN[v].clients10 > TN[a].clients10 : TN[v].asked > TN[a].asked;
            if (!before) break;
            trank[j] = trank[j - 1]; j--;
        }
        trank[j] = v;
    }
}
static const char *mins(long s) { static char b[16]; char x[12]; pk_cpy(b, pk_itoa(s / 60, x), 16); pk_cat(b, "m", 16); return b; }

/* last.txt: list, on-air-only (0/1) and mode (all/rounds) of the last test, preselected */
static void load_last(void) {
    char path[160];
    if (!A_LAB) return;
    pk_cpy(path, A_LAB, 160); pk_cat(path, "/last.txt", 160);
    if (pk_slurp(path, big, sizeof big) <= 0) return;
    char *nl = big; while (*nl && *nl != '\n') nl++;
    int more = *nl == '\n'; *nl = 0;
    for (int i = 0; i < nlists; i++) if (pk_eq(lists[i], big)) lsel = i + NSW;
    if (more && nl[1] == '1') nomimic = 1;
    if (more && nl[1] && nl[2] == '\n' && nl[3] == 'r') allmode = 0;
}

static void draw_lists(void) {
    pk_text(6, 26, "Test runs while Lure Lab is open (max 4 h)", C_MID, 1);
    if (!nlists) {
        pk_text_c(240, 84, "NO LISTS YET", C_GREEN, 2);
        pk_text_c(240, 124, "One SSID per line, saved as", C_DIM, 1);
        pk_text_c(240, 142, "/root/loot/lurelab/lists/<name>.txt", C_MID, 1);
    }
    if (lsel > nlists + NSW - 1) lsel = nlists + NSW - 1;
    for (int w = 0; w < NSW; w++) {
        int on = lsel == w, y = 46 + w * 18;
        if (on) { pk_rect(0, y - 1, PK_W, 17, C_SEL); pk_rect(0, y - 1, 3, 17, C_GREEN); }
        pk_text(14, y, w == 0 ? "MODE" : "JOINABLE during the test", on ? C_WHITE : C_MID, 1);
        int hot = w == 0 ? allmode : nomimic;
        const char *v = w == 0 ? (allmode ? "ALL AT ONCE" : "10 MIN ROUNDS") : (nomimic ? "ON AIR ONLY" : "ALL");
        pk_box(474 - pk_chars(v) * 8 - 12, y - 1, pk_chars(v) * 8 + 12, 16, hot ? C_AMBER : C_DIM);
        pk_text_r(468, y, v, hot ? C_AMBER : C_DIM, 1);
    }
    pk_dots(0, 83, PK_W, 2, C_FAINT);
    int sel = lsel - NSW;
    int first = sel < 6 ? 0 : sel - 5;
    for (int r = 0; r < 6 && first + r < nlists; r++) {
        int k = first + r, y = 88 + r * 18, on = k == sel;
        if (on) { pk_rect(0, y - 1, PK_W, 17, C_SEL); pk_rect(0, y - 1, 3, 17, C_GREEN); }
        pk_text_n(14, y, lists[k], on ? C_WHITE : C_GREEN, 1, 40);
        char c[24]; char x[12]; pk_cpy(c, pk_itoa(listn[k], x), 24); pk_cat(c, listn[k] == 1 ? " name" : " names", 24);
        pk_text_r(474, y, c, C_DIM, 1);
    }
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    if (nlists) { x += arrows(x, 206, 1, "select"); x += key(x, 206, "A", C_GREEN, lsel < NSW ? "switch" : "start test"); }
    key(x, 206, "B", C_RED, "board");
}

static void draw_test(void) {
    if (picking || !tstatus[0]) { draw_lists(); return; }
    int running = pk_eq(tstatus, "running");
    long t = now();
    /* status line */
    int x = 6;
    if (running) {
        x += pk_text(x, 26, "ROUND ", C_DIM, 1); x += pk_text(x, 26, num(tround), C_GREEN, 1);
        x += pk_text(x, 26, "/", C_DIM, 1); x += pk_text(x, 26, num(trounds), C_GREEN, 1) + 14;
        long left = tends - t; if (left < 0) left = 0;
        x += pk_text(x, 26, span(left), C_AMBER, 1); pk_text(x + 8, 26, "left", C_DIM, 1);
        int w = 468; long tot = tends - tstart > 0 ? tends - tstart : 1, done = t - tstart; if (done > tot) done = tot;
        pk_rect(6, 44, w, 3, C_FAINT); pk_rect(6, 44, (int)(w * done / tot), 3, C_AMBER);
    } else {
        x += pk_text(x, 26, pk_eq(tstatus, "done") ? "DONE" : "STOPPED", pk_eq(tstatus, "done") ? C_GREEN : C_RED, 1) + 12;
        x += pk_text(x, 26, span((tends < t ? tends : t) - tstart), C_MID, 1) + 12;
        pk_text_n(x, 26, tlist, C_DIM, 1, 30);
        pk_rect(6, 44, 468, 3, C_FAINT);
    }
    if (pk_eq(tmimic, "off")) pk_text_r(474, 26, "MIMIC OFF: NO JOINS", C_RED, 1);
    else if (pk_eq(tjoin, "onair")) pk_text_r(474, 26, "ON AIR ONLY", C_AMBER, 1);
    /* on air now */
    if (running) {
        if (pk_eq(tmode, "all")) {
            pill(6, 52, "ALL AT ONCE", C_AMBER);
            char c[40]; char x2[12]; pk_cpy(c, pk_itoa(ntn, x2), 40); pk_cat(c, " names on air, side by side", 40);
            pk_text(112, 52, c, C_WHITE, 1);
        } else {
            pill(6, 52, "ON AIR", C_AMBER);
            char air[200] = ""; int n = 0;
            for (int r = 0; r < ntr; r++) if (!TR[r].b) { if (n++) pk_cat(air, ", ", 200); pk_cat(air, S[TN[TR[r].t].s].name, 200); }
            pk_text_n(70, 52, air, C_WHITE, 1, 50);
        }
    } else pk_text(6, 52, "Clients per hour on air decides the ranking.", C_DIM, 1);
    /* results */
    pk_text(6, 74, "#", C_DIM, 1); pk_text(28, 74, "SSID", C_DIM, 1);
    pk_text_r(300, 74, "AIR", C_DIM, 1); pk_text_r(350, 74, "CLNT", C_DIM, 1); pk_text_r(412, 74, "/HOUR", C_DIM, 1); pk_text_r(474, 74, "ASKED", C_DIM, 1);
    pk_dots(0, 91, PK_W, 2, C_FAINT);
    /* row 0 is the action button, then the names */
    int rows = 6, n = ntn + 1;
    if (tsel >= n) tsel = n - 1;
    int first = tsel < rows ? 0 : tsel - rows + 1;
    long best = ntn ? TN[trank[0]].clients10 : 0;
    for (int r = 0; r < rows && first + r < n; r++) {
        int k = first + r, y = 94 + r * 17;
        if (k == 0) {
            const char *lab = running ? "STOP TEST" : "NEW TEST";
            int on = tsel == 0, w = pk_chars(lab) * 8 + 20;
            if (on) pk_rect(6, y - 1, w, 16, running ? C_RED : C_GREEN); else pk_box(6, y - 1, w, 16, running ? C_RED : C_GREEN);
            pk_text(16, y - 1, lab, on ? C_BLACK : (running ? C_RED : C_GREEN), 1);
            continue;
        }
        int i = trank[k - 1], on = tsel == k;
        int win = best > 0 && TN[i].clients10 == best;
        if (on) { pk_rect(0, y - 1, PK_W, 17, C_SEL); pk_rect(0, y - 1, 3, 17, C_GREEN); }
        pk_color fg = win ? C_AMBER : on ? C_WHITE : C_GREEN;
        pk_text_r(22, y, num(k), on ? C_GREEN : C_DIM, 1);
        pk_text_n(28, y, S[TN[i].s].name, fg, 1, 28);
        pk_text_r(300, y, TN[i].air ? mins(TN[i].air) : "-", C_MID, 1);
        pk_text_r(350, y, num(TN[i].clients), TN[i].clients ? fg : C_DIM, 1);
        pk_text_r(412, y, TN[i].air ? rate(TN[i].clients10) : "-", TN[i].clients ? fg : C_DIM, 1);
        pk_text_r(474, y, num(TN[i].asked), TN[i].asked ? C_CYAN : C_DIM, 1);
    }
    pk_hline(0, 203, PK_W, C_FAINT);
    x = 6;
    x += arrows(x, 206, 1, "select");
    if (tsel == 0) x += key(x, 206, "A", running ? C_RED : C_GREEN, running ? "stop" : "new test");
    else if (!running) x += key(x, 206, "A", C_GREEN, "add to pool");
    x += arrows(x, 206, 0, "view");
    if (x < 400) key(x, 206, "B", C_RED, "board");
}

static void draw_key(void) {
    for (int k = 0; k < 5; k++) {
        int y = 28 + k * 21;
        tagpill(6, y, k);
        pk_text(52, y, TAGHELP[k], C_GREEN, 1);
    }
    pk_hline(6, 136, 468, C_FAINT);
    pk_text(6, 142, "CLNT", C_MID, 1); pk_text(52, 142, "different clients that joined it", C_DIM, 1);
    pk_text(6, 160, "HITS", C_MID, 1); pk_text(52, 160, "joins in total (one client can join often)", C_DIM, 1);
    pk_text(6, 178, "/DAY", C_MID, 1); pk_text(52, 178, "clients per day since it entered the pool", C_DIM, 1);
    pk_hline(0, 203, PK_W, C_FAINT);
    int x = 6;
    x += arrows(x, 206, 0, "view"); key(x, 206, "B", C_RED, "board");
}

static void draw(void) {
    pk_clear(C_BG);
    topbar();
    if (view == V_BOARD) { draw_board(); bottombar(V_BOARD); }
    else if (view == V_DETAIL) draw_detail();
    else if (view == V_LIVE) draw_live();
    else if (view == V_TEST) draw_test();
    else if (view == V_KEY) draw_key();
    else draw_prune();
    pk_scanlines(225);
    pk_present();
}

static int act_drop_one(void) {
    Ssid *s = &S[order[sel]];
    char out[128] = "DROP\n"; pk_cat(out, s->name, 128); pk_cat(out, "\n", 128);
    pk_spit(A_OUT, out); return 10;
}
static int act_add_one(void) {
    Ssid *s = &S[order[sel]];
    char out[128] = "ADD\n"; pk_cat(out, s->name, 128); pk_cat(out, "\n", 128);
    pk_spit(A_OUT, out); return 11;
}
static int act_prune(void) {
    static char out[MAXS * 72 + 8]; int any = 0;
    pk_cpy(out, "DROP\n", sizeof out);
    for (int k = 0; k < ncand; k++) if (S[cand[k]].pick) { pk_cat(out, S[cand[k]].name, sizeof out); pk_cat(out, "\n", sizeof out); any = 1; }
    if (!any) return 0;
    pk_spit(A_OUT, out); return 10;
}

int pk_main(int argc, char **argv) {
    if (argc < 7) { pk_write(2, "usage: lurelab-ui history live pool out tz now\n", 47); return 2; }
    A_HIST = argv[1]; A_LIVE = argv[2]; A_POOL = argv[3]; A_OUT = argv[4];
    TZ = pk_atol(argv[5]); NOW_FIX = pk_atol(argv[6]);
    if (argc > 7) view = (int)pk_atol(argv[7]);
    if (view == V_PICK) { view = V_TEST; picking = 1; lsel = NSW; }
    pk_init();
    if (argc > 8 && argv[8][0]) splash(argv[8]);
    if (argc > 9 && argv[9][0]) A_LAB = argv[9];
    if (argc > 10 && argv[10][0]) A_BYE = argv[10];
    long n = pk_slurp(A_HIST, big, sizeof big);
    if (n > 0) load_catches(big, n, 0, 0);
    load_pool();
    load_test();
    if (picking) load_last();
    score();
    score_test();
    long next_poll = 0, last_draw = 0;
    int dirty = 1;
    for (;;) {
        long ms = pk_ms();
        if (ms >= next_poll) {
            int before = nc;
            if (poll_live()) {
                score();
                if (now() - C[nc - 1].t < 120) { flash_s = C[nc - 1].s; flash_m = C[nc - 1].m; flash_t = C[nc - 1].t; flash_until = ms + 4000; }
            }
            (void)before;
            load_test(); score_test();
            next_poll = ms + 1000; dirty = 1;
        }
        int anim = (flash_until && ms < flash_until) || view == V_LIVE;
        if (dirty || anim || ms - last_draw > 1000) { draw(); last_draw = ms; dirty = 0; }
        int k = pk_wait(anim ? 70 : 400);
        if (!k) continue;
        dirty = 1;
        if (view == V_TEST && (picking || !tstatus[0]) && nlists) {
            if (k == PK_UP && lsel > 0) { lsel--; continue; }
            if (k == PK_DOWN && lsel < nlists + NSW - 1) { lsel++; continue; }
            if (k == PK_A && lsel == 0) { allmode = !allmode; continue; }
            if (k == PK_A && lsel == 1) { nomimic = !nomimic; continue; }
            if (k == PK_A) {
                static char out[120]; pk_cpy(out, "START\n", 120); pk_cat(out, lists[lsel - NSW], 120);
                pk_cat(out, nomimic ? "\n1\n" : "\n0\n", 120); pk_cat(out, allmode ? "all\n" : "rounds\n", 120);
                pk_spit(A_OUT, out); return 12;
            }
        }
        if (view == V_TEST && (picking || !tstatus[0]) && k == PK_B) { picking = 0; view = V_BOARD; continue; }
        if (view == V_TEST && !picking && tstatus[0]) {
            if (k == PK_UP && tsel > 0) { tsel--; continue; }
            if (k == PK_DOWN && tsel < ntn) { tsel++; continue; }
            if (k == PK_A && tsel == 0) {
                if (pk_eq(tstatus, "running")) { pk_spit(A_OUT, "STOP\n"); return 13; }
                picking = 1; lsel = NSW; continue;
            }
            if (k == PK_A && tsel > 0 && !pk_eq(tstatus, "running")) {
                static char out[120]; pk_cpy(out, "ADD\n", 120); pk_cat(out, S[TN[trank[tsel - 1]].s].name, 120); pk_cat(out, "\n", 120);
                pk_spit(A_OUT, out); return 11;
            }
        }
        if (view == V_TEST && k == PK_B) { view = V_BOARD; continue; }
        if (view != V_DETAIL && (k == PK_LEFT || k == PK_RIGHT)) { view = (view + (k == PK_RIGHT ? 1 : NTABS - 1)) % NTABS; continue; }
        if (view == V_KEY) { if (k == PK_B) view = V_BOARD; continue; }
        if (view == V_BOARD) {
            if (k == PK_UP && sel > 0) sel--;
            else if (k == PK_DOWN && sel < nord - 1) sel++;
            else if (k == PK_A && nord) view = V_DETAIL;
            else if (k == PK_B) { if (A_BYE) splash(A_BYE); return 0; }
            else if (k == PK_RIGHT) view = V_LIVE;
            else if (k == PK_LEFT) view = V_PRUNE;
        } else if (view == V_DETAIL) {
            Ssid *s = &S[order[sel]];
            if (k == PK_B) view = V_BOARD;
            else if (k == PK_A && s->inpool) return act_drop_one();
            else if (k == PK_A && s->catches) return act_add_one();
            else if (k == PK_UP && sel > 0) sel--;
            else if (k == PK_DOWN && sel < nord - 1) sel++;
        } else if (view == V_LIVE) {
            if (k == PK_B) view = V_BOARD;
            else if (k == PK_RIGHT) view = V_PRUNE;
            else if (k == PK_LEFT) view = V_BOARD;
        } else {
            if (k == PK_B) view = V_BOARD;
            else if (k == PK_RIGHT) view = V_BOARD;
            else if (k == PK_LEFT) view = V_LIVE;
            else if (k == PK_UP && psel > 0) psel--;
            else if (k == PK_DOWN && psel < ncand) psel++;
            else if (k == PK_A && ncand) {
                if (psel < ncand) S[cand[psel]].pick ^= 1;
                else { int r = act_prune(); if (r) return r; }
            }
        }
    }
}
