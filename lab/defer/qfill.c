/* qfill MODE: every thread blocks SIGRTMIN+5; thread F queues it to the process until EAGAIN (the user's signal
 * queue full at RLIMIT_SIGPENDING; run under prlimit --sigpending=N).  Then main:
 *   exit:  exit_group(3).  Natively the process ends at once with status 3.
 *   flush: rewrites a code page that thread U executes (made writable, written, made read-only), waits until U sees it,
 *          then exit_group(3).
 * Prints the count queued. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

static volatile int full, useen;
static unsigned char *code;
static int queued;

static void *f_main(void *a) {
    (void)a;
    union sigval v = {.sival_int = 1};
    while (sigqueue(getpid(), SIGRTMIN + 5, v) == 0) queued++;
    full = 1;
    for (;;) pause();
    return 0;
}
static void *u_main(void *a) {
    (void)a;
    int (*f)(void) = (int (*)(void))code;
    for (;;)
        if (f() == 2) useen = 1;
    return 0;
}
static void emit(int v) { /* mov eax, v; ret */
    code[0] = 0xb8;
    memcpy(code + 1, &v, 4);
    code[5] = 0xc3;
}
int main(int argc, char **argv) {
    int flush = argc > 1 && !strcmp(argv[1], "flush");
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, SIGRTMIN + 5);
    pthread_sigmask(SIG_BLOCK, &m, 0); /* inherited by every thread */
    pthread_t f, u;
    if (flush) {
        code = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        emit(1);
        mprotect(code, 4096, PROT_READ | PROT_EXEC);
        pthread_create(&u, 0, u_main, 0);
    }
    pthread_create(&f, 0, f_main, 0);
    while (!full) usleep(1000);
    printf("queued %d\n", queued);
    fflush(stdout);
    if (flush) {
        mprotect(code, 4096, PROT_READ | PROT_WRITE | PROT_EXEC);
        emit(2);
        mprotect(code, 4096, PROT_READ | PROT_EXEC);
        while (!useen) usleep(1000);
        printf("flush seen\n");
        fflush(stdout);
    }
    syscall(SYS_exit_group, 3);
    return 0;
}
