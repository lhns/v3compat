/* A signal that arrives just before a thread starts a blocking syscall must still reach
 * its handler: natively the kernel ends the syscall with EINTR when a signal is pending
 * before it sleeps.  The app side (run under DynamoRIO) has five sleepers, one in futex, one in ppoll, one in sigsuspend,
 * one in nanosleep and one in a pipe read, with a SA_RESTART handler that counts its calls
 * in shared memory.  The sender side (run natively, as a separate process: a sender under
 * DynamoRIO is too slow to hit the window) sends a thread-directed signal as soon as the
 * last was acked, after a random 0-39 us, the same sleeper again and again (it is on its way back to its syscall).  A wait over 1 s
 * for an ack is a hang.
 *   syswin app SHMFILE [nodefer]  exits 0 when the sender is done, 1 if it saw a hang; nodefer:
 *                                 SA_NODEFER, the signal is not blocked in its handler
 *   syswin send PID SHMFILE N   N rounds of the sleepers; PID 0 is the app's own (from the shared file)
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <poll.h>
#include <fcntl.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define NSLEEP 5

typedef struct {
    int acks;
    int ready; /* sleepers started */
    int done;
    int hang;
    int pid; /* the app's, for a sender that is not its parent */
    int tids[NSLEEP];
} shared_t;

static shared_t *shm;
static int futex_word;
static int pipefd[2];

static shared_t *
map_shm(const char *path, int create)
{
    int fd = open(path, O_RDWR | (create ? O_CREAT : 0), 0600);
    void *p;
    if (fd < 0)
        return NULL;
    if (create && ftruncate(fd, 4096) != 0)
        return NULL;
    p = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    return p == MAP_FAILED ? NULL : p;
}

static void
handler(int sig)
{
    __atomic_add_fetch(&shm->acks, 1, __ATOMIC_SEQ_CST);
}

static void *
sleeper(void *arg)
{
    long kind = (long)arg;
    shm->tids[kind] = syscall(SYS_gettid);
    __atomic_add_fetch(&shm->ready, 1, __ATOMIC_SEQ_CST);
    for (;;) {
        if (kind == 0)
            syscall(SYS_futex, &futex_word, FUTEX_WAIT_PRIVATE, 0, NULL, NULL, 0);
        else if (kind == 1) {
            struct timespec ts = { 3600, 0 };
            nanosleep(&ts, NULL);
        } else if (kind == 2) {
            char c;
            if (read(pipefd[0], &c, 1) < 0 && errno != EINTR)
                return NULL;
        } else if (kind == 3) {
            /* ppoll and sigsuspend: DynamoRIO handles their signal masks itself, so
             * they are not ignorable syscalls and take another path in dispatch. */
            sigset_t none;
            sigemptyset(&none);
            ppoll(NULL, 0, NULL, &none);
        } else {
            sigset_t none;
            sigemptyset(&none);
            sigsuspend(&none);
        }
    }
    return NULL;
}

static long
now_ns(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000000L + t.tv_nsec;
}

int
main(int argc, char **argv)
{
    pthread_t th[NSLEEP];
    if (argc >= 3 && strcmp(argv[1], "app") == 0) {
        struct sigaction sa;
        long t0 = now_ns();
        shm = map_shm(argv[2], 1);
        if (shm == NULL || pipe(pipefd) != 0)
            return 2;
        memset(&sa, 0, sizeof(sa));
        sa.sa_handler = handler;
        sa.sa_flags = SA_RESTART | (argc > 3 ? SA_NODEFER : 0);
        sigaction(SIGUSR1, &sa, NULL);
        shm->pid = getpid();
        for (long i = 0; i < NSLEEP; i++)
            pthread_create(&th[i], NULL, sleeper, (void *)i);
        while (!__atomic_load_n(&shm->done, __ATOMIC_SEQ_CST)) {
            usleep(1000);
            if (now_ns() - t0 > 300000000000L)
                return 3;
        }
        if (shm->hang && getenv("SYSWIN_KEEP"))
            pause();
        printf("%s: %d signals acked\n", shm->hang ? "HANG" : "ok", shm->acks);
        return shm->hang ? 1 : 0;
    }
    if (argc >= 5 && strcmp(argv[1], "send") == 0) {
        pid_t pid = atoi(argv[2]);
        int rounds = atoi(argv[4]);
        long t0 = now_ns();
        srand(getpid());
        while ((shm = map_shm(argv[3], 0)) == NULL || shm->ready < NSLEEP) {
            usleep(10000);
            if (now_ns() - t0 > 60000000000L)
                return 2;
        }
        usleep(200000);
        if (!pid)
            pid = shm->pid;
        int only = getenv("SW_ONLY") ? atoi(getenv("SW_ONLY")) : -1;
        for (int n = 0; n < rounds * (only >= 0 ? 1 : NSLEEP); n++) {
            int who = only >= 0 ? only : n / rounds;
            int want = __atomic_load_n(&shm->acks, __ATOMIC_SEQ_CST) + 1;
            long d = rand() % (getenv("SW_D") ? atoi(getenv("SW_D")) : 40), s, w;
            /* the pause after the last ack: where the sleeper is on its way back */
            for (s = now_ns(); now_ns() - s < d * 1000L;)
                ;
            syscall(SYS_tgkill, pid, shm->tids[who], SIGUSR1);
            for (w = now_ns(); __atomic_load_n(&shm->acks, __ATOMIC_SEQ_CST) < want;)
                if (now_ns() - w > 1000000000L) {
                    printf("HANG at signal %d (sleeper %d)\n", n, who);
                    shm->hang = 1;
                    shm->done = 1;
                    return 1;
                }
        }
        shm->done = 1;
        printf("sent %d\n", rounds * NSLEEP);
        return 0;
    }
    fprintf(stderr, "usage: syswin app SHM | syswin send PID SHM ROUNDS\n");
    return 2;
}
