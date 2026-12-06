#pragma once

#include <stddef.h>
#include <stdint.h>

// Application-owned ABI. The ordinary llama-server executable still uses
// upstream's entry point; only the JNI host calls these functions.
#ifdef __cplusplus
extern "C" {
#endif

#define SERVLLAMA_JNI_ABI 2
#if defined(_WIN32)
#define SERVLLAMA_JNI_API __declspec(dllexport)
#else
#define SERVLLAMA_JNI_API __attribute__((visibility("default")))
#endif

SERVLLAMA_JNI_API int servllama_server_abi(void);
SERVLLAMA_JNI_API uint64_t servllama_server_current_run(void);
// Reserve before starting the worker, so cancellation cannot race its entry.
SERVLLAMA_JNI_API int servllama_server_prepare(uint64_t run_id);
SERVLLAMA_JNI_API int servllama_server_abandon(uint64_t run_id);
SERVLLAMA_JNI_API int servllama_server_stop(uint64_t run_id);
enum servllama_log_level {
    SERVLLAMA_LOG_DEBUG = 0,
    SERVLLAMA_LOG_INFO = 1,
    SERVLLAMA_LOG_WARNING = 2,
    SERVLLAMA_LOG_ERROR = 3,
};
// Messages are UTF-8 diagnostics. The callback runs on the logger thread and
// is fully drained/detached before servllama_server_run returns.
typedef void (*servllama_log_callback)(uint64_t run_id, int level, const char * message, void * user_data);
// Blocks until HTTP threads, model contexts and stream sessions are released.
// 64: invalid arguments; 70: native exception; 75: busy; 130: cancelled early.
SERVLLAMA_JNI_API int servllama_server_run(uint64_t run_id, int argc, char ** argv, const char * native_library_dir,
                                             servllama_log_callback log_callback, void * log_data);
// Registry enumeration, never the CLI --list-devices action (which exits).
// 0: success; 64: invalid buffer/path; 70: exception; 75: runtime busy.
SERVLLAMA_JNI_API int servllama_server_probe(const char * native_library_dir, char * output, size_t capacity);

#ifdef __cplusplus
}
#endif
