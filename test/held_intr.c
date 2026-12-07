/* held_intr read|accept [N]: every thread blocks 48; main sleeps in a pipe read() or an
 * accept() while a second thread sends N process-wide 48s, then wakes it.  Natively the
 * blocked 48s never end the syscall: it returns the byte or the connection, and
 * sigtimedwait then takes all N.  Exit 0 and PASS; 1 if the syscall failed, 3 if one was lost.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static int n = 200, fds[2], port;
static int use_accept;

static void *sender(void *a)
{
    (void)a;
    union sigval v = { 0 };
    usleep(50000);
    for (int i = 0; i < n; i++) {
        while (sigqueue(getpid(), 48, v) != 0)
            sched_yield();
        usleep(300); /* one at a time: DynamoRIO's loss in a burst is apart */
    }
    usleep(100000);
    if (use_accept) {
        int c = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons(port) };
        sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (connect(c, (struct sockaddr *)&sa, sizeof(sa)) != 0)
            perror("connect");
        usleep(100000);
        close(c);
    } else {
        if (write(fds[1], "x", 1) != 1)
            perror("write");
    }
    return 0;
}

int main(int argc, char **argv)
{
    use_accept = argc > 1 && strcmp(argv[1], "accept") == 0;
    if (argc > 2)
        n = atoi(argv[2]);
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, 48);
    pthread_sigmask(SIG_BLOCK, &s, NULL);
    int l = -1;
    if (use_accept) {
        l = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in sa = { .sin_family = AF_INET };
        sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        socklen_t len = sizeof(sa);
        if (bind(l, (struct sockaddr *)&sa, sizeof(sa)) != 0 || listen(l, 1) != 0 ||
            getsockname(l, (struct sockaddr *)&sa, &len) != 0) {
            perror("listen");
            return 2;
        }
        port = ntohs(sa.sin_port);
    } else if (pipe(fds) != 0)
        return 2;
    pthread_t t;
    pthread_create(&t, NULL, sender, NULL);
    long r;
    char c;
    if (use_accept)
        r = accept(l, NULL, NULL);
    else
        r = read(fds[0], &c, 1);
    int err = errno;
    pthread_join(t, NULL);
    struct timespec to = { 2, 0 };
    int got = 0;
    while (sigtimedwait(&s, NULL, &to) == 48)
        got++;
    int ok = r >= 0 && got == n;
    printf("%s %s r=%ld%s%s got %d of %d\n", ok ? "PASS" : "FAIL", argv[1] ? argv[1] : "read",
           r, r < 0 ? " " : "", r < 0 ? strerror(err) : "", got, n);
    /* 1: the syscall ended early (EINTR); 3: an instance lost (DynamoRIO's receive-time
     * drop, apart). */
    return ok ? 0 : r < 0 ? 1 : 3;
}
