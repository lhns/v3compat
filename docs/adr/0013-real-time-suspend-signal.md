# 0013: DynamoRIO suspends threads with real-time signal 48

## Status
Accepted, 2026-12-04, with the pin that takes the fork change (lhns/dynamorio#54): the lab, DynamoRIO's suite and
`test/suspend_sig.c` pass on it (the plan has the numbers).

## Context
To act for a thread (exit, detach, a synch-all), DynamoRIO sends that thread its suspend signal and waits for the
handler to acknowledge it. On Linux that signal was SIGILL, which nudges share; the payload tells the two apart.
SIGILL is a standard signal, so it does not queue. If a suspend is sent while the thread's own SIGILL from a `ud2`
is pending, the kernel drops the suspend and still reports success. Nothing resends it, so the suspender waits
forever.
- Seen as the 1 ms post-cell ill hang and reproduced with `test/exit_faulting.c` (8 threads run `ud2` in a loop, main
  exits): 2d7042e2 hangs in about 0.5% of ill runs and never in fpe runs. In every dump main waits for the ack, and the
  target's suspend count is 1 with SIGILL neither pending nor blocked. The plan has the numbers.
- Resending from the sender covers only the exit's polled synch; `exit_other_threads_in_group` and every other
  synch-all still wait forever. Detecting the merge in the receiver needs duplicate and nesting logic in the most
  delicate handler path, because `suspend_count > 0` also holds before the send.

## Decision
On Linux the suspend signal is real-time signal 48, which queues, so a suspend is never merged into another signal.
Nudges stay on SIGILL; under QEMU it stays SIGSTKFLT.
- **The number.** 32 and 33 are glibc's (SIGCANCEL, SIGSETXID), and musl also takes 34, so neither libc gives them
  to the app. Programs and runtimes that take a real-time signal count from either end: SIGRTMIN+n or SIGRTMAX-n.
  48 is SIGRTMIN+14 under glibc, SIGRTMIN+13 under musl and SIGRTMAX-16, away from both.
- **An app using 48 too.** The suspend still carries the nudge payload (`SI_QUEUE` and a non-zero `si_errno`, which
  libc's `sigqueue` never sets), now with 48 as its `si_signo`, so DynamoRIO tells its suspends from the app's.
  `test/suspend_sig.c` checks the app's use with a handler, blocked with `sigwaitinfo`, and with `SIG_IGN`, while the
  exit suspends its threads: sent one at a time, output and status equal natively and translated. A burst of queued
  real-time signals loses some under DynamoRIO whatever the number, with SIGILL suspends too: a separate bug.
- **A full queue.** A queued signal can fail with EAGAIN at RLIMIT_SIGPENDING. The exit's synch takes a failed
  suspend as done, so it would clean up a running thread. The sender retries until there is room instead.
- **Takeover.** During init and attach DynamoRIO first ignores every signal it can delay, which includes real-time
  ones; the suspend signal is exempt, since taking over the threads needs it from the start.

## Consequences
- With the planned kernel hold of app-blocked signals (an ADR widening 0012, proposed): 48 is DynamoRIO's own signal, so it stays out of the watched set and is never
  blocked in the kernel. A suspend never waits kernel-pending for an app's signalfd. An app signalfd watching 48 gets
  DynamoRIO's emulation, as it did for SIGILL.
- Attaching to a running process whose threads block 48 cannot take them over (`-attach_unmask_suspend_signal`
  exists for that). v3compat never attaches: the launcher starts the app under DynamoRIO ([0009](0009-static-launcher-no-drrun.md)).
- gdb stops on SIG48 as it stopped on SIGILL; debugging needs `handle SIG48 nostop noprint pass`.
- A fork change, pinned in v3compat.
