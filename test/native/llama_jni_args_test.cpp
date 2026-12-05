#include "arg.h"
#include "log.h"

#include <cassert>
#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>

static bool parse(std::vector<std::string> arguments, common_params & params) {
    std::vector<char *> argv;
    for (auto & argument : arguments) argv.push_back(argument.data());
    return common_params_parse_jni(static_cast<int>(argv.size()), argv.data(), params, LLAMA_EXAMPLE_SERVER);
}

int main(int argc, char ** argv) {
    if (argc == 2 && std::string(argv[1]) == "cli-version") {
        char program[] = "server", version[] = "--version";
        char * arguments[] = {program, version};
        common_params params;
        common_params_parse(2, arguments, params, LLAMA_EXAMPLE_SERVER);
        return 99; // The ordinary executable still exits successfully.
    }
    common_log_set_stdo(common_log_main(), false);
    for (const auto & action : {"--help", "-h", "--usage", "--version", "--cache-list", "--list-devices", "--completion-bash"}) {
        common_params action_params;
        assert(!parse({"server", "--model", "/model.gguf", action}, action_params));
    }
    common_params params;
    assert(parse({"server", "--model", "/model.gguf", "--alias", "--help", "--device", "none",
                  "--ctx-size", "4096", "--batch-size", "2048", "--threads", "4", "--parallel", "1",
                  "--image-max-tokens", "256", "--flash-attn", "off", "--cache-type-k", "q8_0",
                  "--cache-type-v", "f16", "--embeddings", "--pooling", "mean", "--log-verbosity", "3",
                  "--ctx_size", "8192", "--threads-batch", "6", "--ubatch-size", "128",
                  "--no-context-shift"}, params));
    assert(params.n_ctx == 8192 && params.n_ubatch == 128 && params.cpuparams_batch.n_threads == 6);
    assert(params.embedding && params.pooling_type == LLAMA_POOLING_TYPE_MEAN);
    assert(params.cache_type_k == GGML_TYPE_Q8_0 && !params.ctx_shift);
    common_params unrestricted;
    assert(parse({"server", "--model", "/model.gguf", "--models-dir", "/models", "--tools", "read_file",
                  "--mcp-servers-json", "{}"}, unrestricted));
    assert(unrestricted.models_dir == "/models");
    assert(unrestricted.server_tools == std::vector<std::string>{"read_file"});
    assert(unrestricted.mcp_servers_json == "{}");
    common_params invalid;
    assert(!parse({"server", "--model", "/model.gguf", "--future-unknown-option", "1"}, invalid));
    assert(!parse({"server", "--model", "/model.gguf", "--ctx-size"}, invalid));
    assert(!parse({"server", "--model", "/model.gguf", "--ctx-size", "invalid"}, invalid));

    std::vector<std::string> logs;
    common_log_set_callback(common_log_main(), [](ggml_log_level, const char * message, void * data) {
        static_cast<std::vector<std::string> *>(data)->emplace_back(message);
    }, &logs);
    common_params trace;
    assert(parse({"server", "--model", "/model.gguf", "--verbosity", "4"}, trace));
    assert(trace.verbosity == 4 && common_log_get_verbosity_thold() == 4);
    LOG_DBG("%s", "hidden debug\n");
    common_log_flush(common_log_main());
    assert(logs.empty());
    common_params debug;
    assert(parse({"server", "--model", "/model.gguf", "-lv", "5"}, debug));
    LOG_DBG("%s", "visible debug\n");
    common_log_flush(common_log_main());
    assert(logs.size() == 1 && logs[0].find("visible debug") != std::string::npos);
    common_params bad_option;
    assert(!parse({"server", "--model", "/model.gguf", "--unknown-option"}, bad_option));
    common_log_flush(common_log_main());
    assert(logs.size() == 2 && logs.back().find("--unknown-option") != std::string::npos);
    common_params disabled;
    assert(parse({"server", "--model", "/model.gguf", "--log-disable"}, disabled));
    LOG_ERR("%s", "hidden error\n");
    common_log_flush(common_log_main());
    assert(logs.size() == 2);
    common_log_set_callback(common_log_main(), nullptr, nullptr);
    std::cout << "JNI args: upstream parsing, no whitelist, native verbosity and CLI return handling passed\n";
}
