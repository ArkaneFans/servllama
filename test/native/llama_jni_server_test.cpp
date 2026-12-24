#include "servllama-jni.h"

#include <cassert>
#include <filesystem>
#include <iostream>
#include <string>
#include <vector>

static void collect(uint64_t, int, const char * text, void * data) {
    static_cast<std::vector<std::string> *>(data)->emplace_back(text);
}

int main(int argc, char ** argv) {
    assert(argc == 2);
    const std::string directory = std::filesystem::absolute(argv[1]).string();
    assert(servllama_server_abi() == 2);
    assert(servllama_server_prepare(1) == 1);
    assert(servllama_server_stop(1) == 1);
    assert(servllama_server_run(1, 0, nullptr, directory.c_str(), nullptr, nullptr) == 130);
    assert(servllama_server_current_run() == 0);

    for (uint64_t id = 2; id < 5; ++id) {
        char program[] = "llama-server";
        char model_flag[] = "--model";
        char missing[] = "/nonexistent-servllama-test/model.gguf";
        char device_flag[] = "--device";
        char none[] = "none";
        char port_flag[] = "--port";
        char port[] = "0";
        char * arguments[] = {program, model_flag, missing, device_flag, none, port_flag, port, nullptr};
        std::vector<std::string> logs;
        assert(servllama_server_prepare(id) == 1);
        assert(servllama_server_run(id, 7, arguments, directory.c_str(), collect, &logs) == 1);
        assert(servllama_server_current_run() == 0);
        assert(!logs.empty());
        assert(servllama_server_stop(id) == 0);
    }
    std::cout << "JNI server: ABI, early cancellation, failed-load cleanup and restart passed\n";
}
