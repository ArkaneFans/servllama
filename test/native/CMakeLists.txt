cmake_minimum_required(VERSION 3.22)
project(servllama_jni_tests LANGUAGES CXX)

set(LLAMA_SOURCE_DIR "" CACHE PATH "Patched llama.cpp checkout")
set(LLAMA_BUILD_DIR "" CACHE PATH "Host llama.cpp build with shared libraries")
if(NOT IS_DIRECTORY "${LLAMA_SOURCE_DIR}/tools/server" OR NOT IS_DIRECTORY "${LLAMA_BUILD_DIR}/bin")
    message(FATAL_ERROR "Set LLAMA_SOURCE_DIR and LLAMA_BUILD_DIR to a patched host build")
endif()

find_package(Threads REQUIRED)
enable_testing()

get_filename_component(APP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
foreach(name IN ITEMS llama-common llama ggml ggml-base llama-server-impl mtmd)
    find_library(LIB_${name} NAMES ${name} PATHS "${LLAMA_BUILD_DIR}/bin" NO_DEFAULT_PATH REQUIRED)
endforeach()

function(jni_test name)
    add_executable(${name} "${name}.cpp" ${ARGN})
    target_compile_features(${name} PRIVATE cxx_std_17)
    target_compile_options(${name} PRIVATE $<$<CXX_COMPILER_ID:MSVC>:/UNDEBUG> $<$<NOT:$<CXX_COMPILER_ID:MSVC>>:-UNDEBUG>)
    target_include_directories(${name} PRIVATE
        "${APP_ROOT}/patches/llama.cpp/jni"
        "${LLAMA_SOURCE_DIR}"
        "${LLAMA_SOURCE_DIR}/common"
        "${LLAMA_SOURCE_DIR}/include"
        "${LLAMA_SOURCE_DIR}/ggml/include"
        "${LLAMA_SOURCE_DIR}/tools/server"
        "${LLAMA_SOURCE_DIR}/tools/mtmd"
        "${LLAMA_SOURCE_DIR}/vendor")
    target_link_libraries(${name} PRIVATE Threads::Threads)
    add_test(NAME ${name} COMMAND ${name} "${LLAMA_BUILD_DIR}/bin")
    set_tests_properties(${name} PROPERTIES TIMEOUT 20)
endfunction()

jni_test(llama_jni_control_test)
jni_test(llama_jni_log_test "${LLAMA_SOURCE_DIR}/common/log.cpp" "${LLAMA_SOURCE_DIR}/common/json.cpp")
jni_test(llama_jni_args_test)
target_link_libraries(llama_jni_args_test PRIVATE ${LIB_llama-common} ${LIB_llama} ${LIB_ggml} ${LIB_ggml-base})
add_test(NAME llama_jni_cli_version COMMAND llama_jni_args_test cli-version)

jni_test(llama_jni_queue_test)
target_link_libraries(llama_jni_queue_test PRIVATE ${LIB_llama-server-impl} ${LIB_llama-common} ${LIB_llama} ${LIB_ggml} ${LIB_ggml-base} ${LIB_mtmd})
jni_test(llama_jni_server_test)
target_link_libraries(llama_jni_server_test PRIVATE ${LIB_llama-server-impl})
