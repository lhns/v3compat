/* lab: an empty client whose blocks cost what the client's helper blocks cost to build: 40 meta instructions
 * (spill-slot saves and restores of rax) at the start, translations stored. */
#include "dr_api.h"
static dr_emit_flags_t bb(void *dc, void *tag, instrlist_t *ilist, bool for_trace, bool translating) {
    (void)tag; (void)for_trace;
    instr_t *first = instrlist_first(ilist);
    for (int i = 0; i < 20; i++) {
        dr_save_reg(dc, ilist, first, DR_REG_RAX, SPILL_SLOT_1);
        dr_restore_reg(dc, ilist, first, DR_REG_RAX, SPILL_SLOT_1);
    }
    return translating ? DR_EMIT_DEFAULT : DR_EMIT_STORE_TRANSLATIONS;
}
DR_EXPORT void dr_client_main(client_id_t id, int argc, const char *argv[]) {
    (void)id; (void)argc; (void)argv;
    dr_register_bb_event(bb);
}
