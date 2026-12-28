// Catches a crash inside a test, so that macOS shows no crash window. koe.sh loads it into the program with
// DYLD_INSERT_LIBRARIES. The app itself does not contain it, so a normal start has the normal window of macOS.
// On a crash it writes the signal and the stack to KL_CRASH, and the stacks of all threads to KL_CRASH.threads.
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static char file[1024], threads[1060], pid[16];
static char stack[256 * 1024];
static atomic_flag busy = ATOMIC_FLAG_INIT;
static const int signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGSYS};

static void crashed(int sig, siginfo_t *info, void *context) {
    // Another thread that also crashes waits for the end.
    if (atomic_flag_test_and_set(&busy)) for (;;) pause();
    // When something here hangs, the program ends with no report.
    signal(SIGALRM, SIG_DFL);
    sigset_t alarmed;
    sigemptyset(&alarmed);
    sigaddset(&alarmed, SIGALRM);
    pthread_sigmask(SIG_UNBLOCK, &alarmed, NULL);
    alarm(30);
    int out = open(file, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    char line[128];
    int n = snprintf(line, sizeof line, "CRASH: signal %d (%s), address %p\n", sig, sig < NSIG ? sys_signame[sig] : "?", info ? info->si_addr : NULL);
    write(out, line, n);
    // `sample` reads all threads from outside, also when this process holds the lock of malloc.
    char *args[] = {"/usr/bin/sample", pid, "1", "-mayDie", "-file", threads, NULL}, *none[] = {NULL};
    posix_spawn_file_actions_t quiet;
    posix_spawn_file_actions_init(&quiet);
    posix_spawn_file_actions_addopen(&quiet, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&quiet, 2, "/dev/null", O_WRONLY, 0);
    pid_t child;
    if (posix_spawn(&child, args[0], &quiet, NULL, args, none) == 0) waitpid(child, NULL, 0);
    void *frames[128];
    backtrace_symbols_fd(frames, backtrace(frames, 128), out);
    write(out, "END\n", 4);
    close(out);
    _exit(128 + sig);
}

__attribute__((constructor)) static void watch(void) {
    const char *path = getenv("KL_CRASH");
    // Programs that this one starts must not load it.
    unsetenv("DYLD_INSERT_LIBRARIES");
    if (!path || strlen(path) >= sizeof file) return;
    strcpy(file, path);
    snprintf(threads, sizeof threads, "%s.threads", file);
    snprintf(pid, sizeof pid, "%d", getpid());
    // The stack of its own is for a stack overflow of the main thread.
    stack_t own = {.ss_sp = stack, .ss_size = sizeof stack};
    sigaltstack(&own, NULL);
    struct sigaction action = {.sa_sigaction = crashed, .sa_flags = SA_SIGINFO | SA_ONSTACK};
    for (size_t i = 0; i < sizeof signals / sizeof *signals; i++) sigaction(signals[i], &action, NULL);
    // Tells koe.sh that the watch is on.
    char on[1060];
    snprintf(on, sizeof on, "%s.watch", file);
    close(open(on, O_WRONLY | O_CREAT, 0644));
}
