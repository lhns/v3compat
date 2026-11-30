/* What may run: docs/plan.md "Translation rules", list in allowlist.inc, built by test/allow/gen.py. */
#ifndef V3COMPAT_ALLOW_H
#define V3COMPAT_ALLOW_H
#include "dr_api.h"

/* Classes the CPU lacks on AVX-only parts; C_N: none of them. */
enum cls { C_AVX2, C_FMA, C_BMI, C_LZCNT, C_TZCNT, C_MOVBE, C_INSTRS, C_N };
int classify(void *dc, instr_t *in);
/* EVEX (AVX-512) is never emulated: it is refused. */
bool instr_is_evex_encoded(void *dc, instr_t *in);

/* Encoding bits that can change meaning, in the order the key's text names them. */
enum { AB_66 = 1, AB_F2 = 2, AB_F3 = 4, AB_LOCK = 8, AB_REXW = 16, AB_REXB = 32, AB_VEX = 64, AB_W = 128, AB_L = 256 };
uint allow_bits(void *dc, instr_t *in);

#define ALLOW_TEXT_MAX 256
/* DR opcode, the encoding bits that can change meaning, operand classes. Fills text; returns its hash. */
uint64 allow_key(void *dc, instr_t *in, char *text);
/* On the emulated list, or else on the native one? */
bool allow_listed(uint64 key, bool emulated);
/* allow_listed(allow_key(...), emulated), with listed shapes cached per thread; text is filled when not listed. */
bool allow_check(void *dc, instr_t *in, bool emulated, char *text);
bool allow_init(void);
#endif
