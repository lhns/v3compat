# Changelog

## Unreleased

- Fork pin `ef7c4f0f` (lhns/dynamorio#76, #77): a signal DynamoRIO cannot leave to the kernel (the app's signal 48, the alarms) that the app queues to
  one of its own threads with `pthread_sigqueue` stays with that thread (it could go to another thread, or be taken by another thread's
  `sigtimedwait`, when the target blocked it), and the app's held instances of signal 48 stop at its `RLIMIT_SIGPENDING` (a flood of them grew memory
  without bound: 1.9 GB in 3 s, 4 GB in a minute).
- Fork pin `177684b4` (lhns/dynamorio#75): a signal the app blocks in one thread but not in another no longer ends that thread's blocking
  `read` or `accept` with `EINTR` (natively the signal never touches it), and an `SA_RESTART` pipe `read` no longer returns `EINTR` on
  rare occasions when threads are starting (about 1 run in 800 of a single-trial test).
- Fork pin `5ecffdb8` (lhns/dynamorio#72 to #74): a signal handled by the app that arrives while DynamoRIO restarts a blocking
  syscall now ends `sigsuspend`, `pause`, a sleep or `poll` as natively (they hung about 1 run in 200, or a sleep returned 0 after its
  full time); an `SA_RESTART` pipe `read` no longer returns `EINTR`; and an `SA_RESTART` handler no longer makes `sigsuspend` or `pause`
  run again after the signal.
- Fork pin `99bf2b4e` (lhns/dynamorio#71): an app that blocks real-time signal 48 in every thread and takes it with `sigtimedwait` in one
  thread (a waiter beside a main thread in `pthread_join`) no longer hangs: DynamoRIO's own signals that the kernel cannot hold for
  the app are kept in one list for the process.
- Fork pin `f6cb60d5` (lhns/dynamorio#65 to #70): an app that uses real-time signal 48 itself no longer dies with status 40 or 255
  while it creates and ends threads, or deadlocks in a starting thread; a thread that ends hands the process-wide signals it
  held back to the process; `sigtimedwait` takes signals in the kernel's order and never takes DynamoRIO's own suspend.
- Fork pin `4b4c19e6` (lhns/dynamorio#60 to #64, #53): the kernel now holds the signals the app blocks, so `sigwaitinfo`,
  `sigtimedwait`, `sigwait`, `sigpending` and signalfd work as natively (a daemon that blocks SIGTERM and waits for it shuts
  down); a signal that lands on `fcache_enter`'s pending check no longer leaves a blocking syscall asleep; a blocked
  process-wide signal reaches one thread once, not several (the crash of `suspend_sig handler 48`); a new thread keeps the
  signal mask it inherits; `abort` and `raise` leave a core from libc, not from DynamoRIO; a container's init ignores
  default-action signals as natively.
- Fork pin `0ea1ad04` (lhns/dynamorio#42 to #59): Java and `posix_spawn` from several threads no longer crash (a vfork
  child freed shared code early; a delayed signal restarted a syscall with old registers); a refusal while another
  thread flushes, and a fault as the process exits, no longer hang; a fault with a `vfork` child alive dumps its core from
  the app's pc; a SIGKILL to a `vfork` child no longer gives a false 89; traces on no longer crash under code churn;
  SIGCHLD's `SA_NOCLDWAIT` and `SA_NOCLDSTOP` work; a signal arriving while another is delivered is no longer dropped; an exit no longer hangs when a thread's own SIGILL is pending (DynamoRIO suspends threads with real-time signal 48, ADR 0013), and neither does an app that uses signal 48 itself; a signal arriving just before a blocking syscall now ends it with EINTR instead of waiting for it; a failed mprotect over a merged JIT area no longer reaches the app as a SIGSEGV.
- Fork pin `b4264d09` (lhns/dynamorio#33 to #41): exits and faults while a `vfork` child runs end as natively; a
  SIGKILL the program sends its own `vfork` child no longer ends the process with 89; signals the program ignores are
  dropped by the kernel (no EINTR, kept ignored across `execve`, no livelock under a storm of them); a child's SIGCHLD no
  longer cuts a sleep or wait short; DynamoRIO alone and the empty client no longer hang at exit; flushes under code
  churn no longer take minutes; a process dying of a signal no longer ends with status 0; threads that `vfork`
  concurrently (`posix_spawn` from several threads, Java's process launcher) no longer end with a false 89, failed
  children or a spurious `posix_spawn` error.
- Exit status 89: another process killed a `vfork` child with SIGKILL while it held a DynamoRIO lock; nothing can then
  run safely, so the process ends (a documented limit, owner 2026-12-01). A single SIGTERM or SIGINT from outside, and
  a SIGKILL to the whole process group, end as natively.

## 0.1.0

First release. The version comes from the tag (`v0.1.0`, passed to CMake as `V3COMPAT_VERSION`); it is not stored in the
tree. Built by `.github/workflows/release.yml`: `v3compat-0.1.0-linux-x86_64.tar.gz` and its `.sha256`, a bundle that
needs nothing outside itself.

### Runs

- x86-64-v3 programs (AVX2, FMA, BMI, LZCNT, TZCNT, MOVBE) on x86-64 CPUs with AVX but without AVX2, through
  `bin/v3compat-run [--] prog args...`: a same-ISA binary translator on our DynamoRIO fork.
- duckdb, Node, Java and javac, `lzcnt` in `dlopen`ed libraries, static, static-PIE and musl children, `exec` chains,
  threads and `posix_spawn`, under Docker's default seccomp without ptrace. Output matches native on Ivy Bridge, slowly:
  `select 42` 5.1-5.4 s, about 20x native startup.
- DynamoRIO traces are off by default (the launcher passes `-disable_traces`; owner, 2026-11-27): on Ivy Bridge javac and
  java used 27-33% less CPU. `V3COMPAT_DR_OPTS=-enable_traces` turns them back on.
- Fixed in the fork since the crash reports: the `common_heap_alloc()` heap crash (#29), the decode/emit race behind
  the status 255 and 134 crashes (crash 2, #81).
- A program fault while threads start no longer crashes DynamoRIO's thread init, and a fault racing the program's
  `exit_group` no longer changes the exit status (lhns/dynamorio#32), with a vfork child alive too (#33).

### Refuses

- An instruction form off the audited list ([docs/allowlist.md](docs/allowlist.md)): exit 86.
- setuid, setgid and file-capability programs: `execve` fails with `EPERM`; exit 87 if it was the program named on the
  command line.

### Exit statuses

40 DynamoRIO cannot handle a signal, 86 refused instruction, 87 launcher refused the program, 89 a vfork child was
killed holding a DynamoRIO lock, 125 launcher failure, 126 and 127 as in a shell. Other statuses and signals are the
program's.

### Known production limits

- A `vfork` child killed with SIGKILL while holding a DynamoRIO lock ends the process with status 89 instead of
  letting it run on.
- `test/seq_rwx.sh` seed 10 refuses ("write to code whose context cannot be translated"); it fails closed.
- A debug-build assert, `vmareas.c:8965` (`area_contains_frag_pc`); release builds do not check it.
- The translation cache is lab and test only: the launcher reads `V3COMPAT_CACHE*` for tests and labs, the runtime has a
  read-only mount for it, and the canary does not use it (owner, 2026-11-27). Startup stays DynamoRIO translation.
- Cache reset is off (ADR 0010); every system call leaves the code cache (ADR 0011).
- No production use yet; the OCI wrapper is lhns/v3compat-runtime.

### Pins

- DynamoRIO fork lhns/dynamorio at `45bfae0f37ff5af4befb66dae72490e83f8b3795` (`cmake/FetchDynamoRIO.cmake`).
- lhns/avxemu at `2412126c1f8af48abdbbed7073882ae0e81f4b70` (`CMakeLists.txt`).
