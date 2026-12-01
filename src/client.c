/* v3compat DynamoRIO client: finds what the CPU lacks and has it replaced (expand.c). */
#include "dr_api.h"
#include "drmgr.h"
#include "allow.h"
#include "expand.h"
#include "execpolicy.h"
#include "str.h"

static const char *const cls_name[C_N] = {"avx2", "fma", "bmi", "lzcnt", "tzcnt", "movbe", "instrs"};
static uint64 counts[C_N];

enum { SIGILL_NUM = 4 }; /* no libc headers in the client */
static bool stats_on, audit_on;

/* Executed counts: a block's static class totals are added by a clean call at its entry. */
static void add_count(int c, int n) { __atomic_add_fetch(&counts[c], (uint64)n, __ATOMIC_RELAXED); }
/* Executed count per DR opcode of the classes the CPU lacks. */
static uint64 op_counts[OP_LAST];
static void add_op(int op) { __atomic_add_fetch(&op_counts[op], 1, __ATOMIC_RELAXED); }

/* Address ranges of the modules whose load event has run, for a lookup per block without dr_lookup_module's copy of
 * the module's data (heap allocations under a global lock). Removed at the unload event, which DR sends before the
 * unmap, so no other code can be mapped at a listed range. A block in a module whose load event is still running in
 * another thread is taken as outside modules: it stores its translations, which is correct anywhere (and the
 * translation cache does not cache it). Asking dr_lookup_module on a miss instead cost javac 1-2%: most of its blocks
 * are JIT code, outside every module. */
typedef struct { app_pc start, end, base; } range_t;
static range_t *ranges;
static uint n_ranges, cap_ranges;
static void *ranges_lock;

static void range_add(app_pc start, app_pc end, app_pc base) {
    if (n_ranges == cap_ranges) {
        uint cap = cap_ranges ? cap_ranges * 2 : 64;
        range_t *r = dr_global_alloc(cap * sizeof *r);
        for (uint i = 0; i < n_ranges; i++) r[i] = ranges[i];
        if (ranges) dr_global_free(ranges, cap_ranges * sizeof *r);
        ranges = r; cap_ranges = cap;
    }
    uint i = n_ranges++;
    for (; i > 0 && ranges[i - 1].start > start; i--) ranges[i] = ranges[i - 1];
    ranges[i] = (range_t){start, end, base};
}

static void event_module_load(void *dc, const module_data_t *m, bool loaded) {
    (void)dc; (void)loaded;
    dr_rwlock_write_lock(ranges_lock);
    if (m->contiguous) range_add(m->start, m->end, m->start);
    else for (uint i = 0; i < m->num_segments; i++) range_add(m->segments[i].start, m->segments[i].end, m->start);
    dr_rwlock_write_unlock(ranges_lock);
}

static void event_module_unload(void *dc, const module_data_t *m) {
    (void)dc;
    dr_rwlock_write_lock(ranges_lock);
    uint k = 0;
    for (uint i = 0; i < n_ranges; i++) if (ranges[i].base != m->start) ranges[k++] = ranges[i];
    n_ranges = k;
    dr_rwlock_write_unlock(ranges_lock);
}

static bool in_module(app_pc pc) {
    dr_rwlock_read_lock(ranges_lock);
    uint lo = 0, hi = n_ranges;
    while (lo < hi) { uint m = (lo + hi) / 2; if (ranges[m].start <= pc) lo = m + 1; else hi = m; }
    bool hit = lo > 0 && pc < ranges[lo - 1].end;
    dr_rwlock_read_unlock(ranges_lock);
    return hit;
}

static dr_emit_flags_t event_app2app(void *drcontext, void *tag, instrlist_t *bb, bool for_trace,
                                     bool translating) {
    /* Runs when translating too: DR maps PCs through the list, so it must come out the same. */
    (void)for_trace;
    int n[C_N] = {0};
    int fma_sites = FMA_SITES_PER_BB;
    instr_t *next;
    for (instr_t *in = instrlist_first_app(bb); in != NULL; in = next) {
        next = instr_get_next_app(in);
        int c = classify(drcontext, in);
        /* cpuid is translated whatever its shape. Off the list means refused when executed, not now:
         * a form on a path never taken must not stop the program. */
        char text[ALLOW_TEXT_MAX];
        if (instr_get_opcode(in) != OP_cpuid && !allow_listed(allow_key(drcontext, in, text), c != C_N)) {
            if (audit_on) {
                dr_fprintf(STDERR, "v3compat: audit %s at %p\n", text, instr_get_app_pc(in));
                if (c == C_N) continue;
            } else {
                expand_refuse(drcontext, bb, in);
                continue;
            }
        }
        if (stats_on) {
            if (c != C_N) {
                n[c]++;
                dr_insert_clean_call(drcontext, bb, in, (void *)add_op, false, 1,
                                     OPND_CREATE_INT32(instr_get_opcode(in)));
            }
            n[C_INSTRS]++;
        }
        expand_instr(drcontext, bb, in, c != C_N, &fma_sites);
    }
    for (int c = 0; c < C_N; c++)
        if (n[c] != 0)
            dr_insert_clean_call(drcontext, bb, instrlist_first(bb), (void *)add_count, false, 2,
                                 OPND_CREATE_INT32(c), OPND_CREATE_INT32(n[c]));
    /* Outside module images a block flushed while a thread is inside it can rebuild differently (code rewritten, or
     * its next page sandboxed since), and a fault there gets a wrong pc (plan.md, "Flushed blocks whose code
     * changed"). A translation stored at emit is never rebuilt. */
    if (translating) return DR_EMIT_DEFAULT;
    return in_module(tag) ? DR_EMIT_DEFAULT : DR_EMIT_STORE_TRANSLATIONS;
}

/* DR stops a block at bytes it cannot decode and raises SIGILL there: the list cannot see them, and
 * the program would die of a signal, so this is where they are refused. A decoded form's SIGILL (ud2)
 * is the program's own. */
static dr_signal_action_t event_signal(void *drcontext, dr_siginfo_t *info) {
    if (info->sig != SIGILL_NUM || info->mcontext == NULL) return DR_SIGNAL_DELIVER;
    instr_t in;
    instr_init(drcontext, &in);
    bool known = decode(drcontext, info->mcontext->pc, &in) != NULL && instr_valid(&in);
    instr_free(drcontext, &in);
    if (known) return DR_SIGNAL_DELIVER;
    dr_fprintf(STDERR, "v3compat: refusing undecodable instruction at %p\n", info->mcontext->pc);
    dr_exit_process(V3COMPAT_REFUSED);
    return DR_SIGNAL_DELIVER;
}

static void event_exit(void) {
    if (stats_on) {
        dr_fprintf(STDERR, "v3compat: stats pid=%d", (int)dr_get_process_id());
        for (int i = 0; i < C_N; i++) dr_fprintf(STDERR, " %s=%llu", cls_name[i], (unsigned long long)counts[i]);
        dr_fprintf(STDERR, "\n");
        for (int op = 0; op < OP_LAST; op++)
            if (op_counts[op] != 0)
                dr_fprintf(STDERR, "v3compat: op %s %llu\n", decode_opcode_name(op),
                           (unsigned long long)op_counts[op]);
    }
    expand_exit();
    if (ranges) dr_global_free(ranges, cap_ranges * sizeof *ranges);
    dr_rwlock_destroy(ranges_lock);
    drmgr_exit();
}

DR_EXPORT void dr_client_main(client_id_t id, int argc, const char *argv[]) {
    (void)id;
    dr_set_client_name("v3compat", "https://github.com/lhns/v3compat");
    if (!drmgr_init()) return;
    /* The launcher turns V3COMPAT_STATS=1, V3COMPAT_HELPERS_ONLY=1 and V3COMPAT_AUDIT=1 into -stats, -helpers-only and
     * -audit. */
    bool helpers_only = false;
    for (int i = 1; i < argc; i++) {
        if (starts(argv[i], "-stats")) stats_on = true;
        if (starts(argv[i], "-helpers-only")) helpers_only = true;
        if (starts(argv[i], "-audit")) audit_on = true;
    }
    if (!expand_init(helpers_only)) dr_abort_with_code(V3COMPAT_REFUSED);
    ranges_lock = dr_rwlock_create();
    drmgr_register_module_load_event(event_module_load);
    drmgr_register_module_unload_event(event_module_unload);
    drmgr_register_bb_app2app_event(event_app2app, NULL);
    drmgr_register_signal_event(event_signal);
    if (!exec_policy_init()) dr_abort_with_code(V3COMPAT_REFUSED);
    drmgr_register_exit_event(event_exit);
}
