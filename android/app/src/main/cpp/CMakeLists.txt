cmake_minimum_required(VERSION 3.22)
project(servllama_llama_jni LANGUAGES CXX)

add_library(servllama_llama_jni SHARED llama_jni.cpp)
target_compile_features(servllama_llama_jni PRIVATE cxx_std_17)
target_include_directories(servllama_llama_jni PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../patches/llama.cpp/jni")
target_compile_options(servllama_llama_jni PRIVATE -Wall -Wextra -Werror -fvisibility=hidden)
target_link_options(servllama_llama_jni PRIVATE
    "-Wl,-z,max-page-size=16384" "-Wl,--exclude-libs,ALL")
target_link_libraries(servllama_llama_jni PRIVATE dl)
