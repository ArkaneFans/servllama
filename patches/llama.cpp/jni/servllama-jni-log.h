#pragma once

#include "servllama-jni.h"

#include <string>
#include <utility>

namespace servllama {

// The upstream logger owns verbosity. This adapter only joins continuation
// chunks and forwards UTF-8 lines to the app's existing logging pipeline.
class jni_log_sink {
public:
    jni_log_sink(uint64_t id, servllama_log_callback callback, void * data)
        : id_(id), callback_(callback), data_(data) {}

    void write(int level, const char * text, bool continuation = false) {
        if (!callback_ || !text) return;
        if (!continuation) {
            if (!pending_.empty() && level != level_) flush();
            level_ = level;
        }
        for (const char * p = text; *p; ++p) {
            if (*p == '\n' || *p == '\r') flush();
            else pending_.push_back(*p);
        }
    }

    void flush() {
        if (pending_.empty()) return;
        std::string message = std::move(pending_);
        pending_.clear();
        callback_(id_, level_, message.c_str(), data_);
    }

private:
    uint64_t id_;
    servllama_log_callback callback_;
    void * data_;
    std::string pending_;
    int level_ = SERVLLAMA_LOG_INFO;
};

} // namespace servllama
