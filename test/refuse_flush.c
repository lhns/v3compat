// refuse_flush KIND [THREADS] [MS]: THREADS threads rewrite and call code in a page of their own (each write to code
// that ran is a flush under DynamoRIO) while, after MS ms, the main thread runs a form the client refuses. KIND form:
// rdpid (off the list: refused while its block is built) or bad (0x06, undecodable in 64-bit: refused from the SIGILL).
// Under the client it must exit 86, whatever flush is under way; natively rdpid runs or raises SIGILL, bad raises SIGILL.
#define _GNU_SOURCE
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static void *writer(void *arg) {
    (void)arg;
    unsigned char *p = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) exit(2);
    for (unsigned i = 0;; i++) {
        /* mov eax, i; ret: a new block every time, after a write into code that ran. */
        p[0] = 0xb8;
        memcpy(p + 1, &i, 4);
        p[5] = 0xc3;
        __builtin___clear_cache((char *)p, (char *)p + 6);
        ((int (*)(void))p)();
    }
    return 0;
}

int main(int argc, char **argv) {
    const char *kind = argc > 1 ? argv[1] : "rdpid";
    int n = argc > 2 ? atoi(argv[2]) : 8;
    long ms = argc > 3 ? atol(argv[3]) : 200;
    static const unsigned char rdpid[] = {0xf3, 0x0f, 0xc7, 0xf9, 0xc3}, bad[] = {0x06, 0xc3};
    const unsigned char *b = strcmp(kind, "bad") ? rdpid : bad;
    size_t len = strcmp(kind, "bad") ? sizeof rdpid : sizeof bad;
    unsigned char *code = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (code == MAP_FAILED) return 2;
    memcpy(code, b, len);
    if (mprotect(code, 4096, PROT_READ | PROT_EXEC)) return 2;
    pthread_t t;
    for (int i = 0; i < n; i++)
        if (pthread_create(&t, 0, writer, 0)) return 2;
    struct timespec d = {ms / 1000, (ms % 1000) * 1000000L};
    nanosleep(&d, 0);
    ((void (*)(void))code)();
    return 0;
}
