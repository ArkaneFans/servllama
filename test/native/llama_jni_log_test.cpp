#include "servllama-jni-log.h"
#include "log.h"

#include <cassert>
#include <chrono>
#include <cstdlib>
#include <future>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

// The logger test has no terminal or model runtime.
bool tty_can_use_colors() { return false; }
bool tty_enable_ansi() { return false; }
extern "C" void ggml_abort(const char *, int, const char *, ...) { std::abort(); }

struct record { uint64_t id; int level; std::string message; };
static void collect(uint64_t id, int level, const char * message, void * data) {
    static_cast<std::vector<record> *>(data)->push_back({id, level, message});
}

int main() {
    std::vector<record> records;
    servllama::jni_log_sink sink(7, collect, &records);
    sink.write(SERVLLAMA_LOG_INFO, "load_tensors: offloading ");
    sink.write(SERVLLAMA_LOG_INFO, "36 layers to HTP0\n", true);
    sink.write(SERVLLAMA_LOG_INFO, "print_info: 模型架构 🦙\n");
    sink.write(SERVLLAMA_LOG_ERROR, "ggml-hexagon: cannot open '/models/model.gguf'\n");
    assert(records.size() == 3);
    assert(records[0].id == 7 && records[0].message == "load_tensors: offloading 36 layers to HTP0");
    assert(records[1].message == "print_info: 模型架构 🦙");
    assert(records[2].level == SERVLLAMA_LOG_ERROR);
    assert(records[2].message.find("/models/model.gguf") != std::string::npos);
    sink.write(SERVLLAMA_LOG_INFO, ("ggml-hexagon: " + std::string(20'000, 'x') + "\n").c_str());
    assert(records.back().message.size() > 20'000);
    sink.write(SERVLLAMA_LOG_INFO, "final partial line");
    sink.flush();
    assert(records.back().message == "final partial line");

    auto * log = common_log_init();
    common_log_set_stdo(log, false);
    std::vector<std::string> delivered;
    common_log_set_callback(log, [](ggml_log_level, const char * text, void * data) {
        static_cast<std::vector<std::string> *>(data)->emplace_back(text);
    }, &delivered);
    common_log_add(log, GGML_LOG_LEVEL_INFO, "%s", "model loading\n");
    common_log_add(log, GGML_LOG_LEVEL_ERROR, "%s", "kernel error\n");
    common_log_set_callback(log, nullptr, nullptr);
    assert((delivered == std::vector<std::string>{"model loading\n", "kernel error\n"}));
    common_log_add(log, GGML_LOG_LEVEL_INFO, "%s", "after detach\n");
    common_log_flush(log);
    assert(delivered.size() == 2);

    std::promise<void> entered, release;
    auto released = release.get_future().share();
    struct waiting { std::promise<void> * entered; std::shared_future<void> released; } wait{&entered, released};
    common_log_set_callback(log, [](ggml_log_level, const char *, void * data) {
        auto & state = *static_cast<waiting *>(data);
        state.entered->set_value();
        state.released.wait();
    }, &wait);
    common_log_add(log, GGML_LOG_LEVEL_INFO, "%s", "in flight\n");
    entered.get_future().wait();
    auto clearing = std::async(std::launch::async, [&] { common_log_set_callback(log, nullptr, nullptr); });
    assert(clearing.wait_for(std::chrono::milliseconds(20)) == std::future_status::timeout);
    release.set_value();
    clearing.get();

    common_log_set_callback(log, [](ggml_log_level, const char *, void *) { throw std::runtime_error("sink failed"); }, nullptr);
    common_log_add(log, GGML_LOG_LEVEL_ERROR, "%s", "logger failure\n");
    common_log_flush(log);
    common_log_set_callback(log, nullptr, nullptr);
    common_log_free(log);
    std::cout << "JNI logs: UTF-8, complete lines, ordered delivery and callback teardown passed\n";
}
