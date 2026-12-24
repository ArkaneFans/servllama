#include <jni.h>
#include <dlfcn.h>

#include "servllama-jni.h"

#include <atomic>
#include <cstring>
#include <mutex>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

struct engine_api {
    void * handle = nullptr;
    decltype(&servllama_server_abi) abi = nullptr;
    decltype(&servllama_server_current_run) current_run = nullptr;
    decltype(&servllama_server_prepare) prepare = nullptr;
    decltype(&servllama_server_abandon) abandon = nullptr;
    decltype(&servllama_server_stop) stop = nullptr;
    decltype(&servllama_server_run) run = nullptr;
    decltype(&servllama_server_probe) probe = nullptr;
};

engine_api api;
std::mutex api_mutex;
std::atomic<bool> api_ready{false};

class java_log_sink {
public:
    java_log_sink(JNIEnv * env, jobject host) : caller_(env) {
        if (env->GetJavaVM(&vm_) != JNI_OK) throw std::runtime_error("JNI VM is unavailable");
        jclass klass = env->GetObjectClass(host);
        if (!klass) throw std::runtime_error("JNI logger class is unavailable");
        method_ = env->GetMethodID(klass, "onNativeLog", "(JI[B)V");
        env->DeleteLocalRef(klass);
        if (!method_) throw std::runtime_error("JNI logger method is unavailable");
        host_ = env->NewGlobalRef(host);
        if (!host_) throw std::runtime_error("JNI logger reference is unavailable");
    }

    ~java_log_sink() { caller_->DeleteGlobalRef(host_); }

    static void receive(uint64_t id, int level, const char * message, void * data) noexcept {
        auto & sink = *static_cast<java_log_sink *>(data);
        JNIEnv * env = nullptr;
        const jint state = sink.vm_->GetEnv(reinterpret_cast<void **>(&env), JNI_VERSION_1_6);
        const bool attach = state == JNI_EDETACHED;
        if (attach && sink.vm_->AttachCurrentThread(&env, nullptr) != JNI_OK) return;
        if (!env) return;
        // Use ordinary UTF-8 bytes, not NewStringUTF's modified UTF-8. This
        // keeps non-ASCII model metadata intact without retaining local refs.
        const auto length = static_cast<jsize>(std::strlen(message));
        jbyteArray bytes = env->NewByteArray(length);
        if (bytes) {
            env->SetByteArrayRegion(bytes, 0, length, reinterpret_cast<const jbyte *>(message));
            if (!env->ExceptionCheck()) env->CallVoidMethod(sink.host_, sink.method_, static_cast<jlong>(id), static_cast<jint>(level), bytes);
            env->DeleteLocalRef(bytes);
        }
        // Logging must not poison an inference/log worker with a Java error.
        if (env->ExceptionCheck()) env->ExceptionClear();
        if (attach) sink.vm_->DetachCurrentThread();
    }

private:
    JNIEnv * caller_;
    JavaVM * vm_ = nullptr;
    jobject host_ = nullptr;
    jmethodID method_ = nullptr;
};

void fail(JNIEnv * env, const char * type, const char * message) {
    jclass klass = env->FindClass(type);
    if (klass != nullptr) env->ThrowNew(klass, message);
}

// GetStringUTFChars uses modified UTF-8. Encode UTF-16 explicitly so model
// filenames and aliases containing supplementary characters keep working.
std::string utf8(JNIEnv * env, jstring value) {
    if (value == nullptr) throw std::invalid_argument("Missing native argument");
    const jsize length = env->GetStringLength(value);
    const jchar * chars = env->GetStringChars(value, nullptr);
    if (chars == nullptr) throw std::runtime_error("Native argument allocation failed");
    std::string result;
    try {
        result.reserve(static_cast<size_t>(length));
        for (jsize i = 0; i < length; ++i) {
            uint32_t cp = chars[i];
            if (cp == 0) throw std::invalid_argument("Native argument contains NUL");
            if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < length && chars[i + 1] >= 0xdc00 && chars[i + 1] <= 0xdfff) {
                cp = 0x10000 + ((cp - 0xd800) << 10) + (chars[++i] - 0xdc00);
            } else if (cp >= 0xd800 && cp <= 0xdfff) {
                cp = 0xfffd;
            }
            if (cp <= 0x7f) {
                result.push_back(static_cast<char>(cp));
            } else if (cp <= 0x7ff) {
                result.push_back(static_cast<char>(0xc0 | (cp >> 6)));
                result.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
            } else if (cp <= 0xffff) {
                result.push_back(static_cast<char>(0xe0 | (cp >> 12)));
                result.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3f)));
                result.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
            } else {
                result.push_back(static_cast<char>(0xf0 | (cp >> 18)));
                result.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3f)));
                result.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3f)));
                result.push_back(static_cast<char>(0x80 | (cp & 0x3f)));
            }
        }
    } catch (...) {
        env->ReleaseStringChars(value, chars);
        throw;
    }
    env->ReleaseStringChars(value, chars);
    return result;
}

template<typename T> T symbol(void * handle, const char * name) {
    auto address = reinterpret_cast<T>(dlsym(handle, name));
    if (address == nullptr) throw std::runtime_error("JNI server ABI is missing");
    return address;
}

void initialize(const std::string & directory) {
    std::lock_guard<std::mutex> lock(api_mutex);
    if (api.handle != nullptr) return;
    if (directory.empty() || directory.front() != '/') throw std::invalid_argument("Invalid library directory");
    // The JNI shim is loaded by System.loadLibrary. This dlopen therefore
    // uses the app classloader namespace, including optional vendor libraries.
    void * handle = dlopen((directory + "/libllama-server-impl.so").c_str(), RTLD_NOW | RTLD_LOCAL);
    if (handle == nullptr) throw std::runtime_error("Bundled llama.cpp could not be loaded");
    try {
        engine_api loaded;
        loaded.abi = symbol<decltype(loaded.abi)>(handle, "servllama_server_abi");
        if (loaded.abi() != SERVLLAMA_JNI_ABI) throw std::runtime_error("JNI server ABI does not match");
        loaded.current_run = symbol<decltype(loaded.current_run)>(handle, "servllama_server_current_run");
        loaded.prepare = symbol<decltype(loaded.prepare)>(handle, "servllama_server_prepare");
        loaded.abandon = symbol<decltype(loaded.abandon)>(handle, "servllama_server_abandon");
        loaded.stop = symbol<decltype(loaded.stop)>(handle, "servllama_server_stop");
        loaded.run = symbol<decltype(loaded.run)>(handle, "servllama_server_run");
        loaded.probe = symbol<decltype(loaded.probe)>(handle, "servllama_server_probe");
        loaded.handle = handle;
        api = loaded;
        api_ready.store(true, std::memory_order_release);
        // Keep code/registries loaded for the worker process lifetime. Each run releases
        // model and HTTP resources before returning; unloading code is unsafe.
    } catch (...) {
        dlclose(handle);
        throw;
    }
}

} // namespace

extern "C" JNIEXPORT jint JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeInitialize(JNIEnv * env, jobject, jstring directory) {
    try {
        initialize(utf8(env, directory));
        return SERVLLAMA_JNI_ABI;
    } catch (...) {
        if (!env->ExceptionCheck()) fail(env, "java/lang/UnsatisfiedLinkError", "llama.cpp JNI bundle is unavailable or incompatible");
        return 0;
    }
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeCurrentRun(JNIEnv * env, jobject) {
    try {
        return api_ready.load(std::memory_order_acquire) ? static_cast<jlong>(api.current_run()) : 0;
    } catch (...) {
        fail(env, "java/lang/IllegalStateException", "Native run state is unavailable");
        return 0;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativePrepare(JNIEnv * env, jobject, jlong id) {
    try {
        return id > 0 && api_ready.load(std::memory_order_acquire) && api.prepare(static_cast<uint64_t>(id)) != 0;
    } catch (...) {
        fail(env, "java/lang/IllegalStateException", "Native run could not be reserved");
        return false;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeAbandon(JNIEnv * env, jobject, jlong id) {
    try {
        return id > 0 && api_ready.load(std::memory_order_acquire) && api.abandon(static_cast<uint64_t>(id)) != 0;
    } catch (...) {
        fail(env, "java/lang/IllegalStateException", "Native reservation could not be released");
        return false;
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeStop(JNIEnv * env, jobject, jlong id) {
    try {
        return id > 0 && api_ready.load(std::memory_order_acquire) && api.stop(static_cast<uint64_t>(id)) != 0;
    } catch (...) {
        fail(env, "java/lang/IllegalStateException", "Native stop request failed");
        return false;
    }
}

extern "C" JNIEXPORT jint JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeRun(JNIEnv * env, jobject host, jlong id, jobjectArray arguments, jstring directory) {
    try {
        if (!api_ready.load(std::memory_order_acquire) || arguments == nullptr) throw std::invalid_argument("Native runtime is unprepared");
        const jsize count = env->GetArrayLength(arguments);
        const std::string path = utf8(env, directory);
        std::vector<std::string> strings = {"llama-server"};
        strings.reserve(static_cast<size_t>(count) + 1);
        for (jsize i = 0; i < count; ++i) {
            auto value = static_cast<jstring>(env->GetObjectArrayElement(arguments, i));
            try {
                strings.push_back(utf8(env, value));
            } catch (...) {
                if (value != nullptr) env->DeleteLocalRef(value);
                throw;
            }
            env->DeleteLocalRef(value);
        }
        std::vector<char *> argv;
        for (auto & value : strings) argv.push_back(value.data());
        argv.push_back(nullptr);
        java_log_sink logs(env, host);
        return api.run(static_cast<uint64_t>(id), static_cast<int>(strings.size()), argv.data(), path.c_str(), java_log_sink::receive, &logs);
    } catch (...) {
        if (!env->ExceptionCheck()) fail(env, "java/lang/IllegalArgumentException", "Native server arguments could not be prepared");
        return 64;
    }
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_arkanefans_servllama_LlamaNativeRuntime_nativeProbe(JNIEnv * env, jobject, jstring directory) {
    try {
        const std::string path = utf8(env, directory);
        char output[8192] = {};
        if (!api_ready.load(std::memory_order_acquire)) throw std::runtime_error("Native runtime is unavailable");
        const int code = api.probe(path.c_str(), output, sizeof(output));
        if (code != 0) {
            fail(env, "java/lang/IllegalStateException", code == 75 ? "Native runtime is busy" : "Native device probe failed");
            return nullptr;
        }
        return env->NewStringUTF(output);
    } catch (...) {
        if (!env->ExceptionCheck()) fail(env, "java/lang/IllegalStateException", "Native device probe failed");
        return nullptr;
    }
}
