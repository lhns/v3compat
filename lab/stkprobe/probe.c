/* Kernel facts for the slot-free suspend design: what a legacy signal (SIGSTKFLT)
 * and an RT one carry at a full RLIMIT_SIGPENDING queue, per send path.
 * Every probe signal is blocked in all threads and read back with sigtimedwait.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define FILLSIG (SIGRTMIN + 5)
#define RT48 48
static pid_t pid, t1;
static volatile int t1_go, t1_done;
static int nfill;

static long tgsq(pid_t tg, pid_t tid, int sig, siginfo_t *si)
{
    return syscall(SYS_rt_tgsigqueueinfo, tg, tid, sig, si);
}
static long sq(pid_t tg, int sig, siginfo_t *si)
{
    return syscall(SYS_rt_sigqueueinfo, tg, sig, si);
}
static void payload(siginfo_t *si, int sig, int code)
{
    memset(si, 0, sizeof(*si));
    si->si_signo = sig;
    si->si_code = code;
    si->si_errno = 0x77;
    si->si_value.sival_int = 4242;
    *(uint64_t *)((char *)si + 40) = 0x1122334455667788ULL;
    *(uint64_t *)((char *)si + 32) = 0x99aabbccddeeff00ULL;
}
/* Takes one pending instance of sig for the calling thread, 0 timeout. */
static void show(const char *what, int sig)
{
    sigset_t s;
    siginfo_t si;
    struct timespec z = { 0, 0 };
    sigemptyset(&s);
    sigaddset(&s, sig);
    int n = 0;
    /* Raw: glibc folds SI_TKILL into SI_USER. */
    while (syscall(SYS_rt_sigtimedwait, &s, &si, &z, 8) == sig) {
        n++;
        printf("  %-44s #%d code=%d pid=%d errno=0x%x val=%d tag=%s b32=%s\n", what, n,
               si.si_code, si.si_pid, si.si_errno, si.si_value.sival_int,
               *(uint64_t *)((char *)&si + 40) == 0x1122334455667788ULL ? "kept" : "lost",
               *(uint64_t *)((char *)&si + 32) == 0x99aabbccddeeff00ULL ? "kept" : "lost");
    }
    if (n == 0)
        printf("  %-44s none pending\n", what);
}
static void fill(void)
{
    siginfo_t si;
    payload(&si, FILLSIG, SI_QUEUE);
    nfill = 0;
    while (tgsq(pid, gettid(), FILLSIG, &si) == 0)
        nfill++;
}
static void drain_one(void)
{
    sigset_t s;
    siginfo_t si;
    struct timespec z = { 0, 0 };
    sigemptyset(&s);
    sigaddset(&s, FILLSIG);
    sigtimedwait(&s, &si, &z);
}
static void drain_all(void)
{
    sigset_t s;
    siginfo_t si;
    struct timespec z = { 0, 0 };
    sigemptyset(&s);
    sigaddset(&s, FILLSIG);
    while (sigtimedwait(&s, &si, &z) == FILLSIG)
        ;
}

/* Thread 1 runs the reads of thread-directed instances sent to it. */
static void *thread1(void *arg)
{
    t1 = gettid();
    for (;;) {
        while (!t1_go)
            usleep(100);
        t1_go = 0;
        if (t1_go < 0)
            break;
        show("t1 STKFLT", SIGSTKFLT);
        show("t1 RT48", RT48);
        t1_done = 1;
    }
    return NULL;
}
static void t1_read(void)
{
    t1_done = 0;
    t1_go = 1;
    while (!t1_done)
        usleep(100);
}

int main(void)
{
    sigset_t all;
    sigfillset(&all);
    sigprocmask(SIG_BLOCK, &all, NULL);
    pid = getpid();
    pthread_t th;
    pthread_create(&th, NULL, thread1, NULL);
    while (t1 == 0)
        usleep(100);
    struct rlimit rl;
    getrlimit(RLIMIT_SIGPENDING, &rl);
    printf("RLIMIT_SIGPENDING %ld\n", (long)rl.rlim_cur);
    siginfo_t si;
    long r;

    printf("A. not full\n");
    r = syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    printf("  tgkill STKFLT -> %ld\n", r);
    t1_read();
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  rt_tgsigqueueinfo STKFLT payload -> %ld\n", r);
    t1_read();

    fill();
    printf("B. full (filled %d)\n", nfill);
    r = syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    printf("  tgkill STKFLT -> %ld\n", r);
    t1_read();
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  rt_tgsigqueueinfo STKFLT payload -> %ld\n", r);
    t1_read();
    payload(&si, RT48, SI_QUEUE);
    r = tgsq(pid, t1, RT48, &si);
    printf("  rt_tgsigqueueinfo 48 payload -> %ld (errno %d)\n", r, r ? errno : 0);
    r = kill(pid, SIGSTKFLT);
    printf("  kill STKFLT -> %ld\n", r);
    show("main STKFLT (process-wide, from kill)", SIGSTKFLT);
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = sq(pid, SIGSTKFLT, &si);
    printf("  rt_sigqueueinfo STKFLT payload -> %ld\n", r);
    show("main STKFLT (process-wide, sigqueueinfo)", SIGSTKFLT);
    payload(&si, SIGILL, SI_QUEUE);
    r = sq(pid, SIGILL, &si);
    printf("  rt_sigqueueinfo SIGILL payload (nudge) -> %ld\n", r);
    show("main SIGILL (nudge)", SIGILL);
    payload(&si, RT48, SI_QUEUE);
    r = sq(pid, RT48, &si);
    printf("  rt_sigqueueinfo 48 payload (nudge on RT) -> %ld (errno %d)\n", r,
           r ? errno : 0);
    /* Self-sends with si_code >= 0. */
    payload(&si, SIGSTKFLT, SI_KERNEL);
    r = tgsq(pid, gettid(), SIGSTKFLT, &si);
    printf("  self rt_tgsigqueueinfo STKFLT code=SI_KERNEL -> %ld\n", r);
    show("main STKFLT (self, SI_KERNEL)", SIGSTKFLT);
    payload(&si, SIGSTKFLT, SI_KERNEL);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  other-thread rt_tgsigqueueinfo STKFLT code=SI_KERNEL -> %ld (errno %d)\n",
           r, r ? errno : 0);
    payload(&si, SIGRTMIN + 3, SI_USER);
    si.si_pid = 1234;
    r = tgsq(pid, gettid(), SIGRTMIN + 3, &si);
    printf("  self rt_tgsigqueueinfo RTMIN+3 code=SI_USER -> %ld (errno %d)\n", r,
           r ? errno : 0);
    show("main RTMIN+3 (self, SI_USER)", SIGRTMIN + 3);
    payload(&si, SIGRTMIN + 3, SI_QUEUE);
    r = tgsq(pid, gettid(), SIGRTMIN + 3, &si);
    printf("  self rt_tgsigqueueinfo RTMIN+3 code=SI_QUEUE -> %ld (errno %d)\n", r,
           r ? errno : 0);
    r = kill(pid, SIGRTMIN + 3);
    printf("  kill RTMIN+3 -> %ld\n", r);
    show("main RTMIN+3 (kill)", SIGRTMIN + 3);

    printf("C. merge at full: app tgkill first, then our payload\n");
    syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  second send -> %ld\n", r);
    t1_read();

    drain_all();
    printf("D. merge, not full: app tgkill first, then our payload; then reverse\n");
    syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  second send -> %ld\n", r);
    t1_read();
    payload(&si, SIGSTKFLT, SI_QUEUE);
    tgsq(pid, t1, SIGSTKFLT, &si);
    r = syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    printf("  second send -> %ld\n", r);
    t1_read();

    printf("E. EAGAIN on 48, one slot drained, then our STKFLT payload (D2)\n");
    fill();
    payload(&si, RT48, SI_QUEUE);
    r = tgsq(pid, t1, RT48, &si);
    printf("  48 -> %ld (errno %d)\n", r, r ? errno : 0);
    drain_one();
    payload(&si, SIGSTKFLT, SI_QUEUE);
    r = tgsq(pid, t1, SIGSTKFLT, &si);
    printf("  STKFLT payload -> %ld\n", r);
    t1_read();

    printf("G. private pending (tgkill t1) then process-directed kill: separate sets, full\n");
    fill();
    syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    kill(pid, SIGSTKFLT);
    t1_read(); /* t1's sigtimedwait takes private first, then shared */
    drain_all();
    printf("G2. same, not full\n");
    syscall(SYS_tgkill, pid, t1, SIGSTKFLT);
    kill(pid, SIGSTKFLT);
    t1_read();

    printf("F. fork with STKFLT pending for the forking thread\n");
    fill();
    syscall(SYS_tgkill, pid, gettid(), SIGSTKFLT);
    fflush(stdout);
    pid_t c = fork();
    if (c == 0) {
        sigset_t p;
        sigpending(&p);
        printf("  child: STKFLT pending=%d\n", sigismember(&p, SIGSTKFLT));
        fflush(stdout);
        _exit(0);
    }
    waitpid(c, NULL, 0);
    show("parent STKFLT after fork", SIGSTKFLT);
    drain_all();
    return 0;
}
