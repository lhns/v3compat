/* sig_hold: what the kernel keeps for a thread that blocks signals, observed through sigpending, sigtimedwait,
 * execve and vfork: pending (a blocked signal is pending, taken by sigtimedwait), rtorder (blocked real-time
 * signals come out in the order sent, all of them), exec (the mask and the pending signal cross execve), vfork
 * (the child has the parent's mask, and its own pending set). Prints "ok NAME" or "FAIL NAME" and PASS last. */
#define _GNU_SOURCE
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int bad;
static void check(const char *what, int ok) {
    printf("%s %s\n", ok ? "ok" : "FAIL", what);
    if (!ok) bad = 1;
}

static int pending(int sig) {
    sigset_t p;
    sigpending(&p);
    return sigismember(&p, sig);
}

static int blocked(int sig) {
    sigset_t m;
    sigprocmask(SIG_BLOCK, 0, &m);
    return sigismember(&m, sig);
}

static int take(int sig, int *val) {
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    siginfo_t si;
    struct timespec t = {2, 0};
    int r = sigtimedwait(&s, &si, &t);
    if (val) *val = si.si_value.sival_int;
    return r;
}

static void handler(int s) { (void)s; }

int main(int argc, char **argv) {
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR1);
    sigaddset(&set, SIGUSR2);
    if (argc > 1 && !strcmp(argv[1], "exec-child")) {
        check("exec-mask-kept", blocked(SIGUSR1) && blocked(SIGUSR2));
        check("exec-pending-kept", pending(SIGUSR1) && !pending(SIGUSR2));
        check("exec-pending-taken", take(SIGUSR1, 0) == SIGUSR1 && !pending(SIGUSR1));
        printf("%s\n", bad ? "FAIL" : "PASS");
        return bad;
    }
    signal(SIGUSR1, handler);
    signal(SIGUSR2, handler);
    sigprocmask(SIG_BLOCK, &set, 0);

    kill(getpid(), SIGUSR1);
    check("pending-seen", pending(SIGUSR1) && !pending(SIGUSR2));
    check("pending-taken", take(SIGUSR1, 0) == SIGUSR1 && !pending(SIGUSR1));

    int rt = SIGRTMIN + 3, inorder = 1, n = 20;
    sigset_t rts;
    sigemptyset(&rts);
    sigaddset(&rts, rt);
    sigprocmask(SIG_BLOCK, &rts, 0);
    for (int i = 0; i < n; i++) sigqueue(getpid(), rt, (union sigval){.sival_int = i});
    for (int i = 0; i < n; i++) {
        int v = -1;
        if (take(rt, &v) != rt || v != i) inorder = 0;
    }
    check("rtorder", inorder && !pending(rt));

    kill(getpid(), SIGUSR1);
    pid_t c = vfork();
    if (c == 0) {
        int ok = blocked(SIGUSR1) && blocked(SIGUSR2);
        raise(SIGUSR2);
        ok = ok && pending(SIGUSR2);
        _exit(ok ? 0 : 1);
    }
    int st = 0;
    waitpid(c, &st, 0);
    check("vfork-child-mask-and-pending", WIFEXITED(st) && WEXITSTATUS(st) == 0);
    check("vfork-parent-pending-own", pending(SIGUSR1) && !pending(SIGUSR2));

    /* exec in this process: USR1 pending and blocked across execve. */
    fflush(stdout);
    if (bad) {
        printf("FAIL
");
        return 1;
    }
    execl("/proc/self/exe", argv[0], "exec-child", (char *)0);
    return 127;
}
