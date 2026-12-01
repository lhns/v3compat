# 0007: Hot operations inline in Phase 1; the helper boundary

## Status
Accepted, 2026-11-04. Amends [0005](0005-avxemu-core-as-helpers.md): helpers no longer cover everything.

## Context
Sending every instruction the CPU lacks to a helper cannot meet Phase 1's target. Reading and writing the mcontext in
a clean call costs about 490 ns per operation on the target CPU, and a raw-TLS frame about 80 ns. A database's compute
query can execute a hundred million such operations, nearly all of them a few lane-wise ones.

## Decision
Four paths, chosen per form:

- **Inline**, in two 128-bit halves, for the lane-wise operations measurement shows dominate. Forms join on evidence.
- **Native substitution**, for forms AVX1 has under another opcode with the same semantics and faults.
- **Frame helpers**, for all other vector forms: operands are copied to raw TLS, and a helper with no mcontext computes.
- **Mcontext helpers**, for rare forms that write flags or several registers.

Every path commits last or is one instruction. Each inline form must match its helper in the semantic suite. No path
uses flag liveness: inline sequences leave flags alone, as DynamoRIO's flag table overstates writes.

## Consequences
Two implementations of the hot forms, which the suite compares on every run. Scratch ymm registers are saved in TLS, which
must stay 32-byte aligned for speed. Refused forms stop the program with exit status 86.

## Amendment, 2026-11-05
The scalar `rorx`, `andn`, `mulx` and `movbe` (load; the store already was) are inline too: a clean call costs far more than the operation, whatever the program's mix. Flags are not left to liveness: `rorx` and `mulx` clobber them, so each saves them with `lahf`/`seto` into raw TLS and restores them after, always; `andn` needs no save as `and` writes the flags it defines.

## Amendment, 2026-11-05
The AVX2 gathers are a fifth path, inline and unrolled per element, because avxemu's archive never touches memory. They are
the exception to "commits last": each active element is loaded (the only faulting instruction), stored to the TLS frame,
and dst and mask are rewritten from the frame, so a fault leaves the elements before it done and restartable, as on
hardware. Flags and scratch GPRs are saved and restored like `rorx`. Unprocessed mask elements keep their value, as on AMD
(avxemu's `docs/vendor-differences.md`).

Segments: memory operands with `fs:` or `gs:` (absolute, base, index forms) are rewritten with the application's segment base from `dr_insert_get_seg_base`, as `fs:` already was; an `fs:`/`gs:` operand with a 32-bit address (0x67) or rip-relative is refused (exit 86). The application's gs base is 0: a program that sets it (`arch_prctl(ARCH_SET_GS)`) crashes under DynamoRIO itself.

## Amendment, 2026-11-12
`shlx`, `shrx`, `sarx`, `bzhi`, `tzcnt` and `lzcnt` are inline too, chosen by executed counts in duckdb. The shifts save the flags like `rorx`; `bzhi`, `tzcnt` and `lzcnt` branch on the zero or out-of-width case and write only flags the instruction defines (the undefined AF and PF follow the sequence, as for `andn`). `bextr`, `blsi`/`blsr`/`blsmsk`, `pdep` and `pext` stay on the helper: too rare to pay.

## Amendment, 2026-11-12 (2)
Vector forms by the same counts: `vpand`, `vpor`, `vpxor` and `vpandn` on ymm are substituted by `vandps`, `vorps`, `vxorps` and `vandnps` (same bits, same faults). The lane-wise add, subtract, compare, min, max, multiply-low, `vpshufb` and shift forms join the two-half inline path; `vpmovzx`/`vpmovsx`, `vpbroadcastb/w/d/q` (register source) and `vpabs` get their own two-half sequence, and narrow memory sources read exactly their width. Lane-crossing forms (`vpermd`, `vpermq`, `vpermpd`), `vpmovmskb` and `vpshufd` stay on the helper.

## Amendment, 2026-11-12 (3)
Chosen by what still reaches a helper (counted in the helpers; executed counts include inline forms): broadcasts to an xmm
destination, `vpmovmskb`, `vpshufd`/`vpshufhw`/`vpshuflw`, `vpermq`/`vpermpd` and `vpermd`/`vpermps` are inline too. The
lane-crossing ones are built from AVX1's in-lane permutes, `vperm2f128` and blends, which move bits and do no FP arithmetic;
`vpmovmskb` joins its halves in an xmm, so no flag changes.

## Amendment, 2026-11-12 (4)
Frame helpers leave DynamoRIO's clean call. The fragment moves rsp to a per-thread helper stack and calls a thunk that saves
only what the helper may clobber under the SysV ABI (rax, rcx, rdx, rsi, rdi, r8-r11, all 16 ymm, the flags) and clears DF.
rsp is the only application state that differs in the fragment meanwhile, and the restore event puts it back; in the thunk,
as in a clean callee, DynamoRIO defers signals. Mcontext helpers, `cpuid` and refusals keep the clean call.

## Amendment, 2026-11-15
Every expansion starts with an application `nop` translated to the emulated instruction's address: DynamoRIO resumes
a sandboxed block after a store that changed it at the next application instruction left in it, which must be the
emulated one.

## Amendment, 2026-11-30
The scalar FMA forms (`vf{,n}m{add,sub}{132,213,231}{sd,ss}`, xmm destination) have an inline fast path: Java's `Math.fma` and
scalar kernels spent 40-180 ns per call in the frame helper. avxemu's hardware kernel (`hw_pair_d`, `hw_pair_s`, with its
proofs) is run on element 0 with scalar SSE operations, after a check on bit patterns that MXCSR is all masked, round to nearest
with PE already set (so the sequence cannot change it, as silicon would not) and that the operands are in the proven ranges.
A form the kernel cannot prove goes to the frame helper, from the same site: staging is shared, and a site reloads its saved
state once, at the join after both paths, which `event_restore`'s linear scan needs. `V3COMPAT_HELPERS_ONLY=1` keeps the
helper. Packed forms and `vfmaddsub`/`vfmsubadd` stay on the helper.
The inline site is about 1 KB of code, and DynamoRIO's limit for one block is 64 KB (a fragment's size is 16 bits): 170 scalar
FMAs in one block (`test/block_end.c`) overflow it. A block therefore gets at most `FMA_SITES_PER_BB` (16) inline sites; the
rest of its scalar FMAs use the helper as before.
