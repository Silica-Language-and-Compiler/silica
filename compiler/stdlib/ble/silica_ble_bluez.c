/*
   Copyright 2026 COPYRIGHT-HOLDER-PLACEHOLDER (to be decided before this is merged)

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
*/

/* The Fifi wrapper under the hosted (:ble_gatt) carrier on Linux (transport_ble_plan.md stage 11): the same C ABI as
   compiler/stdlib/ble/silica_ble.m (CoreBluetooth on macOS), so dangerous_ble and dangerous_ble_gatt_carrier drive it
   unchanged and silica_ble_wrapper.meta describes it. Built with the system C compiler (-D_GNU_SOURCE) into
   libsilica_ble.a; nothing else is linked.

   Route. The Bluetooth host on a Linux machine is bluetoothd (BlueZ). It owns the adapter's GATT server, its
   advertising and its scanning, so a program reaches the adapter through bluetoothd's D-Bus interfaces
   (org.bluez.GattManager1, LEAdvertisingManager1, Adapter1, Device1, GattCharacteristic1), as any BlueZ application
   does. The D-Bus wire protocol is written here (the freedesktop D-Bus specification: a Unix socket to the system bus,
   SASL EXTERNAL, little-endian marshalling); no D-Bus library is linked. bluetoothd is a separate process reached over
   IPC, so none of its code is linked into the program.

   A session is one GATT link in one role, with its own bus connection and a reader thread that takes every message
   from the bus: replies wake the caller waiting for them, signals and bluetoothd's calls to the session's objects
   change the session's state. A central session has a second thread that finds, connects to and sets up the peer.
   Every wrapper call is bounded by a timeout in milliseconds and waits on a condition the threads signal, as in the
   macOS wrapper.

   Result conventions (as silica_ble.m): { tag, value, error_code } with tag 0 = ok, 1 = error, 2 = timeout, 3 = link
   down. Error codes: 1 no free session, 2 bad role, 3 no such session, 4 segment empty or longer than the link's mtu,
   5 the peer refused the write, 6 bad UUID text, 7 bluetoothd refused the service, the advertisement or the scan, and
   for silica_ble_open, as CBManagerState on macOS: 1002 unsupported (no system bus, no bluetoothd or no adapter), 1003
   unauthorized (the bus refused the call), 1004 powered off.

   Roles: 0 central (scans for the service, connects, subscribes), 1 peripheral (publishes and advertises the service,
   waits for a subscriber).

   Service. As on macOS: the service UUID given at open (4, 8 or 36 hexadecimal characters, or empty for the Nordic UART
   Service); as peripheral the characteristic the central writes ("rx") is the service UUID plus 1 in its first group,
   Write (with response) only, and the one indicated to the central ("tx") is plus 2, Indicate only. As central the
   characteristics are found by their properties: the first that can be written is rx, the first that indicates or
   notifies is tx.

   The link is up for a central when it has subscribed to tx; for a peripheral when a central has subscribed to tx
   (bluetoothd's StartNotify). A peripheral's link ends at the unsubscription (StopNotify, which bluetoothd also sends
   when the central disconnects) or when the device that wrote to it disconnects. A segment sent as peripheral is
   accepted when the central confirms the indication (bluetoothd's Confirm). The mtu is 20 until bluetoothd reports the
   negotiated ATT_MTU (a central reads the characteristic's MTU property; a peripheral learns it from the first write).

   Sessions live in a fixed table of four, as in the macOS wrapper; each session's memory is its own slot.

   SILICA_BLE_TRACE=1 prints each event on stderr. */

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

typedef struct silica_ble_tagged {
    int64_t tag;
    int64_t value;
    int64_t error_code;
} silica_ble_tagged;

typedef struct silica_ble_bytes {
    int64_t tag;
    const uint8_t *text_ptr;
    uint64_t text_len;
    int64_t error_code;
} silica_ble_bytes;

enum { PHASE_STARTING = 0, PHASE_SEEKING = 1, PHASE_UP = 2, PHASE_CLOSED = 3, PHASE_TIMEOUT = 4, PHASE_FAULT = 5 };

#define SILICA_BLE_BUF 1024
#define SILICA_BLE_SESSIONS 4
#define SEG_MAX 512
#define INBOX_SLOTS 64
#define PENDING_SLOTS 8
#define REJECTED_SLOTS 16
#define PATH_MAX_LEN 192

static const char kDefaultService[] = "6e400001-b5a3-f393-e0a9-e50e24dcca9e";

static __thread uint8_t silica_ble_rx[SILICA_BLE_BUF];
static __thread uint64_t silica_ble_rx_len = 0;
static __thread int64_t silica_ble_arg_a = 0;
static __thread int64_t silica_ble_arg_b = 0;

static silica_ble_tagged ok(int64_t v) { silica_ble_tagged r = {0, v, 0}; return r; }
static silica_ble_tagged err(int64_t code) { silica_ble_tagged r = {1, 0, code}; return r; }
static silica_ble_tagged timed_out(void) { silica_ble_tagged r = {2, 0, 0}; return r; }
static silica_ble_tagged down(void) { silica_ble_tagged r = {3, 0, 0}; return r; }

static void trace(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void trace(const char *fmt, ...) {
    if (getenv("SILICA_BLE_TRACE") == NULL) return;
    va_list ap;
    va_start(ap, fmt);
    fputs("ble: ", stderr);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

/* ---- time --------------------------------------------------------------------------------------- */

static struct timespec deadline_in(int64_t timeout_ms) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    if (timeout_ms < 0) timeout_ms = 0;
    t.tv_sec += timeout_ms / 1000;
    t.tv_nsec += (long)(timeout_ms % 1000) * 1000000L;
    if (t.tv_nsec >= 1000000000L) { t.tv_sec += 1; t.tv_nsec -= 1000000000L; }
    return t;
}

static int64_t ms_left(struct timespec until) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    int64_t ms = (int64_t)(until.tv_sec - now.tv_sec) * 1000 + (until.tv_nsec - now.tv_nsec) / 1000000L;
    return ms < 0 ? 0 : ms;
}

/* ---- marshalling -------------------------------------------------------------------------------- */

typedef struct buf {
    uint8_t *p;
    size_t len, cap;
    int oom;
} buf;

static void b_reserve(buf *b, size_t more) {
    if (b->oom) return;
    if (b->len + more <= b->cap) return;
    size_t cap = b->cap ? b->cap : 256;
    while (cap < b->len + more) cap *= 2;
    uint8_t *p = (uint8_t *)realloc(b->p, cap);
    if (p == NULL) { b->oom = 1; return; }
    b->p = p;
    b->cap = cap;
}

static void b_put(buf *b, const void *data, size_t n) {
    b_reserve(b, n);
    if (b->oom) return;
    memcpy(b->p + b->len, data, n);
    b->len += n;
}

static void b_align(buf *b, size_t a) {
    static const uint8_t zeros[8] = {0};
    size_t pad = (a - (b->len % a)) % a;
    b_put(b, zeros, pad);
}

static void b_u8(buf *b, uint8_t v) { b_put(b, &v, 1); }
static void b_u32(buf *b, uint32_t v) { b_align(b, 4); b_put(b, &v, 4); }
static void b_str(buf *b, const char *s) {
    uint32_t n = (uint32_t)strlen(s);
    b_u32(b, n);
    b_put(b, s, n + 1);
}
static void b_sig(buf *b, const char *s) {
    uint8_t n = (uint8_t)strlen(s);
    b_u8(b, n);
    b_put(b, s, (size_t)n + 1);
}
static void b_bool(buf *b, int v) { b_u32(b, v ? 1u : 0u); }

/* An array: its length is filled in by b_array_close; elem_align is the element type's alignment. */
typedef struct arr { size_t len_at, start; } arr;
static arr b_array_open(buf *b, size_t elem_align) {
    arr a;
    b_u32(b, 0);
    a.len_at = b->len - 4;
    b_align(b, elem_align);
    a.start = b->len;
    return a;
}
static void b_array_close(buf *b, arr a) {
    if (b->oom) return;
    uint32_t n = (uint32_t)(b->len - a.start);
    memcpy(b->p + a.len_at, &n, 4);
}

/* Dictionary entries of a{sv}. */
static void prop_s(buf *b, const char *key, const char *v) { b_align(b, 8); b_str(b, key); b_sig(b, "s"); b_str(b, v); }
static void prop_o(buf *b, const char *key, const char *v) { b_align(b, 8); b_str(b, key); b_sig(b, "o"); b_str(b, v); }
static void prop_b(buf *b, const char *key, int v) { b_align(b, 8); b_str(b, key); b_sig(b, "b"); b_bool(b, v); }
static void prop_as(buf *b, const char *key, const char *sig, int n, const char *const *v) {
    b_align(b, 8);
    b_str(b, key);
    b_sig(b, sig);
    arr a = b_array_open(b, 4);
    for (int i = 0; i < n; i++) b_str(b, v[i]);
    b_array_close(b, a);
}

/* ---- unmarshalling ------------------------------------------------------------------------------ */

typedef struct cur {
    const uint8_t *p;
    size_t len, pos;
    int bad;
} cur;

static void c_align(cur *c, size_t a) {
    size_t np = (c->pos + a - 1) / a * a;
    if (np > c->len) { c->bad = 1; c->pos = c->len; return; }
    c->pos = np;
}
static int c_need(cur *c, size_t n) {
    if (c->bad || c->pos + n > c->len) { c->bad = 1; return 0; }
    return 1;
}
static uint8_t c_u8(cur *c) {
    if (!c_need(c, 1)) return 0;
    return c->p[c->pos++];
}
static uint16_t c_u16(cur *c) {
    c_align(c, 2);
    if (!c_need(c, 2)) return 0;
    uint16_t v;
    memcpy(&v, c->p + c->pos, 2);
    c->pos += 2;
    return v;
}
static uint32_t c_u32(cur *c) {
    c_align(c, 4);
    if (!c_need(c, 4)) return 0;
    uint32_t v;
    memcpy(&v, c->p + c->pos, 4);
    c->pos += 4;
    return v;
}
/* A string or object path, nul-terminated in place; "" when malformed. */
static const char *c_str(cur *c) {
    uint32_t n = c_u32(c);
    if (!c_need(c, (size_t)n + 1) || c->p[c->pos + n] != 0) { c->bad = 1; return ""; }
    const char *s = (const char *)(c->p + c->pos);
    c->pos += (size_t)n + 1;
    return s;
}
static const char *c_sig(cur *c) {
    uint8_t n = c_u8(c);
    if (!c_need(c, (size_t)n + 1) || c->p[c->pos + n] != 0) { c->bad = 1; return ""; }
    const char *s = (const char *)(c->p + c->pos);
    c->pos += (size_t)n + 1;
    return s;
}

static size_t align_of(char t) {
    switch (t) {
    case 'n': case 'q': return 2;
    case 'b': case 'i': case 'u': case 'h': case 's': case 'o': case 'a': return 4;
    case 'x': case 't': case 'd': case '(': case '{': return 8;
    default: return 1;
    }
}

/* Past one complete type in a signature. */
static const char *sig_next(const char *s) {
    if (*s == 0) return s;
    if (*s == 'a') return sig_next(s + 1);
    if (*s == '(' || *s == '{') {
        char close = *s == '(' ? ')' : '}';
        s++;
        while (*s && *s != close) s = sig_next(s);
        return *s ? s + 1 : s;
    }
    return s + 1;
}

static void c_skip(cur *c, const char **sig, int depth) {
    char t = **sig;
    if (t == 0 || depth > 32) { c->bad = 1; return; }
    (*sig)++;
    switch (t) {
    case 'y': c_u8(c); break;
    case 'n': case 'q': c_u16(c); break;
    case 'b': case 'i': case 'u': case 'h': c_u32(c); break;
    case 'x': case 't': case 'd': c_align(c, 8); if (c_need(c, 8)) c->pos += 8; break;
    case 's': case 'o': c_str(c); break;
    case 'g': c_sig(c); break;
    case 'v': { const char *vs = c_sig(c); c_skip(c, &vs, depth + 1); break; }
    case 'a': {
        uint32_t n = c_u32(c);
        c_align(c, align_of(**sig));
        if (c_need(c, n)) c->pos += n;
        *sig = sig_next(*sig);
        break;
    }
    case '(': case '{': {
        char close = t == '(' ? ')' : '}';
        c_align(c, 8);
        while (**sig && **sig != close && !c->bad) c_skip(c, sig, depth + 1);
        if (**sig == close) (*sig)++;
        break;
    }
    default: c->bad = 1; break;
    }
}

static void c_skip_one(cur *c, const char *sig) { const char *s = sig; c_skip(c, &s, 0); }

/* ---- messages ----------------------------------------------------------------------------------- */

enum { MSG_CALL = 1, MSG_RETURN = 2, MSG_ERROR = 3, MSG_SIGNAL = 4 };
#define FLAG_NO_REPLY 0x1

typedef struct msg {
    uint8_t type, flags;
    uint32_t serial, reply_serial;
    const char *path, *iface, *member, *error, *sender, *sig;
    const uint8_t *body;
    uint32_t body_len;
    uint8_t *raw;
} msg;

static void msg_free(msg *m) {
    if (m == NULL) return;
    free(m->raw);
    free(m);
}

static cur msg_body(const msg *m) { cur c = {m->body, m->body_len, 0, 0}; return c; }

/* ---- sessions ----------------------------------------------------------------------------------- */

typedef struct pending {
    uint32_t serial;
    int used, done;
    msg *reply;
} pending;

typedef struct chrc {
    char path[PATH_MAX_LEN];
    char uuid[40];
    char service[PATH_MAX_LEN];
    int can_write, can_write_cmd, can_indicate;
} chrc;

typedef struct session {
    int used;
    int fd;
    int role;
    int phase;
    int mtu;
    int closing;
    int dead;
    pthread_mutex_t mu;
    pthread_cond_t cv;
    pthread_mutex_t wmu;
    pthread_t reader, driver;
    int reader_started, driver_started;
    uint32_t next_serial;
    pending pend[PENDING_SLOTS];
    uint8_t inbox[INBOX_SLOTS][SEG_MAX];
    uint16_t inbox_len[INBOX_SLOTS];
    int in_head, in_count;
    char svc[40], rx_uuid[40], tx_uuid[40];
    char adapter[PATH_MAX_LEN];
    char app_path[64], svc_path[64], rx_path[80], tx_path[80], adv_path[64];
    char device[PATH_MAX_LEN];
    char peer_rx[PATH_MAX_LEN], peer_tx[PATH_MAX_LEN];
    int peer_write_cmd;
    int peer_lost, peer_lost_reason;
    int services_resolved;
    int confirms_pending;
    char candidate[PATH_MAX_LEN];
    int candidate_known_match;
    char rejected[REJECTED_SLOTS][PATH_MAX_LEN];
    int rejected_next;
    int registered_app, registered_adv;
} session;

static session sessions[SILICA_BLE_SESSIONS];
static pthread_mutex_t sessions_lock = PTHREAD_MUTEX_INITIALIZER;

static session *session_of(int64_t handle) {
    if (handle < 1 || handle > SILICA_BLE_SESSIONS) return NULL;
    pthread_mutex_lock(&sessions_lock);
    session *s = sessions[handle - 1].used ? &sessions[handle - 1] : NULL;
    pthread_mutex_unlock(&sessions_lock);
    return s;
}

static void set_phase(session *s, int p) {
    pthread_mutex_lock(&s->mu);
    s->phase = p;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
}

/* Waits on the session's condition until `until`; 0 when the time is up. Called with s->mu held. */
static int wait_until(session *s, struct timespec until) {
    return pthread_cond_timedwait(&s->cv, &s->mu, &until) != ETIMEDOUT;
}

/* ---- the bus ------------------------------------------------------------------------------------ */

static int write_all(int fd, const uint8_t *p, size_t n) {
    while (n > 0) {
        ssize_t w = send(fd, p, n, MSG_NOSIGNAL);
        if (w < 0) { if (errno == EINTR) continue; return -1; }
        p += w;
        n -= (size_t)w;
    }
    return 0;
}

static int read_exact(int fd, uint8_t *p, size_t n) {
    while (n > 0) {
        ssize_t r = recv(fd, p, n, 0);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) return -1;
        p += r;
        n -= (size_t)r;
    }
    return 0;
}

/* The system bus socket, authenticated (SASL EXTERNAL with the process's uid); -1 when it cannot be reached. */
static int bus_connect(int64_t timeout_ms) {
    const char *path = "/run/dbus/system_bus_socket";
    const char *env = getenv("DBUS_SYSTEM_BUS_ADDRESS");
    char envpath[108];
    if (env != NULL && strncmp(env, "unix:path=", 10) == 0) {
        size_t n = strcspn(env + 10, ",;");
        if (n > 0 && n < sizeof envpath) { memcpy(envpath, env + 10, n); envpath[n] = 0; path = envpath; }
    }
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    struct sockaddr_un sa;
    memset(&sa, 0, sizeof sa);
    sa.sun_family = AF_UNIX;
    size_t path_len = strlen(path);
    if (path_len >= sizeof sa.sun_path) { close(fd); return -1; }
    memcpy(sa.sun_path, path, path_len + 1);
    if (connect(fd, (struct sockaddr *)&sa, sizeof sa) < 0) { close(fd); return -1; }
    struct timeval tv = { (time_t)(timeout_ms / 1000), (suseconds_t)((timeout_ms % 1000) * 1000) };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    char uid[16], hex[40], line[128];
    snprintf(uid, sizeof uid, "%u", (unsigned)getuid());
    for (size_t i = 0; uid[i]; i++) snprintf(hex + 2 * i, 3, "%02x", (unsigned char)uid[i]);
    int n = snprintf(line, sizeof line, "AUTH EXTERNAL %s\r\n", hex);
    if (write_all(fd, (const uint8_t *)"", 1) < 0 || write_all(fd, (const uint8_t *)line, (size_t)n) < 0) { close(fd); return -1; }
    size_t got = 0;
    while (got + 1 < sizeof line) {
        if (read_exact(fd, (uint8_t *)line + got, 1) < 0) { close(fd); return -1; }
        got++;
        if (got >= 2 && line[got - 2] == '\r' && line[got - 1] == '\n') break;
    }
    line[got] = 0;
    if (strncmp(line, "OK ", 3) != 0) { close(fd); return -1; }
    if (write_all(fd, (const uint8_t *)"BEGIN\r\n", 7) < 0) { close(fd); return -1; }
    struct timeval none = {0, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &none, sizeof none);
    return fd;
}

static uint32_t take_serial(session *s) {
    pthread_mutex_lock(&s->mu);
    uint32_t v = s->next_serial++;
    if (s->next_serial == 0) s->next_serial = 1;
    pthread_mutex_unlock(&s->mu);
    return v;
}

static void hdr_field_s(buf *h, uint8_t code, const char *sig, const char *v) {
    if (v == NULL) return;
    b_align(h, 8);
    b_u8(h, code);
    b_sig(h, sig);
    if (sig[0] == 'g') b_sig(h, v); else b_str(h, v);
}
static void hdr_field_u(buf *h, uint8_t code, uint32_t v) {
    b_align(h, 8);
    b_u8(h, code);
    b_sig(h, "u");
    b_u32(h, v);
}

/* Sends one message; 0 when it was written. */
static int send_msg(session *s, uint8_t type, uint8_t flags, uint32_t serial, const char *dest, const char *path,
                    const char *iface, const char *member, const char *error, uint32_t reply_serial,
                    const char *sig, const buf *body) {
    buf h = {0};
    uint32_t body_len = body ? (uint32_t)body->len : 0;
    b_u8(&h, 'l');
    b_u8(&h, type);
    b_u8(&h, flags);
    b_u8(&h, 1);
    b_put(&h, &body_len, 4);
    b_put(&h, &serial, 4);
    arr fields = b_array_open(&h, 8);
    hdr_field_s(&h, 1, "o", path);
    hdr_field_s(&h, 2, "s", iface);
    hdr_field_s(&h, 3, "s", member);
    hdr_field_s(&h, 4, "s", error);
    if (reply_serial) hdr_field_u(&h, 5, reply_serial);
    hdr_field_s(&h, 6, "s", dest);
    if (sig != NULL && sig[0]) hdr_field_s(&h, 8, "g", sig);
    b_array_close(&h, fields);
    b_align(&h, 8);
    if (body && body_len) b_put(&h, body->p, body_len);
    int rc = -1;
    if (!h.oom && !(body && body->oom)) {
        pthread_mutex_lock(&s->wmu);
        rc = write_all(s->fd, h.p, h.len);
        pthread_mutex_unlock(&s->wmu);
    }
    free(h.p);
    return rc;
}

/* One message from the bus, or NULL when the connection ended. */
static msg *read_msg(int fd) {
    uint8_t fixed[16];
    if (read_exact(fd, fixed, 16) < 0) return NULL;
    if (fixed[0] != 'l') return NULL;
    uint32_t body_len, fields_len;
    memcpy(&body_len, fixed + 4, 4);
    memcpy(&fields_len, fixed + 12, 4);
    size_t hdr = 16 + (size_t)fields_len;
    hdr = (hdr + 7) / 8 * 8;
    size_t total = hdr + body_len;
    if (fields_len > (1u << 26) || body_len > (1u << 27)) return NULL;
    msg *m = (msg *)calloc(1, sizeof *m);
    if (m == NULL) return NULL;
    m->raw = (uint8_t *)malloc(total + 1);
    if (m->raw == NULL) { free(m); return NULL; }
    memcpy(m->raw, fixed, 16);
    if (read_exact(fd, m->raw + 16, total - 16) < 0) { msg_free(m); return NULL; }
    m->raw[total] = 0;
    m->type = fixed[1];
    m->flags = fixed[2];
    memcpy(&m->serial, fixed + 8, 4);
    m->body = m->raw + hdr;
    m->body_len = body_len;
    cur c = {m->raw, 16 + (size_t)fields_len, 16, 0};
    while (c.pos < c.len && !c.bad) {
        c_align(&c, 8);
        if (c.pos >= c.len) break;
        uint8_t code = c_u8(&c);
        const char *vs = c_sig(&c);
        if (code == 5 && strcmp(vs, "u") == 0) m->reply_serial = c_u32(&c);
        else if ((vs[0] == 's' || vs[0] == 'o') && vs[1] == 0) {
            const char *v = c_str(&c);
            if (code == 1) m->path = v;
            else if (code == 2) m->iface = v;
            else if (code == 3) m->member = v;
            else if (code == 4) m->error = v;
            else if (code == 7) m->sender = v;
        } else if (code == 8 && strcmp(vs, "g") == 0) m->sig = c_sig(&c);
        else c_skip_one(&c, vs);
    }
    if (m->sig == NULL) m->sig = "";
    return m;
}

enum { CALL_OK = 0, CALL_ERROR = 1, CALL_TIMEOUT = 2, CALL_DEAD = 3 };

/* A method call and its reply. reply_out (may be NULL) receives the reply, which the caller frees. */
static int call_wait(session *s, const char *dest, const char *path, const char *iface, const char *member,
                     const char *sig, const buf *body, int64_t timeout_ms, msg **reply_out) {
    if (reply_out) *reply_out = NULL;
    uint32_t serial = take_serial(s);
    pthread_mutex_lock(&s->mu);
    int slot = -1;
    for (int i = 0; i < PENDING_SLOTS; i++) {
        if (!s->pend[i].used) { slot = i; break; }
    }
    if (slot < 0 || s->dead) { pthread_mutex_unlock(&s->mu); return CALL_DEAD; }
    s->pend[slot].used = 1;
    s->pend[slot].done = 0;
    s->pend[slot].serial = serial;
    s->pend[slot].reply = NULL;
    pthread_mutex_unlock(&s->mu);
    if (send_msg(s, MSG_CALL, 0, serial, dest, path, iface, member, NULL, 0, sig, body) < 0) {
        pthread_mutex_lock(&s->mu);
        s->pend[slot].used = 0;
        pthread_mutex_unlock(&s->mu);
        return CALL_DEAD;
    }
    struct timespec until = deadline_in(timeout_ms);
    pthread_mutex_lock(&s->mu);
    while (!s->pend[slot].done && !s->dead) {
        if (!wait_until(s, until)) break;
    }
    msg *r = s->pend[slot].done ? s->pend[slot].reply : NULL;
    s->pend[slot].used = 0;
    s->pend[slot].done = 0;
    s->pend[slot].reply = NULL;
    int dead = s->dead;
    pthread_mutex_unlock(&s->mu);
    if (r == NULL) return dead ? CALL_DEAD : CALL_TIMEOUT;
    int rc = r->type == MSG_ERROR ? CALL_ERROR : CALL_OK;
    if (rc == CALL_ERROR) {
        cur c = msg_body(r);
        const char *text = (r->sig[0] == 's') ? c_str(&c) : "";
        trace("%s.%s on %s: %s %s", iface, member, path, r->error ? r->error : "?", text);
    }
    if (reply_out) *reply_out = r; else msg_free(r);
    return rc;
}

static int call_simple(session *s, const char *path, const char *iface, const char *member, const char *sig,
                       const buf *body, int64_t timeout_ms) {
    return call_wait(s, "org.bluez", path, iface, member, sig, body, timeout_ms, NULL);
}

static int add_match(session *s, const char *rule, int64_t timeout_ms) {
    buf b = {0};
    b_str(&b, rule);
    int rc = call_wait(s, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch", "s", &b,
                       timeout_ms, NULL);
    free(b.p);
    return rc;
}

static void reply_empty(session *s, const msg *m) {
    if (m->flags & FLAG_NO_REPLY) return;
    send_msg(s, MSG_RETURN, FLAG_NO_REPLY, take_serial(s), m->sender, NULL, NULL, NULL, NULL, m->serial, NULL, NULL);
}
static void reply_body(session *s, const msg *m, const char *sig, const buf *body) {
    if (m->flags & FLAG_NO_REPLY) return;
    send_msg(s, MSG_RETURN, FLAG_NO_REPLY, take_serial(s), m->sender, NULL, NULL, NULL, NULL, m->serial, sig, body);
}
static void reply_error(session *s, const msg *m, const char *name, const char *text) {
    if (m->flags & FLAG_NO_REPLY) return;
    buf b = {0};
    b_str(&b, text);
    send_msg(s, MSG_ERROR, FLAG_NO_REPLY, take_serial(s), m->sender, NULL, NULL, NULL, name, m->serial, "s", &b);
    free(b.p);
}

/* ---- UUIDs -------------------------------------------------------------------------------------- */

static int is_hex_n(const char *s, size_t n) {
    for (size_t i = 0; i < n; i++) {
        char ch = s[i];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F'))) return 0;
    }
    return n > 0;
}

static int uuid_text_ok(const char *s, size_t n) {
    if (n == 4 || n == 8) return is_hex_n(s, n);
    if (n != 36) return 0;
    static const size_t want[5] = {8, 4, 4, 4, 12};
    size_t at = 0;
    for (int g = 0; g < 5; g++) {
        if (!is_hex_n(s + at, want[g])) return 0;
        at += want[g];
        if (g < 4) { if (s[at] != '-') return 0; at++; }
    }
    return 1;
}

/* The 128-bit form, lower case, as bluetoothd writes it; `add` is added to the first group the way the macOS
   wrapper's uuid_plus does (to the 16 bits of a 4-digit UUID, to the 32 bits of an 8-digit or full one). */
static void uuid_full(const char *s, size_t n, unsigned add, char out[40]) {
    static const char base[] = "-0000-1000-8000-00805f9b34fb";
    char head[9];
    unsigned long first;
    if (n == 4) {
        memcpy(head, s, 4); head[4] = 0;
        first = (strtoul(head, NULL, 16) + add) & 0xFFFFul;
        snprintf(out, 40, "0000%04lx%s", first, base);
    } else {
        memcpy(head, s, 8); head[8] = 0;
        first = (strtoul(head, NULL, 16) + add) & 0xFFFFFFFFul;
        if (n == 8) snprintf(out, 40, "%08lx%s", first, base);
        else {
            snprintf(out, 40, "%08lx%.28s", first, s + 8);
            for (int i = 0; out[i]; i++) if (out[i] >= 'A' && out[i] <= 'F') out[i] = (char)(out[i] - 'A' + 'a');
        }
    }
}

/* ---- the peripheral's objects ------------------------------------------------------------------- */

static void props_service(session *s, buf *b) {
    const char *chars[2] = {s->rx_path, s->tx_path};
    prop_s(b, "UUID", s->svc);
    prop_b(b, "Primary", 1);
    prop_as(b, "Characteristics", "ao", 2, chars);
}
static void props_rx(session *s, buf *b) {
    const char *flags[1] = {"write"};
    prop_s(b, "UUID", s->rx_uuid);
    prop_o(b, "Service", s->svc_path);
    prop_as(b, "Flags", "as", 1, flags);
}
static void props_tx(session *s, buf *b) {
    const char *flags[1] = {"indicate"};
    prop_s(b, "UUID", s->tx_uuid);
    prop_o(b, "Service", s->svc_path);
    prop_as(b, "Flags", "as", 1, flags);
}
/* The advertisement: connectable, general discoverable (so a central that skips non-discoverable advertisers still
   sees it, whatever the adapter's own Discoverable setting), the service UUID the Mac and board centrals scan for,
   and the name "Silica", as the Mac wrapper advertises. Flags (3 bytes), a 128-bit UUID (18) and the name (8) fit a
   legacy advertisement's 31 bytes. */
static void props_adv(session *s, buf *b) {
    const char *uuids[1] = {s->svc};
    prop_s(b, "Type", "peripheral");
    prop_as(b, "ServiceUUIDs", "as", 1, uuids);
    prop_s(b, "LocalName", "Silica");
    prop_b(b, "Discoverable", 1);
}

static void object_entry(session *s, buf *b, const char *path, const char *iface, void (*props)(session *, buf *)) {
    b_align(b, 8);
    b_str(b, path);
    arr ifaces = b_array_open(b, 8);
    b_align(b, 8);
    b_str(b, iface);
    arr ps = b_array_open(b, 8);
    props(s, b);
    b_array_close(b, ps);
    b_array_close(b, ifaces);
}

/* bluetoothd's client for an advertisement takes its object from GetManagedObjects at the advertisement's path (or
   at "/"), and asks Properties.GetAll as well: both are answered. */
static void reply_adv_objects(session *s, const msg *m) {
    buf b = {0};
    arr objs = b_array_open(&b, 8);
    object_entry(s, &b, s->adv_path, "org.bluez.LEAdvertisement1", props_adv);
    b_array_close(&b, objs);
    reply_body(s, m, "a{oa{sa{sv}}}", &b);
    free(b.p);
}

static void reply_managed_objects(session *s, const msg *m) {
    buf b = {0};
    arr objs = b_array_open(&b, 8);
    object_entry(s, &b, s->svc_path, "org.bluez.GattService1", props_service);
    object_entry(s, &b, s->rx_path, "org.bluez.GattCharacteristic1", props_rx);
    object_entry(s, &b, s->tx_path, "org.bluez.GattCharacteristic1", props_tx);
    b_array_close(&b, objs);
    reply_body(s, m, "a{oa{sa{sv}}}", &b);
    free(b.p);
}

/* The object at a path: its interface and its properties; NULL when the path is none of the session's. */
static const char *object_at(session *s, const char *path, void (**props)(session *, buf *)) {
    if (path == NULL) return NULL;
    if (strcmp(path, s->svc_path) == 0) { *props = props_service; return "org.bluez.GattService1"; }
    if (strcmp(path, s->rx_path) == 0) { *props = props_rx; return "org.bluez.GattCharacteristic1"; }
    if (strcmp(path, s->tx_path) == 0) { *props = props_tx; return "org.bluez.GattCharacteristic1"; }
    if (strcmp(path, s->adv_path) == 0) { *props = props_adv; return "org.bluez.LEAdvertisement1"; }
    return NULL;
}

static void reply_get_all(session *s, const msg *m) {
    void (*props)(session *, buf *) = NULL;
    const char *iface = object_at(s, m->path, &props);
    cur c = msg_body(m);
    const char *want = c_str(&c);
    buf b = {0};
    arr ps = b_array_open(&b, 8);
    if (iface != NULL && strcmp(iface, want) == 0) props(s, &b);
    b_array_close(&b, ps);
    reply_body(s, m, "a{sv}", &b);
    free(b.p);
}

/* Properties.Get: the property from GetAll's dictionary. */
static void reply_get(session *s, const msg *m) {
    void (*props)(session *, buf *) = NULL;
    const char *iface = object_at(s, m->path, &props);
    cur c = msg_body(m);
    const char *want_iface = c_str(&c);
    const char *want = c_str(&c);
    if (iface == NULL || strcmp(iface, want_iface) != 0) {
        reply_error(s, m, "org.freedesktop.DBus.Error.InvalidArgs", "no such interface");
        return;
    }
    buf all = {0};
    props(s, &all);
    cur d = {all.p, all.len, 0, 0};
    while (d.pos < d.len && !d.bad) {
        c_align(&d, 8);
        const char *key = c_str(&d);
        size_t at = d.pos;
        const char *vs = c_sig(&d);
        c_skip_one(&d, vs);
        if (strcmp(key, want) == 0) {
            /* the variant as it stands in the dictionary, re-marshalled at offset 0 */
            buf out = {0};
            b_sig(&out, vs);
            cur v = {all.p, d.pos, at, 0};
            c_sig(&v);
            c_align(&v, align_of(vs[0]));
            size_t vstart = v.pos;
            b_align(&out, align_of(vs[0]));
            b_put(&out, all.p + vstart, d.pos - vstart);
            reply_body(s, m, "v", &out);
            free(out.p);
            free(all.p);
            return;
        }
    }
    free(all.p);
    reply_error(s, m, "org.freedesktop.DBus.Error.InvalidArgs", "no such property");
}

/* WriteValue(ay value, a{sv} options) on rx: the segment into the inbox. */
static void on_write_value(session *s, const msg *m) {
    cur c = msg_body(m);
    uint32_t n = c_u32(&c);
    const uint8_t *data = c.p + c.pos;
    if (!c_need(&c, n)) { reply_error(s, m, "org.bluez.Error.InvalidValueLength", "bad value"); return; }
    c.pos += n;
    unsigned offset = 0, mtu = 0;
    char device[PATH_MAX_LEN] = "";
    uint32_t dict_len = c_u32(&c);
    c_align(&c, 8);
    size_t end = c.pos + dict_len;
    while (c.pos < end && !c.bad) {
        c_align(&c, 8);
        const char *key = c_str(&c);
        const char *vs = c_sig(&c);
        if (strcmp(key, "offset") == 0 && strcmp(vs, "q") == 0) offset = c_u16(&c);
        else if (strcmp(key, "mtu") == 0 && strcmp(vs, "q") == 0) mtu = c_u16(&c);
        else if (strcmp(key, "device") == 0 && strcmp(vs, "o") == 0) snprintf(device, sizeof device, "%s", c_str(&c));
        else c_skip_one(&c, vs);
    }
    trace("write request, %u bytes at %u, mtu %u, from %s", n, offset, mtu, device);
    pthread_mutex_lock(&s->mu);
    if (device[0]) snprintf(s->device, sizeof s->device, "%s", device);
    if (mtu >= 23 && (int)mtu - 3 > s->mtu) s->mtu = (int)mtu - 3;
    int ok_write = 1;
    if (n > 0) {
        if (offset > 0 && s->in_count > 0) {
            int last = (s->in_head + s->in_count - 1) % INBOX_SLOTS;
            if (s->inbox_len[last] + n <= SEG_MAX) {
                memcpy(s->inbox[last] + s->inbox_len[last], data, n);
                s->inbox_len[last] = (uint16_t)(s->inbox_len[last] + n);
            } else ok_write = 0;
        } else if (s->in_count < INBOX_SLOTS && n <= SEG_MAX) {
            int at = (s->in_head + s->in_count) % INBOX_SLOTS;
            memcpy(s->inbox[at], data, n);
            s->inbox_len[at] = (uint16_t)n;
            s->in_count++;
        } else ok_write = 0;
    }
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    if (ok_write) reply_empty(s, m);
    else reply_error(s, m, "org.bluez.Error.Failed", "receive queue full");
}

static void handle_call(session *s, const msg *m) {
    const char *iface = m->iface ? m->iface : "";
    const char *member = m->member ? m->member : "";
    const char *path = m->path ? m->path : "";
    trace("call %s.%s on %s", iface, member, path);
    if (strcmp(iface, "org.freedesktop.DBus.ObjectManager") == 0 && strcmp(member, "GetManagedObjects") == 0 &&
        s->role == 1 && (strcmp(path, s->adv_path) == 0 || strcmp(path, "/") == 0)) {
        reply_adv_objects(s, m);
        return;
    }
    if (strcmp(iface, "org.freedesktop.DBus.ObjectManager") == 0 && strcmp(member, "GetManagedObjects") == 0 &&
        strcmp(path, s->app_path) == 0) {
        reply_managed_objects(s, m);
        return;
    }
    if (strcmp(iface, "org.freedesktop.DBus.Properties") == 0 && strcmp(member, "GetAll") == 0) { reply_get_all(s, m); return; }
    if (strcmp(iface, "org.freedesktop.DBus.Properties") == 0 && strcmp(member, "Get") == 0) { reply_get(s, m); return; }
    if (strcmp(iface, "org.freedesktop.DBus.Introspectable") == 0 && strcmp(member, "Introspect") == 0) {
        buf b = {0};
        b_str(&b, "<node></node>");
        reply_body(s, m, "s", &b);
        free(b.p);
        return;
    }
    if (strcmp(iface, "org.freedesktop.DBus.Peer") == 0 && strcmp(member, "Ping") == 0) { reply_empty(s, m); return; }
    if (strcmp(iface, "org.bluez.GattCharacteristic1") == 0) {
        if (strcmp(path, s->rx_path) == 0 && strcmp(member, "WriteValue") == 0) { on_write_value(s, m); return; }
        if (strcmp(path, s->tx_path) == 0 && strcmp(member, "StartNotify") == 0) {
            pthread_mutex_lock(&s->mu);
            if (s->phase == PHASE_SEEKING) s->phase = PHASE_UP;
            s->confirms_pending = 0;
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
            trace("subscribed, up as peripheral");
            reply_empty(s, m);
            return;
        }
        if (strcmp(path, s->tx_path) == 0 && strcmp(member, "StopNotify") == 0) {
            pthread_mutex_lock(&s->mu);
            if (s->phase == PHASE_UP) s->phase = PHASE_CLOSED;
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
            trace("unsubscribed");
            reply_empty(s, m);
            return;
        }
        if (strcmp(path, s->tx_path) == 0 && strcmp(member, "Confirm") == 0) {
            pthread_mutex_lock(&s->mu);
            if (s->confirms_pending > 0) s->confirms_pending--;
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
            reply_empty(s, m);
            return;
        }
        if (strcmp(member, "ReadValue") == 0) {
            reply_error(s, m, "org.bluez.Error.NotPermitted", "not readable");
            return;
        }
    }
    if (strcmp(iface, "org.bluez.LEAdvertisement1") == 0 && strcmp(member, "Release") == 0) {
        trace("advertisement released");
        pthread_mutex_lock(&s->mu);
        s->registered_adv = 0;
        pthread_mutex_unlock(&s->mu);
        reply_empty(s, m);
        return;
    }
    reply_error(s, m, "org.freedesktop.DBus.Error.UnknownMethod", "unknown method");
}

/* ---- signals ------------------------------------------------------------------------------------ */

static int list_has_uuid(cur *c, const char *want) {
    uint32_t n = c_u32(c);
    size_t end = c->pos + n;
    int found = 0;
    while (c->pos < end && !c->bad) {
        const char *u = c_str(c);
        if (strcasecmp(u, want) == 0) found = 1;
    }
    return found;
}

static int is_rejected(session *s, const char *path) {
    for (int i = 0; i < REJECTED_SLOTS; i++) if (strcmp(s->rejected[i], path) == 0) return 1;
    return 0;
}

/* A device seen while the central seeks: `match` 1 when its UUIDs name the service, 0 when they must be read. */
static void offer_candidate(session *s, const char *path, int match) {
    if (s->role != 0 || s->device[0] || strlen(path) >= PATH_MAX_LEN) return;
    if (s->candidate[0] && !(match && !s->candidate_known_match)) return;
    if (!match && is_rejected(s, path)) return;
    snprintf(s->candidate, sizeof s->candidate, "%s", path);
    s->candidate_known_match = match;
    pthread_cond_broadcast(&s->cv);
}

static void peer_gone(session *s, int reason) {
    s->peer_lost = 1;
    if (reason > s->peer_lost_reason) s->peer_lost_reason = reason;
    if (s->phase == PHASE_UP) s->phase = reason;
    else if (s->phase == PHASE_CLOSED && reason == PHASE_TIMEOUT && !s->closing) s->phase = PHASE_TIMEOUT;
    pthread_cond_broadcast(&s->cv);
}

static void push_inbox(session *s, const uint8_t *data, uint32_t n) {
    if (n == 0 || n > SEG_MAX || s->in_count >= INBOX_SLOTS) return;
    int at = (s->in_head + s->in_count) % INBOX_SLOTS;
    memcpy(s->inbox[at], data, n);
    s->inbox_len[at] = (uint16_t)n;
    s->in_count++;
    pthread_cond_broadcast(&s->cv);
}

static void on_properties_changed(session *s, const msg *m) {
    cur c = msg_body(m);
    const char *iface = c_str(&c);
    const char *path = m->path ? m->path : "";
    uint32_t n = c_u32(&c);
    c_align(&c, 8);
    size_t end = c.pos + n;
    pthread_mutex_lock(&s->mu);
    int is_device = strcmp(iface, "org.bluez.Device1") == 0;
    int is_peer = is_device && s->device[0] && strcmp(path, s->device) == 0;
    while (c.pos < end && !c.bad) {
        c_align(&c, 8);
        const char *key = c_str(&c);
        const char *vs = c_sig(&c);
        if (is_device && strcmp(key, "Connected") == 0 && strcmp(vs, "b") == 0) {
            uint32_t v = c_u32(&c);
            if (is_peer && v == 0) { trace("%s disconnected", path); peer_gone(s, PHASE_CLOSED); }
        } else if (is_device && strcmp(key, "ServicesResolved") == 0 && strcmp(vs, "b") == 0) {
            uint32_t v = c_u32(&c);
            if (is_peer) { s->services_resolved = v != 0; pthread_cond_broadcast(&s->cv); }
        } else if (is_device && strcmp(key, "UUIDs") == 0 && strcmp(vs, "as") == 0) {
            if (list_has_uuid(&c, s->svc) && s->phase == PHASE_SEEKING) offer_candidate(s, path, 1);
        } else if (is_device && strcmp(key, "RSSI") == 0 && strcmp(vs, "n") == 0) {
            c_u16(&c);
            if (s->phase == PHASE_SEEKING) offer_candidate(s, path, 0);
        } else if (strcmp(iface, "org.bluez.GattCharacteristic1") == 0 && strcmp(key, "Value") == 0 &&
                   strcmp(vs, "ay") == 0) {
            uint32_t len = c_u32(&c);
            if (c_need(&c, len)) {
                if (s->peer_tx[0] && strcmp(path, s->peer_tx) == 0) push_inbox(s, c.p + c.pos, len);
                c.pos += len;
            }
        } else if (strcmp(iface, "org.bluez.Adapter1") == 0 && strcmp(key, "Powered") == 0 && strcmp(vs, "b") == 0) {
            uint32_t v = c_u32(&c);
            if (v == 0 && strcmp(path, s->adapter) == 0 && s->phase <= PHASE_UP) {
                trace("adapter powered off");
                s->phase = PHASE_FAULT;
                pthread_cond_broadcast(&s->cv);
            }
        } else c_skip_one(&c, vs);
    }
    pthread_mutex_unlock(&s->mu);
}

static void on_interfaces_added(session *s, const msg *m) {
    cur c = msg_body(m);
    const char *path = c_str(&c);
    uint32_t n = c_u32(&c);
    c_align(&c, 8);
    size_t end = c.pos + n;
    pthread_mutex_lock(&s->mu);
    while (c.pos < end && !c.bad) {
        c_align(&c, 8);
        const char *iface = c_str(&c);
        uint32_t pn = c_u32(&c);
        c_align(&c, 8);
        size_t pend_at = c.pos + pn;
        int is_device = strcmp(iface, "org.bluez.Device1") == 0;
        while (c.pos < pend_at && !c.bad) {
            c_align(&c, 8);
            const char *key = c_str(&c);
            const char *vs = c_sig(&c);
            if (is_device && strcmp(key, "UUIDs") == 0 && strcmp(vs, "as") == 0) {
                if (list_has_uuid(&c, s->svc) && s->phase == PHASE_SEEKING) offer_candidate(s, path, 1);
            } else c_skip_one(&c, vs);
        }
    }
    pthread_mutex_unlock(&s->mu);
}

static void handle_signal(session *s, const msg *m) {
    const char *iface = m->iface ? m->iface : "";
    const char *member = m->member ? m->member : "";
    if (strcmp(iface, "org.freedesktop.DBus.Properties") == 0 && strcmp(member, "PropertiesChanged") == 0 &&
        strcmp(m->sig, "sa{sv}as") == 0) {
        on_properties_changed(s, m);
    } else if (strcmp(iface, "org.freedesktop.DBus.ObjectManager") == 0 && strcmp(member, "InterfacesAdded") == 0 &&
               strcmp(m->sig, "oa{sa{sv}}") == 0) {
        on_interfaces_added(s, m);
    } else if (strcmp(iface, "org.bluez.Device1") == 0 && strcmp(member, "Disconnected") == 0) {
        cur c = msg_body(m);
        const char *reason = strcmp(m->sig, "ss") == 0 ? c_str(&c) : "";
        pthread_mutex_lock(&s->mu);
        if (s->device[0] && m->path && strcmp(m->path, s->device) == 0) {
            trace("%s disconnected: %s", m->path, reason);
            peer_gone(s, strstr(reason, "Timeout") != NULL ? PHASE_TIMEOUT : PHASE_CLOSED);
        }
        pthread_mutex_unlock(&s->mu);
    } else if (strcmp(iface, "org.freedesktop.DBus") == 0 && strcmp(member, "NameOwnerChanged") == 0 &&
               strcmp(m->sig, "sss") == 0) {
        cur c = msg_body(m);
        const char *name = c_str(&c);
        c_str(&c);
        const char *now = c_str(&c);
        if (strcmp(name, "org.bluez") == 0 && now[0] == 0) {
            trace("bluetoothd left the bus");
            pthread_mutex_lock(&s->mu);
            if (s->phase <= PHASE_UP) s->phase = PHASE_FAULT;
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
        }
    }
}

static void *reader_main(void *arg) {
    session *s = (session *)arg;
    for (;;) {
        msg *m = read_msg(s->fd);
        if (m == NULL) break;
        if (m->type == MSG_RETURN || m->type == MSG_ERROR) {
            pthread_mutex_lock(&s->mu);
            int taken = 0;
            for (int i = 0; i < PENDING_SLOTS; i++) {
                if (s->pend[i].used && !s->pend[i].done && s->pend[i].serial == m->reply_serial) {
                    s->pend[i].reply = m;
                    s->pend[i].done = 1;
                    taken = 1;
                    break;
                }
            }
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
            if (!taken) msg_free(m);
        } else if (m->type == MSG_SIGNAL) {
            handle_signal(s, m);
            msg_free(m);
        } else if (m->type == MSG_CALL) {
            handle_call(s, m);
            msg_free(m);
        } else msg_free(m);
    }
    pthread_mutex_lock(&s->mu);
    s->dead = 1;
    if (s->phase <= PHASE_UP && !s->closing) s->phase = PHASE_FAULT;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    return NULL;
}

/* ---- reading bluetoothd's objects --------------------------------------------------------------- */

typedef void (*prop_visitor)(void *ctx, const char *path, const char *iface, const char *key, const char *vs, cur *c);

/* Walks a{oa{sa{sv}}}; each property's value is offered to the visitor, then skipped whatever it read. */
static void walk_objects(const msg *m, prop_visitor visit, void *ctx) {
    cur c = msg_body(m);
    uint32_t n = c_u32(&c);
    c_align(&c, 8);
    size_t end = c.pos + n;
    while (c.pos < end && !c.bad) {
        c_align(&c, 8);
        const char *path = c_str(&c);
        uint32_t in = c_u32(&c);
        c_align(&c, 8);
        size_t iend = c.pos + in;
        while (c.pos < iend && !c.bad) {
            c_align(&c, 8);
            const char *iface = c_str(&c);
            uint32_t pn = c_u32(&c);
            c_align(&c, 8);
            size_t pend_at = c.pos + pn;
            while (c.pos < pend_at && !c.bad) {
                c_align(&c, 8);
                const char *key = c_str(&c);
                const char *vs = c_sig(&c);
                cur v = c;
                visit(ctx, path, iface, key, vs, &v);
                c_skip_one(&c, vs);
            }
            c.pos = pend_at;
        }
        c.pos = iend;
    }
}

typedef struct adapter_scan {
    char path[PATH_MAX_LEN];
    int powered;
    int found;
} adapter_scan;

static void visit_adapter(void *ctx, const char *path, const char *iface, const char *key, const char *vs, cur *c) {
    adapter_scan *a = (adapter_scan *)ctx;
    if (strcmp(iface, "org.bluez.Adapter1") != 0) return;
    /* instance 0: hci0 when bluetoothd lists it, else the first adapter it lists */
    if (!a->found || (strcmp(path, "/org/bluez/hci0") == 0 && strcmp(a->path, path) != 0)) {
        snprintf(a->path, sizeof a->path, "%s", path);
        a->found = 1;
        a->powered = 0;
    }
    if (strcmp(path, a->path) == 0 && strcmp(key, "Powered") == 0 && strcmp(vs, "b") == 0) a->powered = c_u32(c) != 0;
}

#define MAX_CHRCS 32
typedef struct gatt_scan {
    const char *device;
    const char *svc_uuid;
    char svc_path[PATH_MAX_LEN];
    char svc_candidate[PATH_MAX_LEN];
    int svc_candidate_match;
    chrc chrcs[MAX_CHRCS];
    int n;
} gatt_scan;

static int under(const char *path, const char *prefix) {
    size_t n = strlen(prefix);
    return strncmp(path, prefix, n) == 0 && path[n] == '/';
}

static chrc *chrc_for(gatt_scan *g, const char *path) {
    for (int i = 0; i < g->n; i++) if (strcmp(g->chrcs[i].path, path) == 0) return &g->chrcs[i];
    if (g->n >= MAX_CHRCS || strlen(path) >= PATH_MAX_LEN) return NULL;
    chrc *c = &g->chrcs[g->n++];
    memset(c, 0, sizeof *c);
    snprintf(c->path, sizeof c->path, "%s", path);
    return c;
}

static void visit_gatt(void *ctx, const char *path, const char *iface, const char *key, const char *vs, cur *c) {
    gatt_scan *g = (gatt_scan *)ctx;
    if (!under(path, g->device)) return;
    if (strcmp(iface, "org.bluez.GattService1") == 0 && strcmp(key, "UUID") == 0 && strcmp(vs, "s") == 0) {
        if (strcasecmp(c_str(c), g->svc_uuid) == 0) snprintf(g->svc_path, sizeof g->svc_path, "%s", path);
    } else if (strcmp(iface, "org.bluez.GattCharacteristic1") == 0) {
        chrc *ch = chrc_for(g, path);
        if (ch == NULL) return;
        if (strcmp(key, "UUID") == 0 && strcmp(vs, "s") == 0) snprintf(ch->uuid, sizeof ch->uuid, "%s", c_str(c));
        else if (strcmp(key, "Service") == 0 && strcmp(vs, "o") == 0) snprintf(ch->service, sizeof ch->service, "%s", c_str(c));
        else if (strcmp(key, "Flags") == 0 && strcmp(vs, "as") == 0) {
            uint32_t n = c_u32(c);
            size_t end = c->pos + n;
            while (c->pos < end && !c->bad) {
                const char *f = c_str(c);
                if (strcmp(f, "write") == 0) ch->can_write = 1;
                else if (strcmp(f, "write-without-response") == 0) ch->can_write_cmd = 1;
                else if (strcmp(f, "indicate") == 0 || strcmp(f, "notify") == 0) ch->can_indicate = 1;
            }
        }
    }
}

static int get_managed_objects(session *s, int64_t timeout_ms, msg **out) {
    return call_wait(s, "org.bluez", "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", "", NULL,
                     timeout_ms, out);
}

/* Properties.Get of a device or characteristic property; the cursor stands at the value, *vs its signature. */
static int get_property(session *s, const char *path, const char *iface, const char *name, int64_t timeout_ms,
                        msg **out, cur *value, const char **vs) {
    buf b = {0};
    b_str(&b, iface);
    b_str(&b, name);
    int rc = call_wait(s, "org.bluez", path, "org.freedesktop.DBus.Properties", "Get", "ss", &b, timeout_ms, out);
    free(b.p);
    if (rc != CALL_OK) return rc;
    *value = msg_body(*out);
    *vs = c_sig(value);
    return value->bad ? CALL_ERROR : CALL_OK;
}

/* ---- the central's thread ----------------------------------------------------------------------- */

static int stopping(session *s) {
    pthread_mutex_lock(&s->mu);
    int v = s->closing || s->dead || s->phase > PHASE_UP;
    pthread_mutex_unlock(&s->mu);
    return v;
}

static void restart_discovery(session *s) {
    pthread_mutex_lock(&s->mu);
    s->device[0] = 0;
    s->services_resolved = 0;
    s->peer_lost = 0;
    s->peer_lost_reason = 0;
    pthread_mutex_unlock(&s->mu);
    call_simple(s, s->adapter, "org.bluez.Adapter1", "StartDiscovery", "", NULL, 2000);
}

static void reject(session *s, const char *path) {
    pthread_mutex_lock(&s->mu);
    snprintf(s->rejected[s->rejected_next], PATH_MAX_LEN, "%s", path);
    s->rejected_next = (s->rejected_next + 1) % REJECTED_SLOTS;
    pthread_mutex_unlock(&s->mu);
}

/* Sets up a connected peer: the service, its two characteristics, the MTU and the subscription. 1 when up. */
static int set_up_peer(session *s, const char *dev) {
    struct timespec until = deadline_in(30000);
    pthread_mutex_lock(&s->mu);
    while (!s->services_resolved && !s->peer_lost && !s->closing && !s->dead) {
        pthread_mutex_unlock(&s->mu);
        msg *r = NULL;
        cur v;
        const char *vs;
        int resolved = 0;
        if (get_property(s, dev, "org.bluez.Device1", "ServicesResolved", 2000, &r, &v, &vs) == CALL_OK &&
            strcmp(vs, "b") == 0)
            resolved = c_u32(&v) != 0;
        msg_free(r);
        pthread_mutex_lock(&s->mu);
        if (resolved) { s->services_resolved = 1; break; }
        struct timespec step = deadline_in(500);
        if (ms_left(until) == 0) break;
        wait_until(s, step);
    }
    int ready = s->services_resolved && !s->peer_lost;
    pthread_mutex_unlock(&s->mu);
    if (!ready) return 0;
    msg *objs = NULL;
    if (get_managed_objects(s, 5000, &objs) != CALL_OK) { msg_free(objs); return 0; }
    gatt_scan *g = (gatt_scan *)calloc(1, sizeof *g);
    if (g == NULL) { msg_free(objs); return 0; }
    g->device = dev;
    g->svc_uuid = s->svc;
    walk_objects(objs, visit_gatt, g);
    msg_free(objs);
    chrc *rx = NULL, *tx = NULL;
    for (int i = 0; i < g->n; i++) {
        chrc *c = &g->chrcs[i];
        if (!g->svc_path[0] || strcmp(c->service, g->svc_path) != 0) continue;
        if (rx == NULL && (c->can_write || c->can_write_cmd)) rx = c;
        if (tx == NULL && c->can_indicate) tx = c;
    }
    trace("service %s, rx %s, tx %s", g->svc_path, rx ? rx->uuid : "-", tx ? tx->uuid : "-");
    if (rx == NULL || tx == NULL) { free(g); return -1; }
    pthread_mutex_lock(&s->mu);
    snprintf(s->peer_rx, sizeof s->peer_rx, "%s", rx->path);
    snprintf(s->peer_tx, sizeof s->peer_tx, "%s", tx->path);
    s->peer_write_cmd = !rx->can_write;
    pthread_mutex_unlock(&s->mu);
    free(g);
    int mtu = 20;
    msg *r = NULL;
    cur v;
    const char *vs;
    if (get_property(s, s->peer_rx, "org.bluez.GattCharacteristic1", "MTU", 2000, &r, &v, &vs) == CALL_OK &&
        strcmp(vs, "q") == 0) {
        unsigned att = c_u16(&v);
        if (att >= 23) mtu = (int)att - 3;
    }
    msg_free(r);
    /* A peripheral that requires an encrypted link refuses the subscription until bluetoothd has paired; it is tried
       again, up to ten times at half a second, as on macOS. */
    int subscribed = 0;
    for (int tries = 0; tries < 11 && !subscribed; tries++) {
        if (stopping(s)) return 0;
        int rc = call_simple(s, s->peer_tx, "org.bluez.GattCharacteristic1", "StartNotify", "", NULL, 10000);
        if (rc == CALL_OK) subscribed = 1;
        else if (rc == CALL_DEAD) return 0;
        else {
            pthread_mutex_lock(&s->mu);
            int lost = s->peer_lost;
            struct timespec step = deadline_in(500);
            if (!lost) wait_until(s, step);
            pthread_mutex_unlock(&s->mu);
            if (lost) return 0;
        }
    }
    if (!subscribed) return -1;
    pthread_mutex_lock(&s->mu);
    int up = 0;
    if (!s->peer_lost && s->phase == PHASE_SEEKING) {
        s->mtu = mtu;
        s->phase = PHASE_UP;
        up = 1;
    }
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    trace("up as central, mtu %d", mtu);
    return up;
}

static void *driver_main(void *arg) {
    session *s = (session *)arg;
    while (!stopping(s)) {
        char cand[PATH_MAX_LEN];
        int known = 0;
        pthread_mutex_lock(&s->mu);
        while (!s->candidate[0] && !s->closing && !s->dead && s->phase <= PHASE_UP) {
            struct timespec step = deadline_in(500);
            wait_until(s, step);
        }
        snprintf(cand, sizeof cand, "%s", s->candidate);
        known = s->candidate_known_match;
        s->candidate[0] = 0;
        s->candidate_known_match = 0;
        pthread_mutex_unlock(&s->mu);
        if (!cand[0]) continue;
        if (!known) {
            msg *r = NULL;
            cur v;
            const char *vs;
            int match = 0;
            if (get_property(s, cand, "org.bluez.Device1", "UUIDs", 2000, &r, &v, &vs) == CALL_OK && strcmp(vs, "as") == 0)
                match = list_has_uuid(&v, s->svc);
            msg_free(r);
            if (!match) { reject(s, cand); continue; }
        }
        trace("found %s", cand);
        call_simple(s, s->adapter, "org.bluez.Adapter1", "StopDiscovery", "", NULL, 2000);
        pthread_mutex_lock(&s->mu);
        snprintf(s->device, sizeof s->device, "%s", cand);
        s->services_resolved = 0;
        s->peer_lost = 0;
        s->peer_lost_reason = 0;
        pthread_mutex_unlock(&s->mu);
        int rc = call_simple(s, cand, "org.bluez.Device1", "Connect", "", NULL, 30000);
        if (rc == CALL_DEAD || stopping(s)) break;
        if (rc != CALL_OK) {
            trace("connect failed");
            restart_discovery(s);
            continue;
        }
        trace("connected");
        int up = set_up_peer(s, cand);
        if (up == 1) break;
        if (stopping(s)) break;
        pthread_mutex_lock(&s->mu);
        int lost = s->peer_lost;
        if (up < 0 || lost) {
            /* the peer went away during the set-up, or offers no usable service: the link is down, as on macOS */
            if (s->phase <= PHASE_UP) s->phase = up < 0 ? PHASE_FAULT : PHASE_CLOSED;
            pthread_cond_broadcast(&s->cv);
            pthread_mutex_unlock(&s->mu);
            break;
        }
        pthread_mutex_unlock(&s->mu);
        call_simple(s, cand, "org.bluez.Device1", "Disconnect", "", NULL, 2000);
        restart_discovery(s);
    }
    return NULL;
}

/* ---- the session's life ------------------------------------------------------------------------- */

static void session_teardown(session *s) {
    if (s->fd >= 0) shutdown(s->fd, SHUT_RDWR);
    pthread_mutex_lock(&s->mu);
    s->closing = 1;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    if (s->driver_started) pthread_join(s->driver, NULL);
    if (s->reader_started) pthread_join(s->reader, NULL);
    if (s->fd >= 0) close(s->fd);
    for (int i = 0; i < PENDING_SLOTS; i++) msg_free(s->pend[i].reply);
    pthread_mutex_destroy(&s->mu);
    pthread_cond_destroy(&s->cv);
    pthread_mutex_destroy(&s->wmu);
    pthread_mutex_lock(&sessions_lock);
    s->used = 0;
    pthread_mutex_unlock(&sessions_lock);
}

static int64_t open_code(int rc) {
    return rc == CALL_TIMEOUT ? -2 : 7;
}

silica_ble_tagged silica_ble_set_args(int64_t a, int64_t b) {
    silica_ble_arg_a = a;
    silica_ble_arg_b = b;
    return ok(0);
}

/* Starts a session in a role and waits up to timeout_ms for bluetoothd to take the service and the advertisement
   (peripheral) or to start the scan (central). ok(handle) then. role: set_args a; timeout_ms: set_args b; the text is
   the service UUID, or empty. */
silica_ble_tagged silica_ble_open(const uint8_t *uuid_ptr, uint64_t uuid_len) {
    int64_t role = silica_ble_arg_a;
    int64_t timeout_ms = silica_ble_arg_b;
    if (role < 0 || role > 1) return err(2);
    const char *text = kDefaultService;
    size_t text_len = sizeof kDefaultService - 1;
    if (uuid_ptr != 0 && uuid_len > 0) {
        if (!uuid_text_ok((const char *)uuid_ptr, (size_t)uuid_len)) return err(6);
        text = (const char *)uuid_ptr;
        text_len = (size_t)uuid_len;
    }
    struct timespec until = deadline_in(timeout_ms);
    int64_t handle = 0;
    session *s = NULL;
    pthread_mutex_lock(&sessions_lock);
    for (int i = 0; i < SILICA_BLE_SESSIONS; i++) {
        if (!sessions[i].used) { s = &sessions[i]; handle = i + 1; break; }
    }
    if (s != NULL) {
        memset(s, 0, sizeof *s);
        s->used = 1;
    }
    pthread_mutex_unlock(&sessions_lock);
    if (s == NULL) return err(1);
    s->fd = -1;
    s->role = (int)role;
    s->phase = PHASE_STARTING;
    s->mtu = 20;
    s->next_serial = 1;
    pthread_mutex_init(&s->mu, NULL);
    pthread_mutex_init(&s->wmu, NULL);
    pthread_condattr_t ca;
    pthread_condattr_init(&ca);
    pthread_condattr_setclock(&ca, CLOCK_MONOTONIC);
    pthread_cond_init(&s->cv, &ca);
    pthread_condattr_destroy(&ca);
    uuid_full(text, text_len, 0, s->svc);
    uuid_full(text, text_len, 1, s->rx_uuid);
    uuid_full(text, text_len, 2, s->tx_uuid);
    snprintf(s->app_path, sizeof s->app_path, "/org/silica/ble%d", (int)handle);
    snprintf(s->svc_path, sizeof s->svc_path, "/org/silica/ble%d/service0", (int)handle);
    snprintf(s->rx_path, sizeof s->rx_path, "/org/silica/ble%d/service0/char0", (int)handle);
    snprintf(s->tx_path, sizeof s->tx_path, "/org/silica/ble%d/service0/char1", (int)handle);
    snprintf(s->adv_path, sizeof s->adv_path, "/org/silica/ble%d/advertisement0", (int)handle);

    s->fd = bus_connect(ms_left(until));
    if (s->fd < 0) { trace("open: no system bus"); session_teardown(s); return err(1002); }
    if (pthread_create(&s->reader, NULL, reader_main, s) != 0) { session_teardown(s); return err(1); }
    s->reader_started = 1;
    int64_t code = 0;
    int rc = call_wait(s, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "Hello", "", NULL,
                       ms_left(until), NULL);
    if (rc != CALL_OK) code = rc == CALL_TIMEOUT ? -2 : 1002;
    msg *objs = NULL;
    adapter_scan a = {{0}, 0, 0};
    if (code == 0) {
        rc = get_managed_objects(s, ms_left(until), &objs);
        if (rc == CALL_OK) walk_objects(objs, visit_adapter, &a);
        else if (rc == CALL_ERROR && objs && objs->error && strstr(objs->error, "AccessDenied")) code = 1003;
        else code = rc == CALL_TIMEOUT ? -2 : 1002;
        msg_free(objs);
    }
    if (code == 0 && !a.found) code = 1002;
    if (code == 0 && !a.powered) code = 1004;
    if (code == 0) {
        snprintf(s->adapter, sizeof s->adapter, "%s", a.path);
        add_match(s, "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'", ms_left(until));
        add_match(s, "type='signal',sender='org.bluez',interface='org.bluez.Device1',member='Disconnected'", ms_left(until));
        add_match(s, "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.bluez'", ms_left(until));
        if (role == 0)
            add_match(s, "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.ObjectManager',member='InterfacesAdded'", ms_left(until));
    }
    if (code == 0 && role == 1) {
        buf b = {0};
        b_str(&b, s->app_path);
        arr opts = b_array_open(&b, 8);
        b_array_close(&b, opts);
        rc = call_simple(s, s->adapter, "org.bluez.GattManager1", "RegisterApplication", "oa{sv}", &b, ms_left(until));
        if (rc == CALL_OK) s->registered_app = 1;
        else code = open_code(rc);
        if (code == 0) {
            b.len = 0;
            b_str(&b, s->adv_path);
            opts = b_array_open(&b, 8);
            b_array_close(&b, opts);
            rc = call_simple(s, s->adapter, "org.bluez.LEAdvertisingManager1", "RegisterAdvertisement", "oa{sv}", &b,
                             ms_left(until));
            if (rc == CALL_OK) s->registered_adv = 1;
            else code = open_code(rc);
        }
        free(b.p);
        if (code == 0) set_phase(s, PHASE_SEEKING);
    }
    if (code == 0 && role == 0) {
        buf b = {0};
        const char *uuids[1] = {s->svc};
        arr filter = b_array_open(&b, 8);
        prop_as(&b, "UUIDs", "as", 1, uuids);
        prop_s(&b, "Transport", "le");
        b_array_close(&b, filter);
        rc = call_simple(s, s->adapter, "org.bluez.Adapter1", "SetDiscoveryFilter", "a{sv}", &b, ms_left(until));
        free(b.p);
        if (rc == CALL_OK) rc = call_simple(s, s->adapter, "org.bluez.Adapter1", "StartDiscovery", "", NULL, ms_left(until));
        if (rc != CALL_OK) code = open_code(rc);
        if (code == 0) {
            set_phase(s, PHASE_SEEKING);
            if (pthread_create(&s->driver, NULL, driver_main, s) != 0) code = 7;
            else s->driver_started = 1;
        }
    }
    trace("open: role %d, session %lld, adapter %s, code %lld", (int)role, (long long)handle, s->adapter, (long long)code);
    if (code == 0) return ok(handle);
    if (s->registered_adv) {
        buf b = {0};
        b_str(&b, s->adv_path);
        call_simple(s, s->adapter, "org.bluez.LEAdvertisingManager1", "UnregisterAdvertisement", "o", &b, 1000);
        free(b.p);
    }
    if (s->registered_app) {
        buf b = {0};
        b_str(&b, s->app_path);
        call_simple(s, s->adapter, "org.bluez.GattManager1", "UnregisterApplication", "o", &b, 1000);
        free(b.p);
    }
    session_teardown(s);
    return code == -2 ? timed_out() : err(code);
}

/* The session's phase: 0 starting, 1 scanning or advertising, 2 up, 3 closed by the peer, 4 lost, 5 fault. Waits up
   to timeout_ms for it to differ from `from`. handle: set_args a; from: the first parameter. */
silica_ble_tagged silica_ble_phase(int64_t from, int64_t timeout_ms) {
    session *s = session_of(silica_ble_arg_a);
    if (s == NULL) return err(3);
    struct timespec until = deadline_in(timeout_ms);
    pthread_mutex_lock(&s->mu);
    while (s->phase == (int)from) {
        if (!wait_until(s, until)) break;
    }
    int p = s->phase;
    pthread_mutex_unlock(&s->mu);
    return ok(p);
}

/* The largest segment: the negotiated ATT_MTU minus 3 once bluetoothd has reported it, 20 before. */
silica_ble_tagged silica_ble_mtu(int64_t handle) {
    session *s = session_of(handle);
    if (s == NULL) return err(3);
    pthread_mutex_lock(&s->mu);
    int m = s->mtu;
    pthread_mutex_unlock(&s->mu);
    return ok((int64_t)m);
}

/* Sends one segment and waits for it to be accepted (central: the peer's write response; peripheral: the central's
   confirmation of the indication). handle: set_args a; timeout_ms: set_args b */
silica_ble_tagged silica_ble_send(const uint8_t *data_ptr, uint64_t data_len) {
    int64_t timeout_ms = silica_ble_arg_b;
    session *s = session_of(silica_ble_arg_a);
    if (s == NULL) return err(3);
    pthread_mutex_lock(&s->mu);
    int phase = s->phase;
    int mtu = s->mtu;
    pthread_mutex_unlock(&s->mu);
    if (phase != PHASE_UP) return down();
    if (data_ptr == 0 || data_len == 0 || data_len > (uint64_t)mtu) return err(4);
    buf b = {0};
    arr bytes = b_array_open(&b, 1);
    b_put(&b, data_ptr, (size_t)data_len);
    b_array_close(&b, bytes);
    if (s->role == 0) {
        arr opts = b_array_open(&b, 8);
        prop_s(&b, "type", s->peer_write_cmd ? "command" : "request");
        b_array_close(&b, opts);
        int rc = call_simple(s, s->peer_rx, "org.bluez.GattCharacteristic1", "WriteValue", "aya{sv}", &b, timeout_ms);
        free(b.p);
        pthread_mutex_lock(&s->mu);
        int now = s->phase;
        pthread_mutex_unlock(&s->mu);
        if (now != PHASE_UP || rc == CALL_DEAD) return down();
        if (rc == CALL_TIMEOUT) return timed_out();
        if (rc == CALL_ERROR) return err(5);
        return ok((int64_t)data_len);
    }
    /* peripheral: the new value of tx, which bluetoothd indicates to the subscribed central */
    buf sig = {0};
    b_str(&sig, "org.bluez.GattCharacteristic1");
    arr changed = b_array_open(&sig, 8);
    b_align(&sig, 8);
    b_str(&sig, "Value");
    b_sig(&sig, "ay");
    b_align(&sig, 4);
    b_put(&sig, b.p, b.len);
    b_array_close(&sig, changed);
    arr invalidated = b_array_open(&sig, 4);
    b_array_close(&sig, invalidated);
    free(b.p);
    pthread_mutex_lock(&s->mu);
    s->confirms_pending = 1;
    pthread_mutex_unlock(&s->mu);
    int wrote = send_msg(s, MSG_SIGNAL, FLAG_NO_REPLY, take_serial(s), NULL, s->tx_path, "org.freedesktop.DBus.Properties",
                         "PropertiesChanged", NULL, 0, "sa{sv}as", &sig);
    free(sig.p);
    if (wrote < 0) return down();
    struct timespec until = deadline_in(timeout_ms);
    pthread_mutex_lock(&s->mu);
    int in_time = 1;
    while (s->confirms_pending > 0 && s->phase == PHASE_UP) {
        if (!wait_until(s, until)) { in_time = 0; break; }
    }
    int now = s->phase;
    int confirmed = s->confirms_pending == 0;
    pthread_mutex_unlock(&s->mu);
    if (now != PHASE_UP) return down();
    if (!in_time && !confirmed) return timed_out();
    return ok((int64_t)data_len);
}

/* Takes the oldest received segment into the thread's buffer; value is its length. A segment that arrived before the
   link went down is still answered. */
silica_ble_tagged silica_ble_recv(int64_t handle, int64_t max, int64_t timeout_ms) {
    session *s = session_of(handle);
    if (s == NULL) return err(3);
    struct timespec until = deadline_in(timeout_ms);
    pthread_mutex_lock(&s->mu);
    while (s->in_count == 0 && s->phase <= PHASE_UP) {
        if (!wait_until(s, until)) break;
    }
    if (s->in_count == 0) {
        int phase = s->phase;
        pthread_mutex_unlock(&s->mu);
        return phase > PHASE_UP ? down() : timed_out();
    }
    size_t cap = (max > 0 && max < SILICA_BLE_BUF) ? (size_t)max : SILICA_BLE_BUF;
    size_t n = s->inbox_len[s->in_head] < cap ? s->inbox_len[s->in_head] : cap;
    memcpy(silica_ble_rx, s->inbox[s->in_head], n);
    s->in_head = (s->in_head + 1) % INBOX_SLOTS;
    s->in_count--;
    pthread_mutex_unlock(&s->mu);
    silica_ble_rx_len = (uint64_t)n;
    return ok((int64_t)n);
}

/* The bytes of the last receive on this thread: a malloc'd span the compiler's string-out helper copies into a Silica
   string and frees (as silica_sockets_take). */
silica_ble_bytes silica_ble_take(int64_t handle) {
    silica_ble_bytes r;
    (void)handle;
    r.tag = 0;
    r.text_ptr = 0;
    r.text_len = 0;
    r.error_code = 0;
    if (silica_ble_rx_len > 0) {
        uint8_t *span = (uint8_t *)malloc(silica_ble_rx_len);
        if (span == 0) { r.tag = 1; r.error_code = 12; return r; }
        memcpy(span, silica_ble_rx, silica_ble_rx_len);
        r.text_ptr = span;
        r.text_len = silica_ble_rx_len;
    }
    return r;
}

/* Ends the session: stops the scan or withdraws the advertisement and the service, drops the connection, frees the
   handle. */
silica_ble_tagged silica_ble_close(int64_t handle) {
    session *s = session_of(handle);
    if (s == NULL) return err(3);
    pthread_mutex_lock(&s->mu);
    s->closing = 1;
    if (s->phase <= PHASE_UP) s->phase = PHASE_CLOSED;
    char device[PATH_MAX_LEN];
    snprintf(device, sizeof device, "%s", s->device);
    int dead = s->dead;
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    if (!dead) {
        if (s->role == 0) {
            call_simple(s, s->adapter, "org.bluez.Adapter1", "StopDiscovery", "", NULL, 1000);
            if (device[0]) call_simple(s, device, "org.bluez.Device1", "Disconnect", "", NULL, 2000);
        } else {
            buf b = {0};
            if (s->registered_adv) {
                b_str(&b, s->adv_path);
                call_simple(s, s->adapter, "org.bluez.LEAdvertisingManager1", "UnregisterAdvertisement", "o", &b, 1000);
            }
            b.len = 0;
            if (s->registered_app) {
                b_str(&b, s->app_path);
                call_simple(s, s->adapter, "org.bluez.GattManager1", "UnregisterApplication", "o", &b, 1000);
            }
            free(b.p);
        }
    }
    session_teardown(s);
    return ok(0);
}
