/* The empty client with an exit event: DynamoRIO then synchs every thread before it marks itself exited. */
#include "dr_api.h"
static dr_emit_flags_t bb(void *dc, void *tag, instrlist_t *ilist, bool for_trace, bool translating) {
    (void)dc; (void)tag; (void)ilist; (void)for_trace; (void)translating;
    return DR_EMIT_DEFAULT;
}
static void ex(void) {}
DR_EXPORT void dr_client_main(client_id_t id, int argc, const char *argv[]) {
    (void)id; (void)argc; (void)argv;
    dr_register_bb_event(bb);
    dr_register_exit_event(ex);
}
