#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
#include <x86gprintrin.h>

/* Do not guess experimental syscall numbers: other kernels may reuse them. */
#if !defined(__NR_uintr_register_handler) || !defined(__NR_uintr_unregister_handler) || \
    !defined(__NR_uintr_create_fd) || !defined(__NR_uintr_register_sender) || \
    !defined(__NR_uintr_unregister_sender)
#error "UINTR syscall definitions are absent from the system headers"
#endif

static volatile sig_atomic_t received;
static int interrupt_fd;

static void __attribute__((interrupt)) handler(struct __uintr_frame *frame,
                                                unsigned long long vector) {
    (void)frame;
    (void)vector;
    received = 1;
}

static void *sender(void *unused) {
    (void)unused;
    long index = syscall(__NR_uintr_register_sender, interrupt_fd, 0);
    if (index < 0) {
        perror("uintr_register_sender");
        return (void *)1;
    }
    _senduipi((unsigned long long)index);
    if (syscall(__NR_uintr_unregister_sender, index, 0) < 0)
        perror("uintr_unregister_sender");
    return NULL;
}

int main(void) {
    pthread_t thread;
    void *sender_result;
    if (syscall(__NR_uintr_register_handler, handler, 0) < 0) {
        perror("uintr_register_handler");
        return 1;
    }
    interrupt_fd = (int)syscall(__NR_uintr_create_fd, 0, 0);
    if (interrupt_fd < 0) {
        perror("uintr_create_fd");
        syscall(__NR_uintr_unregister_handler, 0);
        return 1;
    }
    _stui();
    int error = pthread_create(&thread, NULL, sender, NULL);
    if (error) {
        errno = error;
        perror("pthread_create");
        return 1;
    }
    pthread_join(thread, &sender_result);
    struct timespec pause = {.tv_sec = 0, .tv_nsec = 1000000};
    for (int i = 0; i < 1000 && !received; i++) nanosleep(&pause, NULL);
    _clui();
    close(interrupt_fd);
    if (syscall(__NR_uintr_unregister_handler, 0) < 0)
        perror("uintr_unregister_handler");
    if (sender_result || !received) {
        puts("FAIL: interrupt delivery not observed");
        return 1;
    }
    puts("PASS: user interrupt handler ran");
    return 0;
}
