/* spawn_mt [threads] [seconds]: threads (4) keep starting /bin/true with posix_spawn (a vfork-like clone) for seconds
 * (3), as Java's process launcher does from several threads. Every child must exit 0. Prints "spawned N" and "PASS". */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static volatile int bad, stop;
static volatile long spawned;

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
        if (w != pid || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
            printf("FAIL child %d: waitpid %d (errno %d), status %#x\n", (int)pid, (int)w, w < 0 ? errno : 0, st);
            bad = 1;
            break;
        }
        __atomic_add_fetch(&spawned, 1, __ATOMIC_RELAXED);
    }
    return 0;
}

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 4, secs = argc > 2 ? atoi(argv[2]) : 3;
    pthread_t t[64];
    if (n > 64) n = 64;
    for (int i = 0; i < n; i++)
        if (pthread_create(&t[i], 0, spawner, 0)) return 2;
    sleep(secs);
    stop = 1;
    for (int i = 0; i < n; i++) pthread_join(t[i], 0);
    printf("spawned %ld\n%s\n", spawned, bad ? "FAILED" : "PASS");
    return bad;
}
