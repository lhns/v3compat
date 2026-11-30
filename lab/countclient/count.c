/* Counts blocks and traces DynamoRIO builds, split by file-backed module against other memory. */
#include "dr_api.h"
static int bb_mod, bb_anon, tr, xl, app_instrs_mod, app_instrs_anon;
static void *lock;
/* Distinct non-module tags, to tell rebuilds (flushes) from new code: open addressing, 2^23 slots. */
#define NSLOT (1u << 23)
static ptr_uint_t *slots;
static int distinct_anon, rebuilt_anon;
static void see(ptr_uint_t t) {
    uint h = (uint)((t * 0x9E3779B97F4A7C15ULL) >> 41) & (NSLOT - 1);
    while (slots[h] != 0 && slots[h] != t) h = (h + 1) & (NSLOT - 1);
    if (slots[h] == t) rebuilt_anon++; else { slots[h] = t; distinct_anon++; }
}
static dr_emit_flags_t bb(void *dc, void *tag, instrlist_t *il, bool for_trace, bool translating) {
    if (translating) { dr_mutex_lock(lock); xl++; dr_mutex_unlock(lock); return DR_EMIT_DEFAULT; }
    if (for_trace) return DR_EMIT_DEFAULT;
    int n = 0;
    for (instr_t *in = instrlist_first_app(il); in != NULL; in = instr_get_next_app(in)) n++;
    module_data_t *m = dr_lookup_module((byte *)tag);
    dr_mutex_lock(lock);
    if (m != NULL) { bb_mod++; app_instrs_mod += n; } else { bb_anon++; app_instrs_anon += n; see((ptr_uint_t)tag); }
    dr_mutex_unlock(lock);
    if (m != NULL) dr_free_module_data(m);
    return DR_EMIT_DEFAULT;
}
static dr_emit_flags_t trace(void *dc, void *tag, instrlist_t *il, bool translating) {
    if (!translating) { dr_mutex_lock(lock); tr++; dr_mutex_unlock(lock); }
    return DR_EMIT_DEFAULT;
}
static void ex(void) {
    dr_fprintf(STDERR, "COUNT bb_module=%d bb_other=%d instr_module=%d instr_other=%d traces=%d retranslations=%d"
               " other_distinct=%d other_rebuilt=%d\n",
               bb_mod, bb_anon, app_instrs_mod, app_instrs_anon, tr, xl, distinct_anon, rebuilt_anon);
    dr_mutex_destroy(lock);
}
DR_EXPORT void dr_client_main(client_id_t id, int argc, const char *argv[]) {
    lock = dr_mutex_create();
    slots = dr_raw_mem_alloc(NSLOT * sizeof(*slots), DR_MEMPROT_READ | DR_MEMPROT_WRITE, NULL);
    dr_register_bb_event(bb);
    dr_register_trace_event(trace);
    dr_register_exit_event(ex);
}
