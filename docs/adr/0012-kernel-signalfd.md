# 0012: A signal a signalfd watches stays pending in the kernel

## Status
Proposed, 2026-12-03. It becomes Accepted with the fork PR that implements it and its pin PR, once
`sig-ign-native`'s `signalfd` checks pass translated as well.

## Context
DynamoRIO receives every signal a thread blocks and keeps the ones the app blocks in its own queue. A signalfd is
emulated with a pipe that DynamoRIO writes each such signal into as it arrives. That differs from native wherever the
kernel's pending set is what is observed:
- a signal sent before the signalfd exists never reaches it;
- one the kernel keeps pending (ignored and blocked, since #38) never reaches it;
- a signal nobody reads is consumed anyway, so the handler set before the unblock does not run;
- siginfo and process-directed delivery are DynamoRIO's copies, not the kernel's.

`test/sig_ign.c signalfd` checks each case natively (lhns/v3compat#107). On b4264d09, 10 of its checks fail translated.
Fixing the pipe (writing to it before the SIG_IGN drop, filling it at creation) only trades failures: a pipe consumes
on arrival, so the unread checks cannot pass.

## Decision
A signalfd is the kernel's, and a signal it may read stays pending in the kernel.
- **Watched set.** A process-wide set: the union of every open signalfd's mask, without the signals DynamoRIO needs for
  itself (its suspend and nudge signals, the synchronous faults, the alarms it multiplexes). It changes when a
  signalfd is created, its mask is changed, or its last fd is closed.
- **Kernel mask.** Each thread blocks in the kernel what the app blocks and the watched set holds, on top of #38's
  ignored-and-blocked set. Its own kernel mask is the only one a thread can change: it syncs it at its next entry into
  DynamoRIO after the watched set changes (a generation count), and in the handler of a watched signal it blocks,
  before it returns.
- **Syscalls.** `signalfd`/`signalfd4` and reads of the fd go to the kernel unchanged. The pipe, the sigfd table and
  the dup and close hooks are removed.
- **Requeue.** A watched signal DynamoRIO already holds (sent before the fd existed, or caught by a thread that had not
  synced yet) goes back to the kernel with its siginfo: process-directed with `rt_sigqueueinfo` to the process, and
  thread-directed with `rt_tgsigqueueinfo` to its thread. A requeue to the creating thread would make a
  process-directed signal thread-directed, and another thread's signalfd could no longer read it.
- **Scope.** Narrow: no signalfd, no change. A process that never creates a signalfd keeps today's kernel mask.
  Blocking every app-blocked signal in the kernel was considered and rejected: no check needs it, and glibc blocks all
  signals around `clone` and `posix_spawn`. That would move the kernel mask exactly where the Java corruption and the
  status 89 are being chased.

## Consequences
- What a signalfd reads (pending, consume, siginfo, which thread) is the kernel's; `sig-ign`'s signalfd checks can run
  translated.
- Mask-changing syscalls (`sigprocmask`, `sigsuspend`, `pselect`, `ppoll`, `epoll_pwait`) and `sigpending` and
  `sigtimedwait` must account for watched signals pending in the kernel, as #38 does for ignored ones.
- While a signalfd is open, a watched signal a thread blocks no longer passes through DynamoRIO. The i#2311 reroute
  does not apply to it: the kernel picks the thread, as natively.
- A thread blocked outside DynamoRIO syncs late. A signal it catches meanwhile takes the requeue path, so it is
  delayed, not lost.
- Fork change, its own pin PR after the batched crash, hang and status pins, rebased on the Java corruption fix.
