#include "NativeClient.h"
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>
#include "uart/uart.h"
#include "comms.h"
#include "ui.h"
#include "util.h"
#include "proxmark3.h"
#include "cmdmain.h"
#include "pm3_cmd.h"
#include "fileutils.h"
#include "common.h"
extern const struct version_information_t g_version_information;
static pc_send_fn sender;
static pc_output_fn output;
static void *user;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static uint8_t incoming[1048576];
static size_t count;
static atomic_int ready;
static atomic_int cancelled;
static atomic_uint timeout_ms = 30;
static int initialized;
void pc_emit(const char *text) { if (output) output(text, user); }
int pc_cancelled(void) { return atomic_load(&cancelled); }
void pc_cancel(void) { atomic_store(&cancelled, 1); }
void pc_request_stop(void) {
    if (pc_cancelled() && atomic_load(&ready) && g_session.pm3_present && g_conn.run)
        SendCommandNG(CMD_BREAK_LOOP, NULL, 0);
}
void pc_initialize(pc_send_fn send, pc_output_fn sink, void *context) {
    sender = send; output = sink; user = context;
    if (!initialized) { pm3_init(); initialized = 1; }
    g_session.incognito = true;
    g_session.supports_colors = false;
    g_session.hf_field_timeout_sec = 0;
    g_printAndLog = PRINTANDLOG_PRINT;
}
void pc_storage_path(const char *path) { for (savePaths_t index = spDefault; index < spItemCount; index++) setDefaultPath(index, path); }
void pc_receive(const uint8_t *bytes, size_t length) {
    pthread_mutex_lock(&lock);
    if (length > sizeof(incoming) - count) { atomic_store(&ready, 0); }
    else { memcpy(incoming + count, bytes, length); count += length; }
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}
void pc_transport_state(int state) {
    pthread_mutex_lock(&lock);
    atomic_store(&ready, state);
    count = 0;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&lock);
}
int pc_connect(void) {
    atomic_store(&cancelled, 0);
    if (!atomic_load(&ready) || !OpenProxmark(&g_session.current_device, "mobile:", false, 0, false, 460800)) return PM3_ENOTTY;
    int result = TestProxmark(g_session.current_device);
    if (result != PM3_SUCCESS) { pc_transport_state(0); CloseProxmark(g_session.current_device); g_session.pm3_present = false; }
    return result;
}
void pc_disconnect(void) {
    pc_cancel(); pc_transport_state(0);
    if (g_session.pm3_present) CloseProxmark(g_session.current_device);
    g_session.pm3_present = false;
}
void pc_prepare_execute(void) { atomic_store(&cancelled, 0); }
int pc_execute(const char *command) {
    if (pc_cancelled()) return PM3_EOPABORTED;
    return CommandReceived(command);
}
int pc_capabilities_version(void) { return CAPABILITIES_VERSION; }
const char *pc_source_revision(void) { return "256f30f0fa7cb2fe84588f3d7ceb5eb3571a3363"; }
const char *pc_build_version(void) { return g_version_information.gitversion; }
int pc_runtime_capabilities(void) { return g_session.pm3_present ? g_pm3_capabilities.version : -1; }
serial_port uart_open(const char *name, uint32_t speed, bool silent) {
    if (strcmp(name, "mobile:") || !atomic_load(&ready)) return INVALID_SERIAL_PORT;
    g_conn.send_via_ip = PM3_NONE; g_conn.uart_speed = speed;
    return &ready;
}
void uart_close(const serial_port port) { uart_wakeup(); }
int uart_receive(const serial_port port, uint8_t *bytes, uint32_t maximum, uint32_t *length) {
    pthread_mutex_lock(&lock);
    while (count < maximum && atomic_load(&ready) && g_conn.run) {
        struct timespec time; clock_gettime(CLOCK_REALTIME, &time);
        time.tv_nsec += (long)atomic_load(&timeout_ms) * 1000000;
        time.tv_sec += time.tv_nsec / 1000000000; time.tv_nsec %= 1000000000;
        int waited = pthread_cond_timedwait(&changed, &lock, &time);
        if (waited && !count) break;
    }
    *length = count >= maximum ? maximum : 0;
    if (*length) { memcpy(bytes, incoming, *length); count -= *length; memmove(incoming, incoming + *length, count); }
    int result = atomic_load(&ready) ? (*length ? PM3_SUCCESS : PM3_ENODATA) : PM3_ENOTTY;
    pthread_mutex_unlock(&lock);
    return result;
}
int uart_send(const serial_port port, const uint8_t *bytes, const uint32_t length) { return atomic_load(&ready) && sender && sender(bytes, length, user) == 0 ? PM3_SUCCESS : PM3_EIO; }
bool uart_set_speed(serial_port port, const uint32_t speed) { return true; }
uint32_t uart_get_speed(const serial_port port) { return 460800; }
void uart_wakeup(void) { pthread_mutex_lock(&lock); pthread_cond_broadcast(&changed); pthread_mutex_unlock(&lock); }
int uart_reconfigure_timeouts(uint32_t value) { atomic_store(&timeout_ms, value ? value : 1); return PM3_SUCCESS; }
uint32_t uart_get_timeouts(void) { return atomic_load(&timeout_ms); }
bool uart_bind(void *socket, const char *address, const char *port, bool ipv6) { return false; }

void disableAppNap(const char *reason) {}
void enableAppNap(void) {}
void makeFocusable(void) {}
void makeUnfocusable(void) {}
