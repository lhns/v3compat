/* rt_fatal_fullq [VARIANT]: an application dies of a real-time signal while its signal queue is full; the parent must
 * see WIFSIGNALED with that signal, not a normal exit with 128+sig. A send of a queued RT signal (tgkill,
 * rt_tgsigqueueinfo) fails with EAGAIN at a full RLIMIT_SIGPENDING queue; kill() and SI_USER sends get through.
 * VARIANT: main (default: the main thread kills the process), thread (a second thread does), tgkill (the signal is
 * queued to a thread with tgkill before the queue is filled, and delivered after), all (each in turn).
 * "PASS" as the last line. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define FILL (SIGRTMIN + 5)
#define FATAL (SIGRTMIN + 7)

static void fill_queue(void) {
    union sigval v = {0};
    int n = 0;
    while (sigqueue(getpid(), FILL, v) == 0 && n < 100000) n++;
    if (errno != EAGAIN) {
        printf("child: queue filled with %d signals, errno %d\n", n, errno);
        _exit(2);
    }
}

static void *thread_kill(void *a) {
    sigset_t s;
    (void)a;
    sigemptyset(&s);
    sigaddset(&s, FATAL);
    pthread_sigmask(SIG_UNBLOCK, &s, 0);
    kill(getpid(), FATAL);
    for (;;) pause();
}

static void child(const char *variant) {
    sigset_t all, fill;
    struct rlimit lim, core = {0, 0};
    getrlimit(RLIMIT_SIGPENDING, &lim);
    lim.rlim_cur = 8;
    setrlimit(RLIMIT_SIGPENDING, &lim);
    setrlimit(RLIMIT_CORE, &core);
    sigfillset(&all);
    sigdelset(&all, SIGALRM); /* the child's watchdog */
    alarm(30);
    sigprocmask(SIG_BLOCK, &all, 0); /* new threads inherit it */
    signal(FATAL, SIG_DFL);
    sigemptyset(&fill);
    sigaddset(&fill, FATAL);
    if (!strcmp(variant, "tgkill")) {
        /* Queued before the queue is full; the kernel delivers it on unblocking, when the queue is still full. */
        if (syscall(SYS_tgkill, getpid(), syscall(SYS_gettid), FATAL) != 0) {
            printf("child: tgkill failed, errno %d\n", errno);
            _exit(2);
        }
        fill_queue();
        sigprocmask(SIG_UNBLOCK, &fill, 0);
        for (;;) pause();
    }
    fill_queue();
    if (!strcmp(variant, "thread")) {
        pthread_t t;
        pthread_create(&t, 0, thread_kill, 0); /* the main thread stays blocked: the second takes the signal */
        for (;;) pause();
    }
    sigprocmask(SIG_UNBLOCK, &fill, 0);
    kill(getpid(), FATAL);
    for (;;) pause();
}

static int run(const char *variant) {
    pid_t c = fork();
    if (c == 0) {
        child(variant);
        _exit(3);
    }
    int st = 0;
    waitpid(c, &st, 0);
    int ok = WIFSIGNALED(st) && WTERMSIG(st) == FATAL;
    printf("%s %s: status %#x%s\n", ok ? "ok" : "FAIL", variant, st,
           WIFEXITED(st) ? " (exited)" : WIFSIGNALED(st) ? " (signaled)" : "");
    return !ok;
}

int main(int argc, char **argv) {
    const char *v = argc > 1 ? argv[1] : "main";
    int bad = 0;
    alarm(60);
    if (!strcmp(v, "all")) {
        bad |= run("main");
        bad |= run("thread");
        bad |= run("tgkill");
    } else {
        bad = run(v);
    }
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
