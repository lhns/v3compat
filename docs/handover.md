# Handover

For an agent taking over v3 work across [lhns/avxemu](https://github.com/lhns/avxemu), lhns/v3compat, the DynamoRIO
fork [lhns/dynamorio](https://github.com/lhns/dynamorio) (branch `rebase-master-20261110`),
[lhns/v3compat-runtime](https://github.com/lhns/v3compat-runtime) and the k0s-flux integration. Read [AGENTS.md](../AGENTS.md)
first; state and numbers are in [plan.md](plan.md), not repeated here.

## Where things stand

- 0.1.0 is released and its output verified byte-identical to native on Ivy Bridge, with the cache ([CHANGELOG](../CHANGELOG.md)).
- The runtime runs `v3compat-run` instead of SDE.
- Plan Phase 2 (speed) is in progress; Phase 3 and 4 state is in the [Phases table](plan.md#phases).

Read: the [roadmap](roadmap.md) (every piece of work with its verdict, and what is open); plan.md "Phases" and
"Open items"; [translation-cache.md](translation-cache.md); ADRs [0004](adr/0004-opt-in-per-container.md),
[0006](adr/0006-read-only-translation-cache.md), [0008](adr/0008-audited-list-keyed-on-shape.md), [0009](adr/0009-static-launcher-no-drrun.md).

## Owner's standing rules

- v3compat, avxemu and dynamorio PRs merge automatically after a cleanup pass.
- No rollout to the cluster for now: k0s-flux PR #1835 stays unmerged.
- Nothing upstream: no PRs to DynamoRIO.
- What holds without DynamoRIO goes to avxemu first, then a pin bump.
- Lab jobs on `kube-worker-04` may be restricted as needed; never cordon or taint the node or restrict the CI runners.
- Worktrees live in the session scratchpad, never in the user's git folder.
- A speed PR carries one interleaved lab job.
- Update the roadmap (`docs/roadmap/nodes.yaml`) in the same push as each result, merge or owner decision, and run
  its build and check first ([how-to](howto.md#roadmap)).
- kubectl works only through the jumphost: `ssh lhns@10.1.5.15 'kubectl ...'`. Never paste secrets.

## Owner decisions

None open. Decided 2026-11-27 (owner):

1. **#1835, the canary cache:** the canary drops the cache. The cache gets its own canary run later, which does not
   count toward Phase 4.
2. **Traces default:** off. The launcher passes `-disable_traces`; `V3COMPAT_DR_OPTS=-enable_traces` re-enables.
   Phase 3's gate is not counted as met from the 2026-11-25 run.
3. **Fork fix for the exit-time SIGSEGV**: decided 2026-11-27: fix it, with no crash and no wrong exit status
   acceptable. Fixed in the fork (lhns/dynamorio#32, [plan.md](plan.md), "Fatal signals during the exit");
   with a vfork child alive in lhns/dynamorio#33; the exit synch's loop limit is open and being fixed.
4. **Test-suite leftovers:** `test/misc_forms.c` stays; avxemu's `semantics.intel.ref` is retired; full-mode
   `semantic-hw` for imm8 becomes a path-filtered CI job.

## Running

Nothing. The last Job, `ivy-traces`, finished; its result is in plan.md's traces A/B section and its namespace is deleted.
