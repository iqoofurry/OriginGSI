/*
 * drop_uid — крошечный статический helper для контейнера OriginGSI.
 *
 * keystore2 штатно работает от uid keystore (1017) и обращается к KeyMint;
 * некоторые KeyMint HAL проверяют uid вызывающего. В контейнере нет init,
 * который сделал бы setuid, а busybox setuidgid есть не во всех сборках.
 *
 * Использование:
 *   drop_uid <uid> <gid> <program> [args...]
 *
 * Собирается без libc (только Linux syscalls), поэтому не зависит от
 * linker/Android API уровня:
 *   clang -target aarch64-linux-gnu -nostdlib -static -O2 \
 *         -fno-stack-protector -fno-builtin -ffreestanding \
 *         -fno-asynchronous-unwind-tables -Wl,-e,_start -Wl,--build-id=none \
 *         -o drop_uid drop_uid.c
 */
typedef unsigned long u64;

static long sys3(long n, long a, long b, long c) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    __asm__ volatile("svc #0"
                     : "+r"(x0)
                     : "r"(x8), "r"(x1), "r"(x2)
                     : "memory");
    return x0;
}

static long sys1(long n, long a) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8) : "memory");
    return x0;
}

static long parse_dec(const char *s) {
    long v = 0;
    while (*s >= '0' && *s <= '9') {
        v = v * 10 + (*s - '0');
        ++s;
    }
    return v;
}

void _start(void) {
    u64 *sp;
    __asm__ volatile("mov %0, sp" : "=r"(sp));
    long argc = (long)sp[0];
    char **argv = (char **)(sp + 1);

    if (argc < 4) {
        sys1(93, 2); /* exit(2) */
        for (;;) {}
    }

    long uid = parse_dec(argv[1]);
    long gid = parse_dec(argv[2]);
    char **envp = argv + argc + 1; /* argv[argc] == NULL, envp идёт следом */

    sys3(159, 0, 0, 0); /* setgroups(0, NULL) */
    sys1(144, gid);     /* setgid(gid) */
    sys1(146, uid);     /* setuid(uid) */

    sys3(221, (long)argv[3], (long)(argv + 3), (long)envp); /* execve */

    sys1(93, 127); /* exit(127) */
    for (;;) {}
}
