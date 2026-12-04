# 0012: The kernel holds every asynchronous signal the app blocks

## Status
Proposed, 2026-12-04 (widened from "A signal a signalfd watches stays pending in the kernel"). It becomes Accepted with
the fork PR that implements it (`fix-kernel-hold`) and its pin PR, once `sig_daemon` (8 cells), `suspend_sig`
(handler and wait, paced and burst), `sig_ign`'s signalfd cases and `sig_nested` pass translated as they do natively.

## Context
DynamoRIO receives every signal a thread blocks and keeps the ones the app blocks in its own queue (the thread's
`sigpending` list). Wherever the kernel's pending set is what the app observes, that differs from native:
- `sigwaitinfo`, `sigtimedwait` and `sigwait` never return: the signal is in DynamoRIO's list, not the kernel's. The
  daemon shape (every thread blocks SIGTERM, one waits for it) hung in 29 of 30 runs, for all four waiters and both
  senders, a process and a thread (`test/sig_daemon.c`);
- a signalfd is a pipe DynamoRIO writes on arrival: a signal sent before the fd exists never reaches it, and one nobody
  reads is consumed anyway (`test/sig_ign.c signalfd`: 10 checks fail translated on b4264d09);
- a burst of real-time signals blocked by the app loses instances and duplicates others (the suspend-signal tests,
  `test/suspend_sig.c`): DynamoRIO's list is bounded and it reroutes process-wide signals itself;
- `sigsuspend`, `sigpending` and the thread a process-wide signal goes to are DynamoRIO's emulation (i#1188, i#2311).

Patching each of these with an emulation only trades failures: whatever DynamoRIO consumes on arrival, the kernel
would have kept pending.

## Decision
An asynchronous signal the app blocks is blocked in the kernel too, so the kernel keeps it pending, in order, counted,
on the thread or the process as sent, and routes a process-wide one to a thread that does not block it. `sigwaitinfo`,
`sigtimedwait`, `sigwait`, `sigpending` and a signalfd of such signals go to the kernel unemulated.
- **One owner of the mask.** `kernel_mask_compute()` is the kernel's mask for a thread, a function of its state: what
  the app blocks and the kernel can hold (`kernel_may_hold_for_app()`), plus what DynamoRIO blocks for itself while it
  works on its pending list. `kernel_mask_apply()` sets it (absolute `SIG_SETMASK`) outside our signal handler and
  `kernel_mask_to_frame()` inside it, for our sigreturn. They replace the relative block and unblock pairs. Short
  save-and-restore stretches (a probe, setjmp, thread exit, suspension) and the window of a clone stay as they were.
- **Not held, because DynamoRIO needs them:** its suspend signal (`SUSPEND_SIGNAL`), the nudge, the synchronous faults
  (SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP), the alarms it multiplexes for itimers (SIGALRM, SIGVTALRM, SIGPROF);
  SIGKILL and SIGSTOP cannot be blocked. These stay emulated as before.
- **Mask-changing calls.** `sigprocmask` and a signal handler's entry and return apply the computed mask.
  `sigsuspend` hands the kernel the computed mask for its temporary set, and `ppoll`, `pselect6` and `epoll_pwait`
  apply theirs for the call and restore it, so a held signal the temporary mask unblocks ends the wait. The mask of a
  new thread is its parent's app mask, recomputed. `execve` passes the app's mask exactly, restored if it fails.
- **Signalfd, hybrid.** A signalfd whose mask holds only signals the kernel can hold is the kernel's. One with a signal
  it cannot hold (a fault, an alarm, DynamoRIO's own signal) keeps the pipe emulation, and while such an fd exists
  those signals stay out of the kernel's hold. Why: a `kill()`-sent SIGSEGV cannot be held in the kernel, since a real
  fault on a blocked SIGSEGV is force-delivered with the default action (`linux.signalfd` tests exactly that).
- **Transition.** When the app blocks a signal DynamoRIO already holds an instance of, the instance goes to the kernel,
  in order: the kernel's newer instances are taken out first, then DynamoRIO's are queued, then those; a non-real-time
  signal is counted once.

## Consequences
- What `sigwait*`, a kernel signalfd and `sigpending` read (pending, consume, siginfo, which thread) is the kernel's;
  the i#2311 reroute does not apply to held signals.
- Clients see a signal when DynamoRIO is about to deliver it, so an app-blocked signal reaches a client at the
  unblock, not at arrival (as a delivered one does now).
- Known limits:
  - an instance DynamoRIO already holds when a handler of the app starts, and which the handler's mask blocks, stays in
    DynamoRIO's list, delivered on unblock, in order. `sigtimedwait` and `sigpending` see this thread's list first
    (i#1188); a waiter in another thread for a process-wide instance held there misses it;
  - a blocked alarm signal is not visible to `sigwait`;
  - a sender racing within microseconds of the app's own mask change can slip a real-time instance in ahead.
- The mask is set by a syscall at each change to the app's mask; the new thread and `execve` paths are the places a
  stale temporary mask used to leak.
- Fork change, its own pin PR after the batched crash, hang and status pins.
