/* exit_fault cap ms pre|post KIND: threads start and end (as in thread_exit.c) while one thread dies of KIND: pre at
 * ms/2, post 20 ms after main's go, main then _exiting with 3. KIND: segv (read of address 16), abrt (abort()), bus
 * (read past the end of a truncated memfd mapping), ill (ud2), fpe (integer divide by zero), ksegv (raise(SIGSEGV)).
 * Natively pre ends with the kind's signal and post with 3: under DynamoRIO the first thread to end the process must
 * decide how it ends, and nothing else may crash. */
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static int cap;
static volatile int live, created, failed;
static pthread_attr_t detached;
static void *worker(void *arg);

static int start(void *arg) {
    pthread_t t;
    int ok = 0;
    if (__atomic_add_fetch(&live, 1, __ATOMIC_RELAXED) <= cap) {
        ok = pthread_create(&t, &detached, worker, arg) == 0;
        __atomic_add_fetch(ok ? &created : &failed, 1, __ATOMIC_RELAXED);
    }
    if (!ok) __atomic_sub_fetch(&live, 1, __ATOMIC_RELAXED);
    return ok;
}

static void *worker(void *arg) {
    volatile int sink = 0;
    for (int i = 0; i < 200; i++) sink += i;
    if (arg) start(0);
    __atomic_sub_fetch(&live, 1, __ATOMIC_RELAXED);
    return 0;
}

static volatile int go, zero;
static const char *kind = "segv";
static volatile char *busmap;
static long ms;
static int pre;

static void *faulter(void *arg) {
    (void)arg;
    if (pre) {
        struct timespec h = {ms / 2000, (ms % 2000) * 500000L};
        nanosleep(&h, 0);
    } else {
        /* 20 ms after main's go: exit_group has ended us by then, natively and under DynamoRIO (at 1 ms main can
         * still be translating its path to exit_group: docs/plan.md). */
        while (!go) sched_yield();
        struct timespec h = {0, 20000000L};
        nanosleep(&h, 0);
    }
    if (!strcmp(kind, "abrt")) abort();
    if (!strcmp(kind, "bus")) return (void *)(long)busmap[0];
    if (!strcmp(kind, "ill")) __builtin_trap();
    if (!strcmp(kind, "fpe")) {
        int q, z = zero; /* idiv itself: gcc turns 1 / x into a compare */
        __asm__ volatile("cltd; idivl %2" : "=a"(q) : "a"(7), "r"(z) : "edx");
        return (void *)(long)q;
    }
    if (!strcmp(kind, "ksegv")) raise(SIGSEGV);
    return (void *)(long)*(volatile int *)16;
}

static void *spawner(void *arg) {
    (void)arg;
    for (;;)
        if (!start((void *)1)) sched_yield();
}

int main(int argc, char **argv) {
    pthread_t t;
    cap = argc > 1 ? atoi(argv[1]) : 64;
    ms = argc > 2 ? atoi(argv[2]) : 300;
    pre = argc > 3 && !strcmp(argv[3], "pre");
    if (argc > 4) kind = argv[4];
    struct timespec d = {ms / 1000, (ms % 1000) * 1000000L};
    int fd = memfd_create("te_sig", 0);
    if (fd < 0 || ftruncate(fd, 4096)) return 2;
    busmap = mmap(0, 4096, PROT_READ, MAP_SHARED, fd, 0);
    if (busmap == MAP_FAILED || ftruncate(fd, 0)) return 2;
    if (pthread_attr_init(&detached) || pthread_attr_setdetachstate(&detached, PTHREAD_CREATE_DETACHED)) return 2;
    for (int i = 0; i < 4; i++)
        if (pthread_create(&t, 0, spawner, 0)) return 2;
    if (pthread_create(&t, &detached, faulter, 0)) return 2;
    nanosleep(&d, 0);
    printf("created %d, failed %d\n", created, failed);
    fflush(stdout);
    go = 1;
    _exit(3);
}
