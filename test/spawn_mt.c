/* spawn_mt [threads] [seconds] [churn] [trap]: threads (4) keep starting /bin/true with posix_spawn (a vfork-like
 * clone) for seconds (3), as Java's process launcher does from several threads. Every child must exit 0. Prints
 * "spawned N" and "PASS". churn adds what a JIT does meanwhile: two threads keep running a code page that another keeps
 * replacing (mremap over it), so DynamoRIO keeps deleting shared fragments that threads are still in. trap handles
 * SIGTERM, for a storm of it to the process group: a child it kills (glibc's posix_spawn child resets the handler) is
 * counted, not a failure. */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <sys/mman.h>
#include <pthread.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static volatile int bad, stop;
static volatile long spawned, killed, hits;
static int trap;
static void on_term(int s) { (void)s; __atomic_add_fetch(&hits, 1, __ATOMIC_RELAXED); }

static void *spawner(void *a) {
    (void)a;
    char *argv[] = {"true", 0};
    while (!stop) {
        pid_t pid = -12345; /* a sentinel: glibc stores the pid only when it returns 0 */
        int st = 0;
        errno = 0;
        int e = posix_spawn(&pid, "/bin/true", 0, 0, argv, environ);
        if (e != 0) {
            int en = errno, ws = 0;
            pid_t w = pid > 0 ? waitpid(pid, &ws, 0) : -2;
            /* 127: the child took glibc's fail path; 0: /bin/true ran and the error is spurious. */
            printf("FAIL tid %d: posix_spawn returned %d (errno %d), pid %d, reaped %d status %#x (exit %d)\n",
                   (int)gettid(), e, en, (int)pid, (int)w, ws, WIFEXITED(ws) ? WEXITSTATUS(ws) : -1);
            bad = 1;
            break;
        }
        pid_t w = waitpid(pid, &st, 0);
        if (trap && w == pid && WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM) {
            __atomic_add_fetch(&killed, 1, __ATOMIC_RELAXED);
            continue;
        }
        if (w != pid || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
            printf("FAIL child %d: waitpid %d (errno %d), status %#x\n", (int)pid, (int)w, w < 0 ? errno : 0, st);
            bad = 1;
            break;
        }
        __atomic_add_fetch(&spawned, 1, __ATOMIC_RELAXED);
    }
    return 0;
}

/* The churned page: f() spins a while, then returns its version. */
static unsigned char *page;
static volatile long calls, replaced;
static void code(unsigned char *p, unsigned v) {
    /* mov ecx, 2000; L: dec ecx; jnz L; mov eax, v; ret */
    unsigned char c[] = {0xb9, 0xd0, 0x07, 0, 0, 0xff, 0xc9, 0x75, 0xfc, 0xb8, 0, 0, 0, 0, 0xc3};
    memcpy(c + 10, &v, 4);
    memcpy(p, c, sizeof c);
}
static void *runner(void *a) {
    (void)a;
    while (!stop) {
        unsigned v = ((unsigned (*)(void))page)();
        if (v == 0 || v > (unsigned)replaced + 2) {
            printf("FAIL churned code returned %u, at most %ld written\n", v, replaced + 2);
            bad = 1;
            break;
        }
        __atomic_add_fetch(&calls, 1, __ATOMIC_RELAXED);
    }
    return 0;
}
static void *churner(void *a) {
    (void)a;
    for (unsigned v = 2; !stop; v++) {
        unsigned char *p = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) { bad = 1; break; }
        code(p, v);
        /* The page is replaced whole: a runner never sees it partly written or unmapped. */
        if (mremap(p, 4096, 4096, MREMAP_MAYMOVE | MREMAP_FIXED, page) == MAP_FAILED) { bad = 1; break; }
        replaced = v - 1;
        usleep(200);
    }
    return 0;
}

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 4, secs = argc > 2 ? atoi(argv[2]) : 3;
    int churn = 0, m = 0;
    for (int i = 3; i < argc; i++) {
        churn |= !strcmp(argv[i], "churn");
        trap |= !strcmp(argv[i], "trap");
    }
    if (trap) {
        struct sigaction sa = {0};
        sa.sa_handler = on_term;
        sa.sa_flags = SA_RESTART;
        sigaction(SIGTERM, &sa, 0);
    }
    pthread_t t[64], c[3];
    if (n > 64) n = 64;
    if (churn) {
        page = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (page == MAP_FAILED) return 2;
        code(page, 1);
        for (; m < 2; m++)
            if (pthread_create(&c[m], 0, runner, 0)) return 2;
        if (pthread_create(&c[m++], 0, churner, 0)) return 2;
    }
    for (int i = 0; i < n; i++)
        if (pthread_create(&t[i], 0, spawner, 0)) return 2;
    printf("ready\n");
    fflush(stdout);
    /* sleep() returns early for each handled signal. */
    for (time_t end = time(0) + secs; time(0) < end;) sleep(1);
    stop = 1;
    for (int i = 0; i < n; i++) pthread_join(t[i], 0);
    for (int i = 0; i < m; i++) pthread_join(c[i], 0);
    if (churn) printf("calls %ld replaced %ld\n", calls, replaced);
    if (trap) printf("signals %ld killed %ld\n", hits, killed);
    printf("spawned %ld\n%s\n", spawned, bad ? "FAILED" : "PASS");
    return bad;
}
