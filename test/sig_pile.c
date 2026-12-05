/* sig_pile SIG N [hold]: N real-time signals SIG queued at once to one thread. A child process stops this process, queues N
 * SIG to a spinning thread with rt_tgsigqueueinfo and continues it, so all N are pending when the thread next runs.
 * Natively the handler (SIG blocked while it runs) takes them one after another. Under DynamoRIO the suspend signal
 * (48) is unmasked and SA_NODEFER in DynamoRIO's handler, so the kernel may push all N frames at once on its
 * sigaltstack. Prints "count C of N"; exit 1 when they differ. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile int count, tid;
static void handler(int s) { (void)s; __atomic_add_fetch(&count, 1, __ATOMIC_SEQ_CST); }
static void sleep_ms(int ms) { struct timespec ts = {0, ms * 1000000L}; nanosleep(&ts, 0); }
static void *spin(void *a) {
    (void)a;
    __atomic_store_n(&tid, (int)syscall(SYS_gettid), __ATOMIC_SEQ_CST);
    for (volatile unsigned long i = 0;; i++) {}
    return 0;
}
static int stopped(pid_t p) {
    char path[64], buf[512];
    snprintf(path, sizeof path, "/proc/%d/stat", p);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    size_t n = fread(buf, 1, sizeof buf - 1, f);
    fclose(f);
    buf[n] = 0;
    char *c = strrchr(buf, ')');
    return c && c[2] == 'T';
}

int main(int argc, char **argv) {
    int sig = argc > 1 ? atoi(argv[1]) : 48, n = argc > 2 ? atoi(argv[2]) : 32;
    setvbuf(stdout, 0, _IONBF, 0);
    struct sigaction sa = {0};
    sa.sa_handler = handler;
    sigaction(sig, &sa, 0);
    /* The other threads block it, so only the spinner can take it. */
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, sig);
    pthread_t t;
    pthread_create(&t, 0, spin, 0);
    pthread_sigmask(SIG_BLOCK, &set, 0);
    while (!__atomic_load_n(&tid, __ATOMIC_SEQ_CST)) sleep_ms(1);
    sleep_ms(100);
    pid_t me = getpid(), child = fork();
    if (child == 0) {
        kill(me, SIGSTOP);
        while (!stopped(me)) sleep_ms(1);
        for (int i = 0; i < n; i++) {
            siginfo_t si;
            memset(&si, 0, sizeof si);
            si.si_signo = sig;
            si.si_code = SI_QUEUE;
            si.si_pid = me;
            si.si_value.sival_int = i;
            if (syscall(SYS_rt_tgsigqueueinfo, me, tid, sig, &si) != 0) perror("rt_tgsigqueueinfo");
        }
        kill(me, SIGCONT);
        _exit(0);
    }
    waitpid(child, 0, 0);
    for (int ms = 0; ms < 5000 && __atomic_load_n(&count, __ATOMIC_SEQ_CST) < n; ms++) sleep_ms(1);
    sleep_ms(100);
    int c = __atomic_load_n(&count, __ATOMIC_SEQ_CST);
    printf("count %d of %d\n", c, n);
    /* hold: stay alive when some never arrived, so the lab dumps the threads' state. */
    if (c != n && argc > 3 && !strcmp(argv[3], "hold")) {
        printf("stuck\n");
        for (;;) pause();
    }
    _exit(c != n);
}
