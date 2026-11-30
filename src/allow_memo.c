/* The allowlist lookup with a per-thread cache of listed shapes; the client only (the standalone tools use allow.c). */
#include "allow.h"
#include "drmgr.h"

/* The listed result per shape, cached per thread. A shape is everything allow_key's text is built from (opcode, the
 * encoding bits, each operand's class) plus whether the form is emulated, so a hit returns what allow_listed would:
 * the key and the list are unchanged (ADR 0008), only the text and its hash are skipped. */
#define SHAPE_MAX 46
#define MEMO_SLOTS 1024
typedef struct { byte len, listed, s[SHAPE_MAX]; } memo_t;
static int memo_idx = -1;

/* Two bytes per operand: its class as put_opnd names it, and the register number or memory size that goes with it. */
static bool shape_opnd(byte **o, const byte *end, opnd_t x) {
    if (*o + 2 > end) return false;
    byte c, v = 0;
    if (opnd_is_reg(x)) {
        reg_id_t r = opnd_get_reg(x);
        if (reg_is_gpr(r)) c = (byte)(1 + opnd_size_in_bytes(reg_get_size(r)));   /* 2, 3, 5, 9 */
        else if (reg_is_strictly_xmm(r)) c = 20;
        else if (reg_is_strictly_ymm(r)) c = 21;
        else if (reg_is_strictly_zmm(r)) c = 22;
        else if (reg_is_opmask(r)) c = 23;
        else if (reg_is_mmx(r)) c = 24;
        else if (reg_is_fp(r)) c = 25;
        else if (reg_is_segment(r)) c = 26;
        else { if (r > 255) return false; c = 27; v = (byte)r; }
    } else if (opnd_is_memory_reference(x)) {
        c = opnd_is_vsib(x) ? 28 : 29;
        if (opnd_get_size(x) > 255) return false;
        v = (byte)opnd_get_size(x);
    } else if (opnd_is_immed(x)) c = 30;
    else if (opnd_is_pc(x) || opnd_is_instr(x)) c = 31;
    else if (opnd_is_far_pc(x) || opnd_is_far_instr(x)) c = 32;
    else c = 33;
    *(*o)++ = c;
    *(*o)++ = v;
    return true;
}

static int shape(void *dc, instr_t *in, bool emulated, byte *s) {
    byte *o = s, *end = s + SHAPE_MAX;
    int op = instr_get_opcode(in), nd = instr_num_dsts(in), ns = instr_num_srcs(in);
    uint b = allow_bits(dc, in);
    if (nd > 255 || ns > 255) return -1;
    *o++ = (byte)op; *o++ = (byte)(op >> 8); *o++ = (byte)b; *o++ = (byte)(b >> 8 | (emulated ? 2 : 0));
    *o++ = (byte)nd; *o++ = (byte)ns;
    for (int i = 0; i < nd; i++) if (!shape_opnd(&o, end, instr_get_dst(in, i))) return -1;
    for (int i = 0; i < ns; i++) if (!shape_opnd(&o, end, instr_get_src(in, i))) return -1;
    return (int)(o - s);
}

bool allow_check(void *dc, instr_t *in, bool emulated, char *text) {
    byte s[SHAPE_MAX];
    int n = memo_idx >= 0 ? shape(dc, in, emulated, s) : -1;
    memo_t *m = NULL;
    if (n > 0) {
        memo_t *t = (memo_t *)drmgr_get_tls_field(dc, memo_idx);
        if (t == NULL) {
            t = dr_thread_alloc(dc, MEMO_SLOTS * sizeof *t);
            for (uint i = 0; i < MEMO_SLOTS; i++) t[i].len = 0;
            drmgr_set_tls_field(dc, memo_idx, t);
        }
        uint64 h = 0x9e3779b97f4a7c15ULL;
        for (int i = 0; i < n; i++) h = (h ^ s[i]) * 0xff51afd7ed558ccdULL;
        m = &t[(h >> 32) & (MEMO_SLOTS - 1)];
        bool same = m->len == n;
        for (int i = 0; same && i < n; i++) same = m->s[i] == s[i];
        if (same && m->listed) {
            char t2[ALLOW_TEXT_MAX];   /* lab only: a hit must agree with the full lookup */
            if (!allow_listed(allow_key(dc, in, t2), emulated)) {
                dr_fprintf(STDERR, "MEMO-MISMATCH %s\n", t2);
                dr_abort();
            }
            return true;
        }
    }
    bool listed = allow_listed(allow_key(dc, in, text), emulated);
    if (m != NULL) {
        m->len = (byte)n;
        m->listed = listed;
        for (int i = 0; i < n; i++) m->s[i] = s[i];
    }
    return listed;
}

static void memo_thread_exit(void *dc) {
    void *t = drmgr_get_tls_field(dc, memo_idx);
    if (t != NULL) dr_thread_free(dc, t, MEMO_SLOTS * sizeof(memo_t));
}

bool allow_init(void) {
    memo_idx = drmgr_register_tls_field();
    return memo_idx >= 0 && drmgr_register_thread_exit_event(memo_thread_exit);
}
