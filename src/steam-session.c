#define _GNU_SOURCE
#include <dbus/dbus.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <unistd.h>

#define SERVICE "com.steampowered.SteamOSManager1"
#define OBJECT "/com/steampowered/SteamOSManager1"
#define INTERFACE SERVICE ".SessionManagement1"

enum { FAILED = -1, DESKTOP = -2 };
static volatile sig_atomic_t interrupted;

static void interrupt(int sig)
{
    interrupted = sig;
}

static int handle_call(DBusConnection *bus, DBusMessage *call)
{
    if (dbus_message_get_type(call) != DBUS_MESSAGE_TYPE_METHOD_CALL)
        return 0;

    const char *error = NULL;
    if (!dbus_message_has_path(call, OBJECT) ||
        !dbus_message_is_method_call(call, INTERFACE, "SwitchToDesktopMode"))
        error = DBUS_ERROR_UNKNOWN_METHOD;
    else if (!dbus_message_has_signature(call, ""))
        error = DBUS_ERROR_INVALID_ARGS;

    if (!dbus_message_get_no_reply(call)) {
        DBusMessage *reply = error ? dbus_message_new_error(call, error, "Unsupported call")
                                   : dbus_message_new_method_return(call);
        if (!reply)
            return FAILED;
        bool sent = dbus_connection_send(bus, reply, NULL);
        dbus_message_unref(reply);
        if (!sent)
            return FAILED;
        dbus_connection_flush(bus);
    }
    return error ? 0 : DESKTOP;
}

static int supervise(DBusConnection *bus, pid_t game)
{
    while (!interrupted && dbus_connection_get_is_connected(bus)) {
        // Keep the session leader's PID reserved until we signal its group.
        siginfo_t child = {0};
        if (waitid(P_ALL, 0, &child, WEXITED | WNOHANG | WNOWAIT) < 0) {
            if (errno == EINTR)
                continue;
            return FAILED;
        }
        if (child.si_pid == game)
            return child.si_code == CLD_EXITED ? child.si_status : 128 + child.si_status;
        if (child.si_pid) {
            waitpid(child.si_pid, NULL, WNOHANG);
            continue;
        }

        DBusMessage *message = dbus_connection_pop_message(bus);
        if (!message) {
            if (!dbus_connection_read_write(bus, 100))
                return FAILED;
            continue;
        }
        int result = handle_call(bus, message);
        dbus_message_unref(message);
        if (result)
            return result;
    }
    return FAILED;
}

// A launcher can fork into another session. As a subreaper we adopt those
// descendants too. waitpid verifies each PID is our own live, unreaped child;
// /proc/thread-self/children isn't enabled on all appliance kernels.
static void signal_children(pid_t game, int sig)
{
    DIR *proc = opendir("/proc");
    if (!proc)
        return;
    struct dirent *entry;
    while ((entry = readdir(proc))) {
        pid_t pid = atoi(entry->d_name);
        if (pid > 0 && waitpid(pid, NULL, WNOHANG) == 0 &&
            (sig == SIGKILL || getpgid(pid) != game))
            kill(pid, sig);
    }
    closedir(proc);
}

static bool end_session(pid_t game)
{
    kill(-game, SIGTERM);
    // Allow two seconds to exit, then one more to kill and reap stragglers.
    for (int step = 0; step < 150; step++) {
        bool adopted = step == 0;
        pid_t pid;
        while ((pid = waitpid(-1, NULL, WNOHANG)) > 0)
            adopted = true;
        if (pid < 0 && errno == ECHILD)
            return true;
        if (adopted || step >= 100)
            signal_children(game, step < 100 ? SIGTERM : SIGKILL);
        usleep(20000);
    }
    fputs("alpengleam-session: timed out stopping game session\n", stderr);
    return false;
}

static int run(DBusConnection *bus, char **command)
{
    pid_t game;
    posix_spawnattr_t attr;
    int error = posix_spawnattr_init(&attr);
    if (!error) {
        error = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
        if (!error)
            error = posix_spawnp(&game, command[0], NULL, &attr, command, environ);
        posix_spawnattr_destroy(&attr);
    }
    if (error) {
        fprintf(stderr, "alpengleam-session: %s: %s\n", command[0], strerror(error));
        return FAILED;
    }

    int result = supervise(bus, game);
    // Flush reaches the bus, not Steam. Give the in-session caller a chance
    // to receive its reply before sending SIGTERM to the entire group.
    if (result == DESKTOP)
        usleep(200000);
    if (!end_session(game) || !dbus_connection_read_write(bus, 0))
        return FAILED;
    return result;
}

int main(int argc, char **argv)
{
    bool report_switch = argc > 1 && !strcmp(argv[1], "--report-switch");
    int program = report_switch ? 2 : 1;
    if (argc <= program || !getuid() || getuid() != geteuid() || getgid() != getegid() ||
        !getenv("DBUS_SESSION_BUS_ADDRESS")) {
        fputs("Usage: alpengleam-session [--report-switch] PROGRAM [ARG ...] as a regular user on a session bus\n", stderr);
        return 1;
    }
    // The launcher reserves fd 3 for the switch receipt, never for games or the shell.
    if (report_switch && fcntl(3, F_SETFD, FD_CLOEXEC) < 0) {
        perror("alpengleam-session: switch receipt");
        return 1;
    }
    signal(SIGCHLD, SIG_DFL);
    signal(SIGINT, interrupt);
    signal(SIGTERM, interrupt);
    signal(SIGHUP, interrupt);
    if (prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0) < 0) {
        perror("alpengleam-session: subreaper");
        return 1;
    }

    DBusConnection *bus = dbus_bus_get_private(DBUS_BUS_SESSION, NULL);
    if (!bus) {
        fputs("alpengleam-session: cannot connect to session bus\n", stderr);
        return 1;
    }
    dbus_connection_set_exit_on_disconnect(bus, FALSE);
    int result = FAILED;
    if (dbus_bus_request_name(bus, SERVICE, DBUS_NAME_FLAG_DO_NOT_QUEUE, NULL) !=
        DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER)
        fputs("alpengleam-session: cannot acquire " SERVICE "\n", stderr);
    else if (!interrupted)
        result = run(bus, argv + program);
    dbus_connection_close(bus);
    dbus_connection_unref(bus);

    if (interrupted)
        return 128 + interrupted;
    if (result == DESKTOP) {
        // All game processes have stopped, so this supersedes any client exit code.
        if (report_switch && dprintf(3, "desktop\n") < 0)
            return 1;
        // Steam launched from the desktop already has a shell to return to.
        if (getenv("ALPENGLEAM_DESKTOP"))
            return 0;
        if (prctl(PR_SET_CHILD_SUBREAPER, 0, 0, 0, 0) < 0)
            return 1;
        execlp("alpengleam", "alpengleam", "desktop", (char *)NULL);
        perror("alpengleam-session: alpengleam desktop");
    }
    return result < 0 ? 1 : result;
}
