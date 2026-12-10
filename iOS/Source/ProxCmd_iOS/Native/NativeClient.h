#ifndef PROXCMD_NATIVE_CLIENT_H
#define PROXCMD_NATIVE_CLIENT_H
#include <stdint.h>
#include <stddef.h>
typedef int (*pc_send_fn)(const uint8_t *, size_t, void *);
typedef void (*pc_output_fn)(const char *, void *);
void pc_initialize(pc_send_fn send, pc_output_fn output, void *context);
void pc_storage_path(const char *path);
void pc_receive(const uint8_t *bytes, size_t length);
void pc_transport_state(int ready);
int pc_connect(void);
void pc_disconnect(void);
void pc_prepare_execute(void);
int pc_execute(const char *command);
void pc_cancel(void);
void pc_request_stop(void);
int pc_cancelled(void);
void pc_emit(const char *text);
int pc_capabilities_version(void);
const char *pc_source_revision(void);
const char *pc_build_version(void);
int pc_runtime_capabilities(void);
#endif
