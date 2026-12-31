// Runs only inside the signed QEMU fixture, with the Steam user's permissions.
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/ntsync.h>
#include <linux/uinput.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "game device check failed: %s\n", #expr); return 1; } } while (0)

int main(void)
{
    // Consume the only token, then check that a second immediate wait times out.
    int nt = open("/dev/ntsync", O_RDONLY);
    CHECK(nt >= 0);
    struct ntsync_sem_args initial = {.count = 1, .max = 1};
    int sem = ioctl(nt, NTSYNC_IOC_CREATE_SEM, &initial);
    CHECK(sem >= 0);
    // Linux requires a nonzero owner even when no mutex is involved.
    struct ntsync_wait_args wait = {.objs = (uintptr_t)&sem, .count = 1, .index = UINT32_MAX, .owner = getpid()};
    CHECK(ioctl(nt, NTSYNC_IOC_WAIT_ANY, &wait) == 0 && wait.index == 0);
    CHECK(ioctl(nt, NTSYNC_IOC_WAIT_ANY, &wait) == -1 && errno == ETIMEDOUT);
    close(sem);
    close(nt);

    // Wait for eudev to classify the pad and grant access to its event node only.
    int pad = open("/dev/uinput", O_RDWR);
    CHECK(pad >= 0);
    CHECK(ioctl(pad, UI_SET_EVBIT, EV_KEY) == 0);
    CHECK(ioctl(pad, UI_SET_KEYBIT, BTN_SOUTH) == 0);
    CHECK(ioctl(pad, UI_SET_KEYBIT, BTN_EAST) == 0);
    struct uinput_setup setup = {.id.bustype = BUS_VIRTUAL, .name = "Alpengleam test pad"};
    CHECK(ioctl(pad, UI_DEV_SETUP, &setup) == 0);
    CHECK(ioctl(pad, UI_DEV_CREATE) == 0);
    char name[64], path[128];
    CHECK(ioctl(pad, UI_GET_SYSNAME(sizeof(name)), name) > 0);
    snprintf(path, sizeof(path), "/sys/devices/virtual/input/%s/event*", name);
    glob_t events = {0};
    CHECK(glob(path, 0, NULL, &events) == 0 && events.gl_pathc == 1);
    snprintf(path, sizeof(path), "/dev/input%s", strrchr(events.gl_pathv[0], '/'));
    globfree(&events);
    int input = -1;
    for (int i = 0; i < 250 && input < 0; i++) {
        input = open(path, O_RDONLY);
        if (input < 0)
            usleep(20000);
    }
    CHECK(input >= 0);
    for (int value = 1; value >= 0; value--) {
        struct input_event frame[] = {{.type = EV_KEY, .code = BTN_SOUTH, .value = value},
                                      {.type = EV_SYN, .code = SYN_REPORT}};
        CHECK(write(pad, frame, sizeof(frame)) == sizeof(frame));
        struct pollfd pollfd = {.fd = input, .events = POLLIN};
        CHECK(poll(&pollfd, 1, 3000) == 1);
        struct input_event received[2];
        CHECK(read(input, received, sizeof(received)) == sizeof(received));
        CHECK(received[0].type == EV_KEY && received[0].code == BTN_SOUTH && received[0].value == value);
        CHECK(received[1].type == EV_SYN && received[1].code == SYN_REPORT);
    }
    close(input);
    CHECK(ioctl(pad, UI_DEV_DESTROY) == 0);
    close(pad);
    puts("NTSYNC and virtual gamepad passed");
    return 0;
}
