/* Minimal Linux AF_BLUETOOTH / BTPROTO_RFCOMM socket leaf for Blood.
 * Zero protocol logic, zero globals, zero heap allocations.
 * Returned file descriptor is exclusively owned by Blood `linear struct RfcommLink`. */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#ifndef AF_BLUETOOTH
#define AF_BLUETOOTH 31
#endif
#ifndef BTPROTO_RFCOMM
#define BTPROTO_RFCOMM 3
#endif

typedef struct {
    uint8_t b[6];
} bdaddr_t;

struct sockaddr_rc {
    sa_family_t rc_family;
    bdaddr_t    rc_bdaddr;
    uint8_t     rc_channel;
};

static int parse_bdaddr(const char *s, bdaddr_t *out) {
    unsigned int v[6];
    if (!s || sscanf(s, "%x:%x:%x:%x:%x:%x", &v[5], &v[4], &v[3], &v[2], &v[1], &v[0]) != 6) {
        return -1;
    }
    for (int i = 0; i < 6; ++i) {
        if (v[i] > 0xFFU) return -1;
        out->b[i] = (uint8_t)v[i];
    }
    return 0;
}

int32_t bt_rfcomm_connect(const uint8_t *addr_ptr, uint64_t addr_len, uint8_t channel, int32_t timeout_ms) {
    if (!addr_ptr || addr_len == 0 || addr_len >= 32) return -EINVAL;
    char abuf[32];
    memcpy(abuf, addr_ptr, (size_t)addr_len);
    abuf[addr_len] = '\0';

    struct sockaddr_rc rc;
    memset(&rc, 0, sizeof(rc));
    rc.rc_family = AF_BLUETOOTH;
    rc.rc_channel = channel;
    if (parse_bdaddr(abuf, &rc.rc_bdaddr) != 0) return -EINVAL;

    int fd = socket(AF_BLUETOOTH, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, BTPROTO_RFCOMM);
    if (fd < 0) return -errno;

    int r = connect(fd, (struct sockaddr *)&rc, sizeof(rc));
    if (r < 0) {
        if (errno != EINPROGRESS) {
            int err = errno;
            close(fd);
            return -err;
        }
        struct pollfd pfd = { .fd = fd, .events = POLLOUT };
        int pr = poll(&pfd, 1, timeout_ms > 0 ? timeout_ms : 2000);
        if (pr <= 0) {
            int err = (pr == 0) ? ETIMEDOUT : errno;
            close(fd);
            return -err;
        }
        int so_err = 0;
        socklen_t slen = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) != 0 || so_err != 0) {
            close(fd);
            return -(so_err ? so_err : EIO);
        }
    }
    return fd;
}

int32_t bt_rfcomm_send(int32_t fd, const uint8_t *buf, uint64_t len, int32_t timeout_ms) {
    if (fd < 0 || (!buf && len > 0)) return -EINVAL;
    uint64_t sent = 0;
    while (sent < len) {
        struct pollfd pfd = { .fd = fd, .events = POLLOUT };
        int pr = poll(&pfd, 1, timeout_ms > 0 ? timeout_ms : 1500);
        if (pr <= 0) return (pr == 0) ? -ETIMEDOUT : -errno;
        ssize_t n = send(fd, buf + sent, (size_t)(len - sent), MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN) continue;
            return -errno;
        }
        sent += (uint64_t)n;
    }
    return (int32_t)sent;
}

int32_t bt_rfcomm_recv(int32_t fd, uint8_t *buf, uint64_t cap, int32_t timeout_ms) {
    if (fd < 0 || !buf || cap == 0) return -EINVAL;
    struct pollfd pfd = { .fd = fd, .events = POLLIN };
    int pr = poll(&pfd, 1, timeout_ms >= 0 ? timeout_ms : 500);
    if (pr == 0) return -ETIMEDOUT;
    if (pr < 0) return -errno;
    ssize_t n = recv(fd, buf, (size_t)cap, 0);
    if (n < 0) return -errno;
    return (int32_t)n;
}

void bt_rfcomm_close(int32_t fd) {
    if (fd >= 0) close(fd);
}
