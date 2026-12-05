#pragma once

#include <cstdint>
#include <functional>
#include <mutex>
#include <utility>

namespace servllama {

// A callback may capture the server's stack. Invoke and clear it under the
// same lock, so teardown waits for any in-flight stop before destroying it.
class jni_control {
public:
    bool prepare(uint64_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id == 0 || id_ != 0) return false;
        id_ = id;
        entered_ = false;
        stopped_ = false;
        return true;
    }

    bool enter(uint64_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id_ != id || id == 0 || entered_) return false;
        entered_ = true;
        // Keep a stop requested between prepare() and worker entry.
        return true;
    }

    bool stop(uint64_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id_ != id || id == 0) return false;
        if (!stopped_) {
            stopped_ = true;
            if (handler_) handler_(0);
        }
        return true;
    }

    bool stopped(uint64_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        return id_ == id && stopped_;
    }

    bool busy() {
        std::lock_guard<std::mutex> lock(mutex_);
        return id_ != 0;
    }

    uint64_t current_run() {
        std::lock_guard<std::mutex> lock(mutex_);
        return id_;
    }

    void install(uint64_t id, std::function<void(int)> handler) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id_ != id || !entered_) return;
        handler_ = std::move(handler);
        if (stopped_) handler_(0);
    }

    void clear(uint64_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id_ == id) handler_ = nullptr;
    }

    bool finish(uint64_t id, bool abandoned = false) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (id_ != id || id == 0 || (abandoned && entered_)) return false;
        handler_ = nullptr;
        id_ = 0;
        entered_ = false;
        stopped_ = false;
        return true;
    }

private:
    std::mutex mutex_;
    uint64_t id_ = 0;
    bool entered_ = false;
    bool stopped_ = false;
    std::function<void(int)> handler_;
};

template<typename F> class scope_exit {
public:
    explicit scope_exit(F action) : action_(std::move(action)) {}
    scope_exit(const scope_exit &) = delete;
    ~scope_exit() { action_(); }
private:
    F action_;
};

} // namespace servllama
