# Plan

Run x86-64-v3 programs (AVX2, FMA, BMI1, BMI2, LZCNT, MOVBE) on CPUs that have AVX but not AVX2, such as
Ivy Bridge, at close to native speed.

**Status:** Phase 1 met (its compute target excludes startup); Phase 2, speed, in progress. Emulation, the launcher and
exec follow run on DynamoRIO built from our fork. Whole-process time, startup included, is still far from native; see
"Open items". Decisions are in the [ADRs](adr/README.md); this file holds the current state and the numbers behind it.
How to build, test and run labs: [howto.md](howto.md). Taking over: [handover.md](handover.md). What was tried, how it
went and what is next: the [roadmap](roadmap.md).

Claims are tagged: **[measured]** on real hardware, **[source]** read in source or docs, **[memory]** from
memory and unverified, **[estimate]** unmeasured.

## Goal and requirements

In order of priority: correct (a silently wrong result is the worst outcome; a clean refusal beats a guess), complete
(main executable, libraries, `dlopen`, static and musl, Go, JIT, children across `exec`), fast (startup and
near-native speed for code that rarely needs emulation), contained (opt-in per container, native passthrough on capable
hosts, a failure affects one container).

Non-goals: CPUs without AVX, AVX-512, other architectures. If you can, move the workload to an AVX2 host or rebuild it
for x86-64-v2: both are simpler and faster than anything here.

## Why this design

duckdb 2.0.0 on Ivy Bridge, against native on an AVX2 host **[measured]**:

| | `select 42` | Compute query | Peak memory | Follows `exec` |
|---|---|---|---|---|
| Native (AVX2 host) | 0.16 s | 0.59 s | 43 MB | n/a |
| QEMU user 10.0 | 4.7 s | 9.7 s | 180 MB | No, children die with SIGILL |
| Intel SDE 10.13 | 47 s | 60 s | 650 MB | Yes |

The AVXEmu preload patches sites in memory. `lzcnt` and `tzcnt` do not fault here, they silently run as `bsr` and `bsf`,
and it patches them in the main executable only, so in a shared library they return wrong answers. It cannot prove
coverage for libraries or JIT code, and does not reach static binaries **[measured]**. Kernel module, eBPF, seccomp
patching, ahead-of-time rewriting and hypervisor traps were rejected: [ADR 0002](adr/0002-same-isa-binary-translator.md).

## Design

A client on [DynamoRIO](https://github.com/DynamoRIO/dynamorio) decodes code as it first executes, so no metadata is
needed. Instructions the CPU has are copied; the others are expanded or sent to a helper
([ADR 0003](adr/0003-dynamorio-as-the-base.md), [0005](adr/0005-avxemu-core-as-helpers.md),
[0007](adr/0007-hot-ops-inline-in-phase-1.md)).

### Translation rules

As of main. Costs are Ivy Bridge unless noted; GitHub runners show helpers 2-4x cheaper.

| Instruction | Handling | Cost per op |
|---|---|---|
| Hot lane-wise AVX2: add, sub, compare, min, max, `vpmullw`/`vpmulld`/`vpmuludq`, `vpshufb`, shifts; `vpmovzx`/`vpmovsx`, `vpbroadcast` (register source; also to xmm), `vpabs`; `vpermd`/`vpermps`, `vpermq`/`vpermpd`, `vpshufd`/`vpshufhw`/`vpshuflw`, `vpmovmskb` | Inline, two 128-bit halves | 2-5 ns **[measured]**; 2.2 ns for `vpcmpeqd`, `vpmovzxbq`, `vpbroadcastb`, `vpabsd` on EPYC 9V45 |
| Forms AVX1 has under another opcode, including ymm `vpand`/`vpor`/`vpxor`/`vpandn` | Native substitution | Native (`vpand` 0.06 ns **[measured]**) |
| Other vector forms (`vpsllv*`, `vpunpck*`, `vpack*`, ...), FMA | Helper through a raw-TLS frame, no mcontext | 80-90 ns **[measured]**; FMA more, packed FMA less since lhns/avxemu#14 (below) |
| `rorx`, `andn`, `mulx`, `shlx`, `shrx`, `sarx`, `bzhi`, `tzcnt`, `lzcnt`, MOVBE loads and stores | Inline | 0.6-1.7 ns **[measured]** for the shifts, `bzhi`, `tzcnt`, `lzcnt` (Xeon 8573C; 80-85 ns as helpers) |
| `bextr`, `blsi`/`blsr`/`blsmsk`, `pdep`, `pext` | Helper through the mcontext | 320-400 ns **[measured]** |
| AVX2 gathers | Inline, unrolled per element: one real load each, the mask and destination written back per element; also under `V3COMPAT_HELPERS_ONLY=1` | Not measured |
| `cpuid` | Translated to report the emulated CPU | Rare |
| `xgetbv` | Native: AVX2 adds no XCR0 bits | Native |

- **Unknown instructions are refused.** Every translated form is looked up by DR opcode, encoding bits and operand classes
  ([ADR 0008](adr/0008-audited-list-keyed-on-shape.md)); anything off the list exits with status 86 if executed. Evidence and
  exclusions: [allowlist.md](allowlist.md); regenerate with `test/allow/regen.sh`. The lookup costs about 0.25 s of duckdb's
  5.7 s startup **[measured]**. hello, zstd and duckdb's three queries translate no form off the list **[measured]**.
- **Signals** map the code-cache PC back to the application instruction; an expansion must be rewindable or commit last.
- **JIT and self-modifying code**: DynamoRIO write-protects translated pages.
- **Passthrough** on capable hosts keys on a pinned node label, not CPUID: masking CPUID does not disable the silicon, so
  `lzcnt` can change meaning when a VM migrates ([ADR 0004](adr/0004-opt-in-per-container.md)).

Which repo owns what, and where a change goes: [AGENTS.md](../AGENTS.md#which-repo).

The translation cache is built for tests and labs through Phase 2 and not deployed ([ADR 0006](adr/0006-read-only-translation-cache.md),
accepted); its design, what Phase 2 built and the owner's open decisions: [translation-cache.md](translation-cache.md).

## Testing

With a translator every executed instruction passes through it, so tests matter more than the design.

1. **Spec.** Every form generated from XED's tables; CI fails if a form has no status. Of avxemu's 578 forms, 574 are
   tested; the 4 refused are the F16C conversions, which Ivy Bridge has natively. `test/sem/refused.txt` lists the
   tested forms the client still refuses: none, and `semantic-hw` fails if the list is not exact either way.
2. **Decoder.** Differential against a real disassembler.
3. **Semantics.** Differential against real AVX2 silicon, references recorded on AVX2 and replayed on AVX-only CPUs. The
   forms match the references apart from `mem_read` zero-fill. The reference was recorded on AMD EPYC. On Intel Xeon
   8370C (GitHub runners, two machines) all 574 forms of the suite, every case, match it natively, under the client and
   with helpers only, so NaN priority and every other recorded value agree with Intel **[measured]**. lhns/avxemu's
   recording on an older Intel part differs only in a faulting `movbe` store, which the 8370C does as AMD does.
4. **Paths.** In `v3compat` the suite runs through the client on Ivy Bridge with inline expansions on and off.
5. **Process.** Partly built: faults and flags, `test/regstress.c` (with asynchronous signals: `sig`, and `xlsig`, below),
   exec identity, setuid races.
6. **Applications.** duckdb output hashes match native on Ivy Bridge; CI also runs zstd.

Strong evidence, not proof. Keep storage and database primaries off it.

## Measurements

### DynamoRIO 11.3.0 alone, AVX2 runners **[measured]**

| Workload | Native | DynamoRIO | Factor |
|---|---|---|---|
| duckdb `select 42` | 0.036 s | 0.71 s | 19.6x |
| duckdb mixed SQL | 4.74 s | 7.93 s | 1.67x |
| zstd -9 | 1.14 s | 1.31 s | 1.15x (about 1.25x on Ivy Bridge) |
| Plain C benchmark | 1.37 s | 1.82 s | 1.33x (about 1.2x on Ivy Bridge) |
| Node CPU benchmark | 1.13 s | 2.70 s | 2.4x |
| Java CPU benchmark | 0.73 s | 9.51 s | 13x |
| `java -version` | 0.024 s | 2.0 s | 84x |

JVM workloads were out of scope then; they are in scope now ("Open items"). Default Go builds (`GOAMD64=v1`) need no AVX2 and run natively. `-persist` does not
persist a client's blocks and made runs slower (4.5 s against 0.7 s). Density in duckdb: AVX2-only mnemonics 0.016% of
executed instructions, BMI2 about 0.03%. SIGILL round trip in a VM on Ivy Bridge: 12.3 us, 86 us under DynamoRIO.

### Phase 1 results

duckdb's compute query (`select sum(range*range) from range(30000000)`), AMD runner: 1.67G instructions, 135.5M AVX2, of
which `vpaddq`, `vpmuludq`, `vpsrlq`, `vpsllq` are 99.8%. (The first inline set; the lane-wise forms since added were chosen by executed counts in duckdb and zstd.) BMI 0.63M, `lzcnt` 46k, `tzcnt` 11k, FMA none.

Per operation on Ivy Bridge (an empty loop iteration is about 0.5 ns):

| Path | ns per op |
|---|---|
| Inline, register sources | 2.9-3.2 |
| Inline `vpaddq` from memory | 4.9 |
| Inline with the TLS block not 32-byte aligned | 10 |
| Frame helper | 78-94 |
| Mcontext helper (`tzcnt`, since inlined) | 316-402 |
| Clean call reading and writing the mcontext | 466-525 |

duckdb 2.0.0 whole-process wall time, cold; output hashes equal in all columns:

| Query | Native, AMD AVX2 | Client, AMD AVX2 | Client, Ivy Bridge |
|---|---|---|---|
| `select 42` | 0.04 s | 0.92 s | 5.1-5.4 s |
| Compute query | 0.16 s | 1.35 s | 5.9-7.4 s; 10.5 s once |
| Compute query, `threads=1` | | | 6.5 s |
| `varied.sql` (mixed SQL) | 4.56 s | 49 s | 165 s |

Startup is about 5 s of the Ivy Bridge time; the compute query adds about 1.1 s.

### JIT workloads and the performance baseline (2026-11-12)

`bench/` on GitHub runners (EPYC 7763 and Xeon 8370C), every configuration interleaved in one job, median wall,
digests equal native wherever a run succeeded, main before the inline PRs **[measured]**:

| Workload | Native | DynamoRIO alone | Client |
|---|---|---|---|
| Node `bench/jit.js` | 0.93-0.98 s | 4.1-4.5 s | 5.2-6.0 s |
| `node -e 0` / `npm --version` | 0.02 / 0.07 s | 0.46-0.51 s / not measured | 0.73-0.83 / 2.95-3.3 s |
| Java `bench/Bench.java` | 1.15-1.21 s | 17.8-22.8 s | 85-120 s (5 of 9 runs) |
| `java -version` | 0.02-0.03 s | 2.8-3.6 s | 3.7-4.8 s |
| javac (compiling `Bench.java`) | 0.78-0.81 s | 78-93 s | crashes (below) |
| duckdb compute / varied | 0.15-0.17 / 4.8-5.2 s | 0.8-0.9 / 8.4-8.9 s | 1.4-1.7 / 14.9-16.2 s |

- **Two kinds of cost.** Emulation-dense code pays per helper call: Java's bit loop executed 318M `shrx`, 164M `tzcnt`
  and 159M `lzcnt` through the mcontext helper (about 85 ns each on a runner), duckdb's mixed query 649M BMI and 515M
  AVX2. JIT-heavy startup pays DynamoRIO: javac builds 7.9M blocks; 36-52% of its time is the kernel serving
  `/proc/self/maps` reads (814k `read` calls, 148k `mprotect`, 22k signals) and most of the rest is libdynamorio.
  Most of those reads were DynamoRIO toggling its own generated code's protection, fixed in the fork (below, "Gencode
  protection"): javac's reads fell to about 50k, and to about 200 with the new-module check fixed (below).
- **Any client costs 15-45% over DynamoRIO alone** on JIT startup (Node 2.63 to 3.03 s with an empty client, 3.26 s with
  ours): DynamoRIO fully decodes every block for a client. Our own translation work is about 3% of samples.
  `-fast_client_decode` is internal and does not allow changing app code. The launcher's options make no difference.
- **Node's v3 forms come from glibc's AVX2 string routines**, not V8 (turning V8's v3 flags off changes no count).
- **FMA** through the helper, with avxemu's integer fast path for round to nearest with normal operands and result
  (lhns/avxemu#11) **[measured]**, EPYC 9V74, one interleaved job against the previous pin, ns/op: `vfmadd231ss` 76 to 37,
  `sd` 68 to 42, `ps`/`pd` xmm 279 to 72 and 136 to 60, `ps`/`pd` ymm 351 to 91 and 171 to 78; dgemm 0.78 to 0.39 s, sgemm
  0.79 to 0.26 s, Horner 0.19 to 0.11 s; Java's `Math.fma` round 593 to 375 ms (9V74), 455 to 270 ms (9V45). The lean
  call (#39) takes scalar FMA another 205 to 90 ns on EPYC 7763. Only `Math.fma` in Java hit it among the workloads (65M).
- **Packed FMA** (ps/pd, xmm and ymm) now tries a native SSE kernel, taken only for lanes where an error-free check proves
  the fused result (round to nearest, exceptions masked); other lanes use the exact per-lane code (lhns/avxemu#14).
  **[measured]** new/base time ratios, interleaved, 8/8 ok per job, checksums equal native (labs `lab-perf-fma-guard2` run
  45658421034 and `lab-perf-fma-guard2-cpus` runs 45658431583, 45660595105, 45661326327, 45662143567): packed ymm `ps`
  0.52-0.63, `pd` 0.59-0.71; dgemm 0.49-0.56, sgemm 0.39-0.44; xmm packed 0.59-0.90; scalar `ss`/`sd` and Horner 0.99-1.03
  (unchanged, so Java's `Math.fma` is unchanged), across Xeon 6975P-C, 8573C, 8370C, EPYC 9V74, 9V45, 7763.
  `bench/ab.sh 6` (Xeon 6973P-C) unchanged within noise. Not measured on Ivy Bridge.
- **Inline PRs**, one job each against main: #33, merged (`shlx`, `shrx`, `sarx`, `bzhi`, `tzcnt`, `lzcnt`: 80-85 to
  0.6-1.7 ns, duckdb varied 13.93 to 12.43 s, Java's bit round 7.0 s to 96 ms). #35, merged (vector forms: about 14 to 2.2 ns,
  duckdb varied 8.32 to 6.67 s). #40, merged (broadcasts to xmm, `vpmovmskb`, `vpshufd`, `vpermq`/`vpermd`: about 25-27 to 3.1 ns,
  duckdb varied 10.63 to 10.09 s on EPYC 7763). #39, merged (lean helper call, ADR 0007 (4)): a frame helper 27.7 to 23.5 ns
  (Xeon 8370C), 20.8 to 17.5 (EPYC 9V74). Ivy Bridge per-op costs since: below.

### Startup breakdown (2026-11-12)

GitHub runners, lab `lab-pcache-startup`, medians of 10 interleaved reps **[measured]**; details and the profile in
[translation-cache.md](translation-cache.md). duckdb `select 42` on EPYC 7763: native 0.03 s, DynamoRIO alone 0.69 s (0.50 s without traces), empty
client 0.89 s (0.65 s), client 1.09 s (0.80 s). It builds 77k blocks and 3.4k traces, all in
file-backed modules; a static hello is 0.02 s under the client, so startup is per-block work, about 14 µs a block.
`node -e 0`: 61k blocks, 94% in modules. DynamoRIO's `-persist` without a client: duckdb 1.6-3.0 s using its cache against
0.47 s without; with a client it writes nothing.

### Ivy Bridge A/B (2026-11-22)

`lab/ivy-ab.sh 90` at `0c8b457` in a pod on `kube-worker-04` (Intel Xeon E3-12xx v2, a VM; 4-CPU quota, 20 vCPUs
visible; node load average 14-26 during the run). Medians of 10 interleaved rounds, min-max in brackets
**[measured]**:

| | Cold | Warm cache |
|---|---|---|
| duckdb `select 42` | 4.58 s (4.30-7.06) | 2.91 s (1.69-3.67), 36% below cold |
| Compute query, whole process | 8.98 s (6.42-12.06) | 5.42 s (5.04-6.68) |
| Compute query less the same round's `select 42` | 1.93 s (0.20-4.34) | |

- **Per op, ns** (inline / `V3COMPAT_HELPERS_ONLY=1`): lane-wise vector forms 4.5-5.0 / 77-93 (`vpaddq` 4.8 / 79,
  `vpshufd` 4.9 / 93); `andn`, `lzcnt`, `tzcnt`, MOVBE load 2.7 / 395-427; `bzhi` 3.6 / 428; `rorx`, `shlx`, `shrx`,
  `sarx`, `mulx` 5.3-5.8 / 378-528; frame helpers (`vpsllvq`, `vpunpcklqdq`) 81-95; FMA through the helper `ss` 141,
  `sd` 180, `ps`/`pd` xmm 291/223, ymm 358/317. Helpers cost 4-5x the runners' figures; inline forms about 2x.
- **Signal injection** (`regstress 8 3 sig jit` and `xlsig`, alternating): 0 of 282 bad.
- **Ladder** (3 reps): DynamoRIO alone and the empty client cannot run duckdb here (SIGILL, status 132), so Ivy Bridge
  cannot split startup into DynamoRIO and client as the runners did. Under the client, `select 42` 5.4-5.8 s cold,
  4.4-4.9 s with `-disable_traces`; a static hello 0.11 s, so startup is per-block work here too.
- **Noise:** the quota throttled the pod (24k periods, 2.3 ks), but a second job without a CPU limit was slower
  (`select 42` cold 7.63 s, warm 4.04 s, compute cold 8.73 s), so contention on the node dominates, not the quota.
  Treat these as upper bounds; the compute-less-startup difference is too noisy to gate on.

**Targets, approved by the owner (2026-11-22)** and in the Phases table: Phase 2, every inline
form under 6 ns per op on Ivy Bridge (met: 2.7-5.8) and frame helpers under 100 ns (met: 77-95); compute under 2 s
excluding startup, from at least 20 rounds on a quiet node (1.93 s here, noisy); signal injection 0 bad in at least
1,000 runs (0 of 282 here). Phase 3, warm `select 42` under 2 s on Ivy Bridge and at least 40% below cold in the same
job (2.91 s, 36% now); 0.5 s is out of reach with this cache design. Memory and bad-entry gates unchanged.

**How the Ivy Bridge gates are measured** (the owner left the lab's method to us, 2026-11-26: "restrictions for the v3
runner however you like"). The node is shared and never idle, so a round starts whatever the load; each round logs
the node's 1-minute load. Contention only adds time, so the compute gate uses the low end (minimum or p25) of at least
20 rounds of the query's own time from duckdb's `.timer`, not a per-round "whole process less `select 42`" (that
difference spread 0.20-4.34 s above). CPU time is recorded but not gated: it sums a multi-threaded query's threads.
A choice between option sets (traces on or off) compares the arms within the same interleaved rounds, so load falls
on every arm alike. The 2026-11-22 "quiet node" wording is replaced by this.

### Ivy Bridge gate run (2026-11-25)

`lab/ivy-ab.sh` at `7a7e580` (main `e9997b9`, DynamoRIO pin `45bfae0f`), the pod shape above, two Jobs on
`kube-worker-04`; node load average 10.9-48.2. `select 42`, medians of 10 interleaved rounds, min-max in brackets, first
Job / second Job **[measured]**:

| Options | Cold | Warm cache | Warm below cold | Peak RSS cold / warm |
|---|---|---|---|---|
| Default | 4.62 s (4.30-5.94) / 4.94 s (4.43-6.18) | 2.80 s (2.60-3.34) / 2.88 s (2.47-3.62) | 39% / 42% | 64 / 77 MB; 75 / 115 MB |
| `-disable_traces` | 3.56 s (3.32-4.21) / 4.04 s (3.36-4.87) | 1.76 s (1.37-2.02) / 1.92 s (1.46-2.45) | 51% / 52% | 80 / 86 MB; 91 / 106 MB |

- **Phase 3:** met only with traces off (warm 1.76 and 1.92 s, 51-52% below cold with the same options; 61-62%
  against default cold). With traces on warm stays at 2.8-2.9 s. Each warm arm has its own cache, trained under its
  options; every warm arm hit 77.1k of 77.2k lookups, 0 corrupt. Traces cost about 1 s of the cold start here, which
  the cache does not cover. Peak memory 64-115 MB, under 180 MB. Traces are off by default since 2026-11-27 (owner;
  [traces A/B](#ivy-bridge-traces-ab-2026-11-26)), but this run is not counted as meeting the gate: the warm and cold
  arms of one run do not settle it, so the gate needs its own run with the shipped options.
- **Phase 2 compute: not measured.** The lab's own start gate (load below 6.0 on 20 vCPUs) never opened in 95 minutes
  (10.9-48.2); the gate is dropped since (method above).
- **Signal injection:** 0 bad of 1,000 (500 `regstress 8 3 sig jit`, 500 `xlsig`), second Job. Phase 2's gate is met.

### Ivy Bridge traces A/B (2026-11-26)

`lab/ivy-ab.sh` (#89) at `7a914713`, Job `ivy-traces` in namespace `v3compat-lab-ivy` on `kube-worker-04`, `THREADS=4`.
Option sets interleaved: d default, nt `-disable_traces`, th `-trace_threshold 1000`. Node load average 15-36 from
unrelated workloads throughout. Warm-cache hits equal across sets (about 77.26k-77.37k, 0 corrupt), so not a cache
artefact. All rc 0; the varied and java digests are equal across sets. The lab prints no javac digest: a gap
**[measured]**.

- **Compute query**, 20 rounds, the query's own time, p25 / min / median s: d 2.03 / 1.50 / 2.43, nt 2.21 / 1.86 / 2.49,
  th 2.10 / 1.30 / 2.67. The sets are within noise. The Phase 2 gate (low end under 2 s, p25 or minimum): p25 is not met
  by any set, the minimum is under 2 s for d and th.
- **Long workloads**, mean of 3 rounds, CPU s (per round) / wall s:

| | d | nt | th |
|---|---|---|---|
| javac | 704.7 (636, 786, 692) / 644.5 | 468.6 (440, 523, 442) / 437.6 | 679.0 (709, 699, 629) / 565.6 |
| java | 144.6 (117, 180, 137) / 107.7 | 105.3 (101, 102, 112) / 84.9 | 181.2 (212, 173, 158) / 113.9 |
| varied | 87.2 (77, 85, 100) / 38.8 | 83.4 (83, 86, 81) / 31.6 | 109.0 (95, 108, 125) / 47.0 |

- **Reading:** nt used the least CPU in every round of javac and java, about 33% and 27% below d; varied is within
  noise; th is no better than d. That contradicts "about 3% wall and 6% CPU" on a long mixed workload (runners, above
  and README). Three rounds under load: the sign is clear, the size is not. **Decided 2026-11-27 (owner): traces off is
  the default.** The launcher passes `-disable_traces`; `V3COMPAT_DR_OPTS=-enable_traces` turns them back on per program.
  Still open: a steady-compute run, traces on against off, in one interleaved job on Ivy Bridge (roadmap).
- **Signal injection** (nt, alternating 500 `regstress 8 3 sig jit` and 500 `xlsig`): 0 bad of 1,000, at most 0.3% (95%),
  finished 2026-11-26 **[measured]**. Traces off meets Phase 2's signal gate, as the default did.

### Where time goes with traces off (2026-11-30)

GitHub runners, the launcher's options (traces off), lab `lab-perf-profile` (runs 46501056277, 46506526367,
46509660821) **[measured]**. Medians of 3 interleaved reps, Xeon 6975P-C, two jobs, every digest equal native; wall
seconds, DynamoRIO alone / empty client / client (native):

| Workload | DR alone | Empty client | Client | Native |
|---|---|---|---|---|
| duckdb `select 42` | 0.35 | 0.46 | 0.57 | 0.02 |
| duckdb compute | 0.50 | 0.62 | 0.85-0.87 | 0.11 |
| `node -e 0` | 0.26-0.28 | 0.34-0.36 | 0.44-0.45 | |
| Node `jit.js` | 2.51-2.60 | 2.78-2.83 | 2.95-2.99 | 1.25 |
| `java -version` | 0.79-0.86 | 0.92-0.99 | 1.12-1.18 | 0.02 |
| javac | 34.5-35.4 | 44.5-45.9 | 53.9-55.0 | 0.55 |
| Java `Bench` | 5.66-5.76 | 6.48-6.60 | 10.86-10.91 | 0.83 |

- **Blocks built:** duckdb 77k (all in modules), `java -version` 113k (43k outside modules), Bench 660k (480k), javac
  5.9M (5.66M outside modules, of 58.6k distinct addresses: each JIT block is built about 96 times). Fcache exits are
  about the number of blocks built in every workload, so dispatch and indirect-branch options cannot pay.
- **Profile** (`perf`, inclusive, two runners agreeing): building blocks is 72% of `select 42`, 66% of `node -e 0`,
  55% of `java -version` and javac. Within it: the fork's exit-shift walk (`nop_pad_ilist`, the torn-exit fix walking
  each block up to 12 times) 8.5-9.3% of `select 42`, `node -e 0` and `java -version`, 6% of javac; the client 7-13%
  (`allow_key` 3.6-7.6%, `in_table` about 1%, `dr_lookup_module` 0.8-2%); in javac the write faults on JIT pages
  (`handle_modified_code`, `vm_area_unlink_fragments`) 15-17%. In Bench the `Math.fma` helper is 17% of samples
  (`fma_exec`, `fast_round_d`, the lean call); its `arrays` round takes 360 ms under the client against 9 ms on the
  empty client.
- **Exit-shift walk, fixed in the fork** (lhns/dynamorio#31, `2d2b4bf`, in the pin since `d9aa6c7`): a block's exit
  offsets are found in one walk, not one per candidate shift, so blocks build 3-13% faster: new/base wall 0.874-0.979
  over duckdb, `node -e 0`, `java -version`, `jit.js`, javac and Bench, digests equal (lab `lab-perf-shift`, run
  46507577953) **[measured]**.
- **DynamoRIO options**, interleaved against the shipped set, new/base wall (labs `optsa`, `optsb`, `jit`; Xeon 6975P-C,
  EPYC 9V45): `-shared_bb_ibt_tables` startup within noise, javac 0.92-0.94, Bench 1.06-1.18; `-heap_commit_increment
  64K` within noise; `-ro2sandbox_threshold 0` (writes to a JIT page always flush, never sandbox) javac 0.93-0.96, Bench 0.96-0.97, the rest within noise (Xeon 6975P-C, EPYC 9V45, 7763), with no crash or wrong output in 480 Bench and 120 javac runs against 0 of 480 and 0 of 120 with the shipped options (at most 0.6% and 2.5%, 95%; lab `lab-perf-r2s0`, run 46518720320) and `regstress` 0 of 340, but the signal stress (code churn and signals) ran about 3x slower per run under it (43-49 s against 13-14 s, 0 bad of 395 before the job's time limit, Xeon 6973P-C);
  `-sandbox_writable` and `-ro2sandbox_threshold 1 -sandbox2ro_threshold 0` cut javac's rebuilds 7x (5.66M to 0.80M)
  but cost more per execution: javac 1.04, `java -version` 1.82, Bench 2.3, `jit.js` 2.6; `-ro2sandbox_threshold 1`
  `java -version` 0.82, javac 1.19. `-no_hw_cache_consistency` (unsafe, a ceiling only) halves `java -version` (1.14 to
  0.62 s) and aborts javac and Bench. None is a default change: `-ro2sandbox_threshold 0` is the owner's call (it changes self-modifying-code handling, and the
  runs above cannot bound a rate as low as the sandbox crashes the plan records); the rest are closed, and the JIT
  consistency policy is a design question (roadmap).
- **The module lookup per block** (this change): the client asked `dr_lookup_module` for every block, which copies the
  module's data on DynamoRIO's global heap. It now keeps the module ranges from load and unload events; a miss is
  taken as outside modules (it stores translations, correct anywhere). New/base wall, 6-10 interleaved reps, class
  files and digests equal across arms (lab `lab-perf-modrange3`, run 46518676501): `select 42` 0.95, compute 0.96,
  `node -e 0` 0.98, `java -version` 0.99, `jit.js` 0.99 (EPYC 7763); javac 0.99-1.00, Bench 0.99 (Xeon 6975P-C,
  8573C, EPYC 7763). An earlier version that asked `dr_lookup_module` again on a miss (run 46507727186, Xeon 6975P-C):
  `select 42` 0.96-0.97, `node -e 0` 0.93, but javac 0.99-1.02, as most of its blocks are JIT code outside modules.
- **Closed:** a static hello runs in 0.01-0.02 s, so no lever in the launcher or the loader. Caching the allowlist
  result per instruction shape (exact, ADR 0008 unchanged): `select 42` 0.99, the rest within noise (lab
  `lab-perf-allowmemo`, run 46513141109): building the shape costs about what the text did.
- **Traces off and code churn** (2026-12-01): `regstress 8 1 sig jit` (the stress set's `short`) took 1.3-3x longer
  with traces off on EPYC 9V45 and 9V74, also after the fork's flush fix (lhns/dynamorio#37).
  It does more work, not the same work slower: with traces on every new JIT function becomes a trace, so the JIT thread runs about 4x fewer rounds
  per second (9V74: 24 against 100 in a run) and the workers 10-20x fewer iterations; each round costs the same 43
  flushes either way, and a flush is no dearer (546 against 664 us). The run ends after a fixed count of signals sent by
  a thread whose syscalls wait out flushes in progress, so more flushes per second (about 1,240 against 380) stretch it;
  on AMD a flush costs about twice what it does on Xeon (546 against 268 us), where off and on are even (2.75 against
  2.84 s) **[measured]**, lab `lab-fmahang-tr`, run 46643421623, 10 interleaved reps. Traces stay off (#96);
  `lab/loop.sh` now gives regstress's signals, iterations and JIT rounds per second of wall time next to the time.

### Inline scalar FMA (2026-12-01)

Lab runs on GitHub runners **[measured]**; design and proofs in [ADR 0007](adr/0007-hot-ops-inline-in-phase-1.md) (amendment
2026-11-30) and avxemu's `src/softfma.c`. The 12 scalar forms (`sd`, `ss`, xmm destination) take an inline path: MXCSR must
be all masked, round to nearest with PE already set, the operands in the ranges `hw_pair_d` and `hw_pair_s` prove; else the
helper runs from the same site. At most 16 inline sites per block (about 1 KB each; DynamoRIO's limit is 64 KB a block).

- **Speed** (lab `lab-fma-ab`, 5 interleaved reps per job, Xeon 6975P-C twice and EPYC 9V74; base is origin/main with #96 and
  #97): Bench total 9.1-9.4 to 6.6-7.1 s (6975P-C), 9.2-9.9 to 7.5-8.0 s (9V74); Bench wall 10.9-11.2 to 8.5-8.9 s and
  11.2-12.0 to 9.6-10.0 s; its `arrays` round 363 to 80 ms. Checksum equal native in every run. `vfmadd231sd` 38.7 to 30.9 ns
  and `ss` 34.5 to 27.6 ns on 6975P-C (35.6 to 29.6 and 31.4 to 27.7 on 9V74), the control row `vpsllvq` unchanged: the
  micro loop has 64 FMAs in one block, so 16 are inline. duckdb compute, javac class files (hash equal native) unchanged.
  `java -version`: 1.17 to 1.11 s and 1.66 to 1.59 s, new faster in 12 and 13 of 20 paired reps, so no change (lab
  `lab-fma-javaver`, run 46571595960).
- **Verify build** (lab `lab-fma-verify`, never merged: FAST stores result and MXCSR and falls into the helper, which exits 88
  on a difference): 0 mismatches over `fma-inline`'s 166,080 cases with 21 seeds, bench/fma, Java Bench and regstress. Hits
  of calls: `vfmadd231sd` 70.6M of 76.2M, `vfmadd231ss` 5.3M of 16.3M, every other form 40k-2.2M, none zero.
- **Tests:** ctest `fma-inline` (every form, six operand shapes, MXCSR varied, SNaN, denormal and huge upper lanes, whole ymm
  and MXCSR against a native run), `-helpers`, `-fault` (SIGSEGV at the instruction, every register intact) and `-fpe` (an
  unmasked exception raised inside a site, SIGFPE at the instruction with every ymm and GPR intact; it fails 48 of 48 forms on
  a deliberately broken two-reload layout and passes on the design); `regstress-fmajit` runs the sites in mmap'd code with
  signals. Asynchronous stress passed the broken layout too (0 of 20), so `-fpe` is the test that catches it.
  Java Bench under repeated SIGQUIT (about 29 per run, 6 runs): checksum equal native.
- **Stress set** on the branch (lab `lab-fma-stress`): duckdb diff clean over 240 runs, `sig` 0 of 433 (twice), regc and regd
  0 of 340 in each kind, short 0 of 1,500 (twice).
- **Not this change:** `regstress ... fmajit sig` (no `kio`) hangs under the client on main's launcher and client too (20 of
  20), so it is out of ctest.

### Launcher and exec follow ([ADR 0009](adr/0009-static-launcher-no-drrun.md))

Statuses: 40 DynamoRIO cannot handle a signal (a fault it cannot translate, the fork, below), 86 refused instruction,
87 the launcher refused the program, 89 a vfork child was killed holding a lock of DynamoRIO's (the fork, below), 125
launcher failure, 126 and 127 as in a shell; app statuses and signals pass through. An exec refused under the client
fails with an errno and a message on stderr.

Measured on Ivy Bridge under Docker's default seccomp, no ptrace, each child running `lzcnt` and checking DynamoRIO is mapped:

- Followed: `execve`, `execveat`, `fexecve` (also memfd), threads, `vfork`, `posix_spawn`, shebang, empty or NULL env,
  closed fds 0-2, NULL argv; glibc, static, static-PIE and musl in the directions tested.
- Refused: setuid, setgid and file capabilities where the kernel would change privileges (`EPERM`, also from a thread or
  `vfork` child), an executable but unreadable file (`EPERM`), a 32-bit child (`ENOEXEC`). Root running a setuid-root file,
  no_new_privs and nosuid mounts run, as they change nothing natively.
- Rewritten to the app: `readlink`, `open`, `stat`, `statx` of `/proc/self/exe` and its variants, short buffers included.
- Each exec opens the file once, checks that descriptor and has DynamoRIO load from it, so a swap cannot separate check and
  exec (`test/setuid.sh`, `test/exec_identity.sh`). Remaining holes give no rights, **[source]**: a process caught by a swap
  can die at startup with status 255; writes to the file are not denied (no `ETXTBSY`); an interpreter is opened by name;
  the exec needs a free descriptor; what only `binfmt_misc` could run fails with `ENOEXEC`.
- Differs from native: `/proc/self/maps` also lists DynamoRIO and the client; `/proc/self/auxv` has the loader's values;
  `DYNAMORIO_*` variables are in the app's environment. Not measured: `execve` with argv[0] of `/proc/self/exe`, and
  `/proc/self/exe` relative to a directory fd **[source]**.

### The cache reset

[ADR 0010](adr/0010-no-cache-reset.md). On GitHub AVX2 runners, AMD and Intel, not Ivy Bridge. "Bad" is a wrong output, a crash, an error exit or a timeout of
`test/apps/duckdb-varied.sql` unless noted. Before the fix main was bad 11 of 106 (once a wrong number with exit 0); stock
upstream with no client 50 of 482, 28 silent; native 0 of 60.

| On the fork with the register fix | Bad |
|---|---|
| Client, as shipped (reset off) | 0 of 230 at the time: at most 1.3% (95%); 0 of 240 at each later pin |
| DynamoRIO alone, default reset | 0 of 643 |
| DynamoRIO alone, resets forced | 0 of 521 |
| Client, resets forced, regexp query | 21 of 21; helpers only 20 of 20; no expansions 0 of 70 |
| `test/regstress.c`, DynamoRIO alone, resets forced, code churn | 11 of 551 |
| The same, default reset | 21 of 22 hang |
| The same, reset off, with code churn, signals or both | 0 of 296 |
| The same, client, reset off, about 1 kHz of signals per thread on 8 threads | 0 of 377 |

The fixed fault: the x64 trace compare's tag spill was taken as redundant, so a relocated thread got an application code
address in `rax`.

Reset off and code generation, [ADR 0011](adr/0011-no-ignored-syscalls.md): a program that generates and unmaps code while
another thread waits in a system call grew 18.4 KB per region on `-ignore_syscalls`, the default, and 0.0 on
`-no_ignore_syscalls`, over 3,000 regions **[measured]**. Cost: `getppid` 485-491 ns against 488-494, duckdb's query 39.8-40.1 s
against 39.8-40.3 s, three runs each.

**The rare crash, fixed in the fork** (branch `fix-signal-unlink-walk`). A signal arriving while a thread is in a fragment, or
in `fcache_enter` about to jump to one, unlinks that fragment from the signal handler, and the synch point it took walked the
deletion queues. The walk dropped the thread's own claim on fragments retired since its last synch point, so the fragment
could be freed under it; it then ran the free list (SIGSEGV, SIGBUS, or a silent status 255 from inside DynamoRIO). If the
slot was reused first, it could have run another fragment's code, so a wrong result was possible; none was seen. The
handler now defers the walk to the thread's next real synch point. `regstress 8 1 sig jit` under the client, 1,500 runs a
job **[measured]**: without the change, 17 of 9,000 on main and 21 of 12,000 on the same lab with an unrelated
change; with it, 0 of 12,000 (at most 0.025%, 95%), on AMD EPYC 7763, 9V45
and 9V74. On main with the fix: duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306 under the client and
0 of 306 on DynamoRIO alone, the short loop 0 of 4,500 with `-no_ignore_syscalls` and 0 of 4,500 without. With code churn and no app signals, 2 of 12,000 still
crashed under the client with the fix (2 of 3,000 before; 0 of 6,000 on DynamoRIO alone); that is the torn exit below.

**The torn exit, fixed in the fork** (branch `fix-exit-offset-16`). On AMD EPYC 9V45 (Zen 5) a thread running a fragment's
exit `jmp` while another thread re-links it jumped to neither the old nor the new target: instruction fetch read the rel32
half old, half new when it straddled a 16-byte boundary. DynamoRIO only kept patched offsets within a cache line. Each bb's
start now shifts by 0-3 bytes so that every exit offset stays within 16 bytes (a quadword where possible); trace exits and
stubs are padded to 4 bytes. 9V45 lab, `regstress 8 1 jit` under the client, 6,000 runs a job **[measured]**: base 6 of
24,000, fix 0 of 102,000 (at most 0.003%, 95%). DynamoRIO's own suite, base and fix built on the same runner: the same
failures apart from known flakes, except `api.static_prepop` (below).

**`MAP_32BIT`, fixed in the fork** (branch `fix-map32bit`). The kernel looks for `MAP_32BIT` space only in [1G,2G), above a
floor randomized by up to 32 MB. For a non-PIE program DynamoRIO reserves its 1 GB of code space at `-vm_base` (0x3f000000)
plus up to 256 MB, which covers all of that range in about 6% of runs, so the mmap failed (`test/gather.c` exited 2). After
that ENOMEM DynamoRIO now maps at a free range below 2 GB, a hint the kernel accepts for `MAP_32BIT`. Tested by
`test/map32.c`, once as placed and once with `-vm_base` over the whole range. GitHub runners **[measured]**: before, gather 19
of 300 and a bare `MAP_32BIT` mmap 17 of 300 (PIE 0 of 300, native 0 of 300), the forced case 20 of 20; after, gather 0 of
700, the mmap 0 of 600 and the forced case 0 of 300. No change elsewhere: duckdb 0 of
240, signal stress 0 of 390, reg/flags stress 0 of 306 under the client and 0 of 306 on DynamoRIO alone, the short loop
0 of 4,500.

**A process ending while a thread waits in `vfork`, fixed in the fork** (branch `fix-vfork-exit`). The exit's synch sent
each other thread a suspend signal and waited for it, but the kernel holds a thread in `vfork` until its child execs or
exits, so the process waited for its child; the child could also block on a lock the exiting thread held. A thread blocked
in a vfork-like syscall is now left to the kernel: its record is dropped, its state kept, and if the child lets it go
first it exits. Whether it is in the kernel comes from `/proc/<pid>/task/<tid>/syscall`; a non-dumpable process cannot
read that, and then the mark DynamoRIO sets around the syscall decides. A group that dies of a signal while a vfork child
shares the address space now ends only itself, so the child runs on, as natively. `test/vfork_exit.c`, GitHub runners
**[measured]**: before, every run hung, under the client and on DynamoRIO alone, in all four ways of ending (another thread
exits, SIGTERM, the main thread waiting, `clone3`); after, 0 of 1,200 bad under the client and 0 of 1,200 on DynamoRIO
alone (at most 0.25%, 95%), including 200 where the child exits or execs as the process ends, the child finishing every
time; non-dumpable 0 of 300 (before the fallback 3 of 3 runs hung). A vfork that fails, or a child killed before its
thread init, left the count of threads not yet initialized raised, and under the client the exit then waited for it
(about 50 s from the option defaults); parent and child now share it and whoever gets to it drops it. Failing vforks
under the client: 15 of 15 waited over 20 s before, 0 of 200 after **[measured]**; the killed child is not measured
(below). DynamoRIO's suite, base and fix on the same runner: the same failures apart from the known flake
`client.attach_test`. No change elsewhere: duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306 under the
client and 0 of 306 on DynamoRIO alone, the short loop 0 of 4,500.

That fix had two races, both fixed (fork branch `fix-vfork-exit-race`). The exit looked once for a thread in vfork and
then waited without bound for its suspend signal; a thread still inside the clone syscall reads as `running`, so it was
not abandoned, then slept in vfork with the signal pending: a hang. Now the wait also abandons it once it is in vfork.
An abandoned thread let go by its child came back with no record and its DR TLS still the clone copy, so its child's
SIGCHLD aborted the process ("multiple native handlers", status 40); it now exits on any signal (most aborts left were
the exiting thread's, fixed below with #19). Both need load:
`test/vfork_exit_load.sh` (CI, 60 s) runs each way of ending, 8 copies at once; it failed 19 of 20 runs before, 0 of 20
after. Same runner, `vfork_exit 20` per run, 1,920 runs a way of ending under the client on EPYC 7763, 9V45 and 9V74
**[measured]**: before, the hang in 28, 29, 2 and 31 runs (another thread exits, SIGTERM, the main thread waiting,
`clone3`) and 16 in the race mode (12 aborts, 4 hangs); after, 0 in 9,600 (at most 0.16% a way, 95%). DynamoRIO alone,
1,600 runs: 14 before, 0 after. DynamoRIO's suite, base and fix on the same runner: the same failures apart from known
flakes. No change elsewhere: duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306 under the client and 0
of 306 on DynamoRIO alone, the short loop 0 of 4,500.

**Thread creation that fails, fixed in the fork** (branch `fix-thread-exit`). The thread-creation stress test is back,
capped, as `test/thread_exit.c`: threads keep starting threads (at most 64, or 1,000) while the main thread exits; in one
mode every creation fails, as at a thread limit (`RLIMIT_NPROC` 0). Before a thread-creating clone DynamoRIO raises its
count of threads not yet initialized and allocates the new thread's stack, both undone by the new thread; a clone that
failed left both, so every later synch of all threads, the exit's included, waited for the count until its loop limit,
and each failure leaked the stack **[source]**. Every creation failing, 10 runs each **[measured]**: before, every exit
took 51 s, under the client and on DynamoRIO alone, with RSS at 78-82 MB after about 19,000 failures; after, 0.4-0.6 s
and 6 MB after 64,000. With 1,000 threads churning under the client the exit is prompt: 0 of 420 runs bad, at most 5.9 s
(at most 0.7%, 95%), 195 of them on EPYC 7763. The original uncapped run's death after 50 minutes was not reproduced.
No change elsewhere: duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306 under the client and 0 of 306 on
DynamoRIO alone, the short loop 0 of 4,500.

**`thread_exit`'s own SIGSEGV, fixed in the test** (CI run 45602512220, `thread-exit` status 0x8b). The test detached each
thread after creating it. glibc 2.39's `pthread_detach()` marks the thread detached and then reads its descriptor; a
thread exiting in between sees itself detached and frees its descriptor and stack, which is unmapped once the stack cache
(40 MB) is full **[source]**. The native cores fault at that read **[measured]**. Under the client the process dies
before the main thread prints, a new thread faulting in DynamoRIO's thread init (`privload_tls_init()`'s safe read of
the app TLS), with no DynamoRIO report and no thread in libc; that the race causes it is inferred from the fix. Before,
`thread_exit 64 300` on 20 runners (lab `lab-thread-exit-rate`, run 45678003753, EPYC 7763, 9V45, 9V74, Xeon 6975P-C)
**[measured]**: natively 23 of 10,000 runs, under the client 39 of 30,000, with an empty client 9 of 20,000, DynamoRIO
alone 1 of 10,000; 1,000 threads under the client 5 of 4,000. Threads are now created detached. Old and new test
interleaved in each job (lab `lab-thread-exit-fix`, run 45703039909, 16 jobs, EPYC 9V45, 9V74, Xeon 6975P-C, 8573C)
**[measured]**: natively 92 of 24,000 against 0 of 24,000, under the client 35 of 24,000 against 0 of 24,000 (at most
0.0125%, 95%); with the fix the empty client 0 of 8,000 and 1,000 threads 0 of 3,200. A rarer crash during the exit is
not this race (next entry).

**Fatal signals during the exit, fixed in the fork** (lhns/dynamorio#32, `6740193`). Two causes **[source]**:
`execute_default_action()` installed a fatal signal's default action before DynamoRIO's process exit, whose synch waits
for starting threads to finish their init; their safe read of the app TLS (`privload_tls_init()`) faults on purpose, and
under the default action that fault killed the process, a DynamoRIO thread dumping the core (diagnosis labs
`lab-te-exit-diag`, `lab-exit-diag`). And natively `exit_group` or a fatal signal ends every other thread at once, while
our exit synchs first: meanwhile another thread's fatal signal ended the process its own way. Now the default action is
installed only once the other threads are gone (the faulting thread re-raises its signal with its siginfo after the
exit, so it lands at the app pc; a `SYS_kill` exit installs it from `os_fast_exit()`), and the first thread to end the
process decides how it ends: later ones wait at a safe spot for its synch. The status never changed to another signal
(SIGABRT, SIGBUS, SIGILL keep DynamoRIO's SIGSEGV handler during their exit); what was wrong was the core and the exit
status of a fault racing an exit. Base `45bfae0` and the fix interleaved on main (lab `lab-exit-final`, run 46554032214,
six jobs, EPYC 7763 x2, 9V45, Xeon 6975P-C x2, 8573C; 240 runs per kind and arm) **[measured]**: a thread dying of the
fault 150 ms in while threads start (pre) ends with the kind's signal on all three, but base's core came from DynamoRIO's
safe read for SIGSEGV (240 of 240, also for `raise(SIGSEGV)`) and from DynamoRIO's kill for SIGILL; the fix's from the
faulting thread, with native's code and address (segv `0x10`, 240 of 240; ill code 2 at the app pc). One thread
faulting 1 ms after main's `_exit(3)` (post), natively 3 in 240 of 240 for every kind: base wrong 181 times (segv), 202
(ill), 180 (`raise(SIGSEGV)`), 55 (abort), 40 (fpe), 33 (bus); the fix 1, 1, 0, 1, 0, 0. With stamps just before
main's `_exit` and the fault (300 runs per kind and arm), at 1 ms: base 253, 256, 47 wrong (segv, `raise`, bus), the
fix 2, 7, 3, native 0, 1, 3; at 20 ms base 77, 60, 22, the fix and native 0 of 900. The residual at 1 ms is timing, not
the exit logic (owner's call relayed 2026-12-01): two threads racing an exit and a fault have no defined order, native
loses it too, and under a translator main reaches new code (its path to `exit_group`) later. The old `pthread_detach`
test's code-128 cores (Open items, before) are that test's own use-after-free: an app thread returning on its unmapped
stack, whose rseq area the kernel then cannot read and forces SIGSEGV with `SI_KERNEL` (bpftrace stacks, lab
`lab-exit-diag`, run 46066245286); 1 of 1,920 on base and fix alike. No change elsewhere: `thread_exit` 64, 1,000,
`nproc`, `vfork`, `vfork_exit`, `vfork_exit_load`, `vfork_kill`, `vfork_sig`, `sigchld_exit`, the stress set, java and
javac 0 failures and 0 hangs (lab `lab-exit-ab`, run 46540676306); java under a SIGTERM storm 0 hangs in 250 runs per arm
(runs 46515529054, 46515655839); DynamoRIO's suite the same failures as base apart from known flakes, release and debug
(run 46540745512). `test/exit_fault.c` checks each kind pre and 20 ms post. Open: the exit synch's loop limit (Open
items).

**Exits while a vfork child runs, fixed in the fork** (lhns/dynamorio#33, `d9aa6c7`). A group ending while a vfork child
shares its memory ends only itself; DynamoRIO ended its other threads one by one and let the kernel end the group while
threads kept starting. The kernel could end it with one of them holding `thread_initexit_lock`, so the child waited on
that lock forever in its own exit; two threads ending the group at once ended each other (hangs, and the fault's signal
where natively the group exits with 3); and the child could take itself for the last thread and tear down the
claimant's state (status 0) **[source]**. Before the fix the exit fix above took DynamoRIO's old path there, wrong on
base too: in run 46554032214 (240 runs per arm) cores from DynamoRIO's safe read, exit 3 where native ends with the
signal, and hangs of two threads in `exit_other_threads_in_group()`, each in `synch_with_thread()` on the other, the
vforking thread in `kernel_clone` (symbolized dumps, run 46540676306). Now the first thread to end the group claims it
there too, a new thread of a claimed group waits to be killed before it takes any lock, the other threads are ended
until none is left before a signal gets its default action, and a vfork child dying of a signal ends at once. Base
`6740193` against the fix interleaved (lhns/v3compat lab `lab-vfork-window7`, run 46555666050; EPYC 9V74, Xeon
6975P-C; 40 runs an arm per job) **[measured]**: vfork children left running 60 s after the process ended 23 and 15 on
base, 0 and 0 with the fix (natively 0); hangs 0 and 1 against 0 and 0; wrong statuses 2 and 4 against 0 and 1. The
wrong statuses left are main's sleep returning early, before the fault (status 3): a separate bug, the early `EINTR`
of a sleep around a child's SIGCHLD, fixed since (#35, below). DynamoRIO's suite the same failures apart from known flakes (run
46555716565).

**Status 0 after a fault while threads start, fixed in the fork** (branch `fix-kill-exit-status`,
[lhns/dynamorio#39](https://github.com/lhns/dynamorio/pull/39), merged as `b178dd10`). A thread dying of a core-dumping
signal ended the process with `kill` to the whole process, then `exit_group(0)` should `kill` return. The kernel only
queues a process-directed signal for whichever thread dequeues it; it does not end the group at once, so `kill` could
return and the `exit_group(0)` win: status 0 for a process that died of SIGSEGV **[source]**. On Linux the signal now
goes to the dying thread with `tkill`: unblocked and at its default action, it is taken as the syscall returns. Should
it still not land, the exit on x64 is 128+sig, as `os_end_process_if_claimed` already does (32-bit x86 and other arches
keep 0 there; v3compat ships x86-64 only). Seen since #32 on DynamoRIO with the empty client and since #33 under the
client; `lab-exit-final` (run 46554032214) missed it, at 0 of 480 under the client on `45bfae0f` and `67401937`.
`raise(SIGSEGV)` 150 ms in while 64 threads start (`te_sig 64 300 pre ksegv`), all arms interleaved in each job (lab
`lab-ksegv`, run 46773639447; EPYC 7763, 9V45 x2, 9V74, Xeon 8573C, 6975P-C x3), status 0 under the client / the empty
client **[measured]**:

| arm | cores off, 330 runs | cores on, 80 runs |
|---|---|---|
| native | 0 | 0 |
| `45bfae0f` (before #32) | 0 / 0 | 0 / 0 |
| `67401937` (#32) | 0 / 5 | 0 / 1 |
| `2d2b4bf3` (#31) | 0 / 1 | 0 / 1 |
| `d9aa6c7e` (#33, the old pin) | 6 / 12 | 4 / 4 |
| `fcf363f8` | 3 / 3 | 1 / 1 |
| `b178dd10` (the fix) | 0 / 0 | 0 / 0 |

Every other run ended with 139, apart from the empty client's hangs on `67401937`-`d9aa6c7e` (the exit without an exit
event, fixed by #36 above; 0 on `fcf363f8` and the fix). The ctest `exit-fault-ksegv-pre` is this case and could fail
about once in 70 runs on the old pin. It also ended the status 0 in the vfork "pre" cells on DynamoRIO alone and the
empty client (`fork-vfork-bare-status0`): `exab` with a vfork child alive, 40 runs a cell (run 47136976558; EPYC 9V45,
Xeon 6975P-C), status 0 in 5 and 10 of 160 runs on `d9aa6c7e`, 0 and 0 on `b4264d09` **[measured]**. DynamoRIO's suite,
`fcf363f8` against the fix, release and debug on two runners each (run 46773699271): the same failures after reruns,
except `client.attach-memory-dump-syscall-test` and `api.detach_signal`, each failing once on the fix side and 20 of 20
passes on both sides in repeats; known flakes over 20 repeats, base against fix: `tool.drcachesim.windows-simple` 7 and
12, `tool.drcacheoff.synch_attach` 5 and 3.

**A vfork child SIGKILLed by the app, made safe in the fork** (lhns/dynamorio#34, `70686797`). Before a SIGKILL the app
sends with `kill`, `tkill` or `tgkill` to a vfork child it watches, DynamoRIO now waits until the child holds none of
its locks; from then on the child takes no new lock but waits for its death, and a child already in DynamoRIO's exit is
waited for until it is gone. The child stores its id before its first lock; sender and child each have a full barrier
between their write and their read (Dekker). Both waits are bounded at about a second. A parked child whose SIGKILL
never comes (the sender's wait timed out, or the kill failed) spins up to 2^28 pauses, several seconds, before it goes
on: a stall, not a hang **[source]**. Strict `vfork_kill` (anything but PASS bad, the 89 ending included), kills from a
thread of the process, three lab rounds (runs 46516858443, 46555666050, 46580748467) **[measured]**: 42 of 84 runs bad
on base, 1 of 84 with the gate, that one status 89, a false one, fixed by #42 below; the stress set's `vkill` counts it
strictly, the ctest `vfork-kill` logs an 89 instead of failing on it. Kills from another process are unchanged: see the
limit under Open items.

**A vfork child killed while about to take a lock, fixed in the fork** (branch `fix-vfork-kill-intent`,
[lhns/dynamorio#42](https://github.com/lhns/dynamorio/pull/42), merged as `d4c96bd9`). #34's pairing raises the child's
lock count before it reads the gate's stop. A child SIGKILLed between the two died with the count one too high, so the
process ended with status 89 though the child held no lock **[source]**. The child now marks the acquire in progress, and
the death check takes it off; a parked child no longer counts the lock (its count drops before it parks, as the gate's
"returned on parked" assumes); a death after a release's unlock but before its count still counts as held
(conservative). Found with lab-only builds (fork branch `diag-vkill-ledger`, lab `lab-vkill-ledger`), `vfork_kill_dyn
300` in 6 x 200 **[measured]**:
- Ledger (run 47171653424, 9 of 1200 with 89): each death held exactly one lock, `callback_registration_lock` in
  `instrument_thread_init` (6), `logdir_mutex` in `get_log_dir` (2), `all_threads_lock` in `mark_thread_execve` (1); all
  are counted by `VFORK_LOCK_NOTE`.
- Gate exit (run 47178693938, 4 deaths): the gate returned in 0 ms, having read a count of 0 with the child not parked.
  Parks (run 47185031600, 5 deaths): the child never parked, and its last acquire read stop clear.
- Event log (run 47189628472, 5 deaths, each note with its TSC and stack pointer): the lock at death has no acquire event;
  the kill landed between the count's raise and the stop check.

With the fix (lab `lab-vkill-intent`, run 47193292924; EPYC 7763, Xeon 8573C, Xeon 6975P-C x4): `vfork_kill_dyn` "300",
"300 zero" and "5", 1200 runs each, 0 of 3600 bad, no hang and 0 gate timeouts, against 9 of 1200 with 89 and 8 timeouts
on the ledger build **[measured]**. DynamoRIO's suite, `b4264d09` against the fix (run 47195435164): the same failures
after reruns, within one; the tests that failed on one side only fail at similar rates over 20 repeats (base / fix:
`threads-with-config-file` 2 / 0, `synch_attach` 1 / 3, `windows-simple` 5 / 8, `drcachesim.threads` 3 / 1,
`signal_pre_syscall` 2 / 2).

**Signals the app ignores, and a vfork child's first signals, fixed in the fork** (lhns/dynamorio#38, `2b8d32f4`).
Three causes **[measured]**:
- A signal before a vfork child's signal state existed went to `execute_native_handler()`, which aborts with "multiple
  native handlers" (status 40) once a vfork child has run, or took the default action; one killed in the child's thread
  init held DynamoRIO's locks, status 89 for the whole process, after a single SIGTERM or SIGINT from another process
  too. The parent now blocks all but the crash and suspend signals around a vfork-like clone and `SYS_vfork`, and the
  child restores the mask once initialized; the signals the app leaves at a default action of ignoring them stay
  unblocked, because a child's SIGCHLD goes to the thread that cloned it and, blocked there, went to another thread.
- DynamoRIO's handler stood in for a signal the app ignores. An `execve` then reset it to SIG_DFL (a vfork child that
  ignores SIGTERM, a program under `nohup`, died of it), it interrupted syscalls, and a storm of it livelocked the
  thread it went to: with a client signal hook (v3compat's) DynamoRIO queues even ignored signals, and a thread
  tgkilled continuously never got back to its own work. The kernel now ignores what the app ignores, at takeover and on
  each change of action; DynamoRIO's own signals, the synchronous faults and the alarms it multiplexes keep its
  handler. A client no longer sees a signal the app ignores.
- Ignored by the kernel, a signal the app blocks would be dropped where natively it is kept pending (for a handler set
  before the unblock, `sigpending`, `sigtimedwait`): it is now blocked in the kernel too while the app blocks it.

Base `2c382c17` against the fix (lab `lab-blocked-v3`, run 46659042183), native 0 bad throughout **[measured]**:
- `vfork_sigign` (`test/vfork_sigign.c`, 40 children a run sent SIGTERM from their creation on, ignored or handled):
  20 of 20 runs bad, 780 of 800 children dead, against 0 of 20 and 0.
- Its ignore mode in a session of its own, 80 runs: base all bad; the earlier version that set SIG_IGN only around
  `execve` (`a6b4e378`) hung 17 times, the livelock; the fix 0.
- `test/ign_storm.c` (fixed work in a thread tgkilled with an ignored SIGTERM): base and that version over 60 s every
  run, the fix 62 ms (native 113 ms). The livelock is not vfork's: v3compat's pin before this one never finishes it.
- `test/vfork_outside.c` (one SIGTERM or SIGINT from another process to a vfork child or its process group, default
  action or handler, and SIGKILL to the group): 9 of 240 bad on base (six status 89), 0 of 240 with the fix, 238 hit.
- `test/sig_ign.c`: base fails 7 checks (EINTR, blocked pending, `sigtimedwait`, SIGCHLD reaping, ignored across
  `execve`, two signalfd reads), the fix the two signalfd reads (Open items).
- DynamoRIO's suite the same failures apart from known flakes (run 46659186990).

**Early EINTR from a signal the app does not get, fixed in the fork** (lhns/dynamorio#35, `fcf363f8`). DynamoRIO's
handler takes every signal, so the kernel ended any blocking syscall it does not restart itself with EINTR where
natively an ignored or blocked signal never ends one: a child's SIGCHLD at its default woke a sleeping main thread
early, and the process exited with main's status instead of the faulting thread's signal (the vfork entry above).
Now, unless a signal is to be delivered to the app in that thread (checked under the mask the syscall ran with, and
again after), the syscall runs again **[source]**:
- Restarted with the time left of a relative timeout, in a timeout argument of DynamoRIO's: `nanosleep`,
  `clock_nanosleep`, `poll`, `epoll_wait`, `epoll_pwait`, `epoll_pwait2`, `rt_sigtimedwait`, futex `FUTEX_WAIT`.
- Restarted as they are: `select`, `pselect6`, `ppoll` (the kernel updates their timeouts), absolute timeouts, and
  `pause`, `rt_sigsuspend`, `wait4`, `waitid`.
- Every other syscall ends with EINTR, as before: a restart with a full timeout (SO_RCVTIMEO, `semtimedop`,
  `io_getevents`, `recvmmsg`) could keep it from ever timing out under a storm, and EINTR is bounded.
- A client sees one more pre/post pair per restart.

`test/sig_eintr.c` (14 blocking syscalls under a SIGCHLD storm: no EINTR, elapsed within [T, T + 150 ms]; two rows
bounded only; `sigsuspend` and `pause` ended by a handled SIGUSR1 without SA_RESTART, EINTR at 200 ms): 31 of 32 runs
bad on base, 0 of 32 with the fix **[measured]** (runs 46582405493, 46595968654). `group_end`, main sleeping 10 s while
a thread faults with a vfork child alive: main woke early 31 times in 60 runs on base, 0 with the fix. DynamoRIO's
suite the same failures apart from known flakes, `linux.syscall_pwait` included, which a first version broke (run
46595996389).

**Threads that vfork concurrently, fixed in the fork** (branch `fix-vfork-watch-stale`, lhns/dynamorio#40, `5c0922ad`).
`cleanup_after_vfork_execve()` freed every vfork child marked as in `execve`, assuming no peer vfork could run
meanwhile, but vfork suspends only the parent thread: another thread's vfork freed a child whose exec was still running,
its dstack and DynamoRIO's copy of its environment **[source]**. A new child then got the same dstack and its locks
counted for the old child's watch slot, found by stack pointer (a lab-only trace, run 46690682816: the old parent ended
the process with 89 for a child that held nothing), and the old child's exec read freed memory (children exiting 255,
hangs, an internal crash). A child is now left alone while its parent waits in vfork (`vfork_dstack_watched()`), so a
watched dstack is never freed or reused; when all 8 watch slots are taken, nothing is freed while an unwatched child
runs. `test/spawn_mt.c` (threads starting `/bin/true` with `posix_spawn` for 3 s, every child must exit 0), 15 runs an
arm and cell on three jobs (lab `lab-jspawn89`, run 46772036992; EPYC 7763 x2, Xeon 6975P-C), bad runs of 45 at 4, 8 and
16 threads **[measured]**: `d9aa6c7e` 33, 32, 16; `fcf363f8` 45, 43, 45 (mostly 89, also 255, 137 and a crash); the fix
on each merge commit from `d9aa6c7e` to `fcf363f8` no 89, hang or crash at any thread count, natively 0. What remained
on `fcf363f8` was #35's, below; before #35 the app's `waitpid` failing with EINTR. Java spawning from 4 threads under a
SIGTERM storm (`jspawn`): 89 in 2 of 60 runs on `fcf363f8`, none with the fix. DynamoRIO's suite the same failures apart
from known flakes (run 47108885445; `tool.drcachesim.TLB-threads` and `client.attach_test` repeated 30 times a side on
four runners, run 47117360846: 7 and 10 of 120, 18 and 10).

**A syscall #35 restarted, run again later from a pending signal, fixed in the fork** (branch `fix-eintr-stale-restart`,
lhns/dynamorio#41, `b4264d09`). A signal arriving with the thread at a syscall in DynamoRIO's gencode makes
`record_pending_signal()` fake the EINTR and queue the signal with the context to restart the syscall from (i#1145). #35
restarts the syscall itself, but the pending signal kept that context: handled later at its default action, it put the
thread back into the old syscall with the registers of then, wherever the thread had got to **[source]**. Threads
looping on `posix_spawn` and `waitpid` under SIGCHLDs ran a `wait4` again for a reaped child, and its ECHILD came back
through a stack slot that by then was `posix_spawn`'s: -1 with errno 10, after the pid of a child that ran fine was
stored (glibc stores it only on success). A lab-only print showed the pending SIGCHLD's context at glibc's `wait4` while
the thread was elsewhere (fork branch `diag-eintr-log2`). A restart now clears that context on the thread's pending
signals; #35 restarts only when the app gets none of them. `spawn_mt` at 16 threads (lab `lab-eintr-diag`, runs
47112975093 and 47116913461; EPYC 7763, Xeon 6975P-C x2, 8573C, EPYC 9V74) **[measured]**: 42 of 120 runs bad with #40
alone, 0 of 120 with the fix, natively 0; none when `wait4` and `waitid` are not restarted. DynamoRIO's suite the same
failures apart from known flakes (run 47124558121). On the pin `b4264d09` against `d9aa6c7e` (lab `lab-pin103`, run
47136976558; Xeon 6975P-C x2, EPYC 7763): `spawn_mt` 0 of 135 runs bad at 4, 8 and 16 threads against 85 of 135,
natively 0; `jspawn` 0 of 60 against one hang.

**Java crashing while it spawns from several threads, fixed in the fork** (branch `fix-vfork-execve-flushtime`,
[lhns/dynamorio#43](https://github.com/lhns/dynamorio/pull/43), merged as `35f3b146`). A vfork child about to `execve` is
hidden from thread queries (`mark_thread_execve()`), so a pending shared deletion's ref count leaves it out; but it stays
a thread until `cleanup_after_vfork_execve()` exits it on a later vfork, and that exit decremented every pending deletion
newer than the child's last update, the ones that never counted it too. Their fragments were freed one thread early,
while a thread still ran them **[source]**. Hiding now records the flushtime, atomically with the counts; a hidden thread
decrements only the deletions up to then, and a flusher that counted it before it hid decrements for it. Java showed it
as JVM crashes while spawning from several threads (hs_errs: pcs in C1's emitters for threads running interpreted code,
a wrong bytecode at a valid bcp, a non-canonical pc; a "process reaper" thread dead of an impossible NPE, leaving
`waitFor` hung): on main `5bcbe6d` 3 s of spawning from four threads, no signal, failed 36 of 400 runs on DynamoRIO
alone (15 of 40 on an EPYC 9V45), 0 natively; it needs JIT code being replaced and concurrent vforks: `-Xint` 0 of 400
(about 100,000 spawns), one spawning thread 0 of 400, FORK launches 0 of 400, posix_spawn from C without code churn 0 of
400 (runs 47177011403, 47195211011) **[measured]**. The reproducer, `spawn_mt 4 3 churn` (four threads posix_spawn
while two run a code page a third keeps replacing with `mremap`; ctest `spawn-mt-churn`): base `d4c96bd9` against the
fix, interleaved in each job (runs 47206849821, 8 jobs, and 47213125094, 6 jobs; Xeon 6975P-C x10, 6973P-C, EPYC 9V74
x3) **[measured]**:

| arm | base `d4c96bd9` | the fix |
|---|---|---|
| `spawn_mt 4 3 churn`, DynamoRIO alone | 275 of 280 | 0 of 280 |
| `spawn_mt 4 3 churn`, the client | 120 of 120 | 0 of 120 |
| Java, 3 s spawning from 4 threads, no signal, DynamoRIO alone | 26 of 280 | 0 of 280 |

On `spawn_mt 4 3 churn` alone: base 275 of 280, the fix 0 of 280. Base failures: DynamoRIO's "internal crash" with the pc in the code cache (255), SIGSEGV (139), JVM aborts (134 with
hs_err). Run 47206849821 had the fix without its new per-thread field initialized (`525ff29b`); 47213125094 is
`bf38f840`. DynamoRIO's suite, `d4c96bd9` against the fix, release and debug on two runners each (run 47209613720): the
same failures after reruns on both; over 20 repeats `linux.signal_pre_syscall` 4 and 8, 3 and 7 (a known flake),
`client.detach_test` 19 and 20 on one debug runner, `api.static_signal` 20 and 20 on one release runner,
`client.attach_test` 1 and 2, `tool.drcachesim.miss_analyzer` 3 and 1.

**A refusal while a flush is under way, fixed in the fork** (branch `fix-exit-process-linking`,
[lhns/dynamorio#44](https://github.com/lhns/dynamorio/pull/44), merged as `f487d7bf`). The client's refusal of an
undecodable instruction calls `dr_exit_process` from the signal event, still in the linking state. It went to
`synch_with_threads_at_exit` and waited on `thread_initexit_lock`, which a SIGTERM handler's thread held for a flush
(`flush_fragments_synch_priv`) that waits for every linking thread to unlink: a hang. DynamoRIO's rule (`dynamo.c`) is
that the lock is never taken in the linking state **[source]**. `dr_exit_process` now leaves linking first and claims the
end through `os_end_process_first` (one claimant, as #33: an exit_group already under way stands). Seen once as a Java
hang after "refusing undecodable instruction" (run 47166671081). Reproducer `test/refuse_flush.c` (8 threads rewrite and
call code, main runs `rdpid` or an undecodable `0x06`), lab part `lab/refab.sh` (2.4% on base is too rare for a ctest),
900 runs per form and arm, interleaved (lab `lab-refab`, run 47225006302; EPYC 9V74 x2, Xeon 6975P-C x4)
**[measured]**: undecodable (refused from the SIGILL) 22 of 900 hang on base, 0 of 900 with the fix, all exit 86; `rdpid`
(refused in the block event) 0 and 0. The reordered version (leave linking before the claim) again (run 47247654085;
EPYC 7763, 9V74, Xeon 6975P-C x4): 38 of 900 against 0. DynamoRIO's suite (run 47225094842): the same failures after
reruns, none on the fix alone; repeats differ only in known flakes.

**The core of a fault with a vfork child alive, fixed in the fork** (branch `fix-vfork-core-thread`,
[lhns/dynamorio#45](https://github.com/lhns/dynamorio/pull/45), merged as `2b5981bd`). With another thread group sharing
our memory, the default action of a synchronous fault skipped the re-raise in the app's context (`!is_last_thread_group()`
sent it through `terminate_via_kill_from_anywhere` and `signal_end_group`, a `tgkill` from DynamoRIO taken on the
syscall's return): the status was right, the core came from `dr:syscall_ready`. When the app instruction matches, the
group's other threads are now ended (`exit_other_threads_in_group`, as `terminate_via_kill()` does) and the signal is
requeued and returned through, as for the last group: the core comes from the app's pc; a mismatch keeps the kill. Lab
`lab-coreab` (run 47233693616; EPYC 7763, 9V74, Xeon 6975P-C x2), 80 runs per cell and arm **[measured]**: statuses
native's everywhere; with a vfork child the core from DynamoRIO's syscall on `d4c96bd9` in `segv` 44 and 55 of 80 (DynamoRIO
alone, client), `ill` 62 and 54, `fpe` 58 and 50; on the fix 0 in all six, the faulting app pc as natively; without a
vfork child unchanged. DynamoRIO's suite (run 47240660308): the same failures after reruns. Signals the app sends itself
(`abort`, `raise`) are not covered: Open items.

**The exit synch waiting for a thread that is gone, fixed in the fork** (branch `fix-exit-synch-gone-thread`,
[lhns/dynamorio#47](https://github.com/lhns/dynamorio/pull/47), merged as `2d7042e2`). te_sig's post cells (a thread
faults some ms after main's go, main then `_exit(3)`) hung about 1 in 1,000 runs at a 1 ms window on DynamoRIO alone and
the empty client: main won the end with `exit_group`, held `thread_initexit_lock` in `synch_with_threads_at_exit` and
waited forever for one thread to take its suspend signal; about 100 others waited on the lock. The target was the
faulter: its SIGSEGV came once `dynamo_exited` was set, took the squelch in `main_signal_handler_C` and ended the thread
with its record kept (`tgkill`: ESRCH). Without exit hooks `dynamo_process_exit` sets `dynamo_exited` with no synch, then
runs the post-exit synch; a fault in that window left the synch waiting for a thread that no longer existed. Our client
has exit hooks (the pre-exit synch runs before the flag), so it never hung (diag fork build, lab `lab-posthang-diag`, run
47248032526, 9 hangs, **[measured]**). The suspend wait now polls every 10 ms and abandons a thread `tgkill(pid, tid, 0)`
no longer finds, as it already does one waiting in vfork. Lab `lab-phab` (run 47260719639; EPYC 9V45 x2, 9V74, Xeon 8573C,
6975P-C x4; `segv` and `ksegv` post, with and without vfork, 1 ms, 2,400 runs per cell, mode and arm, interleaved)
**[measured]**: `d4c96bd9` 16 hangs of 19,200 (DynamoRIO alone 13, empty client 3), the fix 0 of 19,200. DynamoRIO's
suite (run 47260750595): one-side failures only known flakes. On the merged head `2d7042e2` (#44, #45, #47; lab
`lab-head2d`, run 47269458285, Xeon 6975P-C x4): the refusal cells 200 of 200 each exit 86 without a hang, the post cells
at 1 ms 200 of 200 each exit 3.

The post cells' criterion changed with it: a thread's fault and main's `_exit` race, and natively either can win under
load; the 1 ms window only holds because native `exit_group` takes microseconds. Under DynamoRIO main's `_exit` reached
`exit_group` 4.5 to 16.6 ms after its stamp in the wrong runs (scheduler runqueue wait), and in each the faulter had
claimed the end first. The post cells now pass at 30 ms and report 1 ms without counting it. `test/exit_fault` already
waits 20 ms. 30 ms (lab `lab-posthang`, run 47177811388; EPYC 7763, 9V74 x2, Xeon 8573C, 6973P-C, 6975P-C x3), 960 runs
per cell and arm, every post cell **[measured]**: native, DynamoRIO alone, the empty client and the client each 10,560 of
10,560 exit 3, no hang in 31,680 runs under DynamoRIO. 1 ms (run 47229232988): native 10,560 of 10,560; DynamoRIO alone
6 hangs and 7 wrong statuses, the empty client 4 and 2, the client 0 and 4.

**Java crashing under a handled SIGTERM storm while it spawns, fixed in the fork**
([lhns/dynamorio#46](https://github.com/lhns/dynamorio/pull/46), merged as `7a2e78dd`). A signal that interrupts an
auto-restart syscall keeps the syscall's context to restart it (i#1145); delivered only later, that context sent the
thread back into the old syscall with the registers of then. In Java an ignored SIGCHLD arrived in forkAndExec's read
of the exec-error pipe, stayed pending past the next posix_spawn, and its default action put the thread back into
that read from inside it **[source, measured]**: in 13 of 16 crashes the crash's r12 equals the last restart frame's,
and rsp is that frame's sp + 0x70 (lab-only prints, fork `lab-jspawn-sigdiag`, run 47243923833). Now the frame belongs
to the syscall, not to the pending entry: it is dropped when the thread starts another syscall; it goes with the first
signal delivered at the syscall's return, so the syscall restarts after a SA_RESTART handler or the default action
and returns EINTR otherwise; a third pending entry of a signal drops the frameless one, not the frame; and signals the
app ignores are delivered after the others, so they never take the frame from a handler. Evidence **[measured]**:
- Java, SIGTERM handled, a SIGTERM to the process group every 2 ms for 10 s of spawning from four threads: without the
  fix 16 of 16 crash, with it 0 of 16 (runs 47249209132, 47256456389); on the final commits 0 of 12 on DynamoRIO alone,
  under the client and not following children, debug 0 of 16 with no debug check failure (run 47288320162).
- `spawn_mt 4 10 trap pipe` 16 of 16 fail against 0; `spawn_mt 4 10 trap` not following children (`waitpid` under the
  storm) base 12 of 12 fail, the fix 0 of 12 (run 47289690862).
- `test/sig_restart` (a read interrupted by signal mixes; native 20 of 20 each), local, rounds right of 60: chld-storm
  22 to 60, ign-storm 20 to 60, chld-io-eintr 1 to 59, ign-eintr 55 to 60; base also segfaulted in 2 of 6 runs.
- DynamoRIO's suite: the same failures (runs 47249061481, 47276834702, 47289668468).

**SIGCHLD's SA_NOCLDSTOP and SA_NOCLDWAIT reach the kernel** ([lhns/dynamorio#49](https://github.com/lhns/dynamorio/pull/49),
merged as `3acfae00`). DynamoRIO installed its handler without them, so an app with SA_NOCLDWAIT got zombies its
`waitpid` reaped instead of ECHILD, and with SA_NOCLDSTOP its handler ran for a child's stop and continue.
`test/sig_chld`: base fails 3 of 4 cases in 5 of 5 runs, the fix passes 5 of 5; suite run 47289678777 the same
failures **[measured]**. A first version also left SIG_DFL signals with an ignoring default to the kernel; that hid
SIGCHLD and SIGURG from clients' signal events (`client.signal`, `client.exception`, `linux.xarch` failed 20 of 20,
run 47279039287), so it stays out; an option for it is planned (Open items, ignored signals).

**A signal arriving while DynamoRIO delivers another, fixed in the fork** (branch `fix-nested-signal-drop`,
[lhns/dynamorio#50](https://github.com/lhns/dynamorio/pull/50), merged as `306b017c`). A signal arriving while DynamoRIO
delivered another was dropped (i#194), real-time signals ran newest first, and past `max_pending_signals` DynamoRIO
allocated heap in its signal handler **[source]**. The asynchronous signals now stay in the kernel meanwhile and
real-time signals are delivered first in, first out; a debug check at each cache entry asserts the block was undone
**[measured]**:
- `test/sig_nested` rt (20 SIGRTMIN queued to a thread): base 0 of 150 rounds right, the fix 150 of 150.
- `suspend_sig handler burst`: base loses 56 to 162 of 1000 in 3 of 10 runs, the fix none; `sig_stopcont` (lab branch `lab-nested-check`, not a ctest: 5 of 20 fail natively here; SIGSTOP and
  SIGCONT in a storm) clean.
- Its first version cleared `signals_pending` after the unblock, over a signal released there: that, not i#6105, was
  `sig_restart`'s chld-one, now at native (lab run 47328000640).
- i#6105 (a signal arriving between DynamoRIO's last pending check and an app syscall waits for the syscall to return;
  for a blocking one, possibly forever): **fixed by #58** (`1793f3e5`, below) and #63, which closed the `jle` of the check. `test/sig_late` is a delivery-latency
  test, not a proof: its SIGCHLD stream wakes the sleeper every 50 us, which rescues the window, so it showed no late or
  lost handler on #50 in 90 runs (27,000 signals), nor on base `3acfae00` apart from the nested drop (1 to 5 lost per
  run in 46 of 90).

**The exit without an exit event, fixed in the fork** (branch `fix-exit-synch-pr2`,
[lhns/dynamorio#36](https://github.com/lhns/dynamorio/pull/36), merged as `2c382c17`). Without an exit event (DynamoRIO
alone, an empty client) a release build set `dynamo_exited` unlocked, before any synch; the client's exit event made it
synch first. A new thread inside its locked init then took its TLS safe-read fault after the flip, the SIGSEGV squelch
for exited processes ended it with `thread_initexit_lock` held, and every thread, the exit's synch included, waited on
the lock forever **[source]**. That was the 1,000-thread "minute or more" stall too. The flag is now set under the
lock, DynamoRIO's own safe-read faults recover instead of being squelched, and a thread that finds the exit committed
waits without the lock, with every signal blocked. Evidence (lab `lab-exit-synch-ab2`, run 46577312957, base and fix
interleaved, EPYC 9V74, 9V45, Xeon 6975P-C) **[measured]**: `thread_exit 64 300` without a client hung 63 of 480 on
base, 0 of 480 with the fix; 1,000 threads 32 of 156 against 0 of 156, at most 4.5 s, medians 2.2-3.0 s against base's
2.2-2.6 s; base with a marker in the squelch, 54 of 54 hangs had a thread squelched in a locked safe read; under the
client 0 of 288 both. Exit status and dumper per fault kind as base under the client and without the hangs without
one; regression set 0 bad; stress set 0 bad (duckdb 0 of 240, signal 0 of 1,270, reg/flags 0 of 1,020 under the client
and 0 of 1,020 alone, short 0 of 3,795); DynamoRIO's suite the same failures (run 46577326719). Open: with the exit
synch's bound forced to 5 loops, a fault after `_exit` decided the status in 1 of 40 (0 of 40 at the default bound); a
full fix needs an owner decision on threads that never reach a safe spot.

**Flushes under code churn, fixed in the fork** (branch `fix-flush-synch-batch`, lhns/dynamorio#37, `543d9156`). A flush
waited for the threads still in DynamoRIO's linking state one at a time. Under code churn on many threads each of those
was usually queued for `bb_building_lock`, so a flush took 20-45 ms, flushes ran back to back and every other thread
entering DynamoRIO waited them out: `regstress 8 3 fmajit sig` (8 threads each remapping about 320 blocks of FMA code,
main sending signals) took 50-330 s instead of 3 s, 20 of 20 over the 60 s limit. Not a deadlock: every wait was
bounded, a 900 s limit let 3 of 3 finish (slowest 330 s). Not the client's: an empty client whose blocks cost what the
client's helper blocks cost (40 meta instructions, stored translations, about 70 us a block against 7 us) hangs the
same. Cheaper client blocks were not enough: without the pending check's clean call -15% build cost, without stored
translations -11%, both -24%, all still 4 of 4 over 120 s (run 46578286667, EPYC 7763). The flusher now asks every
linking thread first and then waits, so the waits overlap. **[measured]**, base 70686797 against the fix, interleaved,
10 runs each, 60 s limit (run 46631571272):

| fmajit sig | EPYC 7763 base | fix | Xeon 6975P-C base | fix |
|---|---|---|---|---|
| client, 6 threads | 0/10, slowest 16.0 s | 0/10, 3.5 s | 0/10, 18.3 s | 0/10, 3.3 s |
| client, 8 threads | 10/10 bad | 0/10, 3.9 s | 10/10 bad | 0/10, 3.4 s |
| client, 12 threads | 10/10 bad | 0/10, 4.3 s | 10/10 bad | 0/10, 3.5 s |
| padded empty client, 8 | 10/10 bad | 0/10, 4.0 s | 10/10 bad | 0/10, 3.5 s |
| empty client, 8 | 0/10, 4.8 s | 0/10, 3.6 s | 0/10, 4.0 s | 0/10, 3.5 s |

The stress set's `short` runs (1 s each) also took 13-14 s on EPYC 9V45 and 9V74, now 3.6-7.3 s (traces off) and
2.2-2.7 s (traces on), the faster code churn of traces off (above). Speed within noise (`bench/ab.sh`, Xeon 6975P-C, base to fix: duckdb varied
7.34 to 7.19 s, java 10.14 to 10.16 s, node 2.86 to 2.78 s). Stress set 0 bad (duckdb 0 of 240, signal 0 of 1,300,
reg/flags 0 of 1,020 under the client and 0 of 1,020 alone, short 0 of 4,500). Fork suite the same failures on both
after reruns, `client.attach_test` 0 and 2 of 20 a known flake (run 46631373615). Still a throughput limit, not
removed: all block builds share one lock, and a flush still waits for every thread mid-dispatch. More threads
regenerating code at this rate, or blocks costlier to build, can bring it back.

**A trace's area list freed by a flush, fixed in the fork** (branch `fix-trace-abort-multi`,
[lhns/dynamorio#48](https://github.com/lhns/dynamorio/pull/48), merged as `075f3a0d`). A flush squashes each thread's trace
in progress whose area list overlaps the flush region (`flush_fragments_thread_unlink`), then walks the shared areas that
overlap it. Between the two an area can grow into the region: threads not linking (at a syscall, handling `fmajit`'s
mmap/mprotect) still add and merge areas. The walk then meets a multi-init entry of a parked builder's `trace_vmlist`,
takes the "stale multi-init entry" path (case 9381) and frees the entry with the rest of its also chain, while the
builder's list still points at them. The builder's next `trace_abort` or emit frees them again, often after they were
reused as another thread's block list: internal crashes (status 255, a SIGSEGV DynamoRIO sends itself, a pc on a `jmp` in
the cache or gencode) and hangs, with traces on only **[measured]**: poisoned frees put the first free at the case-9381
path in 20 of 20 cross-thread reports (run 47225490088); a probe at the squash check and at the walk showed the builder
parked at both, with the same list, the area not yet overlapping at the check (run 47248073396): not a hole in the flush
synch. It predates #37 and every merge commit attributed (runs 46714430966, 46716857720). The client hid it on most
runners (blocks cost more, fewer traces grow across an area merge) but not all: CI's traces-on job, regc `fmajit sig`
1 of 10 (a hang). The walk now first aborts each trace that holds an entry of the area (the owner is synched with the
flush, as for the squash before), then walks.

Run 47269881687 (lab `lab-tsquash`), base `2d7042e2` against the fix `d47ab96f`, interleaved in each job, bad of runs, `regstress 8 3 fmajit sig`, traces on **[measured]**:

| part | CPU | base | fix |
|---|---|---|---|
| m1, DynamoRIO alone | Xeon 6975P-C | 41/400 | 0/400 |
| m2, DynamoRIO alone | Xeon 6975P-C | 39/400 | 1/400 |
| m3, DynamoRIO alone | Xeon 6975P-C | 43/400 | 0/400 |
| m4, DynamoRIO alone | EPYC 9V74 | 45/400 | 0/400 |
| c1, client | Xeon 6975P-C | 4/300 (255 255 139 139) | 0/300 |
| c2, client | EPYC 7763 | 1/300 (139) | 0/300 |
| c3, client | Xeon 6975P-C | 4/300 (255 139 137 137) | 0/300 |

DynamoRIO alone 168 of 1,600 against 1 of 1,600; under the client 9 of 900 against 0 of 900. The lab log does not tie a
failure line to its arm, so the fix's one bad run in m2 is not identified. DynamoRIO's suite the same failures as base
apart from known flakes (run 47269875311). On the merged head alone (lab `lab-tres`, run 47278012711): DynamoRIO alone,
traces on, EPYC 7763 0 of 800, Xeon 6975P-C 1 of 800, 6973P-C 0 of 800, 6975P-C 0 of 800; under the client, EPYC 9V74
0 of 600, 6975P-C 0 of 600. The one failure and one more: Open items.

**A lock-order inversion in #48's squash, fixed in the fork** (branch `fix-squash-lock-order`,
[lhns/dynamorio#51](https://github.com/lhns/dynamorio/pull/51), merged as `f478a888`). #48's late-trace squash found a
trace's owner with `get_list_of_threads()`, which takes `all_threads_lock`, inside the shared-area walk, where the flusher
holds `shared_cache_flush_lock`, `shared_delete_lock`, `change_linking_lock` and the shared vm areas lock, all ranked above
it. A vfork child marked for execve takes `all_threads_lock` then `shared_cache_flush_lock` (#43): a possible deadlock,
and a rank assert on debug builds **[source]**. Found by review, not by a failure. The owner is now looked up in the thread
snapshot the flusher took at synch time under `thread_initexit_lock`, which it still holds: the same threads, no lock.
Base `3acfae00` against the fix, interleaved (lab `lab-tlock`, run 47304944450), 0 bad on both arms in every cell
**[measured]**: `fmajit` DynamoRIO alone 3 x 400 per arm (Xeon 6975P-C), under the client 300 (EPYC 9V45) and 300
(6975P-C); `spawn_mt` traces on, alone 200 (9V45) and under the client 200 (6975P-C). DynamoRIO's suite the same failures
as base apart from known flakes (run 47304955311). Debug builds reached the squash once in 1,300 runs per arm (lab
`lab-tlock2`, runs 47324379342 and 47335916488), on the fix, without a rank assert; base never reached it, so the deadlock
is argued from the lock ranks, not reproduced.

**The vfork lock ledger's acquire window, fixed in the fork** (branch `fix-vfork-ledger-atomic`,
[lhns/dynamorio#52](https://github.com/lhns/dynamorio/pull/52), merged as `1eb11ee0`). `vfork_child_lock_note()` set the
acquiring flag before it raised the held count, so a vfork child killed between the two, holding one lock while it went
for another, was counted as holding none: `vfork_watch_end()` let the parent go on and every later waiter on the held
lock hung. The stop path had the mirror window **[source]**. The count and the flag now share one word (count shifted up
one bit, flag in bit 0), so each step is one atomic add and every point a child can die at reads right. Found by review.
The vkill cells on the fix (lab `lab-vled`, run 47307419177): 6 parts x 3 cells x 200, 0 bad, 0 hangs in 3,600
**[measured]**. DynamoRIO's suite green on release and debug (run 47336303246).

**A lost suspend signal at exit, fixed in the fork** (branch `fix-suspend-rt-signal`,
[lhns/dynamorio#54](https://github.com/lhns/dynamorio/pull/54), merged as `28df87e7`; [ADR 0013](adr/0013-real-time-suspend-signal.md)).
DynamoRIO's suspend signal on Linux was SIGILL, which does not queue: sent while the target's own SIGILL (a `ud2`) was
pending, it merged into it and was dropped, the send still succeeded, and the exit synch waited forever for an ack
(`os_thread_suspend_common`) **[measured]**: `test/exit_faulting.c` (8 threads fault in a loop, main `_exit(3)`s after 1,
20 or 200 ms; native 960 of 960 exit 3) hung 7 of 2,400 (lab run 47270545026) and 11 of 1,920 (run 47273570532) on
`2d7042e2`, `ill` only; every dump has main in the exit synch on the first app thread, `suspend_count = 1`, `suspended =
0`, SIGILL neither pending nor blocked; the 1 ms post-cell `ill` hang (run 47229232988) has this shape. The suspend signal
is now real-time signal 48 (QEMU keeps SIGSTKFLT, nudges keep SIGILL), which queues: the payload carries the suspend
signal's number so the recogniser tells it from an app's own 48, and the send retries on EAGAIN (a failed send would be
taken as done and clean up a running thread). A first suite run had every attach, detach and static test failing 20 of
20: `signal_reinstate_handlers()` ignores every delayable signal during init and attach and 48 is delayable, so the
takeover's suspends were ignored; 48 is now exempt (and `api.detach_signal`, which hardcoded SIGILL, uses 48). `#50`'s
`async_signal_set()` excludes the suspend signal, so 48 is never blocked or held. Diagnosis lab `lab-xl8ab` (run
47276617798; EPYC 9V74 x2, Xeon 6975P-C x6; `ill` at 20 and 200 ms, DynamoRIO alone and the empty client, 2,080 runs per
arm) **[measured]**: base `2d7042e2` 18 hangs, suspend on SIGSTKFLT 0, on 48 0; native 1,040 of 1,040. The fix against
`1eb11ee0` (lab run 47349554419; `ill` and `fpe` at 1, 20 and 200 ms; EPYC 7763, 9V45, 9V74 x3, Xeon 6975P-C x3): base 2
hangs of 2,112, the fix 0 of 2,112, native 1,056 of 1,056. DynamoRIO's suite (run 47349435628): no test fails only on the
fix; `signal_pre_syscall` 5 of 20 on base, 7 of 20 on the fix; `detach_test` 20 of 20 on both. A trylock variant only
moved the wait and asserted on a debug build; dropped. `test/suspend_sig.c` (the app uses 48 with a handler, blocked with
`sigwaitinfo`, and `SIG_IGN`, while four threads spin through the exit's suspend; paced, one signal at a time): the
handler and `ign` modes are the ctests `suspend-sig-handler` and `suspend-sig-ign` (`ign` since #59, 20 of 20 on `0ea1ad04` and native); `suspend_sig ign`: SIGSEGV 20 of 20 under `28df87e7` (0 of 40 on `b4264d09`), a #54 regression (lab run 47399712180, 20 runs
a cell, interleaved: DynamoRIO alone 1 of 20 ok, with the client 0 of 20; native and the old pin 20 of 20), fixed by #59
(below); the `wait` cell fails on both pins (8 to 12 of 20 under DynamoRIO and the client: hangs and exit status 176;
native 20 of 20), open for the kernel hold below. An unpaced burst of 1,000 queued real-time signals loses some on base whatever the signal number
(released `2d7042e2`, 40, 48 and 56 alike): #50 and the kernel hold (Open items) are what close that.

**A trace builder's freed last fragment, fixed in the fork** (branch `fix-private-flush-last-fragment`,
[lhns/dynamorio#55](https://github.com/lhns/dynamorio/pull/55), merged as `443f3add`). A flush by another thread queued a
trace builder's temp-private block; the builder freed it at its next synch point (`vm_area_flush_fragments()` from
`check_flush_queue()`) without invalidating `last_fragment`, which still pointed at it: a use-after-free on release, the
`link.c:615` assert on debug (about 1 in 100 debug runs of `fmajit sig`, traces on) **[measured]**: poisoned frees with
tagged deletion paths, 7 of 7 tagged reports on that path (lab `lab-tres`, run 47349473896). Debug A/B (lab
`lab-pflush`, run 47362040104, 960 runs per arm): the assert 3 on base, 0 with the fix. Release A/B 0 of 600 on both
arms: no release failure attributed.

**`handle_modified_code`'s assert on a deleted writer, fixed in the fork** (branch `fix-selfmod-deleted-writer`,
[lhns/dynamorio#56](https://github.com/lhns/dynamorio/pull/56), merged as `2ba04c0c`). Debug only: a writer block deleted
by another thread's flush and outside the written region failed an assert that expected only traces there; release took
the right path. Debug A/B (same run): 10 on base, 0 with the fix.

**mprotect over a merged area with holes, fixed in the fork** (branch `fix-mprotect-holes`,
[lhns/dynamorio#57](https://github.com/lhns/dynamorio/pull/57), merged as `1b46addd`). DynamoRIO protects and unprotects
an executable area as one range, and adjacent JIT mappings of different threads can merge into one area. If one is
unmapped meanwhile, `mprotect` changes the pages up to the hole and fails with ENOMEM. A failed unprotect leaves a page
read-only that DynamoRIO thinks is writable, so the next write reaches the app as a SIGSEGV (`regstress fmajit` 139, about
1 run in 3,200); a failed protect leaves code built from writable pages (the `os.c:5917` assert on debug). On ENOMEM the
change is redone page by page, skipping the holes, and the memory cache is updated per page **[measured]**: a lab-only
print caught a failed `mprotect W` just before the app's SIGSEGV (lab run 47368004790; 3 failed unprotects and 1 failed
protect in 6,400 runs). Lab run 47363039578, `regstress fmajit`, base `28df87e7` against the fix, 6,400 runs per arm, alone
and under the client: base 1 bad on DynamoRIO alone (a crash), 0 under the client; fix 0 and 0. DynamoRIO's suite (run
47413272267, release and debug, failures rerun 20 times): no test fails only on the fix.

**i#6105, a signal pending before a blocking syscall, fixed in the fork** (branch `fix-syscall-entry-window`,
[lhns/dynamorio#58](https://github.com/lhns/dynamorio/pull/58), merged as `1793f3e5`). A signal arriving between the last
`signals_pending` check and the app's syscall left a blocking syscall (`futex`, `nanosleep`, a pipe read, `ppoll`,
`sigsuspend`) asleep with the signal pending and undelivered; natively the kernel ends it with EINTR (or restarts it).
The base has the same bug. Such a syscall is now completed as if the signal had interrupted it (pc after the syscall,
`rax = -EINTR`, so the restart path delivers the signal and restarts per `SA_RESTART`; `nanosleep` gets its remainder),
only for syscalls that can wait for an event (`os_syscall_may_block()`), in two places: `record_pending_signal()`
(arrival in `fcache_enter` after its check) and `handle_system_call()` (checked on every iteration of the enter loop).
**[measured]** with `test/syswin.c` (lab `lab-sew`: 5 sleepers in `futex`, `nanosleep`, a pipe read, `ppoll` and
`sigsuspend`; thread-directed signals from a native sender, paced by acks; no ack in 1 s is a hang), the window widened in
`fcache_enter`: head 20 of 20 bad on two CPUs, the fix 0 of 40; widened between the dispatch check and `fcache_enter`: the
first version of the fix 40 of 40 bad, this one 0 of 40; native 0 of 40. At natural width the window is too narrow to
discriminate (0 hangs in 240 runs per arm), so the widening arms are the evidence. `sig_late` 0 bad, as on head and native;
the `suspend_sig` loop 0 of 60. DynamoRIO's suite, base against the fix, release and debug on two CPU models: the same set
fails on both (known flakes). The `-ignore_syscalls` inline path needs no change: a signal arriving after its
syscall-skipping jump is already delivered at once.

**The app's own signal 48, fixed in the fork** (branch `fix-app-signal-48`,
[lhns/dynamorio#59](https://github.com/lhns/dynamorio/pull/59), merged as `0ea1ad04`). Two regressions of #54, which made
48 DynamoRIO's suspend signal. (1) A signal the app ignores (`SIG_IGN`), arriving in a native or stopped thread:
`execute_native_handler()` handled `SIG_DFL` but only asserted on `SIG_IGN` (debug), so a release build jumped to handler
0x1, a SIGSEGV with `si_code` 128; natively the kernel drops an ignored signal at send, but the suspend signal still
reaches such a thread because those keep it unblocked. It is now dropped. (2) The sigstack overflow: our handler had
`SA_NODEFER` for the suspend signal, so the kernel built one frame per queued 48 on the 24K sigaltstack before the handler
ran: a 139 when the kernel could not write a frame, a 255 when the overflow landed in DynamoRIO code (`record_pending_signal`'s
prologue). 48 is now blocked in its own handler, so the next one arrives after the sigreturn; i#184 (a suspend while the
thread is in our handler for another signal) is unchanged, because 48 stays out of every other handler's mask.
**[measured]**: lab `lab-sigign`, run 47424795861, base `28df87e7` against the fix, 48 runs per arm (EPYC 7763, 9V45,
Xeon 8573C x2), `suspend_sig` modes: `ign` fix 48 of 48 under the client and 47 of 48 on DynamoRIO alone, base 7 and 23 of 48;
`ignall` 48 of 48 everywhere; `handler` fix 48 and 47, base 48 and 48; `wait` 20 and 29 of 48 on the fix, 21 and 16 on
base (the known loss of queued real-time signals, `fork-rt-signal-burst`). The lost-suspend cells of #54 (lab run
47424815333, 2,112 runs per arm): both arms exit 3 every time, 0 hangs. DynamoRIO's suite (run 47424828638): no test fails
only on the fix. Left open: "Cannot correctly handle received signal 11 ... default action in native thread" (status 40),
DynamoRIO alone only, about 1 run in 50, on base too; fixed separately.

**A fatal signal the app sends itself, re-raised from the app's context** (fork branch `fix-reraise-from-app`,
[lhns/dynamorio#60](https://github.com/lhns/dynamorio/pull/60), merged as `1717554e`). `abort`, `raise` or a `kill` of the
app's own pid is delayed to dispatch, and its default action ended the process from DynamoRIO's context, so the core showed
DynamoRIO's pc and stack instead of libc's. `reraise_from_dispatch()` (the last thread group, signals that are not forged,
Linux x86-64) builds the app's frame on the app's stack, runs `dynamo_process_exit()`, blocks all signals, sets `SIG_DFL` and
requeues the signal with its siginfo (after the exit, because a debug exit restores the mask), and sigreturns onto the
frame; if the signal is not pending at its default action by then it exits with 128+sig. Other threads in the window are
terminated and cleaned if the exit synchs; in release with no synch they keep running in the cache under DynamoRIO until the
signal lands, the same window as base's kill path (none runs natively). **[measured]**: local matrix (release and debug:
abort, tgkill, an outside kill, alternate stack) matches native on status, core pc, `si_code` and sender; lab
`lab-raisecore` (run 47374014576) abort and kernel-SEGV cores in libc 80 of 80, against DynamoRIO internals on base;
`lab-raisepost` (run 47385002716) 0 hangs in 10,560 runs per arm; DynamoRIO's suite (run 47429380758) no test fails only on
the fix. The fallback does not catch a signal whose delivery the kernel drops (a requeued blocked signal is queued
anyway): for a pid namespace's init that is #62. Known difference, not fixed: when one thread `tgkill`s another with a fatal
signal the core has only the target thread (natively every thread).

**A namespace's init ignores a default-action signal, as natively** (fork branch `fix-init-ignores`,
[lhns/dynamorio#62](https://github.com/lhns/dynamorio/pull/62), merged as `00e74c65`). The kernel drops a signal sent to a
pid namespace's init when its action is the default; only a fault the kernel forces ends init. Under DynamoRIO the action is
our handler, so init died of a SIGTERM it survives natively, and DynamoRIO's own kill was then dropped too and it ran on
(a 255 with "stack smashing detected" in release). As pid 1, `execute_default_action()` treats such a signal as ignored
unless it is a kernel fault (`si_code > 0` or `SI_KERNEL` for SEGV/BUS/ILL/FPE/TRAP). **[measured]**, local Docker with
`unshare --pid --fork --mount-proc --kill-child`, release: ok 0, term 7, abrt 139 with the core at libc+0x289a2, tgkill and
an outside kill timing out, all as native (base gives 255 for term and abrt); suite (run 47446064195) no test fails only on
the fix. Found on the way, pre-existing and debug only: a kernel fault's default action hits the `heap.c:2029` assert
(unfreed blocks at exit), on base and fix, as init or not; open as its own small item.

**Reroute once** (fork branch `fix-reroute-once`, [lhns/dynamorio#61](https://github.com/lhns/dynamorio/pull/61), merged as
`74f8ec22`). `reroute_to_unmasked_thread()` sent a new copy of a blocked process-wide signal to every other thread where it is
unblocked, so the app got that one signal once per such thread; a copy sent with `SI_QUEUE` counts as process-wide again, so one
that lands on a thread inside the app's handler was rerouted once more (the same code upstream). It stops after the first thread
the signal is sent to. That was the cause of the SI_KERNEL SIGSEGV at `main_signal_handler`'s first instruction in
`suspend_sig handler 48` and of the 255 in `record_pending_signal`: the core (lab run 47404564221) shows the crashing thread's
32K sigaltstack holding seven nested signal-48 frames, six of them reroute copies, and the app's `seen[]` the rerouted values
arriving 2 to 4 times. **[measured]** (lab `lab-reroute-once`, run 47434544800, base `0ea1ad04` against the fix, interleaved;
Xeon 6975P-C x5, EPYC 7763 x2, Xeon 8573C, EPYC 9V74): `suspend_sig handler 48` paced 60 of 400 bad against 0 of 400 (native 0 of
400); with a 200 us linger in the app's handler 276 of 400 against 0 of 400; `reroute_once` 400 of 400 against 0 of 400 (the
suite's `linux.signal_reroute_once`: the main thread blocks SIGUSR1 and sends it 100 times to 4 threads, 107 to 142 arrivals
before, 100 after); first signal before the threads start 120 of 120 against 0; under the client sp1 / linger / `reroute_once`
10 / 34 / 50 of 50 against 0; no hang and no overflowed sigaltstack in any job; 200 queued 48 and 40 at one thread 0 of 240 on
base, fix and native. DynamoRIO's suite (run 47434584164): the same failures after rerun on both sides, apart from known
flakes; `linux.signal_reroute_once` passes in all four builds.

**A new thread keeps the mask it inherits at the clone** (fork branch `fix-thread-start-mask`,
[lhns/dynamorio#64](https://github.com/lhns/dynamorio/pull/64), merged as `d7d9c4eb`). A new thread's view of the app's mask
was empty at inherit; its first swap to DynamoRIO then filled it from the kernel mask, which lacks what DynamoRIO does not
block there for the app. Until the thread's first `sigprocmask` it was taken to accept signals the app blocks everywhere: a
process-wide one was rerouted there and default-acted (`suspend_sig wait` 40 exit 168, `wait 48` exit 176, or a hang at
exit), and an app handler could run in a thread glibc had not set up. For an app clone (`start_blocked`),
`signal_thread_inherit()` copies the parent's view from the clone record and the first swap keeps it
(`app_mask_inherited`); client threads (i#2337) and taken-over threads are unchanged. **[measured]**: lab `lab-sp3a` (run
47451173022) no 168 or 176 on the fix, its hangs all lost waits (the held-signal problem, #53); `lab-sp3ab` (run 47454644562,
Xeon 6975P-C x4) wait 48 and wait 40, DynamoRIO alone and the client: base 137 of 160, #64 131 of 160, #64 with the sigwait
change (lab only) 160 of 160; suite (run 47451184474) no test fails only on the fix.

**The kernel holds every asynchronous signal the app blocks, and a signal before a blocking syscall ends it with EINTR**
(fork branch `fix-kernel-hold`, [lhns/dynamorio#53](https://github.com/lhns/dynamorio/pull/53), merged as `4b4c19e6`, with
#58 and [#63](https://github.com/lhns/dynamorio/pull/63), merged as `15352432`, under it).

*Syscall-entry window (#58, #63; i#6105).* #58 (above) ended a blocking syscall that a signal reached between the last check
of `signals_pending` and the syscall instruction. It began after the `ret` of `fcache_enter`'s check and missed the `jle` of
`cmp signals_pending, 0`: a signal arriving with the pc at the `jle`, after the compare had read 0, was recorded but not seen
by the check, and the syscall slept with it pending. #63 widens the range to the `jle` itself plus [`no_signals`,
`fcache_return`); the path that returns to the caller stays excluded (the thread is already on its way back to dispatch,
where the pre-entry check runs). The labels are found by decoding (the emitter does not return them). **[measured]** with
`syswin` (lab `lab-sew`) at natural width, 640 runs per arm of 6,000 signals each over 8 jobs: head 18 hangs, 17 in `ppoll` or
`sigsuspend` (with `-no_ignore_syscalls`, what the launcher uses, 8 of 320; with DynamoRIO's default 10 of 320), this change
0 of 640. A wider variant (a loop of about 7 us after the compare; lab only): head 40 of 40 hangs, fix 0 of 40. Suite, base
against the fix, debug and release on two CPU models: the same failing sets after rerun, known flakes.

*Kernel hold (#53).* One owner of the kernel's signal mask: `kernel_mask_compute()` (the app's blocked set restricted to the
signals the kernel may hold, plus DynamoRIO's temporary holds) applied absolutely with `kernel_mask_apply()` outside our
handler and `kernel_mask_to_frame()` inside it; it replaces the relative block/unblock pairs of #38 and #50. So `sigwaitinfo`,
`sigtimedwait`, `sigwait`, `sigpending` and a signalfd of such signals work unemulated, in order and counted. Not held:
SIGSEGV/BUS/ILL/FPE/TRAP, the alarms DynamoRIO multiplexes, the suspend signal, the nudge signal; a signalfd with one of those
keeps the pipe emulation. DynamoRIO-held instances move to the kernel when the app blocks a signal (drain, requeue
DynamoRIO's, then drained), under `receive_block()`/`accessing_sigpending` like `receive_pending_signal()`. An app thread keeps
the mask it inherits at the clone (#64), also at #53's first swap to DynamoRIO. This is ADR 0012's planned widening; ADR 0012
stays as it is.

Gate (lhns/v3compat labs and suite, 60 runs per arm over five CPU models; head `d7d9c4eb` against #53, also through the
launcher) **[measured]**:

| Cell | Head | #53 | Note |
|---|---|---|---|
| sd1-sd6 (`sig_daemon`: sigwaitinfo, sigtimedwait, sigwait, proc and thread) | 60/60 bad | 0/60 | fixed |
| hld, nsr (`sig_hold`, `sig_nested` held) | 60/60 bad | 0/60 | fixed |
| sif (signalfd) | 60/60 bad | 0/60 | fixed |
| ron (`reroute_once` nowait) | 32-34/60 bad, all hangs | 0/60 | fixed |
| sd7, sd8, sp1, sp5 (ign), sp6 (ign burst), spl (sp1 linger), nst, sc, stc, si, sus, sup | 0 | 0 | |
| `sig_late`: read, futex, epoll, nanosleep, wait4, mmap | 0 | 0 | |
| `spawn_mt` c, cc, ch, cp, ct; Java trap, nostorm (30 each) | 0 | 0 | |
| `sig_pile` pl, plc, pl2, plc2; `reroute_once` ro | 0 | 0 | |
| `syswin` natural width (5 sleepers incl. ppoll and sigsuspend, 80 runs, native 0 too) | 0 after #63 (18/640 hangs before it) | 0 | |
| sp3 (`suspend_sig wait` with the app's own 48) | 27-38/60 hangs | 21-22/60 hangs | the 48 problem, not worse |
| sr (`sig_restart`, 900 per arm) | 6-8 bad | 4-12 bad | none a hang; a flake of head |
| DynamoRIO suite, debug and release, two CPU models | | same failing sets as head after rerun | known flakes |

Known limits of #53:
- In-handler DynamoRIO-held instances stay in DynamoRIO; a waiter in another thread for a process-wide instance held in
  DynamoRIO misses it; a blocked alarm is invisible to `sigwait`; a sender racing within microseconds of the app's mask change
  can slip an RT instance ahead; a pending signal does not survive `execve` (DynamoRIO's start ignores delayable signals);
  clients see blocked signals at unblock.
- A signal the app blocks across `execve` that DynamoRIO needs unblocked until the exec (the suspend signal 48, SIGSEGV,
  SIGBUS) is unblocked in the new image (`signal_exec_pre`).
- A signalfd closed from another thread is applied by its owner at the next cache entry, not while it sleeps in a syscall.
- Natively `nanosleep` returns EINTR with a handler whatever `SA_RESTART` says; under `SA_RESTART` DynamoRIO restarts it from
  the start (a full sleep again). Not a hang.
- At natural width the entry window is tens of ns: only widened lab arms discriminate (lab-only widening patches, not kept).
  `-no_ignore_syscalls` is what the launcher passes, so labs through `v3compat-run` exercise the non-ignorable path;
  DynamoRIO's default (inline ignorable) was run with `drrun` arms, 0 hangs after #63.
- `sig_toggle` and `sig_sfdclose` do not separate #53's first commit from the reviewed one (the races are too narrow at
  natural width); they show no regression, and that the signalfd-close case holds (head fails it 40 of 40).

**The app's signal 48 in a thread with no dcontext** (fork branch `fix-app-48-no-dcontext`,
[lhns/dynamorio#66](https://github.com/lhns/dynamorio/pull/66), merged as `893c16fc`). A starting or exiting thread keeps 48
unblocked for DynamoRIO's synch, and the app's 48 reached it. `main_signal_handler_C()` took any 48 there as its own takeover,
and `os_thread_take_over()` crashed on thread data not yet built (exit 40, "default action in native thread"). On AMD, the
i#3356 gs workaround also reset the clone-window child's segment (a copy of the parent's): exit 40, or, with no dcontext for the
segment, a NULL dereference in `tls_thread_preinit()` (exit 255, `tls_linux_x86.c:601`). The takeover and the workaround now
run only on our own suspend (`is_signal_for_us()`); the app's 48 goes back to the process (`rt_sigqueueinfo`, `kill()` fallback);
`tls_thread_preinit()` reads the owner safely. **[measured]**: lab 47477627181, `storm48` (the app sends itself a stream of 48s
while it creates and joins 300 short threads), base `4b4c19e6` against the fix: exit 40 in 470 of 600 runs on base and 0 of 600 on
the fix, exit 255 in 20 of 240 AMD unpaced runs (all at +0x14b7de) against 0; EPYC 9V45, 9V74 x3, 7763 x2, Xeon 6975P-C x3, 8573C.
Suites 47474486211 and 47477671190 clean.

**An exiting thread's held process-wide signals go back to the process** (fork branch `fix-exit-requeue`,
[lhns/dynamorio#65](https://github.com/lhns/dynamorio/pull/65), merged as `e15bda82`). `signal_thread_exit()` freed the thread's
pending list, losing process-wide signals that natively stay pending on the process. Before the free each process-wide entry is
requeued to the process (`rt_sigqueueinfo`, `kill()` fallback for EPERM off the leader), the list detached first; a failure counts
in `num_signals_dropped`. **[measured]**: `storm48` paced, lab 47474439611: base 0 of 90 per arm, the fix 90 of 90 (Xeon
6975P-C x2, EPYC 9V74); order, lab 47476983962: 0 inversions in every arm, native included, the fix 119 of 120 against base 2 of
120. Suite 47474494233 clean. A requeue that comes back to the exiting thread is dropped by the `is_exiting` branch, as before
(its own item). #65 had a regression, fixed by #70 (below).

**The app's 48 in a starting thread takes no DynamoRIO lock** (fork branch `fix-thread-lookup-own-suspend`,
[lhns/dynamorio#68](https://github.com/lhns/dynamorio/pull/68), merged as `73755cb9`). A thread with no dcontext called
`thread_lookup()` on any 48. Arriving inside `add_thread()`, the app's 48 made the lookup wait for the `all_threads_lock` its own
thread held, and main then waited forever on that thread's `thread_initexit_lock` (in reroute): the main cause of `storm48`'s
unpaced hangs. The lookup now runs only for our own suspend (the initiator holds `thread_initexit_lock`, so its target is never
mid-`add_thread()`); the app's 48 in a thread whose signal data is not set up goes back to the process, as #66 does with no
dcontext. **[measured]**: lab 47492163035, `storm48` unpaced, 120 runs per arm (Xeon 6975P-C x3, EPYC 9V45), hangs and runs that
lost one 48: base on DynamoRIO alone 82 and 37, base under the client 90 and 29, fix alone 21 and 99, fix under the client 3 and
117; paced clean. Suite 47492170133: nothing fails on the fix alone. Left: the remaining hangs are a livelock, about 30,000 48s in
a thread's list walked at each arrival and delivery (fixed by #69, below); the losses are the receive-time drop
(`fork-receive-defer`).

**The app's `sigtimedwait` takes as natively** (fork branch `fix-sigtimedwait-order`,
[lhns/dynamorio#67](https://github.com/lhns/dynamorio/pull/67), merged as `1406c90b`). The take follows the kernel's order
(synchronous signals first, then the lowest number, and the kernel's own pending first); a DynamoRIO suspend that the wait takes
goes back to the thread and the wait restarts; a signal of the set that arrives between the wait's pre-syscall and the kernel ends
the wait with EINTR and the post takes it from DynamoRIO's list. That covers `fcache_enter`'s window before the check
(`signals_pending`, then `signal_interrupt_syscall_before_entry()`) and the syscall instruction. **[measured]**: lab 47489860363
(EPYC 9V45, 9V74 x2, Xeon 6975P-C x5): `sigwaitall` base 0 of 80, the fix 80 of 80; `wait 40` 80 of 80 on both; `wait 48` base 80
of 80, fix 78 of 80. Suite 47490787929 clean. Residual: `wait 48` loses one instance in 1 to 2% of runs on both arms (a
process-wide 48 held in a thread that does not wait).

**A vfork child's record is not ours for the exit requeue** (fork branch `fix-exit-requeue-vfork`,
[lhns/dynamorio#70](https://github.com/lhns/dynamorio/pull/70), merged as `8eea781b`). Found by this round's exits cells: #65
made `vfork_sig` fail every run (exit 143, the parent killed by SIGTERM). When a vfork child dies of a signal its record is cleaned
up by its parent (`cleanup_after_vfork_child_death()` calls `dynamo_other_thread_exit()`), so `requeue_held_at_exit()` ran in the
parent, and `get_process_id()` (a raw `getpid`) was the parent's: the child's held SIGTERM, which it had sent itself, went to the
parent's group. `is_last_app_thread()` did not stop it (the parent's threads are in the same table). The requeue is skipped for a
record whose `owning_process` is not ours (what the dead child held died with its group, as natively), and the reroute of a blocked
process-wide signal skips such records too (a `tgkill` to a vfork child's thread fails with ESRCH but counted as found, so the
signal was lost; the window is narrow and this part has no test of its own). **[measured]** by the fork's lab 47506622225
(`lab-vfreq`, three CPUs, 10 runs a cell and arm): `vfork_sig` client dynamic, static, `term`, and DynamoRIO alone, `1406c90b` 0 of 30
ok in every cell (status 143), the fix 30 of 30; suite 47506628247 green. The pin round's lab on `1406c90b` found it (the
`vfork-sig-*` and `vfork-sig-term-*` ctests failed 10 of 10).

**The pending lists in constant time** (fork branch `fix-pending-tail`,
[lhns/dynamorio#69](https://github.com/lhns/dynamorio/pull/69), merged as `f6cb60d5`). In the unpaced `storm48` main's pending list
for 48 reached about 30,000 entries and main spent its time walking: `record_pending_signal()` walked to the tail on every append,
and `carry_syscall_restart()` and `signal_forget_syscall_restart()` walked every list for a `use_sigcontext` entry. A per-signal
tail pointer (an array apart from `thread_sig_info_t`, which the clone record copies) makes appends O(1), every list edit goes
through a few helpers, `num_restart` lets the restart walks return at once, and debug builds check the tail and the count after
each edit. **[measured]** by the fork's lab 47500636826 (`lab-tail`, 120 unpaced `storm48` runs per arm, 4 jobs, interleaved):
hangs (137) on DynamoRIO alone 44 on `1406c90b` against 9 with the change, the client 0 and 0; the rest lost one 48
(`fork-receive-defer`); paced 30 of 30 on every arm; suite 47500643723 clean. The 9 left are being diagnosed as their own item.

**A per-process list for held process-wide 48, nudge and alarm instances** (fork branch `fix-process-held`,
[lhns/dynamorio#71](https://github.com/lhns/dynamorio/pull/71), merged as `99bf2b4e`). DynamoRIO keeps 48 (ADR 0013), its nudge
signal and the alarms unblocked in every thread, so the kernel never holds them for the app. A process-wide instance the app blocks
everywhere landed on any thread, often main, and stayed in that thread's private list; a `sigtimedwait` in another thread never saw
it (`suspend_sig wait 48` hung on join). The receiving thread now stages such an instance; at its next dispatch or blocking syscall
it moves to a list in the sighand, in arrival order (a blocking syscall is ended with EINTR and restarted for this).
- `sigtimedwait` takes from the list after its own; a waiter already asleep is kicked with a tagged 48 its post recognises; an
  unblock (sigprocmask, sigreturn, the temporary masks) brings the instances to the thread; `sigpending` reports them; a thread that
  unblocked meanwhile gets the instance rerouted. Fork empties the list, detach puts it back in the kernel, execve loses it as before.
- Every EINTR of a `sigtimedwait` takes from the lists or restarts: the kernel ends a wait with EINTR when another thread, with the
  signal unblocked under DynamoRIO, dequeues the instance that woke it, which natively cannot happen. An app handler's signal still
  ends the wait with EINTR.
- The review (39b4cb9d to `382bb9c4`): a syscall ended for staging always restarts (a pipe `read()` or `accept()` returned EINTR);
  kicks are computed after the reroute; the reroute loops past 16; one kick attempt, no spin under `thread_initexit_lock`; detaching
  the last thread requeues staged instances to the kernel.

**[measured]** by the fork's lab 47519620022 (`lab-held`, base `f6cb60d5` against the fix, interleaved, 30 runs per cell and arm on
Xeon 8573C, EPYC 7763 x2): `suspend_sig wait 48` client 16 of 30 on base (the rest hang) against 30 of 30, DynamoRIO alone 21 of 30
against 30 of 30; `joinwait` (main in `pthread_join`, a thread in `sigtimedwait({48})`, `kill(pid, 48)`) 0 of 30 and 0 of 30 on base
against 30 of 30 and 30 of 30; `sigwaitall`, `vfork_sig`, paced `storm48` 30 of 30 on both. Review fixes, lab 47546691513
(`lab-held2`, 39b4cb9d against `382bb9c4`, 60 runs per cell and arm, Xeon 8573C, EPYC 7763, 9V45, Xeon 6975P-C): `heldintr` read
and accept, client and DynamoRIO alone, 0 of 60 against 60 of 60 (EINTR before); `joinwait`, `swait48`, `sigwaitall`, `vfork_sig`
60 of 60 on both. Suite 47546747731 (`f6cb60d5` against `382bb9c4`): nothing fails only on the fix beyond known flakes. Limits:
memory is unbounded, as the private lists; a staged instance is invisible to other threads until its stager's next dispatch or
syscall end; execve loses the list. The unpaced `storm48` loss is the receive-time drop (`fork-receive-defer`), open: its fix
(`fix-receive-defer2`) is not in this pin.

**A signal delivered before our restarted syscall is re-entered ends it as natively** (fork branch `fix-restart-window`,
[lhns/dynamorio#72](https://github.com/lhns/dynamorio/pull/72), merged as `d13f60a9`). DynamoRIO's handler ends a blocking syscall
with EINTR for a signal the app ignores or a staged instance (#71) and points the thread back at the syscall instruction
(`os_restart_interrupted_syscall()`), after checking that no app signal is pending. An app signal landing in DR code after that
check was delivered with the frame's pc at the syscall, so its handler returned into the syscall: a `sigsuspend` or `pause`
slept past the signal meant to end it (`sig_eintr`'s hang, about 0.5% of runs, since the restart was added, before #71), and a
`nanosleep` kept our rewritten timeout and returned 0 after its full time. Before an app signal the app does not ignore is
delivered at a restart not yet re-entered, the restart is undone; `app_signal_ends_syscall()` then decides: EINTR without
`SA_RESTART`, and with it on pause, sigsuspend, sigtimedwait, the sleeps, poll, select and epoll, which the kernel never restarts
after a handler; the syscall runs again otherwise (a read, wait4). A lab-only print branch (`diag-eintr-restart`, run 47970401368,
3,600 runs) found 19 hangs, each with exactly one signal delivered while the restart was set up and no passing run with one.
**[measured]** by lab-eintrfix 47981029541 (base `99bf2b4e` against the fix, interleaved, 200 rounds on Xeon 6975P-C x5 and EPYC
7763; `restartwin` is a handled SIGUSR1 against a SIGCHLD storm every 50 us, 100 trials per run): `sig_eintr` 11 hangs of 1,200
against 0; `restartwin` susp 1,121 hangs of 1,200 against 0, pause and pause-r 1,123 and 1,122 against 0, sleep and sleep-r 1,149
and 1,143 wrong (0 after 2 s) against 0. With a lab-only hook that makes DR send itself SIGUSR1 at every restart it sets up
(lab-eintrforce 47981009920, 60 runs per mode): susp, susp-r, sleep, sleep-r 0 of 60 on the base, 60 of 60 on the fix and on native.
Suite 47981049167: nothing fails only on the fix beyond known flakes.

**An app signal that comes with our EINTR decides the restart** (fork branch `fix-eintr-app-restart2`,
[lhns/dynamorio#73](https://github.com/lhns/dynamorio/pull/73), merged as `bf4e9997`). When our EINTR (a staged instance, #71, or an
ignored signal) met an app signal already pending, the syscall was not run again and the signal was delivered after it: a pipe
`read` whose handler has `SA_RESTART` returned EINTR, where natively that signal interrupts the read and it restarts. #71 introduced
it. `os_restart_interrupted_syscall()` now records the syscall instruction (`eintr_pc`) for a syscall we would restart anyway;
`os_syscall_restart_cancel()` points the frame back at it at the signal's delivery unless `app_signal_ends_syscall()` says it ends
with EINTR, with the app's own arguments (`post_system_call()` has put back any rewritten timeout), as -ERESTARTSYS does natively.
**[measured]** by lab-readr71 47984476064 (`forcewin read-r`, an `SA_RESTART` pipe read against a storm of SIGALRM sent to the process
while every thread blocks it; Xeon 6975P-C x3, 360 runs of 30 trials per arm): `f6cb60d5` 0 wrong, `99bf2b4e` 23; and by lab-readrfix
47986413506 (EPYC 7763, 9V74, 9V45, Xeon 6975P-C, 120 runs per mode and arm): `read-r` 120 of 120 on the fix with and without the
forced-window hook against 109 and 108 on the base; every other mode 120 of 120 on all arms. Suite 48006937881: nothing fails only
on the fix beyond known flakes. A timed `FUTEX_WAIT` still restarts with the app's full timeout after an `SA_RESTART` handler
(natively -ERESTART_RESTARTBLOCK, EINTR); glibc retries it anyway, and it is open (item below).

**No `SA_RESTART` restart for a syscall the kernel never restarts after a handler** (fork branch `fix-before-entry-restart2`,
[lhns/dynamorio#74](https://github.com/lhns/dynamorio/pull/74), merged as `5ecffdb8`). Two places pointed an `SA_RESTART` handler's
frame back at the syscall whatever the syscall: `signal_interrupt_syscall_before_entry()` (#58, a signal pending when the blocking
syscall is about to be entered) and `adjust_syscall_for_restart()` (we end the syscall in fcache_enter's window, or the pc is still at
the syscall instruction). A `sigsuspend` whose handler has `SA_RESTART` therefore ran again and slept past the signal meant to end
it; it is older than #71 and was hidden behind #72's window bug, which hung about 95% of these runs. Both places now follow
`app_signal_ends_syscall()`: the frame goes back only for a syscall the kernel restarts after a handler. A lab-only print branch
(`diag-suspr`, lab-suspr 48004443042) found 39 hangs of 900 `restartwin susp-r` runs, each with "before-entry sig 10 sys 130" and a
delivery with the restart frame at the syscall. **[measured]** by lab-beforeentry 48023499818 (base `d13f60a9` against the fix,
interleaved, 1,800 runs per cell on EPYC 7763, 9V74, Xeon 6973P-C, 6975P-C x3): `restartwin susp-r` 24 hangs against 0; `sig_eintr`,
susp, pause, pause-r, sleep, sleep-r 0 on both (round 1, b9531a8e only, lab-beforeentry 48006917022, 1,200 runs per cell: susp-r 59
hangs against 1, pause-r 0 against 1). Suites 48006952707 and 48023518789: the same failures on both sides apart from known flakes
(`memory_dump_test`, `detach_test`, `coherence`, `signal_pre_syscall`).

**A rerouted signal that ends a syscall runs it again; no transient unmasked count** (fork branch `fix-reroute-restart`,
[lhns/dynamorio#75](https://github.com/lhns/dynamorio/pull/75), merged as `177684b4`). A pipe `read` whose handler has `SA_RESTART` could
return EINTR with no app signal involved: `forcewin read-r`, about 1 run in 1,200 on every arm since before #71, always on trial 0
(the "Known flakes" entry of the previous pin). Two causes, found by a lab-only print branch (`diag-eintr0`, lab-eintr0 48076183415; all 21
wrong runs of 18,000 showed the same three events). A transient count: an absolute mask change (`sigprocmask` `SIG_SETMASK`,
`sigsuspend` and its end, a new thread's `signal_swap_mask()`) first counted every blocked signal as unmasked, then counted the new
mask's back, so a signal blocked before and after looked unmasked to another thread's handler, which reads the count without a lock;
glibc's `start_thread` sets its mask that way and at trial 0 three threads are starting. The SIGALRM was then taken for a reroute
instead of being staged for the process (#71), found no thread to go to, and stayed in main's own list. And a wrong result: only a
staged instance marked the syscall to run again whatever its kind, but a rerouted signal is one this thread blocks too, and natively
it never touches this thread's syscall, so with a thread genuinely unmasked any read, accept or similar call the signal landed on
returned EINTR (`test/reroute_eintr.c`). `bdbcd71e`: a reroute marks the syscall as a staged instance does and leaves no restart frame
on its entry (an app signal pending for this thread still decides, as in #73). `60542420`: `replace_blocked()` changes
`threads_unmasked` only for the signals whose state changes, under `sigblocked_lock`; the end counts are the same as before, and an
assert that no count goes below 0 is dropped (in debug `linux.sigaction` with `-no_intercept_all_signals` the app's handler installs
change the emulated mask, so the counts already drift on base, silently). **[measured]** by lab-eintr0 48079336608 (base `5ecffdb8`
against the fix parts, 12 jobs interleaved run by run): `forcewin read-r 1` 10 wrong of 6,000 against 0 (native 0), `reroute` 20 trials
360 of 360 wrong against 0, forcewin susp, susp-r, sleep, sleep-r, read, read-r with 30 trials 0 everywhere. Suites 48079461898 and
48086941626: the same failures on both sides apart from known flakes.

**A thread-directed queued signal is never the process's** (fork branch `fix-thread-directed-queue`,
[lhns/dynamorio#77](https://github.com/lhns/dynamorio/pull/77), merged as `d1c95393`). The app's `rt_tgsigqueueinfo` to one of its own
threads (glibc's `pthread_sigqueue`) and its `rt_sigqueueinfo` to the process give the same siginfo (`SI_QUEUE`, pid, uid, value), so
`signal_is_process_wide()` took every `SI_QUEUE` instance as the process's. For the signals the kernel cannot hold for the app (48, the
nudge signal, the alarms), one sent to a thread that blocks it was rerouted to another thread that has it unblocked (natively it stays
pending for the target), or staged for the process list (#71), where another thread's `sigtimedwait` could take it; under a flood the
target spent its time staging, moving and taking back. The fix: in `pre_system_call()` the app's `rt_tgsigqueueinfo` to its own pid sends a
copy of the app's siginfo with a tag in bytes 40..47 (unused by `SI_QUEUE`; the kernel passes them through, checked on 6.12), the app's
buffer untouched and its register restored wherever the syscall ends or is skipped. The tag is taken out before the app can read a
siginfo: in our handler (`record_pending_signal()`, as a local, 7d98e983: a nested 48 overwrote a per-thread copy), in our
`sigtimedwait`, and in the kernel's own answer to an `rt_sigtimedwait` for a signal it held; a signalfd read cannot show it. Entries
carry `thread_directed`, so the exit requeue (#65) no longer sends one to the process: natively it dies with the thread. Limit: a sender in
another process using `rt_tgsigqueueinfo` on one of our threads is not tagged and is still taken as process-wide.
**[measured]**:
- Locally (docker, kernel 6.12, DynamoRIO alone): reroute of 48 (thread A blocks it, B takes it, main sends 50 to A) base wrong 3 of 3,
  right 3 of 3 on the fix; `hold48` mask and jmp (a flood to a thread whose handler leaves with 48 blocked) base never finished, the fix 0.5-0.6 s.
- On the runners lab-tdq 48224348407 (native, base `177684b4` and the fix interleaved; Xeon 6975P-C x4, EPYC 7763 x2;
  24 and 12 runs per cell and arm) saw reroute 48, SIGUSR1, SIGRTMIN+1 and `leak` right on every run of both arms, client and DynamoRIO alone; `hold48` mask and jmp were killed
  at 60 s on every run of both arms (8-10 GB VmHWM). The pin's lab later reproduced the wrong reroute of 48 with the ctest `reroute-td-48` (see "The pin moved on to `ef7c4f0f`":
  60 of 60 bad on `177684b4`, 0 of 60 on the new pin), so lab-tdq's reroute cell did not exercise it; `reroute-td-10`, `-35` and `tag-leak` pass on both pins and guard against a regression
  only. The flood is not ended by #77: lab-bp48tc 48224173469 (the backpressure change, fork `fix-bp48-block`, not merged) killed 30 of 30 on base and on #77 and 0 with it,
  except `dr-jmp` 2 of 25 on Xeon 6975P-C; on `ef7c4f0f` (#76 and #77) the client ended 0 of 8 killed, DynamoRIO alone 4 of 8 bad.
- Gate: suite-tdq 48224300914 no fix-only failure; ctest A/B lab-tdqct 48224315909 0 of 4 x 1,383 against 1 (`vfork-group-end`); stress lab-tdqst
  48224333425 all 0; confirmation of 7d98e983 lab-tdq2 48274897199, the signal ctests 0 of 324 on both arms.

**The app's held 48s are capped at `RLIMIT_SIGPENDING`** (fork branch `fix-bp48-cap`,
[lhns/dynamorio#76](https://github.com/lhns/dynamorio/pull/76), merged as `ef7c4f0f`). 48 is our suspend signal (ADR 0013), never blocked in the
kernel, so the kernel never refuses an instance to the sender as it does natively at `RLIMIT_SIGPENDING`: a flood grew our pending lists
without bound (`storm48` on EPYC 9V45 4.2 GB in 60 s; a thread-directed flood at a thread that blocks 48, 1.9 GB in 3 s). The process now counts the
app's 48s that it holds (each thread's list, an atomic count kept by the pending helpers, plus the process list of #71); past the app's
`RLIMIT_SIGPENDING`, read at init, a new instance is dropped at receipt (`num_signals_dropped`), the closest to the sender's EAGAIN. With
`RLIM_INFINITY` there is no cap. Natively the limit counts every signal the user has queued; here only these, so the cap is never tighter.
Fork resets the count; thread exit takes its own entries out before the sighand can be freed (the first version, 8291ef75, did it after
`signal_info_exit_sigaction()`: a NULL dereference at every vfork child's exit, so every vfork, clone3, exec, spawn, setuid and docker ctest hung
and the exit lab was 100 of 100 bad; fixed in `f7dde37e`, rebased as `87b87379`). Debug builds check each thread's count at every delivery.
**[measured]**: lab-bp48g 48189858141 (base against the fix, interleaved, peak VmHWM, `hold48 pile`: a thread blocking 48, flooded with thread-directed 48s for 3 s):
EPYC 9V45 1.9-2.0 GB to 172 MB, 9V74 1.6 GB to 172 MB, 7763 0.8-1.0 GB to 83 MB at a limit of 58,121; under `prlimit --sigpending=1000` 1.5-1.9 GB to 6-8 MB (native 1 MB, the
kernel holds them); `storm48` peak 9V45 4.2 GB to 173 MB. Stalls are unchanged: this bounds memory only. Gate: suite-bp48d2 48280297047 no fix-only
failure; ctest A/B lab-bp48dct2 48280266387 0 of 4 x 1,383 on both arms; stress lab-bp48dst2 48280281270 all 0; the rebase, lab-bp48drb 48316070427, the signal, vfork,
clone3, exec, spawn and setuid ctest groups 0 of 534 on both arms, exit lab 0 of 100.
- *The bound's scale* (2026-12-09). **[measured]** 172 MB at a limit of 58,121 on the runners is about 3 KB per held signal, so the cap is
  `3 KB x RLIMIT_SIGPENDING` per process. **[measured, one point]** a Docker host with 63.8 GiB of RAM gave `ulimit -i` 260,960 (RAM divided by 256 KiB).
  **[inferred]** the kernel sets the default at boot to `max_threads / 2`, which is that ratio, and a container inherits the node's value (a cgroup
  memory limit does not lower it); so the cap is about 1.2% of the node's RAM, not of the pod's limit. The cluster's nodes (`kubectl get nodes`, read-only,
  capacity.memory): kube-worker-02, -03 and -04 about 64 GiB, kube-worker-gpu-01 about 23 GiB, hence a limit near 261,000 and a cap near 780 MB, and near 96,000 and
  290 MB on the gpu node. **Not measured in a pod:** the cluster has no v3compat canary pod or RuntimeClass to `ulimit -i` in (checked 2026-12-09), and the
  pod memory limits are not known here. So the cap does not fit a pod limit under about 1 GiB (a 512 MiB pod is covered only below a limit of about 170,000);
  it bounds the growth from unbounded to a fixed size, not to one that fits every pod. Lowering `RLIMIT_SIGPENDING` in the wrapper is ruled out for now:
  our suspend needs a free slot in that queue, and an app that fills it hangs every synch on the shipped pin (lab-hblock run 48401529085, `qfill` under
  `prlimit --sigpending=1000`: 36 of 36 hung on 177684b4 and on ef7c4f0f, native ends in 0.2 s). A smaller limit makes that easier to hit. The slot-free
  suspend (Open items) comes first.

**Considered and not needed: parking a new thread of an ending group with its signals blocked** (fork branch
`fix-group-end-park`, `ef6c6001`, not merged). After #33 a thread past the unlocked check of a claimed group end could
in principle run its locked init after the default action, and a parked thread left its signals unblocked. The branch
rechecked the claim under `thread_initexit_lock` and blocked every signal while parked. Against `2c382c17` in `exab`'s
vfork cells (lab `lab-park-ab`, run 46645037081; 120 runs a cell under the client, 30 each on DynamoRIO alone and the
empty client) it changed nothing measurable **[measured]**: the same statuses and dumping threads on both arms, no core
from DynamoRIO's safe read on either, `ill.post.vfork` 1 of 120 with it and 0 without under the client, 1 each way
alone. Dropped: no defensive code without evidence (owner, 2026-12-01).

**The pin with these fixes** (fork `fcf363f8`: #33 to #38) against the pin before it (`d9aa6c7e`), every part
interleaved in each job (lab `lab-pin-final`, run 46678678059; EPYC 7763, 9V45, 9V74, Xeon 6975P-C, 8573C, 8370C)
**[measured]**:
- Exit status per fault kind (`exab`, 80 runs a cell under the client): with a vfork child alive 25 of 640 wrong on the
  old pin, 0 of 640; without one 0 and 4 of 960 (one each in `bus`, `ill`, `fpe` post and `ksegv` pre, the timing
  residual above). On DynamoRIO alone and the empty client (40 a cell): the old pin 68 of 800 wrong (hangs among
  them), the new one 6, all `ksegv.pre.vfork` ending with status 0 (fixed by #39, above).
- `thread_exit` 64 and 1,000 threads on DynamoRIO alone and the empty client: 16 hangs of 288 runs on the old pin, 0;
  under the client 0 and 0 of 144.
- With a vfork child alive: `te_sig` 4 of 80 wrong against 0, `group_end` 4 of 24 (a sleep woken early, 11 times) against
  0; `vfork_sigign` 20 of 20 runs bad (702 of 800 children dead) against 0; `vfork_kill` from a thread 10 of 18 bad
  against 0, from another process unchanged; `vfork_outside` 9 of 240 bad (four status 89) against 0 (238 hit).
- `sig_eintr` 8 of 8 bad against 0; `sig_ign` only the two signalfd reads left (Open items); `ign_storm` over 60 s
  every run against 247-400 ms (native 383-387 ms); `vfork_sigign` ignored in a session of its own 40 of 40 bad (3
  hangs) against 0.
- Regression set (`lab/regab.sh`, two jobs): the same as the old pin but `sigchld_exit` with fork children 2 of 40
  against 0 (3 of 100 each way over earlier rounds) and `segvpost` 0 of 40 against 2.
- `jspawn` (Java spawning under a SIGTERM storm, 60 runs): the old pin 1 bad (89), the new one 5: three status 89 (the
  false 89, fixed by #40), a hang (the safepoint hang, Open items) and one JVM crash (SIGSEGV in C1 code with a wrong
  register; seen before once in 60 runs with the vfork fixes combined, never on the old pin) **[measured]**.
- Stress set, new pin only: duckdb 0 of 240, signal 0 of 1,300, short 0 of 4,500, reg/flags under the client 0 of
  1,360 with `fmajit sig`; on DynamoRIO alone 3 of 1,360 (two SIGSEGV and a hang, in the `fmajit sig` loop: not from #34-#38, Open items; `regd` no longer runs it).
- DynamoRIO's suite the same failures apart from known flakes (run 46678869622).

**The pin moved on to `b4264d09`** (#39 to #41) against `d9aa6c7e`, interleaved in each job (lab `lab-pin103`, run
47136976558; Xeon 6975P-C x4, EPYC 7763 x2, 9V74, 9V45) **[measured]**: `exab` under the client, the `.pre.vfork` cells
27 of 320 runs wrong against 0, the other cells 0 against 1 (`fpe.post` with the signal, the timing residual); on
DynamoRIO alone and the empty client 67 and 71 runs wrong (status 0, 3 and hangs) against 4 and 6, all in `.post` cells
(the timing residual, and one `segv.post` run killed after 60 s on DynamoRIO alone); `spawn_mt` 85 of 135 runs bad
against 0; `jspawn` one hang in 60 runs against 0. Native 0 throughout.

**The pin moved on to `28df87e7`** (#42 to #54) against `b4264d09`, interleaved in each job (lab `lab-pin-1eb11ee0`, run
47367153815, and `lab-pin-exits`, run 47390982441; Xeon 6975P-C, EPYC 9V45, 9V74, 7763) **[measured]**: signal stress 0 of
130 on both arms (a second job hung twice on its runner and was cancelled); regc 0 of 50 per kind and regd 0 of 50 per
kind on both; `regd fmajit sig` on DynamoRIO alone 9 of 50 bad against 0, and with traces on 7 of 40 against 0 (the
trace fixes, #48 and #51); short loop 0 of 400 and 0; duckdb 0 of 30 and 0; vkill 1 of 150 (status 89) against 0 of 150;
`exit_faulting` ill on DynamoRIO alone 5 hangs of 800 against 0; refab 1 of 60 hangs against 0; `spawn_mt 4 3 churn` 6 of 6
bad against 0 (alone and under the client); `sig_chld`, `sig_nested` 6 of 6 against 0. Work per second, one job, base to
fix (Xeon 6975P-C, 40 runs): client `sig jit` signals 3577 to 3561, iterations 1229 to 1232; `jit` iterations 891 to 880;
DynamoRIO alone `sig jit` 5746 to 5801 signals; the 1 s short loop 9032 to 9008; `bench/ab.sh 6` medians duckdb compute
0.81 to 0.805 s, varied 7.24 to 7.61 s (ranges overlap), Java 8.16 to 8.15 s, Node 2.89 to 2.91 s, digests equal native.

**The pin moved on to `ef7c4f0f`** (#76 and #77) against `177684b4`, interleaved in each job (lab `lab-pin-ef7c4f0f`, run 48357511900; suite 48355717208;
Xeon 6975P-C, 8573C, 8370C, EPYC 9V74, 9V45, 7763) **[measured]**, bad of runs, old then new:
- *`reroute_td 48`, `hold48 pile`* (`lab/pinab.sh td`, 20 runs per cell in each of three jobs, EPYC 7763 and Xeon 6975P-C x2; `pile` under `prlimit --sigpending=1000`):
  `reroute_td 48` the client 60 of 60 bad then 0 of 60, DynamoRIO alone 60 of 60 then 0 of 60 (exit 1 on the old pin in every run; the lab keeps no stdout, so what it printed is not
  recorded); `pile` the client 57 of 60 then 0 of 60 (one old-pin run killed at 60 s, the rest exit 1), alone 57 of 60 then 0 of 60. `reroute_td 10` and `35` and `tag_leak` 0 of 60 on both
  pins, client and alone; native 0 of 60 in every cell on both. So the wrong reroute of 48 does reproduce on the runners with this test (lab-tdq, above, did not see it).
- *The flood* (`hold48 mask` and `jmp`, `lab/pinab.sh flood`, 4 runs per cell, one job, EPYC 9V45; a 60 s limit): the client 8 of 8 killed at 60 s then 0 of 8 (slowest 15.5 s mask,
  6.1 s jmp); DynamoRIO alone 8 of 8 killed then 4 of 8 bad (mask 1 killed; jmp 2 killed and 1 exit 3 from the test's watchdog); native 0 of 8, 0.4 s. So on the new pin the flood
  mostly ends under the client and half of the time alone: not killed at 60 s everywhere, and not a ctest while it can hang. **[inferred]** from the cap of #76, which bounds what
  the stalled thread's lists hold; the lab measured no memory.
- *`sig_eintr`* (200 runs per cell, Xeon 8573C): 0 of 200 and 0, client and alone. `forcewin read-r 1` (`fw1`, 1,500 runs per cell, Xeon 8370C) 0 of 1,500 and 0, client and alone;
  `forcewin read-r` with 30 trials (40 runs, EPYC 7763) 0 of 40 and 0; `reroute` (`rr`, 40 runs, Xeon 6975P-C) client, alone and native 0 of 40 and 0. `restartwin` (`rw`, 20 runs, EPYC 7763),
  the six cells, client and alone: 0 of 20 and 0. `stormp` (20 runs, Xeon 6975P-C and EPYC 9V74): 0 of 40 and 0 on the client; alone 1 of 40 (Xeon, exit 1) then 0.
- *Held list, exits and vfork* (`held` 20 runs, EPYC 7763 and 9V45; `exits` 8 runs, EPYC 7763 x2; `vf` 20 runs, Xeon 6975P-C and 8573C): `join_wait`, `held_intr` read and accept, `wait_intr` plain and
  restart, client and alone, 0 of 40 and 0; `churn`, `churnd`, `sigchld`, `sigchldflags`, `siglate`, `signested`, `sigrestart`, `spawn`, `suspendsig`, `vfsig`, `vfexit`, `vfsig-dyn`, `vfsig-static`,
  `vfsigd-dyn`, `vfkill` 0 and 0; `te64`, `tenproc` and `vfsig-term` end with the test's status on both pins (all runs, as before). `suspend_sig` ign, handler, linger and wait 20 of 20
  ok in every arm of two jobs (EPYC 9V74, Xeon 6975P-C). `vkill` 50 per cell (EPYC 7763), `exit_faulting` 400 per cell (client and alone, Xeon 6975P-C), the `kh` cells (30 cells, 20 runs, EPYC 7763): 0 and 0.
- *Stress set* (0 bad on both pins): signal stress 130 per job, 390 per pin (Xeon 6975P-C x2, EPYC 7763), `regc` and `regd` 50 per kind (EPYC 9V74, Xeon 6975P-C), short loop 400
  (EPYC 9V45), traces on 40 per cell and time 40 per cell (EPYC 9V45), duckdb 30 (EPYC 9V74). Work per second, one job, old to new: signal stress (Xeon 6975P-C, 130 runs) signals 3201
  to 3172 and 3298 to 3292, iterations 1283 to 1285 and 1268 to 1270; (EPYC 7763) signals 1508 to 1622, iterations 1342 to 1318; short loop (EPYC 9V45, 400 runs) signals 6532 to 6701,
  iterations 611 to 575. The change touches signal bookkeeping only; no benchmark job.
- *New ctests* (`lab/newtests.sh`, 20 runs per case in each of three jobs, Xeon 6975P-C x2 and EPYC 9V74): `reroute-td-48`, `-10`, `-35`, `tag-leak`, `hold48-pile` and their `-native` twins 0 of 60
  failed each, registered. The other ctest groups (Xeon 6975P-C): signal and sync 97 cases x10, vfork, exec, spawn and sigchld 172 cases x10, exit-status 30 cases x20: 0 failed.
- *DynamoRIO's suite* (run 48355717208, release and debug, a and b; debug a EPYC 9V74, debug b EPYC 7763, release a Xeon 8573C, release b EPYC 9V45): nothing fails only on the new side beyond known flakes;
  first-pass failures, old pin and new: debug a 3 and 3, debug b 8 and 5, release a 10 and 11, release b 10 and 12; after rerun 2 and 2, 2 and 3, 8 and 8, 9 and 9. The one extra after
  rerun, `linux.signal_pre_syscall` in debug b, is a known flake (5 and 4 of 20 on repeat). One-sided repeats of 20 (old, new): `client.attach_test` 2 and 0, 1 and 1; `tool.drcachesim.instr-only-trace` 1 and 5;
  `sample.memval_simple` 3 and 6; `tool.drcacheoff.synch_attach` 3 and 3; `tool.drcachesim.threads-with-config-file` 2 and 0; `client.detach_test` 20 and 20; `api.detach_signal` 0 and 1;
  `coherence`, `longblock`, `drx_sleep_scale-test`, `schedule_stats_nopreempt` 0 and 0.

**The pin moved on to `177684b4`** (#75) against `5ecffdb8`, interleaved in each job (lab `lab-pin-177684b4`, run 48115035997; suite 48114690457;
Xeon 6975P-C, 6973P-C, 8573C, 8370C, EPYC 9V74, 7763) **[measured]**, bad of runs, old then new:
- *`forcewin read-r 1`* (`lab/pinab.sh fw1`, one trial a run, 1,500 runs per cell in each of six jobs: Xeon 6975P-C x4, 6973P-C, EPYC 7763):
  the client 8 of 9,000 wrong then 0 of 9,000; DynamoRIO alone 15 of 9,000 then 0 of 9,000 (per job, client / alone: 1 / 4, 1 / 3, 0 / 3, 1 / 0, 2 / 5, 3 / 0). Native, one job (Xeon
  6975P-C): 0 of 3,000. Every failure is the trial-0 EINTR (exit 1). The 23 of 18,000 are the 1 in about 800 that #75 describes.
- *`reroute_eintr`* (the new test, 20 trials a run, 40 runs per cell in each of three jobs, EPYC 9V74 x2 and Xeon 6975P-C): the client 120 of 120 wrong then 0 of 120;
  DynamoRIO alone 120 of 120 then 0 of 120; native 0 of 240.
- *`sig_eintr` alone* (200 runs per cell in each of three jobs, Xeon 6975P-C x2 and EPYC 7763): 0 of 600 on both pins, client and DynamoRIO alone (#72's hang is already gone from the old pin).
- *Cells of the last pin* (Xeon 6975P-C, EPYC 9V74): `restartwin` susp, susp-r, pause, pause-r, sleep, sleep-r (20 runs, client and alone) and `forcewin read-r` with 30
  trials (40 runs): 0 and 0. `join_wait`, `held_intr` read and accept, `wait_intr` plain and restart, client and alone (20 runs in each of two jobs, EPYC 9V74): 0 of 40 and 0.
  `suspend_sig` ign, handler and linger 20 of 20 in every arm of two jobs (EPYC 9V74, 7763); `wait` 39 of 40 on the old pin's client arm (one failure, not seen again), 40 of 40 elsewhere.
- *Exits and vfork* (`exits` 8 runs, EPYC 9V74 and Xeon 6975P-C; `vf` 20 runs, EPYC 7763 and Xeon 6975P-C): `churn`, `churnd`, `sigchld`, `sigchldflags`, `siglate`, `signested`,
  `sigrestart`, `spawn`, `suspendsig`, `vfsig`, `vfexit`, `vfsig-dyn`, `vfsig-static`, `vfsigd-dyn`, `vfkill` 0 and 0; `te64`, `tenproc` and `vfsig-term` end with the
  test's status on both pins (all runs, as before). `vkill` 50 per cell (Xeon 8573C), `exit_faulting` 400 per cell (client and alone, Xeon 6975P-C), the `kh` cells (30 cells, 20 runs, Xeon 6975P-C): 0 and 0.
- *Stress set* (0 bad on both pins): signal stress 130 per job, 390 per pin (Xeon 6975P-C x2, EPYC 9V74), `regc` and `regd` 50 per kind (EPYC 9V74), short loop 400 (Xeon 8370C), traces on 40 per
  cell (Xeon 6975P-C), duckdb 30 (EPYC 7763). Work per second of wall time, one job (EPYC 9V74, 40 runs): `regstress sig jit` signals 1425 to 1385 and iterations 1658 to 1669,
  `jit` iterations 1000 to 1019, DynamoRIO alone 2522 to 2578 signals and 2714 to 2694 iterations, short loop 7492 to 7505 signals; the signal stress jobs' own rates (130 runs): 3048 to 3082,
  1459 to 1465, 3276 to 3312 signals. No benchmark job (`bench/ab.sh`) this time: the change touches signal bookkeeping only.
- *New ctests* (`lab/newtests.sh`, 20 runs per case in each of three jobs, Xeon 6975P-C x2 and EPYC 7763): `reroute-eintr` and `reroute-eintr-native` 0 of 60 failed each; the 20
  cases of `restartwin`, `forcewin`, `reroute` 0 of 1,200. The other ctest groups (Xeon 6975P-C, EPYC 7763): vfork, exec, spawn and sigchld 172 cases x10, one failure, `vfork-group-end` 1 of 10;
  signal and sync 91 cases x10 and exit-status 30 cases x20: 0 failed. `vfork-group-end` is not the new pin's: 5 rounds a run, old pin 2 of 60 and new pin 0 of 60 (lab-pin-177684b4-vge,
  run 48145430377, Xeon 6975P-C x3 and EPYC 7763, interleaved), native 0 of 60; listed under Known flakes.
- *DynamoRIO's suite* (run 48114690457, release and debug, a and b, all four on EPYC 7763): nothing fails only on the new side beyond known flakes; first-pass failures after rerun, old pin and
  new: release a 9 and 9, release b 11 and 9, debug a 2 and 2, debug b 2 and 3. One-sided repeats of 20 (old, new): `client.attach_test` 4 and 3, 5 and 2; `linux.signal_pre_syscall` 8 and 7;
  `tool.drcacheoff.synch_attach` 1 and 2; `tool.drcachesim.instr-only-trace` 1 and 2; `tool.drcachesim.threads-with-config-file` 0 and 1; `security-common.decode-bad-stack_FLAKY` 10 and 13, 14 and 8;
  `tool.drcachesim.windows-simple` 14 and 12; `coherence`, `detach_signal`, `builtin-prefetch-basic-counts` 0 and 0.

**The pin moved on to `5ecffdb8`** (#72 to #74) against `99bf2b4e`, interleaved in each job (lab `lab-pin-5ecffdb8`, run 48075602606; suite
48075755861; Xeon 6975P-C, 8370C, EPYC 9V74, 7763, 9V45) **[measured]**, bad of runs, old then new:
- *`sig_eintr` alone* (200 runs per cell in each of three jobs, EPYC 7763, 9V74, Xeon 6975P-C): the client 1, 3 and 0 hangs (4 of 600)
  then 0 of 600; DynamoRIO alone 1, 2 and 2 (5 of 600) then 0 of 600. The hang is #72's.
- *`restartwin`* (`lab/pinab.sh rw`, 100 trials a run, 20 runs per cell in each of two jobs, EPYC 9V74 and Xeon 6975P-C; client and
  DynamoRIO alone): old pin 36 to 40 of 40 bad in every cell and mode (susp, susp-r, pause, pause-r hang, exit 3 from the test's
  watchdog; sleep and sleep-r wrong, exit 1: 0 after the full 2 s), new pin 0 of 40 in all 12 cells. `susp-r` is #74's, the rest #72's.
- *`forcewin read-r`* (no hook, 30 trials, 40 runs in each of two jobs, EPYC 9V74 and 7763): old pin client 3 and 1 of 40 wrong,
  DynamoRIO alone 5 and 3; new pin client 1 and 0, DynamoRIO alone 0 and 0. The one new-pin failure (9V74, client, exit 1) is the
  known rare trial-0 EINTR of `read-r` (1 in about 700 runs on every arm since before #71; the lab keeps no stdout, so the
  trial is not recorded).
- *New ctests* (`lab/newtests.sh`, 20 runs per case in each of three jobs, EPYC 7763, 9V74, Xeon 6975P-C): `restartwin-{susp,susp-r,pause,
  pause-r,sleep,sleep-r}` and `forcewin-read-r`, each with its `-native` twin, 0 of 20 failed in all 14 cases per job; registered.
- *The held list's cells and `suspend_sig`* (`held` 20 runs a cell in two jobs, Xeon 6975P-C and EPYC 9V74; `susp.sh` 20 runs a cell in two
  jobs, Xeon 8370C and 6975P-C, five arms): `join_wait`, `held_intr` read and accept, `wait_intr` plain and restart, client and DynamoRIO
  alone, 0 of 40 and 0; `suspend_sig` handler, ign, linger and wait 20 of 20 in every arm and job.
- *Exits and vfork* (`exits` 8 runs, EPYC 7763 and 9V74): `churn`, `churnd`, `sigchld`, `sigchldflags`, `siglate`, `signested`, `sigrestart`,
  `spawn`, `suspendsig`, `vfexit`, `vfsig` 0 of 16 and 0; `te64` and `tenproc` 8 of 8 on both arms (the test's status). `vf` (20 runs, Xeon
  6975P-C and EPYC 9V45): `vfsig-dyn`, `vfsig-static`, `vfsigd-dyn`, `vfexit`, `vfkill` 0 of 40 and 0; `vfsig-term` 20 of 20 on both
  arms (the test's status, 143). `vkill` 0 of 100 per cell and 0 (EPYC 9V74, 7763); `exit_faulting` `fpe` and `ill` at 20 and 200 ms, client
  and DynamoRIO alone, 0 of 400 per cell and 0 (EPYC 9V74); the `kh` cells (30 cells, 20 runs, Xeon 6975P-C) 0 and 0.
- *Stress set* (0 bad on both arms): signal stress 130 per job, 390 per arm (EPYC 9V74 twice, Xeon 6975P-C), `regc` 50 per kind (Xeon 6975P-C), `regd` 50 per kind (EPYC 9V45), short loop 400
  (Xeon 6975P-C), traces on 40 per cell (Xeon 6975P-C), duckdb 30 (EPYC 9V45); the vfork, exec, spawn and sigchld ctests 172 cases x10, the
  signal ctests 89 cases x10 and the exit-status ctests 30 x20: 0 failed. Work per second of wall time, one job (Xeon 6975P-C, 40
  runs): `regstress sig jit` 3325 to 3368 signals and 1242 to 1239 iterations, jit 828 to 828 iterations, DynamoRIO alone 5580 to 5523
  signals and 1175 to 1188 iterations, short loop 8765 to 8723 signals. `bench/ab.sh 6` (Xeon 6975P-C) medians: duckdb compute 0.81 to
  0.80 s, varied 7.28 to 7.27 s, Java 8.01 to 8.07 s, Node 2.94 to 2.91 s, every digest equal native's (the job's exit status is `ab.sh`'s
  last test, not a failure of a run; every run had rc 0).
- *DynamoRIO's suite* (run 48075755861, release and debug, EPYC 9V45 x2, Xeon 8573C, EPYC 7763): nothing fails only on the new side beyond
  known flakes; first-pass failures after rerun on the old pin and the new: 2 and 2, 2 and 4, 8 and 8, 8 and 8. One-sided repeats of 20:
  `client.attach_test` 0 and 1, 5 and 5; `client.detach_test` 2 and 1; `linux.signal_pre_syscall` 2 and 2, 4 and 3;
  `tool.drcacheoff.synch_attach` 1 and 6; `tool.drcachesim.drstatecmp-delay-simple` 2 and 2; `TLB-threads` and `invariants` 0 and 0.
- `storm48` was not rerun (no fork change touches it; the known unpaced loss and hangs stand).

**The pin moved on to `99bf2b4e`** (#71) against `f6cb60d5`, interleaved in each job (lab `lab-pin-99bf2b4e`, runs 47839140853 and, for
the two parts that did not end, 47860031943; Xeon 6975P-C, 6973P-C, 8573C, EPYC 7763, 9V74) **[measured]**, bad of runs, old then new:
- *The held list's cells* (`lab/pinab.sh held`, 20 runs a cell in each of two jobs, Xeon 8573C and 6975P-C; client and DynamoRIO
  alone): `join_wait` 40 of 40 bad (exit 1: the waiter never sees the 48) then 0 of 40 in both; `held_intr` read and accept 0 and 0,
  except one lost instance on the old pin (accept, DynamoRIO alone, exit 3); `wait_intr` plain and restart 0 and 0.
- *`suspend_sig`* (20 runs a cell in each of two jobs, Xeon 6975P-C and EPYC 7763, five arms): `handler`, `ign` and `linger`
  20 of 20 in every arm; `wait` (the app's own 48) ok on the old pin 14 and 12 of 20 (client), 18 and 15 (DynamoRIO alone), the
  failures all status 137 (hang), on the new pin 20 of 20 and 20 of 20 in both arms, native 20 of 20.
- *New ctests* (`lab/newtests.sh`, 20 runs per case on Xeon 6975P-C and EPYC 7763): `suspend-sig-wait`, `join-wait`, `held-intr-read`,
  `held-intr-accept`, `wait-intr-plain`, `wait-intr-restart`, each with its `-native` twin, 0 of 20 failed in all 24 case runs;
  registered. The full ctest (the `ci` run 47844365678, traces on too) is green.
- *Exits and vfork* (`exits` 8 runs, two jobs, Xeon 6975P-C): `churn`, `churnd`, `sigchld`, `sigchldflags`, `siglate`, `signested`,
  `sigrestart`, `spawn`, `suspendsig`, `vfexit`, `vfsig` 0 of 8 and 0; `te64` and `tenproc` 8 of 8 on both arms (the test's status).
  `vf` (20 runs, two jobs): `vfsig-dyn`, `vfsig-static`, `vfsigd-dyn`, `vfexit`, `vfkill` 0 of 20 and 0; `vfsig-term` 20 of 20 on both
  arms (the test's status, 143). `vkill` 0 of 150 and 0 (three jobs); `exit_faulting` `fpe` and `ill` at 20 and 200 ms, client and
  DynamoRIO alone, 0 of 400 per cell and 0 (EPYC 7763); the `kh` cells (30 cells, 20 runs, Xeon 6975P-C) 0 and 0.
- *`storm48`* (40 runs, three jobs: Xeon 6975P-C twice, Xeon 8573C): paced, client and DynamoRIO alone, 0 of 40 and 0 in the 6975P-C
  jobs; in the 8573C job DynamoRIO alone paced lost one instance on the old pin (1 of 40, status 1) and none on the new. Unpaced:
  both arms lose one 48 in every run (the receive-time drop, `fork-receive-defer`, open); on the 6975P-C jobs hangs on DynamoRIO alone
  3 and 5 of 40 in one job, 0 and 0 in the other, none under the client; on the 8573C job every unpaced run hung on both arms, the
  client included (40 of 40 and 40 of 40), a slow runner, the same on the old pin.
- *Stress set* (0 bad on both arms): signal stress 130 per job, 390 per arm (Xeon 6975P-C twice, EPYC 7763), `regc` and `regd` 50 per kind (Xeon
  6973P-C, EPYC 7763), short loop 400 (EPYC 9V74), traces on 40 per cell (Xeon 6975P-C), duckdb 30 (Xeon 6975P-C), the vfork,
  exec, spawn and sigchld ctests 172 cases x10, the signal ctests 77 cases x10 and the exit-status ctests 30 x20 (Xeon 6975P-C):
  0 failed. Work per second of wall time, one job (Xeon 6975P-C, 40 runs): `regstress sig jit` 3193 to 3227 signals and 1279 to 1276
  iterations, jit 868 to 859 iterations, DynamoRIO alone 1280 to 1253, short loop 8585 to 8387 signals. `bench/ab.sh 6` (EPYC 7763)
  medians: duckdb compute 1.275 to 1.27 s, varied 10.99 to 10.82 s, Java 12.53 to 12.34 s, Node 4.20 to 4.15 s, every digest equal
  native's (the job's exit status is `ab.sh`'s last test, not a failure of a run).
- *DynamoRIO's suite* (run 47839277604, release and debug, EPYC 9V45, 9V74, 7763): nothing fails only on the new side beyond known
  flakes; first-pass failures after rerun on the old pin and the new: 2 and 3, 2 and 2, 9 and 9, 9 and 9. One-sided repeats of 20:
  `client.detach_test` 4 and 1, `client.attach_test` 2 and 4, `tool.drcachesim.coherence` 1 and 5, `TLB-threads` 1 and 2,
  `threads-with-config-file` 1 and 2, `tool.drcacheoff.synch_attach` 3 and 3, `invariants`, `api.detach_signal`,
  `longblock`, `attach-memory-dump-syscall-test` 0 and 0.

**The pin moved on to `f6cb60d5`** (#65 to #70) against `4b4c19e6`, interleaved in each job (lab `lab-pin-f6cb60d`, run
47509542934; Xeon 6975P-C, Xeon 8573C, EPYC 7763), plus the earlier measurement on `1406c90b` (lab run 47500433007, suite
47500438811; Xeon 6975P-C, EPYC 9V45) **[measured]**, bad of runs, old then new:
- *Exits and vfork* (`exits` 8 runs, two jobs, Xeon 6975P-C): `churn`, `churnd`, `sigchld`, `sigchldflags`, `siglate`, `signested`,
  `sigrestart`, `spawn`, `suspendsig`, `vfexit`, `vfsig` 0 of 8 and 0 in both jobs; `te64` and `tenproc` 8 of 8 on both arms (the
  test's status). `vf` (20 runs, two jobs): `vfsig-dyn`, `vfsig-static`, `vfsigd-dyn`, `vfexit`, `vfkill` 0 of 20 and 0 (the
  `vfork_sig` regression of #65 is gone, #70); `vfsig-term` 20 of 20 on both arms (the parent dies of its own SIGTERM, the test's
  status). `vkill` 0 of 150 and 0; `exit_faulting` `fpe`/`ill` at 20 and 200 ms, client and DynamoRIO alone, 0 of 400 per cell and 0.
- *`storm48`* (40 runs, four jobs, Xeon 6975P-C): paced, client and DynamoRIO alone, 40 of 40 bad against 0 in every job. Unpaced both
  arms lose one 48 in every run (the receive-time drop, `fork-receive-defer`, open); under the client no hang on either arm (the
  new arm takes up to 5.6 s to give up, the old one 0.2 s); on DynamoRIO alone the new arm hangs in 9, 2, 7 and 8 of 40 against 0
  (the livelock left after #68 and #69, open item below; on `1406c90b` the same cell hung 5, 3, 2 and 2 of 40 on EPYC 7763 and the
  pin before #65 did not reach it, as it dropped the 48 at once).
- *`suspend_sig`* (20 runs a cell, Xeon 6975P-C): `handler` and `ign` 20 of 20 in all five arms; `wait` (the app's own 48) 15, 17
  of 20 on the old pin (client, alone), 13, 18 on the new, native 20 of 20: hangs, status 137, open. On `1406c90b`, `wait 48` hung
  9 to 25 of 40 on both arms, `wait 40` 0 of 40.
- *ctest* (lab `newtests`): the vfork, exec, spawn and sigchld cases (181 cases, 10 runs each, Xeon 8573C) 0 failed, with
  `vfork-sig-*`, `vfork-sig-term-*` and `vfork-sigign-*`; the exit-status cases (30, 20 runs, Xeon 8573C) 0 failed; the signal
  cases (78, 10 runs, EPYC 7763) 0 failed. On `1406c90b` 78 signal cases at 20 runs: all passed except `suspend-sig-wait` 4 of 20
  (not registered), and `vfork-sig-*` 10 of 10 failed, which found #70.
- *Stress set on `1406c90b`*, 0 bad on both arms: signal stress 130 (Xeon 6975P-C), `regc` and `regd` 50 per kind, short loop 400,
  `vkill` 150 (EPYC 9V45), traces on 40 per cell, duckdb 30, `exit_faulting` 400 per cell, the `kh` cells 20; refab identical.
- *DynamoRIO's suite* (run 47509553743, release and debug, EPYC 9V74 and 9V45): nothing fails only on the fix; first-pass failures
  after rerun on the old pin and the new: 3 and 2, 11 and 9, 9 and 9, 3 and 2 (the known flakes). On `1406c90b` (run 47500438811)
  nothing failed only on the fix either.

**The pin moved on to `4b4c19e6`** (#60 to #64 and #53) against `0ea1ad04`, interleaved in each job (labs `lab-pin-4b4c19e`, runs
47476819607 and 47494551392; Xeon 6975P-C, EPYC 9V74, 7763, 9V45) **[measured]**, bad of runs, old then new:
- *Kernel hold and the new tests, under the client* (20 runs a cell in each of two jobs, Xeon 6975P-C): `sig_daemon` with sigwaitinfo,
  sigtimedwait and sigwait, from a process and from a thread, 40 of 40 against 0 in each of the six cells; the signalfd cells 0
  and 0; on DynamoRIO alone sigwaitinfo from a process, sigwaitinfo from a thread and sigwait from a thread 40 of 40 against 0; `sig_hold` 40 of 40 against 0; `sig_ign signalfd` 40 of
  40 against 0; `sig_sfdclose` 40 of 40 against 0; `reroute_once` 40 of 40 against 0 (`nowait` 40 of 40, DynamoRIO alone 40 of 40);
  `suspend_sig handler 48 linger` 29 of 40 against 0 (DynamoRIO alone 23 of 40 against 0); no difference, 0 and 0, in `sig_pile`
  (48 and 40, with and without hold), `sig_toggle`, `suspend_sig ign`, `sig_late futex`, and `sig_suspend` with sigsuspend, ppoll,
  pselect and epoll_pwait; `syswin` (5 sleepers, native sender, 400 rounds) 1 of 40 against 0 under the client, 0 of 40 and 0 on
  DynamoRIO alone: at natural width it does not discriminate, as the entry says.
- *`suspend_sig`, 20 runs a cell* (EPYC 9V74): `handler` 16 of 20 ok on the old pin (the duplicates of #61) against 20 of 20, under
  the client and on DynamoRIO alone, native 20 of 20; `ign` 20 of 20 in every arm; `wait` 8 (client) and 10 (DynamoRIO alone) of 20
  against 12 and 16 of 20, native 20 of 20: the failures are hangs, the exit statuses 168 and 176 of the old pin are gone, and the
  hangs stay (open).
- *Stress set*: signal stress 0 of 130 on both arms (Xeon 6975P-C); `regc` and `regd` 0 of 50 per kind on both (Xeon 6975P-C, EPYC
  9V74); traces on, all six cells 0 of 40 on both; short loop 0 of 400 and 0 (EPYC 7763); `vkill` 0 of 150 and 0; duckdb 0 of 30 and
  0; `exit_faulting` `ill` and `fpe` at 20 and 200 ms, the client and DynamoRIO alone, 0 of 400 per cell on both (EPYC 7763);
  `exits` cells 0 of 8 on both (`te64` and `tenproc` exit 3 on both arms, the test's status), `suspend_sig handler` 1 of 8 against 0;
  refab the same on both arms (exit 86 in all 60 runs of each form, no hang).
- *ctest, 20 runs each, under the new pin* (lab `newtests`, Xeon 6975P-C, 430 cases): 0 failed except `setuid` (a lab
  runner without access for uid 65534) and the first `syswin` (a defect in its script, fixed; `syswin`, `syswin-native` and the
  `sig-daemon` thread cells 0 of 20 in the second run, 47494551392). The exit-status tests (`signal-*` including `signal-abrt` and
  `signal-exec-abrt`, `exit-fault-*`, `status-*`, `exit-code`): 30 cases, 0 of 20 failed. They are the check of #60 and #62:
  abort and `raise` still end with SIGABRT.
- *DynamoRIO's suite* (`suite-pin-4b4c19e`, run 47476827189, run twice, release and debug): no test fails only on the fix after the
  20 reruns; the new `linux.signal_reroute_once` passes in all four builds. One run showed `tool.drcachesim.threads` 5 of 20 against
  0 and `windows-simple` 7 against 3; the second run `threads` 0 and 0, `windows-simple` 6 against 12 (known flakes).
- *Timing*, one job each, old to new: signals handled a second are lower where the kernel hold costs two more mask syscalls at each
  delivery, while the work done is the same or higher. Client `sig jit` 3686 to 3400 signals and 1203 to 1234 iterations
  (Xeon 6975P-C, 40 runs), 3572 to 3308 and 1187 to 1214 (130 runs); DynamoRIO alone 5562 to 5434; `regd sig jit` (EPYC 9V74) 3639
  to 3025 signals and 2349 to 2554 iterations; `regd sig` 10,020 to 9,265 signals. `jit` iterations 827 to 843; the 1 s short loop
  7991 to 8074 signals. `bench/ab.sh 6` medians (digests equal native): duckdb compute 0.815 to 0.81 s, varied 7.29 to 7.34 s
  (ranges overlap), Java 8.24 to 8.25 s, Node 2.91 to 2.93 s.

**The pin moved on to `0ea1ad04`** (#42 to #59) against `b4264d09`, interleaved in each job (lab `lab-pin-0ea1ad04`, run
47429583524; Xeon 6975P-C, 8370C, 8573C, 6973P-C, EPYC 7763, 9V45, 9V74) **[measured]**: the exit, vfork and signal cells
(`exits`, 8 runs) `churn` and `churnd` 8 of 8 bad against 0, `sigchldflags`, `signested` 8 of 8 against 0, `siglate` 7 of 8
against 0; `te64` and `tenproc` exit 3 on both arms (the test's status, not a failure); `regc` 0 of 50 per kind and `regd` 0 of 50 per kind on both
arms; `trdfmajit` (traces on, DynamoRIO alone) 5 of 40 bad (2 hangs, 139, 255 x2) against 0; short loop 0 of 400 and 0; `vkill`
0 of 150 and 0 (the false 89 of the last pin is gone); `exit_faulting` `fpe`/`ill` at 20 and 200 ms 1 hang of 2,400 against 0;
refab 5 hangs of 60 against 0; duckdb 0 of 30 and 0. `suspend_sig`, 20 runs a cell: `ign` 20 of 20 in all five arms
(native, DynamoRIO alone and the client, each pin; `28df87e7` had 1 and 0 of 20), `handler` 19 of 20 on DynamoRIO alone on
both pins (`28df87e7`: 15), 20 of 20 under the client, `wait` 10 to 13 of 20 on both pins and both arms (hangs and 176; native
20 of 20), the open kernel hold. Each new ctest 20 of 20 on the new pin and natively (28 cases, including
`suspend-sig-ign`). Work per second, one job, base to fix (Xeon 6975P-C, 40 runs): client `sig jit` 3713 to 3574 signals,
iterations 1223 to 1231; `jit` iterations 874 to 882; DynamoRIO alone 5808 to 5745 signals; the 1 s short loop 6544 to 6476
signals; `bench/ab.sh 6` medians duckdb compute 0.81 to 0.815 s, varied 7.32 to 7.58 s (ranges overlap), Java 8.22 to 8.26 s,
Node 2.88 to 2.90 s, digests equal native. The signal stress `sig` 0 of 130 on both arms in each of two jobs (EPYC 9V74, Xeon 6973P-C), and the watchdog
version on `28df87e7` had run it three times, 0 of 130 on both arms each (EPYC 7763, Xeon 6975P-C, EPYC 9V45), no run
stuck: the earlier hang was not seen again.

**Signals sent by `kill`, fixed in the fork** (branch `fix-kill-signal-hold`). DynamoRIO holds an asynchronous signal to
the end of the fragment it interrupted, but not one it may not always delay (SIGXCPU, SIGSEGV, SIGABRT and others): sent by
another thread, that one was delivered at once, its state translated from wherever the fragment was, inside an expansion
too. That state was often wrong: `regstress xlsig` (SIGXCPU from another thread) failed every run (at least 100 each) under
the client, with helpers only, and on DynamoRIO alone (crashes, wrong flags, a GPR wrong at an emulated instruction); natively 0
**[measured]**. A signal sent with `kill` or `tgkill` now waits for the fragment's end like SIGUSR1: 0 of 190 runs in each
of those three and with code churn (at most 1.6%, 95%), on EPYC 7763, 9V74 and 9V45 and Xeon 8573C, with 4,000-8,000
signals a run at an emulated instruction and every register right **[measured]**. SIGUSR1 was already clean. A signal
from another thread is no longer delivered inside an expansion; faults there are translated (`test/fault_state.c`). The stress
numbers above were taken with this change in.

**The fork on upstream master** (branch `rebase-master-20261110`). The fixes above are rebased from `6847bb2`
(2025-01-10) onto upstream `058821c` (2026-11-09). Upstream had made none of them redundant, so none was dropped; its
widened TLS offsets made the spill-slot fix key on `reg_spilled`; the reset query on DynamoRIO alone, resets
forced, is still bad 159 of 160 on upstream and 0 of 160 on the fork **[measured]**. Its decoder now names CET, WAITPKG and FRED
instructions it took for `nop`, fences or `clac`, and lists `movntdqa` load-first, so the list's keys were recomputed
from the committed rows: the evidence is unchanged, and 12 keys were added (`endbr32`, `endbr64`, `rdssp`). Its
`drmgr.h` turns the plain exit and syscall-filter registrations into undefined symbols, so the client registers them
through drmgr. On the rebased fork **[measured]**: the 9V45 torn-exit lab 0 of 28,000 (7 runners); `regstress xlsig` 0
of 200 under the client, with helpers only and on DynamoRIO alone; `vfork_exit` 0 of 2,400 process ends on DynamoRIO alone, under the
client see "That fix had two races" above; failed thread creation exits in at most 0.6 s and 1,000 churning
threads in at most 5.3 s (120 runs); duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306 under the
client and 0 of 306 on DynamoRIO alone, the short loop 0 of 4,500. DynamoRIO's suite, upstream and fork on the same
runner, release and debug on four runners: the same failures apart from known flakes, once the decoder test expects
66 `movbe` as `data16 movbe`, as it does 66 `lzcnt`.

**Trace teardown under any client, fixed in the fork** (branch `fix-trace-blk-vmlists`,
[lhns/dynamorio#8](https://github.com/lhns/dynamorio/pull/8)). javac and Java crashed in `remove_fraglist_entry`
under any client, an empty one too, on the fork and on stock upstream: javac 8 of 8 under the client, 7 of 8 with an
empty client. A trace keeps per-block area lists only when a client is present; `end_and_emit_trace` hid the trace from
flushes (cleared `trace_vmlist`, `trace_tag`) before it could go nolinking, but freed those lists only afterwards, so a
flush by another thread in that window freed their entries as stale (case 9381) under the builder. Lab-only prints
found it (`lab-perf-trace-diag`, run 43242817702). The lists now go with `trace_vmlist`. After **[measured]**: 0 of 50
javac crashes in libdynamorio under the client and 0 of 50 with an empty client, the Java benchmark 0 of 12, no flush
left a trace's lists behind (run 43247919081); duckdb 0 of 240, signal stress 0 of 390, reg/flags stress 0 of 306
under the client and 0 of 306 on DynamoRIO alone, the short loop 0 of 4,500 (run 43248017594). DynamoRIO's suite,
base and fix on one runner: the same failures apart from known flakes and `client.memory_dump_test`,
which fails from the build directory's name (below, "Known flakes"). Reproduce with `lab/javac.sh`.

**Gencode protection without reading `/proc/self/maps`, fixed in the fork** (branch `gencode-prot-no-maps`, merged as `14836b0`,
[lhns/dynamorio#9](https://github.com/lhns/dynamorio/pull/9)). `protect_generated_code()` asked `get_memory_info()` for
the bits to keep on every toggle, and DynamoRIO's own reservation is always answered from `/proc/self/maps`; flushes
toggle twice per special-IBL relink. That was 91-93% of the maps reads for `java -version` and javac (lab-only counting
branch `lab-perf-maps-callers`, run 43279669317). The bits are known (r-x; r-- for the `-satisfy_w_xor_x` view) and are
now passed. Base and fix interleaved on one Xeon 6975P-C (run 43333748319, 6 runs each, all succeeded but one base javac
on DynamoRIO alone) **[measured]**: `java -version` 2.37 to 1.50 s under the client and 1.95 to 1.11 s alone, javac 81.8 to
66.6 s and 57.6 to 43.8 s, Node 3.84 to 3.78 s, duckdb unchanged; javac's `read` calls 730-773k to 52-56k. The
`mprotect` calls stay. Stress set unchanged (duckdb 0 of 240, signal 0 of 390, reg/flags 0 of 306 under the client and 0
of 306 alone, short 0 of 4,500), ctest 272 of 272, DynamoRIO's suite the same failures on base and fix (run 43333761161).

**The new-module check without reading `/proc/self/maps`, fixed in the fork** (branch `memquery-procmap`, merged as `0bd5cd8`,
[lhns/dynamorio#13](https://github.com/lhns/dynamorio/pull/13)). After #9 nearly all remaining maps reads were
`memquery_from_os()` for the i#1760 check on each new code area outside a module. Linux 6.11+ answers it with the
`PROCMAP_QUERY` ioctl; free addresses, `[vsyscall]` and older kernels still walk the file. Both paths answered every
query in one lab-only build: 0 mismatches in 245k (run 43400000808). Base `14836b0` against the fix and a stub without the
check, interleaved, 20 reps (javac 6), all succeeded **[measured]**: `java -version` 1.37 to 1.18 s under the client on EPYC 9V45
and 2.68 to 2.25 s on 7763, javac 51.5 to 49.8 s and 93.7 to 91.1 s, Node 3.24 to 2.80 s and 5.49 to 5.03 s, duckdb
unchanged, at the stub's level; javac's `read` calls 50-54k to about 200. Stress set unchanged (duckdb 0 of 240, signal
0 of 390, reg/flags 0 of 306 under the client and 0 of 306 alone, short 0 of 4,500), DynamoRIO's suite the same failures
on base and fix once built in the same directory (runs 43400012869, 43408308171).

**The IBL's deletion race, fixed in the fork** (branch `fix-ibl-tag`, [lhns/dynamorio#11](https://github.com/lhns/dynamorio/pull/11)).
A thread retiring a shared IBL entry points its start pc at `target_delete` and then overwrites its tag with `FAKE_TAG`; a
thread that had matched the tag but read the redirected pc reread the tag there, could get `FAKE_TAG`, and dispatch built
a block at -1 and forged a SIGSEGV. The hit path now keeps the matched tag in a TLS slot for `target_delete`.
`test/trace_flush.c` (now a ctest), base `14836b0` against the fix, interleaved (run 43396958829, EPYC 9V74 and 9V45)
**[measured]**: DynamoRIO alone 86 of 120 bad before, 0 of 120 after; under the client 49 of 120, 0 of 120. Stress set
unchanged (duckdb 0 of 240, signal 0 of 390, reg/flags 0 of 306 under the client and 0 of 306 alone, short 0 of 4,500),
speed unchanged; DynamoRIO's suite the same failures on base and fix (run 43396992185). Measured before the rebase onto `0bd5cd8`.

**A new trace freed under the thread that emitted it, fixed in the fork** (branch `fix-trace-emit-stale`,
[lhns/dynamorio#12](https://github.com/lhns/dynamorio/pull/12)). `end_and_emit_trace()` returned its trace after removing
the shared trace head, which can walk the pending-deletion list and sign this thread off a flush of the new trace; the trace
could be freed, and dispatch entered it, since its was-I-flushed check only runs when the thread is behind. The thread then
ran into the freed exit stubs (a DynamoRIO crash at a pc in its own heap, status 255, or a JVM abort). A lab-only ledger of
freed fragments found it (run 43397328455). It now looks the trace up again. `trace_flush` with
`-lazy_deletion_max_pending 1` on DynamoRIO alone, on top of the IBL fix (run 43404515993) **[measured]**: 120 of 120 bad
before, 0 of 120 after; Java under the client 14 of 16 and 0 of 16, javac 11 of 12 and 0 of 12. With both fixes against
`0bd5cd8`, interleaved, defaults (run 43437004196): status 255 in 9 of 1,872 runs before and 0 of 1,872 after.

**A signal at thread start, fixed in the fork** (branch `fix-sig-thread-start`,
[lhns/dynamorio#15](https://github.com/lhns/dynamorio/pull/15)). A signal sent to a thread right after its clone reached
DynamoRIO before the thread's signal state existed. DynamoRIO took the default action ("default action in native
thread", status 40), even for a signal the program handles. A thread-creating clone, except a vfork, now starts the child
with signals blocked until its signal state exists. `test/thread_start_sig.c` (a ctest), base `ebffb4a`, interleaved, six
jobs (runs 43554472071, 43557257607) **[measured]**: 600 of 600 bad before, 0 of 600 after, under the client and on
DynamoRIO alone. DynamoRIO's suite the same failures on base and fix (run 43557262702). `vfork_exit` under the client on
EPYC 7763 failed with "multiple native handlers" on base too (10 of 800; fix 19 of 800, run 43565816523): a signal in a
thread's own exit, fixed below.

**SIGXCPU raised by the kernel, fixed in the fork** (branch `fix-sigxcpu-delay`,
[lhns/dynamorio#17](https://github.com/lhns/dynamorio/pull/17)). DynamoRIO counted SIGXCPU among the signals it may not
always delay, as if it could be an instruction's fault; the kernel raises it only asynchronously (`RLIMIT_CPU`, a
descriptor's `F_SETSIG`). One raised by the kernel (si_code > 0, not `kill`) that arrived in DynamoRIO's own code aborted
the process as a DynamoRIO crash ("Received SIGother", status 255), with or without a client; one in the cache was
delivered at once. It is now always delayable. `test/kio.h` has the kernel raise SIGXCPU in a chosen thread through an
`O_ASYNC` pipe with `F_SETSIG`, thousands of times a second; `regstress kio` and `block_end kio` (an emulated instruction
at each block end) are ctests. Pin `75f24ff` against the fix, interleaved (run 43718354913, Xeon 6975P-C) **[measured]**:
regstress kio under the client 20 of 20 bad before, 0 of 20 after; block_end kio 10 of 10 and 0 of 10; on DynamoRIO alone
20 of 20 bad each before (run 43681301324), 0 of 40 each after; natively 0 of 40. Stress set unchanged (duckdb 0 of 240,
signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020 alone, short 0 of 4,500), `xl` 0 of 190 in each
mode. `regstress xlsig` now sends SIGSTKFLT, which DynamoRIO still may not always delay, so it keeps testing the hold of a
kill-sent signal.

**An emulated instruction that ended a block ran twice, fixed in the client** (branch `fix-emulated-block-end`).
DynamoRIO takes a block's fall-through from the last application instruction the client leaves in it **[source]**
(`client_process_bb`, "Client might have truncated"). The client removes what it emulates, so a block that ended on an
emulated instruction without a branch continued at that instruction. Blocks end that way after 256 instructions and, in
code DynamoRIO sandboxes (writable and executed: a JIT's), before the sixth store. C2's unrolled loop has
`vpaddd %ymm0,%ymm1,%ymm0` before each store: the wrong `arrays` value of Java's benchmark. The client now ends such a
block with an application jump to the next instruction. `test/block_end.c` (a ctest) fails on base and passes, inline and
helpers only, 14 of 14 jobs each (run 43637914298). Bench's `arrays` kernel with a safepoint every millisecond, 168 runs
each, base `d12001a` interleaved with the fix (run 43638957274) **[measured]**: with `-sandbox_writable` (every writable
region sandboxed) 168 wrong values on base, 0 with the fix; with DynamoRIO's defaults 16 on base, and 0 with the fix in
run 43637914298. On the lab branch at pin `509c12d` (run 43633075953, 140 each): 7 with defaults, 0 with
`-ro2sandbox_threshold 0` (never sandboxed), 140 with `-sandbox_writable`.

**A store that changed its own block skipped the emulated instruction after it, fixed in the client** (branch `seq-rwx`).
In a sandboxed block DynamoRIO checks after each store whether the block's code changed and, if so, leaves it for the
next application instruction left in it **[source]** (`insert_selfmod_sandbox`, `after_write`). The client removes what
it emulates, so that was the instruction after the emulated one. Each expansion now starts with an application `nop` at
the emulated instruction's address. `test/seq_rwx.c` (ctest, sandboxed: inline and helpers only) runs random sequences
of emulated and native instructions in RWX memory, across block ends and the sixth store, with stores into their own code
right before an emulated instruction, against native. With `-sandbox_writable`, seed 1, 300 sequences a run **[measured]**:
5 of 5 runs differ from native on base, 0 of 5 with the fix (run 43693416475, Xeon 6975P-C; also 5 of 5 and 0 of 5 in run
43681301324). Stress set unchanged (duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020
alone, short 0 of 4,500) and speed unchanged (same run, EPYC 9V74: duckdb varied median 8.02 s against 8.01 s, Java 14.09
against 14.26 s, Node 3.77 against 3.73 s, every `bench_bmi` form within 0.03 ns).

CI runs the query 30 times under the client: against a 10% bad rate that catches it with 96%, against 2%, 45%.

**A write fault in a sandboxed fragment could not be translated, fixed in the fork** (branch `fix-selfmod-recreate`,
[lhns/dynamorio#18](https://github.com/lhns/dynamorio/pull/18)). With the default write-protection for code, a write
fault from inside a sandboxed fragment is translated by rebuilding the fragment from its saved copy. The rebuild resolved
rip-relative operands against the copy's address, so a store that had been emitted mangled through `rax` (target out of
reach) was rebuilt unmangled, the rebuilt list was shorter, and the walk overshot. Translation failed and the fallback in
`translate_sigcontext` used an already-overwritten `mcontext.pc`: NULL, so a release build resumed at pc 0 and faulted
there forever. This was the cause of the `seq_rwx` differences under DynamoRIO's defaults. The rebuild now decodes with
`decode_from_copy()` at the app pc and clears `rip_rel_valid`, and the fallback uses the sigcontext's cache pc; a write
fault whose context cannot be translated stops the process instead of resuming. Stock DynamoRIO 058821c has the same bug
(debug run 43846235758); per the owner it is fixed in the fork only. `seq-rwx-default` and `seq-rwx-helpers-default`
(ctests) run `seq_rwx` under DynamoRIO's defaults. Seed 1, 300 sequences, pin `f41973e` against main's pin
**[measured]**: 5 of 5 runs differ on main, inline and helpers only, 0 of 5 with the fix, DynamoRIO alone 0 of 20 (run
43895130650); interleaved, 10 of 10 against 0 of 10 inline, helpers only and seed 2, DynamoRIO alone 0 of 40 (run
43925199612). Fork suite against its base: no regression (run 43913425865; `tool.drcachesim.threads` 13 against 11 of 400
and `api.detach_signal` 1 against 2 of 400 are noise, run 43925013986). Stress set 0 bad (run 43925199612): duckdb
0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 per mode, short 0 of 4,500, xl 0 of 190 per mode, javac 0 of 8 per
setup.

**A signal in a thread's own exit, fixed in the fork** (branch `fix-exit-sigmask`,
[lhns/dynamorio#19](https://github.com/lhns/dynamorio/pull/19)). A thread ending with `exit` or `exit_group` blocks
signals for its exit (i#2921), but `dynamo_thread_exit_common()` restored the app's mask when the thread went native,
before its dcontext and TLS were gone **[source]**. A signal in that window took `execute_native_handler()`; once a vfork
child had run, which sets `multiple_handlers_present`, the process aborted with "multiple native handlers" (status 40 for
the process, so `vfork_exit` returns 1). In `vfork_exit`'s race mode the child's SIGCHLD lands there as the group's main
thread ends. This is stock DynamoRIO code; before the vfork-exit fix that exit hung instead. A thread in
`cleanup_and_terminate()` now keeps its mask; detach and going native still restore the app's. Evidence **[measured]**:
- A lab-only dump at the abort (run 43948017298, EPYC 7763): 215 of 215 the main thread in its own `exit_group`, the
  interrupted mask empty, no DR TLS, SIGCHLD from the vfork child.
- A lab-only 20 ms sleep at four points of the exit (run 43954599586, 320 runs an arm, race mode): after the thread's
  record is removed 164 of 320 runs bad on base, 0 of 320 with the fix; elsewhere at most 3 of 320 on base, 0 with the fix.
- `vfork_exit_dyn 20` under the client, interleaved, EPYC 7763 (run 43956311210): 82 of 3,000 bad on base `19fea7e`,
  0 of 3,000 with the fix.
- Race mode on DynamoRIO alone, about 890 runs an arm (run 43955001267): before the race fix (`0f97a362`) 5 bad, 4 of them
  this abort; base 5, all this abort; fix 0. Stock `058821c` and `b2a31c51` (before the vfork-exit fix) hang every run.
- With #16 merged, the cache lab's four arms (no cache, training, warm, verify) 0 of 2,800 each on EPYC 7763 (run
  43956493569); before, no cache 2.4-3.9% and training about 3.7 times that.
- Fork suite against its base: the same failures on both after reruns (run 43954664151).

It is lab-only (`lab/vfxab.sh`): on the Xeons most runners have, base fails about 0.05% of runs.

**A signal delivered at a safe spot, fixed in the fork** (branch `fix-safe-spot-signal`). A thread waiting in
`check_wait_at_safe_spot()` has `synch_perm` set; an async signal there is delivered at once (`record_pending_signal()`,
i#2659) and the thread never returns to the wait that resets it **[source]**. It ran on with a stale permission, and a
later fork's synch-all took it as at a safe spot wherever it was, e.g. exiting or mid-clone with its count raised. The
synch waited on that count until its loop limit (about 50 s), reported success, and the fork child inherited the count
and stalled in its own exit synch. The permission is now cleared before such a delivery, under the thread's
`synch_lock`; if the lock is busy or a synch has set the thread's context, the signal waits. Evidence **[measured]**:
- A lab-only event log per thread (fork branch `diag-fork-counters`): perm 6 set on entering the wait, SIGCHLD
  delivered, `dynamo_thread_exit_common`, no reset; the synch's held thread had `is_exiting=1`, `perm=6`.
- `sigchld_exit 300 fork`, 8 runners, interleaved (run 44090766308): DynamoRIO alone 106 of 114 bad on base `521016e`,
  0 of 114 with the fix; under the client 99 of 114 and 1 of 114 (one late reap). Base failures were late reaps, hangs,
  stuck children and SIGSEGVs. Before, on base alone (run 44049241668): native 0 of 110.
- `sigchld-exit-fork` is now a ctest.

**A fault in a flushed block, translated against a sandboxed rebuild, fixed in the fork** (branch
`fix-xl8-flushed-unsandboxed`, [lhns/dynamorio#21](https://github.com/lhns/dynamorio/pull/21)). A fragment pending
deletion has no stored translation, so a fault in it is translated by rebuilding the block from app code through
`check_thread_vm_area()` **[source]**. A write to its page flushes it, and after `-ro2sandbox_threshold` writes the page is
sandboxed. A block built before that was rebuilt with the selfmod checks it was emitted without **[source]**. The walk
missed and the fault's pc became 0. HotSpot's safepoint poll faulting there gave the JVM's status 134 aborts (`get_poll_stub`, "pc
must refer to an nmethod"). A rebuild of a block built without sandboxing, and of every block of a trace, now stays
unsandboxed. Evidence **[measured]**:
- The client's view of each SIGSEGV, lab only (run 44137849808): in 11 of 11 aborts (8 with defaults, 3 with
  `-disable_traces`) the last poll fault was in a block (not a trace) with `app_code_consistent` false, at the block's
  2nd instruction (no sandbox prologue), translated to pc 0.
- Bench's `arrays` kernel, a safepoint every millisecond, 400 runs an arm, interleaved, 20 runners (run 44141984403):
  8 aborts on base `af12842`, 0 with the fix, 0 with the fix and `-disable_traces`. On base alone (run 44132089263):
  9 of 400 with defaults, 8 of 400 with `-disable_traces`, 0 of 400 with `-ro2sandbox_threshold 0` or
  `-sandbox_writable`. The earlier "0 with `-disable_traces`" (140 runs) does not hold on `af12842`.
- A lab-only print on the fix (run 44142666373): a rebuild kept unsandboxed in 4 of 180 runs, about the base abort
  rate; no translation failed.
- `test/flushed_fault.c` (ctest `flushed-fault`) faults in a loop on a code page another thread writes. 5-second runs,
  Xeon 6975P-C (run 44142431509): DynamoRIO alone 60 of 60 bad on base, 0 of 60 with the fix; under the client 28 of
  60 and 0 of 60; natively 0 of 4.
- Stress set 0 bad (run 44143673801): duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of
  1,020 alone, short 0 of 4,500; speed unchanged (Java median 14.0 s on both, duckdb varied 6.75 against 6.76 s).
- Fork suite against its base, release and debug (run 44142730409): the same failures on both after reruns. One-side
  failures, 20 reruns each, base against fix: `client.detach_test` 0 and 1, and 20 and 20 on another runner;
  `linux.signal_pre_syscall` 5 and 6; `tool.drcachesim.instr-only-trace` 4 and 4; `client.attach_test` 3 and 2.

**A vfork child SIGKILLed while DynamoRIO runs in it, made safe in the fork** (branch `fix-vfork-kill`,
[lhns/dynamorio#22](https://github.com/lhns/dynamorio/pull/22), merged as `6185c7a`: the tree of `4a1ec1a`, which the
runs below measured). A vfork child runs DynamoRIO's thread init and code in its parent's memory, and DynamoRIO's locks
do not survive their owner. A child killed in its init still held `thread_initexit_lock`, and its parent then waited for
it in `cleanup_after_vfork_child_death()`. A child killed after the lock but before its init finished left a half-built
thread, whose exit paths the parent ran (`trace_abort`, `instrument_thread_exit_event`, a heap free of NULL: status 255)
**[measured]**.
Now:
- The parent takes `thread_initexit_lock` for the child before the syscall. The child inits under it and gives it back, or
  the parent unlocks it if the child died first.
- A child killed before its init finished loses only its record; the rest is leaked.
- While a child runs, the locks taken on its dstack are counted. If it died holding one, the parent prints
  `<vfork child N was killed holding a DynamoRIO lock: ending the process>` and the process exits with status 89.
  Such a lock stays held and its data may be half updated, so no code can run safely, DynamoRIO's exit included.
- A vfork-like clone that fails, or a child killed before it copies the signal handlers, no longer leaves
  `num_unstarted_children` raised. Stock DynamoRIO raises it for a clone without `CLONE_SIGHAND` and only the child drops
  it, so the parent's next `sigaction()` and its thread exit spun on it forever **[measured]**. Parent and child now share
  a claim on it, as on the uninitialized-thread count.

What a dead child held, from a lab-only ledger of its locks (runs 44298025874, 44301006173) **[measured]**:
- Most children die before their thread setup and hold nothing.
- Of 109 children that died in their thread init with the fix, 55 held nothing else. The others held `global_alloc_lock`,
  `heap_unit_lock` or the vm-areas lock, in `heap_create_unit()` and the global heap allocations of the dcontext and the
  thread record. Removing those holds means building the child's thread state before the clone: not done.

`test/vfork_kill.c` is now the ctest `vfork-kill` (`test/vfork_kill.sh`); after the kills it also sets a handler. It
passes on PASS or the status-89 ending at 50 kills, and one of five 3-kill runs must PASS. Base `5693e56` against the fix
`4a1ec1a`, interleaved (run 44454291109) **[measured]**:
- 300 kills a run, 24 runs an arm, Xeon 6975P-C: at random points base fails 24 of 24 under the client (17 hangs,
  7 crashes in `common_heap_free()`, status 255) and 24 of 24 on DynamoRIO alone (hangs); at once 21 and 20 of 24. The fix
  hangs or crashes 0 of 96. It ends with status 89 in 23 and 24 of 24 at random points (client, DynamoRIO alone) and in
  11 and 12 at once; the rest PASS.
- 5 kills, 36 runs an arm, Xeon 8573C and 6975P-C: base fails 15 and 13 of 36 at random points (client, DynamoRIO
  alone), 4 and 8 at once. The fix fails 0 of 144, ending with status 89 in 5, 7, 2 and 1.
- The ctest's script, 20 runs each: base 16 of 20 fail, the fix 0 of 20.
- Natively 0 bad in each.

`test/vfork_fail.c` is the ctest `vfork-fail`: vfork-like syscalls that fail (`clone` with `CLONE_THREAD` and no
`CLONE_SIGHAND`, `clone3` with a bad exit signal, `vfork` at `RLIMIT_NPROC` 0), each followed by a thread and a vfork,
100 times. Base hangs in its first `sigaction()`: 7 of 7 under the client and 7 of 7 on DynamoRIO alone (runs 44449463519,
44452094924, 44454291109); `85bf692` too, 2 of 2 each. The fix: 0 of 105 under the client and 0 of 105 on DynamoRIO alone,
Xeon 6975P-C and EPYC 7763 (runs 44452094924, 44454291109). Natively 0 of 7 bad **[measured]**.

Speed: `bench/ab.sh 10`, base against the fix, interleaved, on Xeon 6975P-C and three EPYC 9V74 (run 44454291109).
Every workload's median is within 1% on each runner (`java -version` within 9%, either way), with outputs identical to
native: the lock counting costs nothing measurable **[measured]**.

No change elsewhere **[measured]**:
- `vfork_exit_dyn 20` under the client on EPYC 7763, base against `85bf692`: 0 and 0 of 2,500 (runs 44325044680,
  44356176489, 44373592856). `sigchld_exit` with fork children 1 and 0 of 255, with vfork children 0 and 0 of 255. Not
  rerun on `4a1ec1a`: no EPYC 7763 came up.
- The stress set on `4a1ec1a` (run 44454291109): duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the
  client and 0 of 1,020 on DynamoRIO alone, short 0 of 4,500.
- The vfork, sigchld, clone3 and thread ctests all pass (47 of 47).
- Fork suite against its base, release and debug, two runners each (run 44452639132): the same failures on both after
  reruns. One-side failures over 20 reruns, base against fix: `client.attach_test` 2 and 6,
  `tool.drcachesim.windows-simple` 7 and 5, `tool.drcachesim.builtin-prefetch-basic-counts` 3 and 1,
  `tool.drcacheoff.synch_attach` 0 and 4 (base failed it in its first pass).

**`close_range` over a huge range, fixed in the fork** (branch `fix-close-range-scan`,
[lhns/dynamorio#23](https://github.com/lhns/dynamorio/pull/23), pinned at its merge `2dad0c3`). DynamoRIO's pre-handler
looked up every fd of the range in its fd and signalfd tables **[source]**. CPython's `close_fds` (the `subprocess` default) ends the range at
`INT_MAX`, glibc's `closefrom()` at `~0U`, so one `subprocess.run(["true"])` took about a minute, the vfork child busy
in that loop while the parent waited in `vfork`. It now visits only DynamoRIO's own fds and the std fds. Evidence
**[measured]**:
- Python 3.12, Xeon 8573C (run 44505587469): `subprocess.run(["true"])` natively 0.01 s, DynamoRIO alone 66.9 s, under
  the client 66.96 s; `close_fds=False`, `os.posix_spawn`, `os.fork` and C `posix_spawn` or `vfork` 0.02-0.11 s. strace:
  67 s between the child's `close_range(3, 3)` and its `close_range(5, 2147483647)`, the child running in between.
- Main's pin `5693e56` against the fix, interleaved, 3 reps, EPYC 7763 (run 44507982244): 37.7-41.1 s before,
  0.11-0.15 s after, under the client and alone. `test/close_range.c` (ctest `close-range`) past 90 s in 6 of 6 before,
  0.05-0.07 s after.
- Fork suite against its base `6185c7a`, release and debug (run 44507970821): the same failures on both after reruns
  but `client.detach_test` on one debug runner, 20 of 20 failing on both when repeated.
- Stress set (run 44507982244): duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020
  alone, short 0 of 4,500 (Xeon 6975P-C, EPYC 9V74 and 7763).
The numbers above were measured on `3ae7f84`. The PR head `c047585` added an errno sign fix and a 32-bit range fix
on top: v3compat ctests 303 of 303 on it (lab run 44538367127).

**Flushed blocks whose code changed, fixed in the client with a fork fix** (branch `fix-xl8-flushed-stored`, fork
branch `fix-xl8-stored-xl8`, [lhns/dynamorio#25](https://github.com/lhns/dynamorio/pull/25), merged as `e240b86`;
pinned at `6f2265b`, which also has the self-write fix below and #26). The sandboxed-rebuild fix above (#21) left two
cases where a fault in a flushed block is translated against a rebuild that does not match the emitted code, and the
handler sees pc 0 **[measured]**: the block's code was rewritten after the flush (a JIT patching
a method it retires), or its fall-through crosses into a page sandboxed since, where the rebuild stops. The client now
returns `DR_EMIT_STORE_TRANSLATIONS` for blocks outside module images, so their translation is recorded at emit and
never rebuilt from memory **[source]**. DynamoRIO's `-safe_translate_flushed` (record at flush time) deadlocks: the
rebuild inside `vm_area_unlink_fragments()` takes the shared vmareas write lock it already holds (gdb, run
44450035455; debug build "deadlock on recursive mutex_lock", run 44449537159). Stored translations had their own bug,
fixed in the fork: `recreate_app_state_from_info()` marked the instruction after a clean call as inside it and ignored
its spill, so a rip-relative store mangled through `rax` right after a helper call resumed with DynamoRIO's address in
`rax`. Evidence **[measured]**:
- `test/flushed_xl8.c` (ctests `flushed-rewrite`, `flushed-span`): base 400 of 400 runs bad in each mode, the fix
  0 of 400; 20 jobs on EPYC 7763, 9V45, 9V74, Xeon 8573C, 6973P-C and 6975P-C (run 44521030426). DynamoRIO alone fails
  both too (run 44450035455): the fix is the client's.
- The walk bug: `seq_rwx` helpers only, DR defaults, seeds 1, 5, 7, with stored translations: 3 of 3 runs differ from
  native on each seed before the fork fix (run 44463418374), 0 after, inline and helpers only (run 44471420044). A
  lab-only comparison of every stored translation of a live block against a rebuild: 0 mismatches in 117,074 over the
  whole ctest with `-store_translations` (run 44471420044).
- No change elsewhere: Bench's `arrays` with a safepoint every ms 0 of 400 on both; `flushed-fault` 0 of 1,000 on both
  (run 44595406053); stress set 0 bad (duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and
  0 of 1,020 alone, short 0 of 4,500; runs 44521030426 and 44574749511); fork suite the same failures on both after
  reruns (run 44518216908).
- Cost, Xeon 6975P-C, 6 reps interleaved (run 44521030426): Java 13.61 to 14.18 s, `java -version` 1.45 to 1.53 s,
  Node 3.54 to 3.60 s, duckdb compute 1.02 to 1.05 s, varied 6.65 to 6.67 s; peak RSS unchanged (run 44456279663).
- Module code rewritten in place keeps the rebuild; a fault there that it cannot translate now stops the process (entry
  below).

**A fault in a deleted fragment that cannot be translated stops the process, in the fork** (branch
`refuse-untranslatable-fault`, [lhns/dynamorio#26](https://github.com/lhns/dynamorio/pull/26), merged as `6f2265b`, the
pin; measured on its branch commit `dc6ffab`). A synchronous fault in a fragment marked `FRAG_WAS_DELETED` is translated
by rebuilding the block from app code. When that translation fails, the app's handler got pc 0.
`record_pending_signal()` now ends the process there through #18's path, status 40 and "fault in deleted fragment <tag>
whose context cannot be translated, address <si_addr>". It triggers only on a failed translation, never on pc 0 (a call
through NULL faults at pc 0 natively), and only for a fault the code cache raised itself: signals sent with `kill`,
asynchronous ones and thread suspension are unchanged **[source]**. Evidence **[measured]**:
- `flushed_xl8 module` (ctest `flushed-module`, module text rewritten in place, one page a round): before, 60 of 60 runs
  reach the handler at pc 0 (`69fddab`), under the client and on DynamoRIO alone (run 44623706548); with the fix 60 of
  60 stop with status 40 and the message, both arms (run 44623652835). `module` natively and `module-same` under the
  client and alone pass 60 of 60 on both pins.
- Unchanged, 60 of 60 on both pins: `null_call` (ctests `null-call`, `null-call-native`) under the client and alone,
  `flushed_xl8 rewrite` and `span` under the client; `flushed-fault` 60 of 60 under the client and alone, no refusal.
- No refusal elsewhere: main's Bench (every kernel, default safepoints; values not checked, see the
  `-sandbox_writable` crash under Open items) 0 of 200 crashed or refused under the client and 0 of 200 alone
  (run 44623652835); javac 0 of 8 under the client, an empty client and alone; stress set 0 bad and no refusal
  (duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020 alone, short 0 of 4,500;
  same run). ctests pass but `setuid`, which a lab job cannot run (build tree unreadable to uid 65534). Fork suite
  against #25's head the same failures on both after reruns (run 44623052966).

**A self-written fragment deleted under a concurrent flush, fixed in the fork** (branch `fix-selfwrite-flush`,
[lhns/dynamorio#27](https://github.com/lhns/dynamorio/pull/27), merged as `5b38e72`). `fragment_self_write()` deleted
its private sandboxed fragment while nolinking, so a flusher could unlink the same fragment at once; it now deletes as
couldbelinking **[source]**. Debug `trace_flush`, link-state asserts (`link.c:1419`, `link.c:1564`): 15 of 1,800 runs
before on every client, with or without stored translations (run 44623991940); unfixed against fixed in the same jobs
6 of 600 and 0 of 600 (run 44631011188) **[measured]**. On the fix: stress set 0 bad, ctest and the cache CI script
pass (runs 44640659456, 44667210784), fork suite the same failures on both after reruns (run 44640616063). Not shown:
that this race is the rare release crash in `common_heap_alloc()` (fixed by #29, below).

**The translation cache on a debug build, fixed in the fork** (branch `pcache-options-lock`,
[lhns/dynamorio#28](https://github.com/lhns/dynamorio/pull/28), merged as `cc4fdfd`). Debug only, release
unchanged **[source]**: `-pcache_dir` was read without `options_lock` (every run with the cache stopped at
`pcache.c:484`), and a training run never freed its entries (debug's leak check at exit). The option is now read under
the lock, and the entries are freed at exit in debug builds. Debug builds, `2dad0c3` against the fix, five programs
each trained then verified, 20 rounds: 200 of 200 runs stopped before, 0 of 200 bad after; release ctest and the cache
CI script pass on the fix (run 44705364504) **[measured]**.

**The `common_heap_alloc()` free-list race, fixed in the fork** (branch `fix-trace-abort-foreign`,
[lhns/dynamorio#29](https://github.com/lhns/dynamorio/pull/29), merged as `78cab55`, the pin). A flusher unlinking a
nolinking thread called `trace_abort()` on that thread's dcontext and freed its trace IR to the thread's local heap,
while the thread, in its signal handler, decoded the faulting instruction there in `compute_memory_target()` without a
lock **[source]**. The decode now uses a stack `instr_noalloc_t`, and `trace_abort()` on another thread's dcontext leaves
the IR on a deferred list that the owner frees once couldbelinking. Evidence **[measured]**:
- A lab-only sentinel (a busy word per thread heap, both sides' sites): 7 overlaps in about 15,000 base runs, all this
  pair, both threads in their signal handlers (runs 44975041455, 44977626374, 45083392505).
- Base against fix, interleaved, `flushed_fault` 5 s under the launcher: with the sentinel, overlaps 1 of 4,999 against
  0 of 5,000 and cross-thread small-block heap operations 6.1e8 against 2,331 (run 45128633686); release builds,
  crashes 2 of 7,500 against 0 of 7,500 (run 45128649212).
- The proof rests on the overlap count and the cross-thread reduction; the crash counts only agree (0 of 7,500 at
  base's rate happens about 13% of the time). The overlap is not shown to be what corrupts the list: lab hooks suppress
  the crash (0 in about 35,000 runs), so a widened window could not amplify it.
- Stress set 0 bad (duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020 alone,
  short 0 of 4,500; run 45128658033); `vfork-fail` the same on both (run 45155001222); fork suite the same failures on
  both after reruns (run 45128668341).

**A sandboxed block emitted from bytes it never decoded, fixed in the fork** (branch `fix-selfmod-race`,
[lhns/dynamorio#30](https://github.com/lhns/dynamorio/pull/30), merged as `45bfae0`, the pin). A sandboxed block was decoded from app memory, its raw
bytes copied from app memory again at emit, its selfmod copy and end taken from further reads **[source]**. HotSpot
patching a method's verified entry with a `jmp` in between gave a block whose first body instruction was the app's
`jmp rel32`, run from the code cache: the status 255 crash at a pc in DynamoRIO's unallocated reservation. A block for
the cache is now decoded, emitted and compared from one read of its code; a write racing the build fails its first
sandbox check. Evidence **[measured]**:
- A lab-only detector (deleted code quarantined as int3, faults in vmcode classified): 17 of 17 crashes a just-rebuilt
  block's direct `jmp` with the app's displacement, none in quarantined code (run 44981720678).
- `test/selfmod_race.c` (ctests `selfmod-race-*`): a function's first instruction flipped between `mov` and a far `jmp`
  while another thread calls it. Base fails 120 of 120 in each mode under the client and alone, `-sandbox_writable` and
  defaults; native 0 of 120 (run 45083497260). Base passes with `-ro2sandbox_threshold 0` and with a jump never
  rewritten (0 of 40 each, run 45128646748); the fix passes every mode (run 45304034650).
- Main's Bench, base detector against detector plus fix, interleaved (run 45404346417, 24 of 30 jobs complete; the rest
  hit the time limit on EPYC 7763 and Xeon 8370C): base 0, 0, 1 and 2 crashes in 960 runs each with
  `-sandbox_writable`, the launcher's options, DynamoRIO alone and `-disable_traces`, the fix 0 in each; the reproducer
  960 of 960 against 0 of 960, under the client and alone. Values: 0 wrong checksums in 5,520 runs each side with
  `-sandbox_writable` (run 45316428832, above; its fix side carried lab-only prints); the `c2.sh` labs checked none.
- Stress set 0 bad (duckdb 0 of 240, signal 0 of 1,300, reg/flags 0 of 1,020 under the client and 0 of 1,020 alone,
  short 0 of 4,500), ctest passes, speed within 1% (run 45304034650); fork suite the same failures on both after reruns
  (run 45304027039). Measured on `cc4fdfd`; the PR is that tree rebased onto #29.

**Closed by the fork's signal fixes**, rerun on pin `af12842` (run 44109231119 and 44111380142) **[measured]**:
- A signal to a thread in its first instructions (`test/thread_start_sig.c`) killed the process 300 of 300 under DynamoRIO, with or
  without the client (run 43418236984): now 0 of 600 in each of native, DynamoRIO alone and the client. Consistent with
  lhns/dynamorio#15, which starts a thread with signals blocked.
- javac crashed in about 2% of runs in every configuration, DynamoRIO alone too (run 43331210295; `lab/javacdiag.sh` is only in that run's lab branch, not on main):
  now 0 of 200 each under the client, an empty client and DynamoRIO alone.

### The hang (fork branch `fix-pending-signal-self-link`)

Two threads signalled in one shared fragment looped forever. Not specific to Go. GitHub runners, **[measured]**:

| Test | Stock | Fork | Native |
|---|---|---|---|
| Go tight loop + GC | 356/1000 | 0/1000 | 0/1000 |
| Go thread churn, no preemption | 3/1000 | 0/1000 | not run |
| C reproducer, 8 threads | 30/30 | 0/200 | 0/30 |

`-thread_private` is not a fallback: it hung too.

## Phases

A failure at a go/no-go stops the plan. Phase 0 (is DynamoRIO good enough) is done; its startup criterion was revised after
seeing results to cold startup under 5 s on Ivy Bridge, and Phase 1's compute target to exclude startup (about 1.1 s against
3 s). Both were judged after the fact and approved by the user.

| Phase | Go/no-go | State |
|---|---|---|
| **1. Correct, not yet fast** | `lzcnt` in a `dlopen`ed library, static children, duckdb output correct; compute excluding startup under 3 s | Met |
| **2. Fast** | On Ivy Bridge: every inline form under 6 ns per op, frame helpers under 100 ns; compute under 2 s excluding startup, the low end of at least 20 interleaved rounds (method above the gate run); signal injection 0 bad in at least 1,000 runs | In progress: per-op and signal gates met (0 bad of 1,000, 2026-11-25); compute p25 2.0-2.2 s, minimum 1.3-1.9 s on a loaded node ([traces A/B](#ivy-bridge-traces-ab-2026-11-26)); the 2026-11-25 run never got a quiet node; traces off by default since 2026-11-27 |
| **3. Startup** | Warm `select 42` under 2 s on Ivy Bridge and at least 40% below cold in the same job; memory under 180 MB; bad entries rejected | Cache lab and test only ([design](translation-cache.md)). Ivy Bridge: warm `select 42` 1.76-1.92 s, 51-52% below cold, 64-115 MB, with `-disable_traces` only; 2.8-2.9 s with traces on ([gate run](#ivy-bridge-gate-run-2026-11-25)). Traces are off by default now (owner, 2026-11-27); the gate is not counted as met until a run with the shipped options passes |
| **4. Production** | Wrapper integration, passthrough, canary; two weeks with no divergence from native | In progress: the wrapper runs `v3compat-run` and fails closed ([v3compat-runtime#3](https://github.com/lhns/v3compat-runtime/pull/3)); no canary, no production use |

No release until the open crashes were fixed (owner, 2026-11-22); both are (#29, #81). The first release, 0.1.0, is prepared
in [CHANGELOG.md](../CHANGELOG.md) and cut by the owner.

## Known flakes

Failures seen that are not regressions; a PR may cite them, with the counts, instead of fixing them.

- **`client.attach_test`** in DynamoRIO's own suite fails intermittently on base and fix alike: rerun it (the suite
  workflow reruns one-sided failures 20 times).
- **`tool.drcachesim.coherence` and `api.detach_signal`** (release) flake on any commit: 11 and 4 of 240 on `521016e`,
  7 and 3 of 240 on the safe-spot fix, interleaved on four runners (run 44100838667). 20 reruns can show 2 against 0.
- **`api.static_prepop`** fails in its second attach on AVX-512 runners (static re-attach loses AVX-512 state, "Won't
  fix"). v3compat does not use static attach; ignore it on AVX-512 runners, compare base and fix.
- **DynamoRIO's debug suite on EPYC 9V45**: debug builds print `<Unknown processor cache size>` and fail most tests on
  any commit. Use release there, or another runner, for the debug suite.
- **`client.detach_test`** fails 20 of 20 on some debug runners on base and fix alike (EPYC 7763, run 47124558121;
  earlier runs too).
- **`tool.drcachesim.TLB-threads` and `linux.signal_pre_syscall`** flake on base and fix alike: `TLB-threads` 7 and 10
  of 120 over four runners (run 47117360846), `signal_pre_syscall` 6 and 4, 6 and 7 of 20 (run 47124558121).
- **`client.memory_dump_test`** (debug and release) fails or passes by the build directory's name: the dump's section-name
  hash is keyed on a buffer the maps iterator reuses, so `[vvar]` can take an earlier region's name. Compare base and
  fix built in the same directory name.
- **`vfork-group-end`** (ctest, 5 rounds of 6 cases): fails about 1 run in 30 on the client, on the pin before #75 as well (old pin 2 of 60, new pin 1 of 10 in ctest and 0 of 60 in the
  lab, run 48145430377), native 0 of 60. Unexplained.

## Open items

- **Whole-process time.** 5.9-7.4 s for the compute query on Ivy Bridge until Phase 3. The mixed workload is about 11x on
  AMD (1.67x with no client) and needs more forms inline.
- **Status 89 when another process kills a vfork child with SIGKILL while it holds a DynamoRIO lock.** A documented
  limit (owner, 2026-12-01; `fork-vfork-89-limit`): DynamoRIO cannot see a kill from another process, and a child that
  dies holding one of its locks leaves nothing that can run safely, so the process exits with 89 instead of running on.
  Children killed so after their init hold them too, in syscalls and in new code (heap, `bb_building_lock`,
  `module_data_lock`, `memory_info_buf_lock`, `global_alloc_lock` and others): with kills aimed past the init, 30 of 400
  and 30 of 41 dead children held one (ledger run 46557020788) **[measured]**, so building the child's state before the
  clone cannot close it; robust locks and a native child until `exec` were not taken. A SIGKILL from a thread of the
  process is handled (#34, above), a SIGKILL to the whole process group ends it with 137 (0 of 75 otherwise), and since
  #38 a single SIGTERM or SIGINT from outside does not give 89 (0 of 240; 6 of 525 on the pin before) **[measured]**.
- **Rare crashes on DynamoRIO alone with traces on, left after #48** (`fork-fmajit-bare`; `regstress 8 3 fmajit sig`)
  **[measured]**, about 1 in 5,000 each, on Xeon 6975P-C, none under the client (0 of 1,200): an internal crash in
  `vm_list_overlaps` on another thread's trace-list entry that was freed (1 of 3,200 on the head, run 47278012711; not
  again in 6,400 runs with poisoned entries and a check of every list under construction, run 47287385203), and a SIGSEGV
  with a core after DynamoRIO's "Stopping application" exit message, without a DynamoRIO report (1 of 6,400, same run).
  The debug self-modifying-code family is fixed (#55, #56), and the `fmajit` SIGSEGV 139 of about 1 in 3,200 was a
  failed mprotect over a merged area (#57). Whether the two above are the same is open; next: keep the core and its
  backtrace for the second.
- **Signals under DynamoRIO** (fork, one PR each) **[measured]**:
  - The nested-signal drop and real-time order are fixed by #50, and **i#6105** (a signal arriving between DynamoRIO's
    last pending check and an app syscall) by #58 and #63 (above), the kernel hold by #53.
  - Left after #53 to #71 **[measured]**: `suspend_sig wait` with the app's own signal 48 hung 9 to 25 of 40 on `1406c90b` (native 0);
    #71's per-process list fixed it (above) and it is a ctest now (`suspend-sig-wait`). Status 40 ("default action in native
    thread") on DynamoRIO alone is fixed by #66. Still open: the unpaced `storm48` loses an instance in every run (the receive-time
    drop, `fork-receive-defer`; its fix, `fix-receive-defer2`, is not in the pin) and, on DynamoRIO alone, hangs in a livelock of
    about 30,000 queued 48s (#68 cut the hangs from 82 to 21 of 120, #69 to 9 of 120; the 9 are the remaining item); real-time
    order under a flood (40 to 60% of instances arrive below the highest seen, about 1% natively); the cost per delivery (about 7x
    native); a kernel fault's default action hits the `heap.c:2029` assert in debug builds (unfreed blocks at exit), as init or not;
    a core after one thread `tgkill`s another with a fatal signal lists only the target thread.
  - *A flood of 48s at a thread that leaves its handler with 48 blocked* (`hold48 mask` and `jmp`, `lab/defer/hold48.c`; the sigreturn mask or a `siglongjmp`),
    then main exits the process while that thread spins with the rest pending: natively it ends at once; on the runners it is killed at 60 s (8-10 GB) on the pin
    before #76 and #77 and on #77 (lab-tdq), though a local docker run ended in 0.5 s on #77. On `ef7c4f0f` (see "The pin moved on to `ef7c4f0f`") the client ended in
    6 to 16 s on 8 of 8 runs and DynamoRIO alone was bad on 4 of 8 (3 killed at 60 s, one watchdog exit), so the cap of #76 mostly ends it. The backpressure change
    (fork `fix-bp48-block`, not merged; lab-bp48tc 48224173469: 0 of 30 killed, `dr-jmp` 2 of 25) ended it more fully. The two flood variants are not ctests yet; `hold48 pile`
    is (`hold48-pile`). #76 bounds the memory; the stall is not gone on DynamoRIO alone.
  - *The cap against small pod limits:* see "The bound's scale" under #76; lowering `RLIMIT_SIGPENDING` in the wrapper is ruled out until our suspend needs no queue slot.
  - *A full signal queue hangs every synch* (shipped): an app that fills its `RLIMIT_SIGPENDING` with a blocked real-time signal, then exits or
    modifies code from another thread, hangs; native ends in 0.2 s (lab-hblock run 48401529085, 36 of 36 on 177684b4 and on ef7c4f0f). Our suspend is
    queued with `rt_tgsigqueueinfo`, which fails with EAGAIN at the limit. Design under review: a suspend that needs no slot.
  - *A sender in another process using `rt_tgsigqueueinfo` on one of our threads* is not tagged (#77) and is taken as process-wide.
  - *A timed `FUTEX_WAIT` restarts with the app's full timeout* after a handler with `SA_RESTART`, where natively it is
    -ERESTART_RESTARTBLOCK and returns EINTR. Only a raw futex call with a relative timeout whose wait our handler ends (#72's window,
    #73's pending app signal, the before-entry path) and whose handler has `SA_RESTART`; glibc retries EINTR, so its users wait the
    same either way. Unverified: when the before-entry path ends a try we restarted, the frame is built before the app's timeout is put
    back and can carry our `&restart_timeout` in r10 (the likely cause of one base `sleep-r` that returned 0 after 42 ms in the fork's
    lab-beforeentry 48006917022; #74 gave the sleeps, poll and epoll no frame). Known, not fixed.
  - *An ignored signal still ends a syscall that never restarts* (`epoll_wait`, `poll`, `select`, `nanosleep` beyond
    #35's): natively the kernel drops it. The fix is a fork option, off by default, that leaves app-ignored signals to
    the kernel (moving #38's SIG_IGN handling under it), turned on by the launcher, with an ADR on what clients lose.
    Open until it lands; a SIGCHLD or SIGURG left to the kernel hides it from clients' signal events (`client.signal`,
    `client.exception`, `linux.xarch`), which is why #49 does not do it.
- **A leak from #43** (found by review, no reproducer yet): a vfork child hidden from a flush and then unhidden by a
  failed `execve` between the flusher's thread listing and `flush_fragments_end_synch()` leaves that deletion's ref count
  undecremented, so its fragments are never freed. A leak, not a crash; failed execs are routine (PATH searches).
- **Java spawns 150 to 250 times slower under DynamoRIO even without a signal** (`nostorm`, 3 s from four threads)
  **[measured]**: not a lost wakeup. The first spawn of each of four threads stalls about 2.2 s, all together (one
  thread: 0.7 s), which takes most of the 3 s window; then `start()` takes 20 to 100 ms and `waitFor()` 2 to 40 ms (native
  0.7 and 0.34). Following children, each `/bin/true` initialising under DynamoRIO costs about 11 ms (lab run 47301950301,
  Spawn's time mode, branch `lab-jspawn-time`). A speed item, to profile after the correctness work. Under a storm of a
  handled SIGTERM spawning nearly stops: glibc's `posix_spawn` child resets SIGTERM to its default before it execs;
  natively about 10% of children die of the storm, under DynamoRIO following children the child takes long enough before
  its exec that nearly all do **[measured, inferred]**. Not following children brings C back near native and Java only
  part of the way (run 47276825353, Xeon 6975P-C/6973P-C, 12 runs per arm, per-run means) **[measured]**:

  | arm | native | DynamoRIO, following children | DynamoRIO, `-no_follow_children` |
  |---|---|---|---|
  | `spawn_mt 4 10 trap pipe`, spawns a run | about 84,000 | under 120 (earlier runs) | about 59,000 |
  | Java trap storm, spawns a run | about 35,000 | 0 (about 6,000 failed starts) | about 390 |
  | Java, no signal, 3 s, spawns a run | about 11,000 | about 45 | about 70 |

  Accepted as inherent to following children; no fix planned beyond the profile.
- **`dispatch.c:788` (`wherewasi`) in a debug build**, in a vfork child the storm killed before its exec: predates #46
  (debug Java trap A/B, run 47269770778: 45 times without #46, once with it). Not seen in release.
- **The Thread-0 safepoint hang** under `jspawn`: a spawning thread RUNNABLE to the JVM but in an untimed futex wait at
  DynamoRIO's syscall pc, its last child a zombie not yet reaped (run 46678678059; 1 in 60 then). Not seen since: no
  safepoint-timeout hang in 2,880 runs on `b4264d09` (run 47166671081); the hangs since were the process reaper's death
  (#43) and the client's refusal path (#44). Keep open until a run on the new pin shows none.
- **signalfd and a signal the kernel keeps pending** (`fork-signal-deviations`): DynamoRIO emulates signalfd from its
  own queue, so a blocked signal the app ignores (kept pending in the kernel since #38) and a blocked SIGCHLD at its
  default do not reach a signalfd, and its pipe takes a signal on arrival, so one nobody reads no longer runs the
  handler at the unblock. `test/sig_ign.c signalfd` fixes the pass criterion, natively only: under DynamoRIO
  (b4264d09) 10 of its checks fail (blocked-, read-, unread-dfl-, other-thread- and siginfo-). The fix is a kernel
  signalfd in the fork (decided; after the vkill gate).
- **One `regstress sig jit` SIGSEGV** under the client in CI on the rebased fork (0.28 s in, no core), not reproduced:
  0 of 1,000 on it and 0 of 1,000 on `8029afd`, on EPYC 7763, 9V45, 9V74 and Xeon 8573C, 6973P **[measured]**.
- **The exit synch's loop limit** (being fixed, `fork-exit-synch-limit`). `synch_with_all_threads()` gives up after
  `-synch_all_threads_max_loops` (10,000 yields). A thread still in its init then can take its init fault under the
  default action: the core would be that thread's, the status stays the fault's (it is SIGSEGV for SIGSEGV, and for other
  signals SIGSEGV keeps DynamoRIO's handler). It needs a thread stuck in init for seconds; not seen in any lab.
- **The fork's** signal, lock and exit changes are ours to maintain. Known limits: a signal can be delayed past a syscall in
  a shared fragment; the nudge relink is unchanged; a thread can hold a stale pointer to a flushed fragment. The lock change
  affects every thread running during exit and is the one most worth review.
- **Order of work** (owner, 2026-11-12): the javac/Java crash, then javac under DynamoRIO alone (javac no longer
  crashes, above; Java's status 134 aborts are fixed, above), then the ranked performance list; the OCI wrapper after that. JVM workloads are in scope.
  The owner approved working the performance list now (2026-11-25), alongside Phase 4 (the wrapper and cluster rollout are in progress).
- **The `common_heap_alloc()` crash under `flushed-fault` is fixed in the fork** (#29, the pin; fork entry above). It
  blocked production (owner, 2026-11-21); the fix's proof rests on the overlap count, not on crash counts.
- **`seq_rwx` seed 10 refuses on base** ("write to code whose context cannot be translated", 3 of 3, inline and helpers
  only, run 44463418374): the rebuild of the written block recovers the pc but not the state. With the stored
  translation the digest is right. Reproducer: `sh test/seq_rwx.sh build/inst/bin/v3compat-run build/test/seq_rwx 10 300`.
  A production limit (owner, 2026-11-21): it fails closed, the process stops instead of running on a wrong state.
- **A debug-build assert, `vmareas.c:8965` (`area_contains_frag_pc`)** on a block that falls through into a page the app
  writes (`flushed_xl8 span-below`), on base's client too (run 44473283052). Release builds do not check it. A production
  limit (owner, 2026-11-21): debug builds only.
- **`-safe_translate_flushed` deadlocks** in every flush of a written page (above); do not use it.
- **A crash under `-sandbox_writable`**: its status 255 crash is fixed in the fork (#30, the pin; fork entry above). The owner wants it fixed (2026-11-22). `-sandbox_writable`
  is treated as an amplifier, not as proof the crash needs it: 0 of 1,900 with the launcher's options only bounds the
  rate there below about 0.16%.
  Main's Bench (every kernel, default safepoints: it ignores the `arrays sp` arguments, which only the earlier lab
  branches' Bench read) on `cc4fdfd`: 6 of 1,900 runs with `-sandbox_writable` (status 255: Xeon 6975P-C 4 of 900,
  EPYC 9V45 1 of 200; status 134: EPYC 7763 1 of 200; 0 of 300 each on 9V74 and 8573C), 0 of 1,900 with the
  launcher's options (run 44958240141, one job unfinished) **[measured]**; 1 of 400 on `af12842` (run 44132089263).
  The status 255 crash ran the app's own `jmp rel32` from the code cache: its pc in DynamoRIO's never-allocated code
  reservation, an app return address on top of its stack (the race, fork entry above).
  The status 134 abort was not in C2: its thread is `main`, in Java, entering `Math.max`'s C1 code from the i2c
  adapter right as C2 made that entry not entrant (its first bytes a new `jmp`). DynamoRIO handed the JVM a fault at
  address 0x10 with the pc translated into libjvm (`PhaseChaitin::post_allocate_copy_removal`, a block start), while no
  C2 compile was running **[measured]**. Not reproduced since: 0 of 5,520 runs each on `78cab555` and on the crash-2
  fix (`7d564c8`), EPYC 7763 0 of 246 each; status 255 20 of 5,520 on `78cab555`, 0 of 5,520 with the fix; no fault
  handed to the JVM was translated outside its writable code, and 0 wrong checksums against native on either
  side (run 45316428832) **[measured]**. The wrong-value checks
  of run 44958240141 (`lab/gate.sh`), run 44623652835 (`lab/refuse.sh`) and the crash-2 Java labs (`lab/c2.sh`: runs
  44981720678, 45085965895, 45154535396, 45404346417) checked nothing: they compared `^value` lines, which main's
  Bench does not print. Compare its `checksum` line instead.
  The status 134 abort is most likely the same decode/emit race (confidence medium-high): its fault at address 0x10 is
  the race's RCX-spill-slot fingerprint, and the fix fails the race test 0 of 12,000 times (run 45416571599)
  **[measured]**. Java's 134 itself was not reproduced; a 134 of that shape on the fix would falsify this.
- **Performance, ranked:** with traces off, where startup goes and the levers measured since are in [Where time goes with traces off](#where-time-goes-with-traces-off-2026-11-30). Earlier: DynamoRIO's gencode `mprotect` toggling: `-protect_mask 0` cuts javac's `mprotect`s 60%
  but its wall only 1-2% (lab `lab-perf-protect-off`, run 43398713863; opt-in in lhns/v3compat#46). Rechecked on main
  `45be5ab` (lab `lab-perf-protect-remeasure`, run 45598252922, three Xeon 6975P-C jobs, default against
  `-protect_mask 0` interleaved, 20 reps, javac 6; all runs ok, outputs identical) **[measured]**: javac 65.85 to 65.42 s,
  69.37 to 68.64 s, 67.40 to 67.08 s (0.5-1.1%; `mprotect` 158-162k to 61k); Node 3.58-3.67 s and duckdb compute
  1.05-1.08 s unchanged, `java -version` 1.43-1.58 s either way. That is the ceiling for any fork change that keeps the
  protection, so neither a default change nor a fork change is worth losing it: closed, the opt-in stays; FMA through hardware arithmetic with an exactness guard, if
  a workload needs it. After #40 the helper calls left, counted per form in the helpers on main `45be5ab` (lab
  `lab-perf-helper-count`, run 45598694690, EPYC 7763 and 9V74, same forms and counts on both, every output equal
  native) **[measured]**: duckdb varied 1.50M frame calls (`vpsllvq` ymm 750k, `vpunpcklqdq` ymm from memory 747k, FMA
  450, `vpackssdw` 4) and 25 mcontext (`blsr`, `blsmsk`); javac 39k (`vphaddd` ymm 38.6k, FMA 245); Node 2, `java
  -version` 22, duckdb compute 5; Java's Bench 65.5M, all `vfmadd231sd` (`Math.fma`). Outside FMA that is at most about
  0.13 s of duckdb varied's 165 s on Ivy Bridge at 85 ns a call, below what a whole-process A/B resolves, so nothing
  more is inlined for these workloads: closed until a workload shows a dense form. Java's `Math.fma` is the one dense user. Runner numbers
  understate helper cost 2-4x against Ivy Bridge; an Ivy
  Bridge A/B can run on the cluster's `kube-worker-04` and is not required before a speed PR merges.

## Later

On the roadmap, not being worked on.

- **Cache reset, fixed so it can be turned on** (owner, 2026-11-18). It stays off for now
  ([ADR 0010](adr/0010-no-cache-reset.md)). Known: flags lost in the relocation window (upstream
  [i#400](https://github.com/DynamoRIO/dynamorio/issues/400)), crashes under the client with forced resets (likely upstream
  [i#4219](https://github.com/DynamoRIO/dynamorio/issues/4219), not tested), hangs under reset with code churn. Anything new
  that relocates a thread needs `test/regstress.c`.

## Won't fix

Owner's decision, 2026-11-18: these do not affect v3compat's configuration. The evidence stays here.

- **DynamoRIO static re-attach loses AVX-512 state;** v3compat does not use static attach. `api.static_prepop` fails in
  its second attach on AVX-512 CPUs only (glibc's EVEX `strchrnul` returns a wrong position); 0 of 10 with glibc's AVX-512
  routines disabled. Base fails too (debug 20 of 20, release 0-5 of 20); the torn-exit fix's layout makes release fail
  every time.
- **DynamoRIO's debug suite on EPYC 9V45:** debug builds print `<Unknown processor cache size>` and fail 460 of 520 tests
  on base and fix alike. Use release there ("Known flakes").

## License

Apache-2.0, chosen for its patent grant. DynamoRIO core, `drmgr`, `drreg`, `drx` are BSD; `drutil`, `drwrap`, `drsyscall`
are LGPL 2.1 and ship as separate shared libraries, never statically linked; AVXEmu is CC0 **[source]**. Binaries must carry
DynamoRIO's notices.
