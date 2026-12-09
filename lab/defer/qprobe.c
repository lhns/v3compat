/* qprobe: what the kernel does with a signal sent while the user's signal queue is full (RLIMIT_SIGPENDING).
 * Fills the queue with a blocked RT signal (SIGRTMIN+5) queued to this process until EAGAIN, then for a legacy
 * signal (SIGUSR1) and an RT signal (SIGRTMIN+1), each handled with SA_SIGINFO, sends by kill, tgkill and
 * rt_tgsigqueueinfo (SI_QUEUE, value 77) to this thread, and raises a real fault (SIGSEGV).  Prints for each the
 * send's result and errno, whether the handler ran, and the siginfo it saw (signo, code, pid, value).  Then the
 * same with the queue not full, for comparison. */
#define _GNU_SOURCE
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

static volatile int ran;
static siginfo_t seen;
static sigjmp_buf env;
static void h(int s, siginfo_t *si, void *uc) {
    (void)s; (void)uc;
    ran++;
    seen = *si;
}
static void hsegv(int s, siginfo_t *si, void *uc) {
    h(s, si, uc);
    siglongjmp(env, 1);
}
static int fill(int sig) {
    union sigval v = {.sival_int = 1};
    int n = 0;
    while (sigqueue(getpid(), sig, v) == 0) n++;
    return n;
}
static void report(const char *what, int sig, long res, int err) {
    printf("%-22s sig %2d: send %ld errno %-6s handler %d", what, sig, res, res < 0 ? strerrorname_np(err) : "-", ran);
    if (ran)
        printf("  si_signo %d si_code %d si_pid %d value %d", seen.si_signo, seen.si_code, seen.si_pid,
               seen.si_value.sival_int);
    printf("\n");
}
static void try_send(const char *how, int sig) {
    long res = 0;
    int err = 0;
    ran = 0;
    memset(&seen, 0, sizeof(seen));
    errno = 0;
    if (!strcmp(how, "kill")) res = kill(getpid(), sig);
    else if (!strcmp(how, "tgkill")) res = syscall(SYS_tgkill, getpid(), gettid(), sig);
    else if (!strcmp(how, "rt_tgsigqueueinfo")) {
        siginfo_t si;
        memset(&si, 0, sizeof(si));
        si.si_signo = sig;
        si.si_code = SI_QUEUE;
        si.si_pid = getpid();
        si.si_uid = getuid();
        si.si_value.sival_int = 77;
        res = syscall(SYS_rt_tgsigqueueinfo, getpid(), gettid(), sig, &si);
    }
    err = errno;
    char what[64];
    snprintf(what, sizeof(what), "%s", how);
    report(what, sig, res, err);
}
static void try_fault(void) {
    ran = 0;
    memset(&seen, 0, sizeof(seen));
    if (sigsetjmp(env, 1) == 0) *(volatile int *)8 = 1;
    report("fault", SIGSEGV, 0, 0);
}
static void round_(const char *tag) {
    printf("== %s\n", tag);
    int sigs[2] = {SIGUSR1, SIGRTMIN + 1};
    const char *hows[3] = {"kill", "tgkill", "rt_tgsigqueueinfo"};
    for (int s = 0; s < 2; s++)
        for (int k = 0; k < 3; k++) try_send(hows[k], sigs[s]);
    try_fault();
}
int main(void) {
    struct sigaction sa = {0};
    sa.sa_sigaction = h;
    sa.sa_flags = SA_SIGINFO;
    sigaction(SIGUSR1, &sa, 0);
    sigaction(SIGRTMIN + 1, &sa, 0);
    sa.sa_sigaction = hsegv;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigaction(SIGSEGV, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, SIGRTMIN + 5);
    sigprocmask(SIG_BLOCK, &m, 0);
    round_("queue not full");
    int n = fill(SIGRTMIN + 5);
    printf("filled: %d queued, then %s\n", n, strerrorname_np(errno));
    round_("queue full");
    printf("PASS\n");
    return 0;
}
