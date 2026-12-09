# Roadmap

Everything between the GENERATED markers is rebuilt from `roadmap/nodes.yaml`; edit that file, not the regions. Text outside the markers is kept.

## Legend

<!-- BEGIN GENERATED: legend -->
```mermaid
flowchart TB
    %% legend
    subgraph lg_g0["Done: colour is the rating"]
        direction LR
        lg_s0["✔ very successful"]
        lg_s1["✔ successful, or fixed"]
        lg_s2["✔ mixed"]
        lg_s3["✔ bad (regression)"]
        lg_s4["✔ done, not rated"]
    end
    subgraph lg_g1["Closed"]
        direction LR
        lg_s5["✖ dead end"]
        lg_s6["↷ superseded"]
    end
    subgraph lg_g2["Open: colour is the state"]
        direction LR
        lg_s7["▶ in progress"]
        lg_s8["⏳ built, waiting"]
        lg_s9["○ next"]
        lg_s10["⛔ blocked"]
        lg_s11["⏸ parked"]
        lg_s12>"⚠ open, never rated"]
    end
    subgraph lg_shape["Shape: kind"]
        direction LR
        lg_k0["○ feature"]
        lg_k1["○ fix"]
        lg_k2[/"○ experiment"/]
        lg_k3("○ design")
        lg_k4["○ gate"]
        lg_k5["○ tooling"]
        lg_k6>"⚠ defect"]
        lg_k7{{"○ decision (open, not<br/>drawn)"}}
        lg_k8{{"✔ decision (decided)"}}
    end
    subgraph lg_edge["Arrow (in the trees every arrow points down, forward in time)"]
        direction LR
        lg_e0a["prerequisite"]
        lg_e0b["depends on it"]
        lg_e1a["old design"]
        lg_e1b["replaced by"]
        lg_e2a["rated node"]
        lg_e2b["qualified by a later finding"]
    end
    lg_g0 ~~~ lg_g1 ~~~ lg_g2 ~~~ lg_shape ~~~ lg_edge
    lg_e0a --> lg_e0b
    lg_e1a -.-> lg_e1b
    lg_e2a -.-> lg_e2b
    linkStyle 6 stroke:#e69500,stroke-width:3px,stroke-dasharray:2 3
    classDef vsucc fill:#2e9e4f,stroke:#1b6b34,color:#fff
    classDef succ fill:#bfe8c8,stroke:#2e9e4f,color:#111
    classDef mixed fill:#ffd37a,stroke:#c98a00,color:#111
    classDef bad fill:#f28b82,stroke:#b3261e,color:#111
    classDef dead fill:#e6e6e6,stroke:#777,stroke-dasharray:5 5,color:#555
    classDef inprog fill:#a8cdf5,stroke:#1f6fc5,color:#111
    classDef next fill:#fff,stroke:#333,color:#111
    classDef blocked fill:#fff,stroke:#b3261e,stroke-dasharray:2 2,color:#111
    classDef parked fill:#f3f3f3,stroke:#999,color:#555
    classDef unrated fill:#fff,stroke:#333,stroke-dasharray:1 3,color:#111
    classDef gate fill:#d9c2f0,stroke:#7b3fb5,color:#111
    classDef decided fill:#ece0f7,stroke:#7b3fb5,stroke-dasharray:2 2,color:#111
    classDef finding fill:#ffe0b2,stroke:#d84315,stroke-width:2px,color:#111
    classDef waiting fill:#e3f2fd,stroke:#1f6fc5,stroke-dasharray:5 5,color:#111
    class lg_s0 vsucc
    class lg_s1 succ
    class lg_s2 mixed
    class lg_s3 bad
    class lg_s4 unrated
    class lg_s5,lg_s6 dead
    class lg_s7 inprog
    class lg_s8 waiting
    class lg_s9,lg_k0,lg_k1,lg_k2,lg_k3,lg_k4,lg_k5,lg_e0a,lg_e0b,lg_e1a,lg_e1b,lg_e2a,lg_e2b next
    class lg_s10 blocked
    class lg_s11 parked
    class lg_s12,lg_k6 finding
    class lg_k7 gate
    class lg_k8 decided
```

Owner calls are the purple shape. A decided owner call is drawn in the overview only, never in the track trees; an open one is listed under *Waiting on the owner*. The prefix on an overview box is its track. A prerequisite implied by a longer chain is not drawn; the node tables keep every edge.
<!-- END GENERATED: legend -->

## Ratings

<!-- BEGIN GENERATED: ratings -->
0 of 111 rated nodes are confirmed by the owner.

Not yet confirmed: `emu-preload`, `emu-gathers`, `emu-intel-nan`, `emu-mxcsr`, `client-forms`, `client-allowlist`, `client-seg-operands`, `client-block-end`, `client-seq-rwx`, `client-store-xl8`, `client-safe-translate-flushed`, `fork-signal-hang`, `fork-thread-private`, `fork-cache-reset`, `fork-ignore-syscalls`, `fork-vfork-signal`, `fork-signal-unlink`, `fork-map32bit`, `fork-torn-exit`, `fork-vfork-exit`, `fork-thread-create-fail`, `fork-kill-signal`, `fork-rebase`, `fork-vfork-exit-race`, `fork-trace-teardown`, `fork-ibl-race`, `fork-trace-emit`, `fork-sig-thread-start`, `fork-sigxcpu`, `fork-selfmod-xl8`, `fork-exit-sigmask`, `fork-safe-spot`, `fork-flushed-sandboxed`, `fork-vfork-kill`, `fork-close-range`, `fork-refuse-untranslatable`, `fork-selfwrite-flush`, `fork-heap-race`, `fork-selfmod-race`, `fork-kill-exit-status`, `launch-static`, `launch-refused-exec`, `cache-phase2`, `cache-debug-fix`, `perf-startup-options`, `perf-memo-classify`, `perf-persist`, `perf-speed-inline`, `perf-inline-scalar`, `perf-inline-vec`, `perf-inline-xmm`, `perf-lean-call`, `perf-gencode-prot`, `perf-procmap`, `perf-protect-mask`, `perf-fma-scalar`, `perf-fma-packed`, `runtime-sde`, `runtime-v3compat-run`, `prod-release`, `lab-phase0`, `lab-ivy-ab`, `lab-ivy-gate`, `lab-ivy-traces`, `lab-ivy-traces-signal`, `lab-thread-exit-test`, `client-kernel-module`, `perf-fast-decode`, `client-phase1-gate`, `fork-vfork-state`, `perf-module-ranges`, `perf-allow-memo`, `perf-fma-inline`, `fork-vfork-kill-gate`, `fork-vfork-kill-intent`, `fork-sigchld-eintr`, `fork-vfork-child-blocked`, `fork-vfork-false-89`, `fork-eintr-stale-restart`, `fork-vfork-bare-status0`, `fork-vfork-core-thread`, `fork-group-end-park`, `fork-jvm-crash-jspawn`, `fork-fmajit-bare`, `fork-jvm-trap-spawn`, `fork-exit-refuse-flush`, `fork-exit-gone-thread`, `fork-sigchld-flags`, `fork-exit-suspend-lost`, `fork-flush-last-fragment`, `fork-mprotect-holes`, `fork-app-signal-48`, `fork-sent-signal-core-thread`, `fork-nested-signal-drop`, `fork-signal-lost-wakeup`, `fork-squash-lock-order`, `fork-vfork-ledger-atomic`, `fork-reroute-once`, `fork-init-ignores`, `fork-thread-start-mask`, `fork-app-48-no-dcontext`, `fork-exit-requeue`, `fork-sigtimedwait-order`, `fork-pending-tail`, `fork-process-held`, `fork-restart-window`, `fork-eintr-app-restart`, `fork-reroute-restart`, `fork-thread-directed-tag`, `fork-held-48-cap`, `fork-kernel-hold`.
<!-- END GENERATED: ratings -->

## Overview

<!-- BEGIN GENERATED: overview -->
```mermaid
flowchart TB
    subgraph bd_0["Nov 2026"]
        client_design("client · ✔ Translator<br/>on DynamoRIO, not<br/>patching")
        lab_phase0[/"lab · ✔ Phase 0: is<br/>DynamoRIO enough"/]
        client_allowlist["client · ✔ Refuse<br/>instructions not on a<br/>list"]
        client_phase1_gate["client · ✔ Phase 1:<br/>correct, not yet fast"]
        prod_order_of_work{{"prod · ✔ Order: JVM<br/>crashes first"}}
        cache_placement{{"cache · ✔ Where the<br/>cache lives"}}
        lab_ivy_ab[/"lab · ✔ First Ivy<br/>Bridge A/B run"/]
        prod_limits{{"prod · ✔ Accept three<br/>production limits"}}
        prod_stability_gate{{"prod · ✔ No release<br/>until crashes fixed"}}
        lab_targets{{"lab · ✔ Approve Phase<br/>2 and 3 targets"}}
        fork_heap_race["fork · ✔ Heap free-<br/>list race in DynamoRIO"]
        fork_selfmod_race["fork · ✔ JIT patch<br/>raced block building"]
        prod_release["prod · ✔ Release 0.1.0"]
        lab_ivy_gate[/"lab · ✔ Ivy Bridge<br/>gate run"/]
        lab_ivy_traces[/"lab · ✔ Traces A/B on<br/>Ivy Bridge"/]
    end
    subgraph bd_1["Now (in progress)"]
        perf_phase2_gate["perf · ⏳ Phase 2: fast<br/>on Ivy Bridge"]
        prod_canary["prod · ⏳ Cluster<br/>canary (k0s-flux<br/>#35;1835)"]
    end
    subgraph bd_2["Later (blocked or parked)"]
        cache_phase3_gate["cache · ⛔ Phase 3:<br/>fast warm start"]
        prod_passthrough["prod · ⛔ Native<br/>passthrough on AVX2<br/>nodes"]
        prod_two_weeks["prod · ⛔ Phase 4: two<br/>weeks like native"]
    end
    client_design ~~~ lab_phase0
    client_design ~~~ client_allowlist
    lab_phase0 ~~~ client_phase1_gate
    client_allowlist ~~~ prod_order_of_work
    client_allowlist ~~~ cache_placement
    client_phase1_gate ~~~ lab_ivy_ab
    prod_order_of_work ~~~ prod_limits
    cache_placement ~~~ prod_stability_gate
    lab_ivy_ab ~~~ lab_targets
    prod_limits ~~~ fork_heap_race
    prod_stability_gate ~~~ fork_heap_race
    lab_targets ~~~ fork_selfmod_race
    fork_heap_race ~~~ fork_selfmod_race
    fork_selfmod_race ~~~ prod_release
    fork_selfmod_race ~~~ lab_ivy_gate
    fork_selfmod_race ~~~ lab_ivy_traces
    prod_release ~~~ perf_phase2_gate
    lab_ivy_gate ~~~ prod_canary
    lab_ivy_traces ~~~ prod_canary
    perf_phase2_gate ~~~ cache_phase3_gate
    prod_canary ~~~ prod_passthrough
    cache_phase3_gate ~~~ prod_two_weeks
    prod_passthrough ~~~ prod_two_weeks
    client_design --> lab_phase0
    client_allowlist --> client_phase1_gate
    lab_phase0 --> prod_order_of_work
    lab_ivy_ab --> lab_targets
    prod_stability_gate --> fork_heap_race
    fork_heap_race --> fork_selfmod_race
    fork_selfmod_race --> prod_release
    prod_limits --> prod_release
    lab_targets --> lab_ivy_gate
    fork_selfmod_race --> lab_ivy_gate
    lab_ivy_traces --> perf_phase2_gate
    prod_canary --> prod_passthrough
    prod_passthrough --> prod_two_weeks
    classDef vsucc fill:#2e9e4f,stroke:#1b6b34,color:#fff
    classDef succ fill:#bfe8c8,stroke:#2e9e4f,color:#111
    classDef mixed fill:#ffd37a,stroke:#c98a00,color:#111
    classDef bad fill:#f28b82,stroke:#b3261e,color:#111
    classDef dead fill:#e6e6e6,stroke:#777,stroke-dasharray:5 5,color:#555
    classDef inprog fill:#a8cdf5,stroke:#1f6fc5,color:#111
    classDef next fill:#fff,stroke:#333,color:#111
    classDef blocked fill:#fff,stroke:#b3261e,stroke-dasharray:2 2,color:#111
    classDef parked fill:#f3f3f3,stroke:#999,color:#555
    classDef unrated fill:#fff,stroke:#333,stroke-dasharray:1 3,color:#111
    classDef gate fill:#d9c2f0,stroke:#7b3fb5,color:#111
    classDef decided fill:#ece0f7,stroke:#7b3fb5,stroke-dasharray:2 2,color:#111
    classDef finding fill:#ffe0b2,stroke:#d84315,stroke-width:2px,color:#111
    classDef waiting fill:#e3f2fd,stroke:#1f6fc5,stroke-dasharray:5 5,color:#111
    class client_design unrated
    class client_allowlist,prod_release,client_phase1_gate succ
    class fork_heap_race,fork_selfmod_race vsucc
    class cache_placement,prod_order_of_work,prod_limits,prod_stability_gate,lab_targets decided
    class prod_canary,perf_phase2_gate waiting
    class prod_two_weeks,cache_phase3_gate,prod_passthrough blocked
    class lab_phase0,lab_ivy_ab,lab_ivy_gate,lab_ivy_traces mixed
```
<!-- END GENERATED: overview -->

## In plain words

<!-- BEGIN GENERATED: plain-words -->
| title | status | in plain words |
|---|---|---|
| Rewrite AVXEmu in Rust | ⏸ parked | A Rust rewrite of AVXEmu was set aside: the worst bugs were wrong instruction semantics, which a test suite catches and Rust does not. |
| Record references on Intel AVX2 | ○ next | Not done yet: record avxemu's semantic reference on an Intel AVX2 GitHub runner; runners are assigned at random (Xeon 8370C and 8573C among them), so the job retries until it lands on Intel. |
| Translator on DynamoRIO, not patching | ✔ done · unrated | Run x86-64-v3 programs on AVX-only CPUs with a same-ISA binary translator on DynamoRIO: QEMU was 16-30x slower than native, Intel SDE 100-300x, and in-memory patching missed libraries. |
| Refuse instructions not on a list | ✔ done · successful | Every instruction shape the translator lets through is on an audited list built from runs on real CPUs; anything else stops the program with status 86 instead of guessing. |
| Phase 1: correct, not yet fast | ✔ done · successful | Phase 1's go/no-go: lzcnt right in a dlopen'ed library, static children followed, duckdb's output correct, compute under 3 s without startup. |
| Heap free-list race in DynamoRIO | ✔ done · very-successful | A flushing thread freed another thread's instruction list while that thread decoded into it, corrupting the heap; the rare crash that blocked production. |
| JIT patch raced block building | ✔ done · very-successful | A JIT patching a method while DynamoRIO copied it gave a block made of two different versions of the code (the status 255 crash); blocks are now built from one read. |
| Exit synch loop limit | ⚠ open | If a thread stays in its init for seconds, the exit synch gives up after its loop limit and that thread's init fault could still dump the core; the status stays right. Being fixed. |
| One unreproduced regstress SIGSEGV | ⏸ parked | One signal-stress run crashed in CI on the rebased fork and was not seen again in 2,000 reruns. |
| Signal behaviour differing from native | ⚠ open | A lab with realistic signals found differences from native. Fixed in the fork: the vfork window (#33), in-process kills (#34), early wakes from SIGCHLD (#35), signals the program ignores and a vfork child's first signals (#38). Open: a signalfd does not see a signal the kernel keeps pending, a false status 89 when threads vfork concurrently, and the Java cases (a safepoint hang, a crash). |
| Review the fork's exit lock change | ○ next | The plan names the fork's lock change around exit as the change most worth review: it affects every thread running during exit. |
| Make the cache reset safe | ⏸ parked | On the roadmap but not worked on: fixing DynamoRIO's cache reset so it can be turned on again (flags lost in relocation, crashes under forced resets). |
| Rare bare-DynamoRIO crashes, traces on | ⚠ open | After the trace fix, DynamoRIO alone with traces on still failed about once in 5,000 runs of the FMA churn stress. The debug self-modifying-code asserts (#55, #56) and the SIGSEGV from a failed mprotect over a merged area (#57) are fixed; a crash on a freed trace-list entry and a SIGSEGV after the exit message may remain, being hunted. |
| Ignored signals end non-restarting syscalls | ⚠ open | An ignored signal still ends epoll_wait, poll, select and nanosleep with EINTR where natively the kernel drops it. A fork option, off by default and turned on by the launcher, will leave app-ignored signals to the kernel. |
| Java spawns far slower under DynamoRIO | ⚠ open | Java starting programs from four threads manages about 45 spawns a run under DynamoRIO against about 11,000 natively, even without a signal: the first spawn of each thread stalls about 2.2 s. To profile after the correctness work. |
| Receive-time drop of a held 48 | ⚠ open | An unpaced storm of the app's own 48 still loses one instance in most runs (99 and 117 of 120 on the fix): the receive-time drop. Not fixed yet. |
| Two untested exec cases | ○ next | Not measured yet: exec with argv[0] set to /proc/self/exe, and /proc/self/exe relative to a directory fd. |
| Where the cache lives | ✔ done · n/a | The owner agreed: one root-owned cache directory per node and image digest, written by a training Job, mounted read-only. |
| Phase 3: fast warm start | ⛔ blocked | Phase 3's go/no-go: warm duckdb start under 2 s on Ivy Bridge and 40% below cold, under 180 MB, bad entries rejected; met so far only with traces off. |
| Cache training Job on the node | ⏳ waiting | A Job on the Ivy Bridge node trains the cache into its own directory, and a root step renames it into the per-image tree; built in k0s-flux #1835, not merged. |
| Cache as a supported launcher option | ⛔ blocked | V3COMPAT_CACHE is for tests and labs only; Phase 3 makes it the user option the runtime's read-only mount relies on. |
| Hash manifest for the cache | ⛔ blocked | ADR 0006 starts cache integrity with a hash manifest, fs-verity where the filesystem has it; the runtime checks only ownership so far. |
| Separate canary for the cache | ○ next | Not started: a second cluster canary that runs with the translation cache; it does not count toward Phase 4's two weeks. |
| Traces-off cost claim contradicted | ⚠ open | On Ivy Bridge, turning traces off used 27-33% less CPU on javac and java, against about 3% more on runners; README marks its claim contradicted. |
| Phase 2: fast on Ivy Bridge | ⏳ waiting | Phase 2's go/no-go on Ivy Bridge: per-op and signal gates are met; compute's fastest quarter is 2.0-2.2 s and its minimum 1.3-1.9 s against a 2 s gate. |
| JIT code-consistency policy | ○ next | javac rebuilds each JIT block about 96 times after writes to code pages; DynamoRIO's sandboxing options cut the rebuilds but cost more than they save, so a cheaper policy is a fork design question for the owner. |
| Order: JVM crashes first | ✔ done · n/a | The owner put JVM workloads in scope and ordered the work: the javac and Java crashes, then the ranked performance list, then the OCI wrapper. |
| Accept three production limits | ✔ done · n/a | The owner accepted three limits for production: a killed vfork child holding a lock ends the process (status 89), one random self-modifying sequence refuses, and one debug-only assert. |
| No release until crashes fixed | ✔ done · n/a | The owner made the heap crash and the -sandbox_writable crash blockers: no release until both were fixed. |
| Release 0.1.0 | ✔ done · successful | The first release: a self-contained tarball whose output matched native byte for byte on Ivy Bridge, still about 20x slower than native at startup. |
| Cluster canary (k0s-flux #1835) | ⏳ waiting | A long-lived translated duckdb on kube-worker-04 and a daily byte-for-byte comparison with native; built in k0s-flux #1835 (installer pinned), held unmerged until it drops the cache, as the owner decided on 2026-11-27. |
| Phase 4: two weeks like native | ⛔ blocked | Phase 4's go/no-go: two weeks of the canary with no divergence from native. |
| Native passthrough on AVX2 nodes | ⛔ blocked | Nodes with AVX2 run wrapped containers natively, keyed on a pinned node label; the installer for it is in #1835 but no node carries the label yet. |
| Phase 0: is DynamoRIO enough | ✔ done · mixed | DynamoRIO alone was measured on duckdb, zstd, Node and Java: fast enough on long runs, slow to start, so the startup criterion was relaxed with the owner's approval. |
| First Ivy Bridge A/B run | ✔ done · mixed | The first measurements on the real Ivy Bridge node, in a pod on kube-worker-04; the node is shared and busy, so the numbers are upper bounds. |
| Approve Phase 2 and 3 targets | ✔ done · n/a | The owner approved the gates: inline forms under 6 ns, helpers under 100 ns, compute under 2 s, 0 bad in 1,000 signal runs, warm startup under 2 s and 40% below cold. |
| Ivy Bridge gate run | ✔ done · mixed | On Ivy Bridge the signal gate was met (0 bad of 1,000) and the startup gate only with traces off; the compute gate could not run on the busy node. |
| Traces A/B on Ivy Bridge | ✔ done · mixed | Default, traces off and a higher trace threshold were interleaved on Ivy Bridge: traces off used the least CPU on javac and java; the compute query was within noise. |
| Check javac output on Ivy Bridge | ○ next | The Ivy Bridge lab compares duckdb and Java outputs across option sets but prints no digest for javac's output, so a wrong compile would go unseen. |
| Packed FMA kernel on Ivy Bridge | ○ next | The packed-FMA speedup was measured on six runner CPUs but not on Ivy Bridge, where helpers cost 4-5x more. |
| Traces on or off, steady compute | ○ next | Not measured yet: a long steady-compute workload with traces on and off, interleaved in one job on kube-worker-04, to check the traces-off default where traces should help most. |
<!-- END GENERATED: plain-words -->

## Ready now

<!-- BEGIN GENERATED: ready-now -->
**owner**

- `cache-canary-run`: Separate canary for the cache

**ivy**

- `lab-fma-ivy`: Packed FMA kernel on Ivy Bridge
- `lab-traces-steady`: Traces on or off, steady compute

**gh-runners**

- `launch-exe-cases`: Two untested exec cases
- `emu-intel-record`: Record references on Intel AVX2

**agent**

- `lab-javac-digest`: Check javac output on Ivy Bridge
- `fork-exit-lock-review`: Review the fork's exit lock change
- `fork-ignored-signal-eintr`: Ignored signals end non-restarting syscalls
- `fork-java-spawn-rate`: Java spawns far slower under DynamoRIO
- `fork-receive-defer`: Receive-time drop of a held 48
<!-- END GENERATED: ready-now -->

## Running

<!-- BEGIN GENERATED: running -->
_None._
<!-- END GENERATED: running -->

## Built, waiting

<!-- BEGIN GENERATED: built-waiting -->
**#1835 changed to drop the cache**

- `prod-canary`: Cluster canary (k0s-flux #1835)

**the compute gate's reading**

- `perf-phase2-gate`: Phase 2: fast on Ivy Bridge

**the cache's own canary; the main canary no longer uses it**

- `cache-training-job`: Cache training Job on the node
<!-- END GENERATED: built-waiting -->

## Waiting on the owner

<!-- BEGIN GENERATED: waiting-on-owner -->
- `perf-jit-consistency`: JIT code-consistency policy
<!-- END GENERATED: waiting-on-owner -->

## Queue

<!-- BEGIN GENERATED: queue -->
1. `lab-fma-ivy`: Packed FMA kernel on Ivy Bridge. after the running signal job: one Job at a time on the node
2. `cache-phase3-gate`: Phase 3: fast warm start
<!-- END GENERATED: queue -->

## Timeline

<!-- BEGIN GENERATED: timeline -->
[The timeline](roadmap/timeline.md) shows every dated node as a bar from its start to its end.

Generated on 2026-12-09.
<!-- END GENERATED: timeline -->

## Done, by month

<!-- BEGIN GENERATED: done-by-month -->
<details><summary><b>Dec 2026</b>: 47 done, 2 abandoned</summary>

- `fork-bare-dr-hang`: Bare DynamoRIO hangs in control runs (✔ fixed). DynamoRIO without our client, and with an empty client, hung at exit in about 1 of 8 runs while threads started; the exit flag is now set under the lock new threads take.
- `fork-exit-default-action`: Default action after the exit; first ender decides (✔ done · unrated). A fatal signal's default action is installed only once the other threads are gone, and the first thread to end the process decides how it ends, so no thread crashes in DynamoRIO's init and a later fault no longer changes the exit status.
- `fork-exit-shift`: Exit offsets in one walk (✔ done · unrated). The fork's torn-exit fix measured each block's exit offsets once per candidate shift; finding them once makes block building 3-13% faster. In the pin since the exit and vfork fixes.
- `fork-exit-sigsegv`: SIGSEGV at exit while threads start (✔ fixed). When a process was dying from a program fault, a thread starting at that moment crashed in DynamoRIO's init, because the fatal signal's default action was installed before the exit; fixed in the fork.
  - Normal exits are clean: the crash needs a process already dying from a fault (2026-11-26)
- `fork-flush-synch-batch`: Flushes wait for threads together (✔ done · unrated). Eight threads regenerating FMA code under signals took minutes instead of seconds because DynamoRIO's flushes waited for threads one at a time; they now wait for all at once.
- `fork-group-end-park`: Park late threads with signals blocked (✖ dead end). A defensive change to how new threads of an ending process wait was tried against the vfork cells and changed nothing measurable, so it was dropped.
- `fork-sigchld-eintr`: Ignored signals cut sleeps short (✔ done · very-successful). Under DynamoRIO a signal the program ignores, such as a child's SIGCHLD, made a sleep or wait return early with EINTR, which never happens natively. A fixed list of such calls now restarts with the time left; the rest still return EINTR as before, which is bounded.
- `fork-vfork-89-limit`: Accept status 89 for outside kills (✔ done · n/a). The owner accepted exit status 89 as a documented limit when another process SIGKILLs a vfork child while it holds a DynamoRIO lock; robust locks and running the child natively were rejected. A single SIGTERM or SIGINT from outside and a SIGKILL to the whole group end as natively.
- `fork-vfork-child-blocked`: Vfork children that ignore signals (✔ done · very-successful). A vfork child died of a signal it ignores or handles before its exec, and a storm of a signal the program ignores could starve the thread it went to. Vfork children now start with signals blocked and the kernel ignores what the program ignores: 780 of 800 children dead to 0, and no starved thread.
- `fork-vfork-kill-gate`: Delay kills of vfork children (✔ done · successful). When the program SIGKILLs its own vfork child, the kill now waits until the child holds no DynamoRIO lock: wrong statuses fell from 42 of 84 runs to 1 of 84. The one left was a false 89, fixed by #42 (`fork-vfork-kill-intent`).
- `fork-vfork-state`: Vfork child state built before clone (↷ superseded). Building the vfork child's state before the clone cannot close status 89: children killed from outside also die after their init holding DynamoRIO locks (heap, bb_building_lock and others). The owner accepted 89 for outside kills instead.
- `fork-vfork-window`: Exits while a vfork child runs (✔ fixed). While a vfork child shared the memory, two threads ending the thread group could wait on each other, or leave the child stuck on a DynamoRIO lock; the group is now ended only once its other threads are gone. A sleep returning early around a child's SIGCHLD is a separate bug.
- `perf-fma-inline`: Inline scalar FMA (✔ done · very-successful). Scalar FMA (Java's Math.fma) is computed inline with native arithmetic where an exactness check proves the result, and falls back to the helper otherwise; Java's Bench loses a quarter of its time.
- `perf-traces-churn-amd`: Traces off slower under code churn (✔ done · unrated). A stress test that maps and unmaps code under signals took longer with traces off on AMD runners because it churned code about four times faster, not because anything got slower; traces stay off and the stress runs now report work per second.
- `fork-eintr-stale-restart`: Restarted wait runs again (✔ done · very-successful). With #35, a wait cut short by a child's SIGCHLD was restarted twice: once at once, and again later from the pending signal, with the registers of then. Threads starting programs in a loop then saw posix_spawn fail for a child that ran fine. The second restart is gone.
- `fork-kill-exit-status`: Status 0 after a fault (✔ done · very-successful). A thread dying of a fault while threads started ended the process with status 0 in 1 to 4 of 100 runs: the signal sent to the whole process could lose to the exit after it. It now goes to the dying thread, and a lost race would exit 128+signal, never 0.
- `fork-vfork-bare-status0`: Status 0 in bare vfork cells (✔ done · very-successful). With a vfork child alive, a thread faulting on DynamoRIO alone or with the empty client ended the process with status 0 in 2 to 6 of 30 runs, never under our client. It was the race fixed in #39: none on the new pin.
- `fork-vfork-false-89`: Concurrent vforks break (✔ done · very-successful). Threads starting programs at the same moment, as Java does, could end the process with status 89 for a child that held nothing, or make a child fail or hang: a child whose exec was still running had its DynamoRIO memory freed by another thread's vfork. That memory is now kept until the child's parent is back.
  - First seen as status 89 under a SIGTERM storm from outside; no signal is needed (2026-12-01)
  - A first fix marked an older watch slot stale: no 89s, but the freed memory still read (2026-12-02)
- `fork-vfork-kill-intent`: False 89 on a kill mid-acquire (✔ done · very-successful). The last status 89 from a program killing its own vfork child was false: a child killed while about to take a DynamoRIO lock was counted as holding it. Such a child is no longer counted, and 3,600 runs ended without a wrong status.
- `fork-app-signal-48`: App's own signal 48 after #54 (✔ done · very-successful). Real-time signal 48 became DynamoRIO's suspend signal (#54), and an app using it itself then crashed: an ignored 48 in a native thread jumped to handler 0x1, and a stream of 48s overflowed the signal stack. Ignored ones are now dropped and 48 is blocked in its own handler.
- `fork-exit-gone-thread`: Exit waits for vanished thread (✔ done · very-successful). A thread faulting as the process exited could end itself while the exit waited for its answer, and the exit waited forever. The wait now gives up on a thread the kernel no longer has.
- `fork-exit-refuse-flush`: Refusal hangs during a flush (✔ done · very-successful). When the client refused an instruction while another thread's flush was under way, the refusing thread waited on a lock the flush held, and the process hung. It now leaves DynamoRIO's linking state before it ends the process.
- `fork-exit-suspend-lost`: Lost suspend signal at exit (✔ done · very-successful). DynamoRIO suspended threads with SIGILL, which does not queue, so a suspend sent while the target's own SIGILL was pending was lost and the exit waited forever. It now uses real-time signal 48, which queues (ADR 0013).
- `fork-flush-last-fragment`: Flush freed a trace's last fragment (✔ done · successful). A flush by another thread freed a trace builder's temporary block while the builder still pointed at it (a use-after-free on release, an assert on debug), and a debug assert wrongly rejected a deleted writer block. Both fixed.
- `fork-fmajit-bare`: fmajit failures on bare DynamoRIO (✔ done · very-successful). With traces on, a flush could free part of a trace another thread was still building when a mapping grew into the flushed range; that thread freed it again later and DynamoRIO crashed or hung in about 1 run in 10 under code churn. The flush now ends such traces first.
- `fork-jvm-crash-jspawn`: JVM crash while spawning (✔ done · successful). Java crashed while starting programs from several threads: a vfork child about to exec freed shared code one thread too early when it was cleaned up, so another thread ran freed code. The child now only drops what it was counted in.
- `fork-jvm-trap-spawn`: JVM crash when children get SIGTERM (✔ done · successful). Java that handles SIGTERM crashed when a storm of it reached the programs it was starting: a delayed signal sent the thread back into a read it had long left, with that time's registers. Such a delayed signal now forgets the read.
- `fork-mprotect-holes`: mprotect across holes in merged areas (✔ done · successful). JIT mappings of different threads merge into one area; if one was unmapped, DynamoRIO's mprotect over the area failed half way and left a page read-only that it believed writable, so the app got a SIGSEGV (about 1 run in 3,200 of the FMA churn stress). It now redoes the change page by page.
- `fork-nested-signal-drop`: Signals dropped while another is delivered (✔ done · very-successful). A signal arriving while DynamoRIO delivered another was dropped, and real-time signals ran newest first. They now wait in the kernel meanwhile and real-time signals are delivered in order.
- `fork-sigchld-flags`: SIGCHLD's no-wait flags (✔ done · successful). DynamoRIO installed SIGCHLD's handler without SA_NOCLDWAIT and SA_NOCLDSTOP, so zombies were reaped by waitpid instead of ECHILD and the handler ran for stops. The flags now reach the kernel.
- `fork-squash-lock-order`: Lock-order inversion in the trace squash (✔ done · successful). The trace fix looked up a trace's owner under a lock ranked below the ones the flusher already held, a possible deadlock with a vfork child about to exec. The owner now comes from the thread list the flusher already took.
- `fork-vfork-core-thread`: Wrong core thread in vfork cells (✔ done · very-successful). With a vfork child alive the exit status was native's but the core came from DynamoRIO's own syscall instead of the thread that faulted. The group's other threads are now ended and the signal re-raised in the app's context, so the core is the faulting app pc, as natively.
- `fork-vfork-ledger-atomic`: Vfork lock ledger acquire window (✔ done · successful). A vfork child killed between raising its lock flag and its lock count could be counted as holding no lock while it held one, hanging later waiters. Count and flag now change in one atomic step.
- `fork-app-48-no-dcontext`: App's 48 in a starting thread (✔ done · very-successful). An app that uses real-time signal 48 itself, DynamoRIO's suspend signal, crashed a thread that was starting or ending (exit 40 or 255) or deadlocked it on a lock; DynamoRIO now takes 48 as its own only when it is its suspend, and sends the app's back to the process.
- `fork-exit-requeue`: Exiting thread's signals back to process (✔ done · successful). A thread that ended threw away the process-wide signals it held, which natively stay pending on the process. They now go back to the process, except for a vfork child's, which dies with its own group (#70).
- `fork-init-ignores`: Init ignores default-action signals (✔ done · successful). The kernel drops a default-action signal sent to a pid namespace's init, but under DynamoRIO init died of a SIGTERM it survives natively. Init now ignores such signals unless the kernel forced them.
- `fork-kernel-hold`: Kernel holds app-blocked signals (✔ done · very-successful). DynamoRIO held the signals the app blocks in its own list, where sigwaitinfo, sigtimedwait, sigwait, sigpending and signalfd could not see them, so a daemon waiting for SIGTERM could not shut down. The kernel now holds them; the app's own signal 48 and execve remain.
- `fork-pending-tail`: Pending lists in constant time (✔ done · successful). A thread's pending signal lists were walked on every arrival and delivery, so a storm of one signal (about 30,000 queued) livelocked it. Appends are now constant time and restart walks are skipped when none is set; the unpaced storm hangs 9 of 120 runs on DynamoRIO alone instead of 44.
- `fork-process-held`: Process-wide list for held 48 (✔ done · successful). DynamoRIO keeps its own signals (48, the nudge, the alarms) unblocked in every thread, so a process-wide 48 the app blocks landed on any thread and stayed there, unseen by a sigtimedwait in another. Such instances now go to one list for the process, which sigtimedwait and sigpending read.
- `fork-reroute-once`: Reroute a signal to one thread (✔ done · very-successful). A blocked process-wide signal was sent on to every thread that had it unblocked, so the app got it several times, and the copies nested on the 24K signal stack of one thread until it crashed. It now goes to one thread.
- `fork-sent-signal-core-thread`: Core of a self-sent signal (✔ done · very-successful). A program's abort or raise ended with the right status but its core was dumped from DynamoRIO's syscall, not libc's raise. DynamoRIO now builds the app's frame, exits, and re-raises the signal from it, so the core shows libc.
- `fork-signal-lost-wakeup`: Lost wakeup before a blocking syscall (✔ done · very-successful). A signal arriving between DynamoRIO's last pending check and an app syscall waited for the syscall to return, for a blocking one possibly forever (i#6105; on base too). Such a syscall is now ended with EINTR as the kernel does, also when the signal lands on the check's jump (#63).
- `fork-sigtimedwait-order`: sigtimedwait takes as natively (✔ done · successful). The app's sigtimedwait now takes signals in the kernel's order, never takes DynamoRIO's own suspend, and ends with EINTR for a signal of its set that arrives in the window before the syscall.
- `fork-thread-start-mask`: New threads keep the inherited mask (✔ done · successful). A new thread's view of the app's signal mask was empty until its first sigprocmask, so it accepted signals the app blocks everywhere and a rerouted one was default-acted there. It now starts with the mask it inherited at the clone.
- `fork-eintr-app-restart`: App signal decides EINTR restart (✔ done · successful). After the held list (#71), a pipe read whose handler has SA_RESTART could return EINTR when DynamoRIO ended it for a staged signal while an app signal was pending. That signal now decides whether the read restarts, as natively.
- `fork-reroute-restart`: Reroute leaves syscall running (✔ done · successful). A signal the kernel handed to a thread that blocks it, and DynamoRIO passed on to one that does not, ended the first thread's read or accept with EINTR, and a thread starting under a transient signal count made it happen to an SA_RESTART read in about 1 run in 800. The reroute now leaves the syscall running, and the count changes only for signals whose state changes.
- `fork-restart-window`: Signal in the syscall restart window (✔ done · successful). A signal the app handles, arriving while DynamoRIO restarts a blocking syscall, ran the handler and returned into the syscall: sigsuspend and pause slept past the signal (about 0.5% of sig_eintr runs) and a nanosleep returned 0 after its full time. The signal now ends the syscall as natively; an SA_RESTART handler no longer makes sigsuspend, pause, sleeps, poll, select or epoll run again.
- `fork-held-48-cap`: Cap held 48s at signal limit (✔ done · successful). DynamoRIO holds the app's signal 48 itself, so a flood of them grew its lists without bound (4.2 GB in a minute). It now drops an instance past the app's RLIMIT_SIGPENDING, as the kernel would refuse it. The cap is about 3 KB a signal, so a big node's default limit can still exceed a small pod's memory limit.
- `fork-thread-directed-tag`: Thread-directed signal stays with its thread (✔ done · successful). A signal the app queued to one of its own threads with pthread_sigqueue was taken for the process's, so a thread that blocked it lost it to another thread. A tag in the siginfo now tells them apart: the reroute test of signal 48 failed on every run of the old pin on the runners and passes on the new one. A flood that leaves its handler with 48 blocked is not fully ended: the client now finishes it, DynamoRIO alone still hangs in half the runs.

</details>

<details><summary><b>Nov 2026</b>: 93 done, 10 abandoned</summary>

- `client-design`: Translator on DynamoRIO, not patching (✔ done · unrated). Run x86-64-v3 programs on AVX-only CPUs with a same-ISA binary translator on DynamoRIO: QEMU was 16-30x slower than native, Intel SDE 100-300x, and in-memory patching missed libraries.
  - Apache-2.0 licence; DynamoRIO's LGPL extensions shipped as separate libraries (2026-11-03)
  - Project named v3compat; the wrapper became v3compat-runtime (2026-11-03)
- `client-kernel-module`: Kernel module or patching instead (✖ dead end). Emulating in a kernel module, eBPF, seccomp, ahead-of-time rewriting or hypervisor traps was rejected; lzcnt and tzcnt do not even fault on AVX-only CPUs.
  - Kernel-module emulation rejected: it cannot see lzcnt or tzcnt, traps are slow, a bug takes down the node (2026-11-03)
- `client-allowlist`: Refuse instructions not on a list (✔ done · successful). Every instruction shape the translator lets through is on an audited list built from runs on real CPUs; anything else stops the program with status 86 instead of guessing.
- `client-forms`: Emulate every AVX2 and FMA form (✔ done · successful). Each AVX2, FMA, BMI, LZCNT and MOVBE form is either substituted by an AVX1 equivalent, expanded inline or sent to a helper, with the program's FP flags and faults kept.
- `client-scaffold`: Client, launcher and CI skeleton (✔ done · unrated). A DynamoRIO client that counts AVX2-era instructions, a launcher and CI, before anything was emulated.
  - Stop tracking __pycache__, PR #8 (2026-11-04)
- `fork-build`: Build DynamoRIO from our fork (✔ done · unrated). DynamoRIO is built from source from lhns/dynamorio at a pinned commit; fixes go to the fork only, never upstream.
  - Fork fixes for lost flags and the movbe operand size (2026-11-04)
- `fork-clone3`: Spawned child lost its signal handlers (✔ done · unrated). glibc's posix_spawn cleared DynamoRIO's own signal handlers in the child, which then died; the fork now clears only the program's.
- `fork-commit-call`: Commit to our DynamoRIO fork (✔ done · n/a). After Phase 0 the owner accepted the ADRs and committed to DynamoRIO built from our own fork, with nothing posted upstream.
- `fork-signal-hang`: Two signalled threads looped forever (✔ done · very-successful). Two threads signalled in one shared code fragment looped forever under stock DynamoRIO, in Go programs and C alike; fixed in the fork before v3compat started.
- `fork-thread-private`: Thread-private caches as a fallback (✖ dead end). Giving each thread its own code cache did not avoid the signal hang.
- `lab-phase0`: Phase 0: is DynamoRIO enough (✔ done · mixed). DynamoRIO alone was measured on duckdb, zstd, Node and Java: fast enough on long runs, slow to start, so the startup criterion was relaxed with the owner's approval.
  - Startup target set after the results: cold start under 5 s, Java out of scope then (2026-11-03)
  - Compute and startup targets measured separately, startup left to the cache (2026-11-04)
- `launch-exec-error-call`: Refused exec fails with an errno (✔ done · n/a). The owner chose that an exec the client refuses returns an error to the caller instead of ending the process.
- `launch-refused-exec`: Check and exec one descriptor (✔ done · very-successful). A refused exec returns EPERM or ENOEXEC, and the file is checked and executed through one descriptor, so swapping it in between cannot bypass the check.
- `launch-static`: Static launcher that follows exec (✔ done · successful). v3compat-run is a static binary that starts DynamoRIO directly and keeps translating across exec, so child programs never run untranslated.
- `client-phase1-gate`: Phase 1: correct, not yet fast (✔ done · successful). Phase 1's go/no-go: lzcnt right in a dlopen'ed library, static children followed, duckdb's output correct, compute under 3 s without startup.
- `client-seg-operands`: Segment-relative memory operands (✔ done · successful). Emulated instructions reading thread-local memory (fs:, gs:) used DynamoRIO's segment base and returned zeros; they now use the program's.
  - Share the client's starts helper, PR #16 (2026-11-05)
- `emu-gathers`: Emulate the AVX2 gathers (✔ done · successful). The 16 gather instructions are expanded inline, one real load per element, so a fault mid-gather leaves the same state as hardware.
- `emu-helpers`: AVXEmu core as helper library (✔ done · unrated). AVXEmu's tested instruction semantics became a libc-free static library that the client calls for the forms it does not expand inline.
  - Helper archive defined by avxemu's cmake/helpers.cmake, PR #66 (2026-11-18)
  - AVXEmu decoder fixes dropped: DynamoRIO decodes (2026-11-04)
  - Nothing else needs to move from v3compat to avxemu (2026-11-13)
- `emu-preload`: AVXEmu's in-memory patching (↷ superseded). The earlier approach patched AVX2 instructions in memory; it missed shared libraries, static binaries and JIT code, so only its emulation core was kept.
  - On Ivy Bridge the patching design refused duckdb and zstd at startup (2026-11-03)
- `fork-cache-reset`: Turn off DynamoRIO's cache reset (✔ done · mixed). About 1 duckdb run in 10 gave wrong results or crashed because a full cache reset moves threads incorrectly; the reset is off and one register bug is fixed.
- `fork-ignore-syscalls`: Free retired code during syscalls (✔ done · very-successful). With reset off, code retired while a thread waited in a system call was never freed; every system call now passes a point where it is.
- `fork-vfork-signal`: Vfork child dying hung its parent (✔ done · very-successful). A vfork child killed by a signal no longer leaves its parent waiting forever.
- `perf-inline-bmi`: Inline rorx, andn, mulx, movbe (✔ done · unrated). Four BMI and MOVBE forms run as short inline sequences instead of a call into the helper.
  - About 490 ns per helper call: helpers alone cannot reach the speed target (2026-11-04)
- `perf-memo-classify`: Memoise classification by bytes (✖ dead end). Caching the per-instruction decision by its bytes did not speed up startup.
- `perf-startup-options`: DynamoRIO options for startup (✔ done · mixed). Turning off DynamoRIO's traces made startup faster but long runs slightly slower on GitHub runners, so it stayed an option.
- `fork-signal-unlink`: Signal handler freed running code (✔ done · very-successful). A signal could free the code fragment its own thread was running, a rare crash that could also have run wrong code.
- `fork-map32bit`: Low-memory mmap failed under DynamoRIO (✔ done · very-successful). DynamoRIO's code reservation sometimes covered the whole range MAP_32BIT allocations must come from; it now falls back to a free range below 2 GB.
- `emu-intel-nan`: Intel and AMD agree on NaNs (✔ done · successful). The reference results were recorded on AMD; a run on Intel CPUs showed the emulation matches Intel too.
- `fork-kill-signal`: Hold kill-sent signals to block end (✔ done · very-successful). Some signals sent by another thread were delivered in the middle of an emulated instruction with wrong register state; they now wait for the block's end.
- `fork-thread-create-fail`: Failed thread creation stalled exit (✔ done · very-successful). A thread that failed to start, for example at a thread limit, made every later exit wait 51 s and leaked its stack.
- `fork-torn-exit`: Torn jump when relinking code (✔ done · very-successful). On AMD Zen 5, a jump patched by another thread could be read half old, half new; patched offsets now never straddle 16 bytes.
  - First fix by block padding refuted: 8 of 24,000 still crashed (2026-11-09)
- `fork-vfork-exit`: Exit hung on a vfork thread (✔ done · very-successful). A process ending while one thread waited in vfork hung every time; that thread is now left to the kernel.
- `fork-rebase`: Fork rebased onto upstream master (✔ done · successful). The fork's fixes moved from a 2025 base onto current upstream DynamoRIO (branch rebase-master-20261110).
  - Allowlist, duckdb and stress checks pass on the Ivy Bridge node at the new pin (2026-11-11)
- `fork-vfork-exit-race`: Races in the vfork exit fix (✔ done · very-successful). The vfork exit fix could still hang or abort under load; both races are fixed and tested with eight copies at once.
  - Bisect of the rare vfork_exit failure: a steady 0.24%, not a regression (2026-11-15)
- `fork-trace-teardown`: javac crash building traces (✔ done · very-successful). javac and Java crashed under any DynamoRIO client while traces were built; per-block lists are now freed with the trace.
  - The javac crash is neither the memory abort nor the protection switch-back (2026-11-12)
  - Owner: fix the JVM crashes in the fork, no launcher workaround (2026-11-12)
- `perf-baseline`: JIT workloads and speed baseline (✔ done · unrated). Node, Java and javac were measured against native and DynamoRIO alone: emulation-dense code pays per helper call, JIT startup pays DynamoRIO.
- `perf-fast-decode`: Cheaper decoding for the client (✖ dead end). DynamoRIO's cheaper decode mode cannot be used by a client that rewrites code, and skipping the client's checks would bypass the audited list.
- `perf-inline-scalar`: Inline BMI shifts and bit counts (✔ done · very-successful). Six scalar BMI forms went from about 80 ns as a helper call to about 1 ns inline; Java's bit-twiddling round went from 7 s to 0.1 s.
- `perf-inline-vec`: Inline the hot vector forms (✔ done · very-successful). The vector forms duckdb and zstd use most run inline in two 128-bit halves.
- `perf-speed-inline`: Inline the hottest helper forms (↷ superseded). One PR inlining the forms programs execute most was split into a scalar and a vector half.
- `prod-order-of-work`: Order: JVM crashes first (✔ done · n/a). The owner put JVM workloads in scope and ordered the work: the javac and Java crashes, then the ranked performance list, then the OCI wrapper.
- `emu-semantic-suite`: Semantic suite against real silicon (✔ done · unrated). Every emulated form is checked against results recorded on real AVX2 CPUs, and v3compat runs the same suite under the client (semantic-hw).
  - Drop the form tests avxemu's suite covers, PR #43 (2026-11-13)
- `fork-ibl-race`: Indirect-branch table deletion race (✔ done · very-successful). A thread could read a half-retired lookup entry and jump to a bogus address; it now keeps the tag it matched.
- `fork-trace-emit`: New trace freed under its builder (✔ done · very-successful). A freshly built trace could be freed by a concurrent flush before its thread entered it; it is now looked up again.
- `perf-fma-scalar`: Fast path for FMA helpers (✔ done · very-successful). Fused multiply-add is computed exactly in software; a fast integer path for the common case halved its cost.
- `perf-gencode-prot`: Fewer memory-map reads on toggles (✔ done · very-successful). DynamoRIO read /proc/self/maps every time it toggled its own code's protection; it now passes the known bits.
  - Plan: maps-read callers and helper-call counts, PR #42 (2026-11-13)
- `perf-inline-xmm`: Inline remaining hot vector forms (✔ done · very-successful). Broadcasts, permutes and vpmovmskb, which still reached a helper, now run inline.
- `perf-lean-call`: Lean call into helpers (✔ done · very-successful). Helper calls save only the registers the ABI lets a helper clobber instead of DynamoRIO's full context switch.
- `perf-persist`: DynamoRIO's own persistent cache (✖ dead end). DynamoRIO's -persist does not keep a client's blocks and made runs slower, so the translation cache was designed separately.
- `perf-procmap`: New-module check without maps reads (✔ done · very-successful). DynamoRIO's check on each new code area asks the kernel through an ioctl instead of reading /proc/self/maps.
- `fork-sig-thread-start`: Signal at a new thread's start (✔ done · very-successful). A signal reaching a thread right after its creation killed the process; new threads now start with signals blocked until DynamoRIO is ready.
  - Rerun of open items on the new pin: javac's 2% crash and the thread-start kill closed, PR #62 (2026-11-17)
  - javac failures under DynamoRIO alone tracked as a separate bug, later closed by the signal fixes (2026-11-12)
- `lab-tooling`: Lab workflow, bench and stress set (✔ done · unrated). Lab jobs run on lab-* branches with base and change interleaved in one job; a fixed stress set (duckdb, signal and register stress) runs on every fork pin.
  - Cleanup: shrink the plan, state facts in README, PR #15 (2026-11-05)
  - Slow signal stress traced to code placement on one CPU model, accepted as noise (2026-11-14)
- `client-block-end`: Emulated instruction ran twice (✔ done · very-successful). A block that ended on an emulated instruction ran that instruction twice, which gave Java's benchmark a wrong checksum.
- `client-seq-rwx`: Self-modifying store skipped an instruction (✔ done · very-successful). In JIT code, a store that changed its own block resumed after the next emulated instruction, skipping it; random self-modifying sequences now match native.
- `fork-sigxcpu`: Kernel-raised SIGXCPU crashed DynamoRIO (✔ done · very-successful). SIGXCPU raised by the kernel inside DynamoRIO's own code aborted the process; it is now always delayed to a safe point.
- `fork-selfmod-xl8`: Write fault in rebuilt JIT block (✔ done · very-successful). A write fault in sandboxed JIT code was translated against a wrongly rebuilt block and resumed at address 0; it is now translated correctly or stops the process.
- `perf-protect-mask`: Leave generated code unprotected (✔ done · mixed). Skipping DynamoRIO's protection toggles cut javac's mprotect calls 60% but its time only 1-2%; it stays an opt-in.
  - Measured gain 1-2%; the owner kept the opt-in PR open then (2026-11-13)
- `cache-phase2`: Build the cache for labs (✔ done · mixed). The cache works for tests and labs: entries are checksummed and position-independent, a bad entry is rejected, and duckdb starts about 40% faster warm.
  - -stable_reach chosen so cached jumps survive the random code-cache offset (2026-11-13)
- `cache-placement`: Where the cache lives (✔ done · n/a). The owner agreed: one root-owned cache directory per node and image digest, written by a training Job, mounted read-only.
  - ADR 0006 amendment: a directory per image digest, one .pcache per program, PR #84 (2026-11-25)
- `fork-exit-sigmask`: Signal during a thread's own exit (✔ done · very-successful). A signal arriving while a thread was exiting aborted the process ('multiple native handlers'); signals now stay blocked through the exit.
- `fork-flushed-sandboxed`: JVM aborts at safepoints (✔ done · very-successful). A fault in a flushed JIT block was translated against a sandboxed rebuild and reached the JVM with pc 0 (status 134 aborts); such rebuilds now stay as built.
  - Traces ruled out: the JVM aborts also happen with traces off (2026-11-17)
- `fork-safe-spot`: Stale permission after a signal (✔ done · very-successful). A signal at a wait point left a stale permission that later made fork stall for about 50 s; it is now cleared.
- `client-review-bugs`: Four client bugs from review (✔ done · unrated). A review of the client found four bugs (a refused form skipped in JIT code, a movbe scratch register, a table bound, exec policy init), each fixed with a test.
  - Cleanup: shared helpers, dead code, stale docs, PR #68 (2026-11-18)
- `prod-triage`: Won't fix and later lists (✔ done · n/a). The owner ruled three DynamoRIO-only problems out of scope (won't fix), and put fixing the cache reset on the later list.
  - Static re-attach losing AVX-512 state left alone: v3compat does not use it (2026-11-09)
- `client-safe-translate-flushed`: DynamoRIO's record-at-flush option (✖ dead end). DynamoRIO's own option to record translations at flush time deadlocks on every flush of a written page, so it is not used.
- `fork-close-range`: Closing all fds took a minute (✔ done · very-successful). Python's subprocess closes every fd up to INT_MAX, and DynamoRIO checked each one, so one subprocess call took about a minute.
- `fork-vfork-kill`: Vfork child killed inside DynamoRIO (✔ done · mixed). A vfork child SIGKILLed inside DynamoRIO hung or crashed its parent; now the parent goes on, or the process ends with status 89 when the child died holding a lock.
- `cache-debug-fix`: Cache fixes for debug builds (✔ done · very-successful). Debug builds of DynamoRIO stopped on every run with the cache; an option read and a leak are fixed.
- `cache-design`: Translation cache design (✔ done · unrated). A design for keeping translated blocks across runs, read-only for containers, written by a separate trainer; startup was measured at about 14 us per block.
  - The lab prototype cut warm start about 40%, just under the bar on one runner (2026-11-13)
- `client-store-xl8`: Store translations of JIT blocks (✔ done · very-successful). Faults in flushed JIT blocks whose code changed reached the program with pc 0; the client now records each block's translation when it is emitted.
- `fork-refuse-untranslatable`: Stop on untranslatable faults (✔ done · successful). A fault in deleted code whose state cannot be recovered now stops the process with status 40 instead of handing the program pc 0.
  - Owner: the refusal ends with DynamoRIO's status 40, no new code (2026-11-20)
- `fork-selfwrite-flush`: Self-written fragment deleted twice (✔ done · very-successful). A fragment that wrote its own code was deleted while a flush could unlink it at the same moment (debug asserts); it is now deleted safely.
- `lab-ivy-ab`: First Ivy Bridge A/B run (✔ done · mixed). The first measurements on the real Ivy Bridge node, in a pod on kube-worker-04; the node is shared and busy, so the numbers are upper bounds.
  - Phase 2 measure fixed before the run: compute time without startup (2026-11-20)
- `prod-limits`: Accept three production limits (✔ done · n/a). The owner accepted three limits for production: a killed vfork child holding a lock ends the process (status 89), one random self-modifying sequence refuses, and one debug-only assert.
- `lab-targets`: Approve Phase 2 and 3 targets (✔ done · n/a). The owner approved the gates: inline forms under 6 ns, helpers under 100 ns, compute under 2 s, 0 bad in 1,000 signal runs, warm startup under 2 s and 40% below cold.
  - Warm cache on Ivy Bridge 1.7 s with traces off, far from the old 0.5 s goal; revised by the owner (2026-11-18)
- `prod-stability-gate`: No release until crashes fixed (✔ done · n/a). The owner made the heap crash and the -sandbox_writable crash blockers: no release until both were fixed.
  - Advisor review: not production ready, unexplained crashes and a vfork hang as blockers (2026-11-15)
- `runtime-sde`: Run v3 pods under Intel SDE (↷ superseded). The cluster first ran x86-64-v3 containers on the Ivy Bridge node under Intel SDE, about 300 times slower than native at startup.
  - SDE plan dropped from the open items: tried before and too slow (2026-11-17)
- `runtime-v3compat-run`: Wrapper runs v3compat-run, not SDE (✔ done · successful). The OCI wrapper puts v3compat-run in front of the container's process and refuses to start the container if translation cannot be set up.
  - Plan: Ivy Bridge A/B results, approved targets, ADR 0004 amendments (passthrough, fail closed), PR #77 (2026-11-22)
- `fork-heap-race`: Heap free-list race in DynamoRIO (✔ done · very-successful). A flushing thread freed another thread's instruction list while that thread decoded into it, corrupting the heap; the rare crash that blocked production.
  - Stability gate counts: the heap crash recurs on cc4fdfd; the flusher lead refuted, PR #78 (2026-11-22)
  - Fix A narrowed: handing over the whole trace would use freed memory (2026-11-22)
- `lab-noop-value-checks`: Value checks that checked nothing (✔ fixed). Several Java labs compared output lines main's benchmark does not print, so their '0 wrong values' checked nothing; the plan was corrected.
- `fork-selfmod-race`: JIT patch raced block building (✔ done · very-successful). A JIT patching a method while DynamoRIO copied it gave a block made of two different versions of the code (the status 255 crash); blocks are now built from one read.
  - Plan corrections: the Bench workload and the status 134 description, PR #80 (2026-11-24)
  - Status 255 not reproduced in 1,920 runs on the then pin (2026-11-18)
  - Owner: fix crash 2 rather than document it as a limit (2026-11-22)
  - First reading refuted: the crash address is never-allocated code space, not freed cache (2026-11-22)
  - First fix computed rip-relative addresses from the copy; revised (2026-11-24)
  - Status 134 attributed to the same race, closed by inference (2026-11-24)
- `lab-ivy-gate`: Ivy Bridge gate run (✔ done · mixed). On Ivy Bridge the signal gate was met (0 bad of 1,000) and the startup gate only with traces off; the compute gate could not run on the busy node.
- `perf-list-approved`: Work the performance list now (✔ done · n/a). The owner approved working the ranked performance list now, alongside the production rollout.
- `prod-release`: Release 0.1.0 (✔ done · successful). The first release: a self-contained tarball whose output matched native byte for byte on Ivy Bridge, still about 20x slower than native at startup.
  - Release workflow for the self-contained tarball, PR #76 (2026-11-22)
- `emu-mxcsr`: Check FP control state at faults (✔ done · successful). The suite now varies the FP control register (MXCSR) for every form and compares it after each instruction and at a fault; 17 FMA forms that disagreed were fixed.
- `lab-ivy-traces`: Traces A/B on Ivy Bridge (✔ done · mixed). Default, traces off and a higher trace threshold were interleaved on Ivy Bridge: traces off used the least CPU on javac and java; the compute query was within noise.
- `lab-ivy-traces-signal`: Signal runs with traces off (✔ done · successful). The traces A/B's last section: 1,000 signal-injection runs with traces off on kube-worker-04, none bad.
- `lab-method-call`: Lab method left to the agents (✔ done · n/a). The owner left how to restrict the Ivy Bridge lab to the agents; gates now use the low end of interleaved rounds instead of waiting for a quiet node.
  - Cordoning the node or keeping CI runners off it rejected by the owner (2026-11-26)
- `lab-thread-exit-test`: Thread-exit test's own race (✔ done · successful). The thread-exit test crashed now and then because it detached threads racily; natively too. Threads are now created detached.
- `perf-fma-packed`: Native kernel for packed FMA (✔ done · very-successful). Packed FMA uses the CPU's SSE arithmetic for every lane an exactness check proves, about halving matrix-multiply time; other lanes keep the exact code.
  - Hardware FMA first parked until a workload needs it (2026-11-20)
- `perf-helper-count`: Count the remaining helper calls (✔ done · unrated). After the inline work, helper calls outside FMA cost at most about 0.1 s of duckdb's mixed query, so nothing more is inlined until a workload needs it.
- `runtime-installer`: Installer and release pin (✔ done · unrated). A DaemonSet installer image puts the wrapper on nodes; the wrapper pins the 0.1.0 release and mounts the cache read-only.
- `cache-canary-call`: Canary with or without the cache (✔ done · n/a). Decided: the cluster canary drops the cache; the cache gets its own canary run later, which does not count toward Phase 4.
- `emu-full-imm8`: Full imm8 check on pin changes (✔ done · unrated). CI runs the semantic suite on every imm8 value, inline and helpers only, when the avxemu pin, the DynamoRIO pin or src/expand.c changes.
- `emu-suite-leftovers`: Retire leftover semantic test pieces (✔ done · n/a). Decided: test/misc_forms.c stays, avxemu's Intel reference file is retired, and the full imm8 semantic-hw becomes a path-filtered CI job.
- `fork-exit-fix`: Keep SIGSEGV safe during exit (✔ done · n/a). The owner decided the exit-time crash gets fixed in the fork, and that neither crashes nor wrong exit statuses are acceptable.
- `perf-traces-default`: Traces on or off by default (✔ done · n/a). Decided: traces are off by default, and a program can turn them back on through V3COMPAT_DR_OPTS.
- `perf-traces-off`: Traces off by default (✔ done · unrated). The launcher passes -disable_traces first; V3COMPAT_DR_OPTS=-enable_traces turns traces back on for one program.
- `perf-allow-memo`: Allowlist result cached per shape (✖ dead end). Caching the audited-list answer per instruction shape gained about 1% of startup, too little to keep.
- `perf-module-ranges`: Module lookup without copies (✔ done · successful). The client keeps the loaded modules' address ranges instead of asking DynamoRIO for a copy of a module's data for every block it builds.
- `perf-profile-nt`: Where time goes with traces off (✔ done · unrated). A profile of startup and the JVM with traces off: building blocks dominates, the fork's exit-shift walk and the client's per-block lookups are measurable, and javac rebuilds its JIT blocks about 96 times.
- `perf-traces-ci`: CI with traces on (✔ done · unrated). A CI job runs ctest and the stress set with V3COMPAT_DR_OPTS=-enable_traces, and a test checks that the option makes DynamoRIO build traces.
- `prod-changelog-cache`: Correct the changelog's cache line (✔ done · unrated). CHANGELOG says the shipped launcher does not use the cache, but it reads V3COMPAT_CACHE; the line needs fixing whatever the canary decision.

</details>
<!-- END GENERATED: done-by-month -->

## Tracks

<!-- BEGIN GENERATED: tracks -->
Each track has its own page with its tree, node table and per-node details.

- [emu - instruction emulation](roadmap/tracks/emu.md): 10 nodes (7 done, 1 next, 1 parked, 1 abandoned)
- [client - translator client](roadmap/tracks/client.md): 12 nodes (10 done, 2 abandoned)
- [fork - DynamoRIO fork](roadmap/tracks/fork.md): 88 nodes (76 done, 3 in progress, 4 next, 2 parked, 3 abandoned)
- [launch - launcher and exec](roadmap/tracks/launch.md): 4 nodes (3 done, 1 next)
- [cache - translation cache](roadmap/tracks/cache.md): 10 nodes (5 done, 1 in progress, 1 next, 3 blocked)
- [perf - performance](roadmap/tracks/perf.md): 29 nodes (21 done, 2 in progress, 1 next, 5 abandoned)
- [runtime - runtime wrapper](roadmap/tracks/runtime.md): 3 nodes (2 done, 1 abandoned)
- [prod - production](roadmap/tracks/prod.md): 9 nodes (6 done, 1 in progress, 2 blocked)
- [lab - labs and measurement](roadmap/tracks/lab.md): 13 nodes (10 done, 3 next)
<!-- END GENERATED: tracks -->
