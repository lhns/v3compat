/* R1 carrier probe: a per-thread POSIX timer (SIGEV_THREAD_ID), created with room,
 * armed by another thread at a full RLIMIT_SIGPENDING queue.  Does it get through,
 * and with what info?  Signals are blocked in all threads and read with the raw
 * rt_sigtimedwait.
 */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define FILLSIG (SIGRTMIN + 5)
static pid_t pid, t1;
static volatile int go, done;

static int fill(void)
{
    siginfo_t si;
    memset(&si, 0, sizeof(si));
    si.si_signo = FILLSIG;
    si.si_code = SI_QUEUE;
    int n = 0;
    while (syscall(SYS_rt_tgsigqueueinfo, pid, gettid(), FILLSIG, &si) == 0)
        n++;
    return n;
}
static void drain(void)
{
    sigset_t s;
    siginfo_t si;
    struct timespec z = { 0, 0 };
    sigemptyset(&s);
    sigaddset(&s, FILLSIG);
    while (syscall(SYS_rt_sigtimedwait, &s, &si, &z, 8) == FILLSIG)
        ;
}
static int wsig;
static void *thread1(void *a)
{
    t1 = gettid();
    for (;;) {
        while (!go)
            usleep(100);
        go = 0;
        sigset_t s;
        siginfo_t si;
        struct timespec z = { 0, 0 };
        sigemptyset(&s);
        sigaddset(&s, wsig);
        int n = 0;
        while (syscall(SYS_rt_sigtimedwait, &s, &si, &z, 8) == wsig) {
            n++;
            printf("    t1 sig %d #%d code=%d timerid=%d overrun=%d value=0x%x\n", wsig, n,
                   si.si_code, si.si_timerid, si.si_overrun,
                   si.si_value.sival_int);
        }
        if (n == 0)
            printf("    t1 sig %d: none\n", wsig);
        done = 1;
    }
    return a;
}
static void t1_read(int sig)
{
    wsig = sig;
    done = 0;
    go = 1;
    while (!done)
        usleep(100);
}
static long mktimer(int sig, pid_t tid, int cookie, int *id)
{
    struct sigevent ev;
    memset(&ev, 0, sizeof(ev));
    ev.sigev_notify = SIGEV_THREAD_ID;
    ev.sigev_signo = sig;
    ev.sigev_value.sival_int = cookie;
    ev._sigev_un._tid = tid;
    return syscall(SYS_timer_create, CLOCK_MONOTONIC, &ev, id);
}
static void arm(int id)
{
    struct itimerspec it;
    memset(&it, 0, sizeof(it));
    it.it_value.tv_nsec = 1;
    syscall(SYS_timer_settime, id, 0, &it, NULL);
    usleep(2000);
}

int main(void)
{
    sigset_t all;
    sigfillset(&all);
    sigprocmask(SIG_BLOCK, &all, NULL);
    pid = getpid();
    pthread_t th;
    pthread_create(&th, NULL, thread1, NULL);
    while (!t1)
        usleep(100);
    int base = fill();
    drain();
    printf("fill with no timer: %d\n", base);
    int sigs[2] = { 48, SIGSTKFLT };
    for (int k = 0; k < 2; k++) {
        int sig = sigs[k], id = -1;
        long r = mktimer(sig, t1, 0xc0de0000 + sig, &id);
        printf("sig %d: timer_create with room -> %ld id=%d\n", sig, r, id);
        int n = fill();
        printf("  fill with the timer: %d (no timer: %d)\n", n, base);
        arm(id);
        printf("  armed once at full:\n");
        t1_read(sig);
        arm(id);
        arm(id);
        arm(id);
        printf("  armed 3 times at full before the read:\n");
        t1_read(sig);
        int id2 = -1;
        r = mktimer(sig, t1, 1, &id2);
        printf("  second timer_create at full -> %ld\n", r);
        if (r == 0)
            syscall(SYS_timer_delete, id2);
        drain();
        syscall(SYS_timer_delete, id);
    }
    /* A timer aimed at a thread that has exited. */
    pid_t dead = 0;
    {
        pthread_t t2;
        static pid_t tid2;
        void *f(void *a)
        {
            tid2 = gettid();
            return a;
        }
        pthread_create(&t2, NULL, f, NULL);
        pthread_join(t2, NULL);
        dead = tid2;
    }
    int id3 = -1;
    long r = mktimer(SIGSTKFLT, dead, 3, &id3);
    printf("timer_create for an exited thread -> %ld (ESRCH expected)\n", r);
    return 0;
}
