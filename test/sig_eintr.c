/* sig_eintr [ms]: a signal the app leaves at its default of being ignored (SIGCHLD) must not interrupt a blocking
 * syscall, as natively it is dropped when sent. Main blocks in each syscall below for ms (200) while a thread
 * tgkills it with SIGCHLD every 2 ms; each row must end as natively (no EINTR) within [ms, ms + 150]. sigsuspend and
 * pause end with a handled SIGUSR1 sent at ms: EINTR then, not before. semtimedop and a recv with SO_RCVTIMEO, whose
 * timeouts a restart would not keep, must only end within ms + 150, EINTR or not. "synch" sleeps while another thread maps, runs
 * and unmaps code (no signal of the app's). One line per row, "PASS" last. */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/futex.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <sys/sem.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long ms = 200;
static pid_t main_tid;
static volatile int storm, stop_storm, bad;
static int pfd[2];

static long now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static void *stormer(void *a) {
    (void)a;
    while (!stop_storm) {
        if (storm) syscall(SYS_tgkill, getpid(), main_tid, SIGCHLD);
        struct timespec d = {0, 2000000L};
        nanosleep(&d, 0);
    }
    return 0;
}

/* Sends sig to main after ms, or writes the pipe (sig 0). */
static int late_sig;
static void *late(void *a) {
    (void)a;
    struct timespec d = {ms / 1000, (ms % 1000) * 1000000L};
    nanosleep(&d, 0);
    if (late_sig) syscall(SYS_tgkill, getpid(), main_tid, late_sig);
    else if (write(pfd[1], "x", 1) != 1) bad = 1;
    return 0;
}

static void row(const char *name, long r, int err, long t0, int want_eintr) {
    long el = now_ms() - t0;
    /* want_eintr 2: only the bound. */
    int ok = want_eintr == 2 ? el <= ms + 150
                             : (want_eintr ? (r == -1 && err == EINTR) : !(r == -1 && err == EINTR)) && el >= ms - 5 &&
                                   el <= ms + 150;
    printf("%s r=%ld errno=%d %ldms %s\n", name, r, r == -1 ? err : 0, el, ok ? "ok" : "FAIL");
    if (!ok) bad = 1;
}

static void on_usr1(int s) { (void)s; }

static volatile int synch_stop;
static void *synch(void *a) {
    (void)a;
    static const unsigned char ret[] = {0xc3};
    while (!synch_stop) {
        void *p = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) return 0;
        memcpy(p, ret, 1);
        ((void (*)(void))p)();
        munmap(p, 4096);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1) ms = atol(argv[1]);
    main_tid = (pid_t)syscall(SYS_gettid);
    signal(SIGCHLD, SIG_DFL);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_usr1;
    sigaction(SIGUSR1, &sa, 0);
    if (pipe(pfd)) return 2;
    pthread_t st, lt;
    if (pthread_create(&st, 0, stormer, 0)) return 2;
    struct timespec d = {ms / 1000, (ms % 1000) * 1000000L}, rem;
    long t0, r;
#define ROW(name, call, want) do { storm = 1; t0 = now_ms(); r = (call); int e = errno; storm = 0; row(name, r, e, t0, want); } while (0)

    ROW("nanosleep", nanosleep(&d, 0), 0);
    ROW("nanosleep-rem", nanosleep(&d, &rem), 0);
    ROW("clock_nanosleep-rel", (errno = clock_nanosleep(CLOCK_MONOTONIC, 0, &d, 0)) ? -1 : 0, 0);
    {
        struct timespec abs;
        clock_gettime(CLOCK_MONOTONIC, &abs);
        abs.tv_sec += ms / 1000;
        abs.tv_nsec += (ms % 1000) * 1000000L;
        if (abs.tv_nsec >= 1000000000L) { abs.tv_sec++; abs.tv_nsec -= 1000000000L; }
        ROW("clock_nanosleep-abs", (errno = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &abs, 0)) ? -1 : 0, 0);
    }
    struct pollfd pf = {pfd[0], POLLIN, 0};
    ROW("poll", poll(&pf, 1, (int)ms), 0);
    struct timespec pt = d;
    ROW("ppoll", ppoll(&pf, 1, &pt, 0), 0);
    struct timeval tv = {ms / 1000, (ms % 1000) * 1000};
    ROW("select", select(0, 0, 0, 0, &tv), 0);
    pt = d;
    ROW("pselect", pselect(0, 0, 0, 0, &pt, 0), 0);
    int ep = epoll_create1(0);
    struct epoll_event ev;
    ROW("epoll_wait", epoll_wait(ep, &ev, 1, (int)ms), 0);
    int fw = 0;
    ROW("futex", syscall(SYS_futex, &fw, FUTEX_WAIT, 0, &d, 0, 0), 0);
    /* futex returns ETIMEDOUT: that is the native end, not EINTR. */
    int sem = semget(IPC_PRIVATE, 1, 0600);
    struct sembuf down = {0, -1, 0};
    ROW("semtimedop-bound", syscall(SYS_semtimedop, sem, &down, 1, &d), 2);
    semctl(sem, 0, IPC_RMID);
    int sp[2];
    struct timeval rt = {ms / 1000, (ms % 1000) * 1000};
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sp) || setsockopt(sp[0], SOL_SOCKET, SO_RCVTIMEO, &rt, sizeof rt)) return 2;
    ROW("recv-rcvtimeo-bound", recv(sp[0], &rt, 1, 0), 2);

    char c;
    late_sig = 0;
    pthread_create(&lt, 0, late, 0);
    ROW("read", read(pfd[0], &c, 1), 0);
    pthread_join(lt, 0);

    pid_t ch = fork();
    if (ch == 0) { nanosleep(&d, 0); _exit(0); }
    int stt;
    ROW("waitpid", waitpid(ch, &stt, 0), 0);

    sigset_t none;
    sigemptyset(&none);
    late_sig = SIGUSR1;
    pthread_create(&lt, 0, late, 0);
    ROW("sigsuspend", sigsuspend(&none), 1);
    pthread_join(lt, 0);
    pthread_create(&lt, 0, late, 0);
    ROW("pause", pause(), 1);
    pthread_join(lt, 0);

    pthread_t sy;
    pthread_create(&sy, 0, synch, 0);
    t0 = now_ms();
    r = nanosleep(&d, 0);
    {
        int e = errno;
        row("synch-nanosleep", r, e, t0, 0);
    }
    synch_stop = 1;
    pthread_join(sy, 0);

    stop_storm = 1;
    pthread_join(st, 0);
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
