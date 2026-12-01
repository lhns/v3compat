/* Replacing the instructions the CPU lacks. See docs/plan.md "Translation rules". */
#ifndef V3COMPAT_EXPAND_H
#define V3COMPAT_EXPAND_H
#include "dr_api.h"

/* Exit status when a program executes an instruction nothing handles (ADR 0001). */
#define V3COMPAT_REFUSED 86

bool expand_init(bool helpers_only);
void expand_exit(void);
/* An inline site is about 1 KB of code and DynamoRIO's limit for one block is 64 KB (a fragment's size is 16 bits): a block
 * of 256 instructions with an FMA in every one (test/block_end.c) overflows it. Past this many sites in a block the
 * helper path is used, as for every other form; the other expansions of a block fit in what is left. */
#define FMA_SITES_PER_BB 16
/* Replaces `in` if this CPU cannot run it; refuses it if `lacked` and nothing handles it. */
void expand_instr(void *dc, instrlist_t *bb, instr_t *in, bool lacked, int *fma_sites);
/* Replaces `in` with a clean exit, status 86, if it is ever executed. */
void expand_refuse(void *dc, instrlist_t *bb, instr_t *in);
#endif
