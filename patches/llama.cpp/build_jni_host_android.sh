#!/usr/bin/env bash
# Rebuild the pinned host while retaining hash-pinned accelerator/DSP binaries.
# A full accelerator rebuild requires the compatible Snapdragon toolchain.
set -euo pipefail

src="${1:?usage: build_jni_host_android.sh <source> <jni-directory> [build-directory]}"
dest="${2:?Missing JNI output directory}"
build="${3:-${src}/build-servllama-jni}"
: "${ANDROID_NDK_ROOT:?Set ANDROID_NDK_ROOT to an Android NDK r27d installation}"
cmake_bin="${CMAKE_BIN:-cmake}"
jobs="${BUILD_JOBS:-3}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app="$(cd "${script_dir}/../.." && pwd)"

python3 "${app}/tool/prepare_llama_jni.py" "${src}"
python3 "${app}/tool/write_llama_native_manifest.py" --verify-accelerators "${dest}"
ui_dir="${src}/ui/apps/chat"
[[ -d "${ui_dir}" ]] || ui_dir="${src}/tools/ui"
if [[ ! -f "${ui_dir}/dist/index.html" ]]; then
    echo "Build the pinned server UI with tool/build_llama_ui.ps1 before rebuilding the JNI host." >&2
    exit 1
fi

dev_build=ON
source_tag="$(git -C "${src}" describe --tags --exact-match HEAD 2>/dev/null || true)"
[[ "${source_tag}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] && dev_build=OFF
"${cmake_bin}" -S "${src}" -B "${build}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE="${ANDROID_NDK_ROOT}/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-28 \
    -DANDROID_STL=c++_static -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON \
    -DCMAKE_C_FLAGS=-D_GNU_SOURCE -DCMAKE_CXX_FLAGS=-D_GNU_SOURCE \
    -DBUILD_SHARED_LIBS=ON -DGGML_BACKEND_DL=ON \
    -DGGML_CPU_ALL_VARIANTS=ON -DGGML_SYSTEM_ARCH=ARM -DGGML_NATIVE=OFF \
    -DGGML_OPENMP=OFF -DGGML_LLAMAFILE=OFF \
    -DGGML_OPENCL=OFF -DGGML_HEXAGON=OFF \
    -DLLAMA_OPENSSL=OFF -DLLAMA_SUBPROCESS=OFF \
    -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_APP=OFF \
    -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_SERVER=ON \
    -DLLAMA_BUILD_IS_DEV="${dev_build}" \
    -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF

# Dynamic CPU variants are dependencies of ggml, hence of llama-server.
"${cmake_bin}" --build "${build}" --target llama-server -j "${jobs}"
mkdir -p "${dest}"
strip="${ANDROID_NDK_ROOT}/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip"
for name in libggml-base.so libggml.so libllama.so libllama-common.so libmtmd.so libllama-server-impl.so; do
    cp -L "${build}/bin/${name}" "${dest}/${name}"
    "${strip}" --strip-unneeded "${dest}/${name}"
done
for library in "${build}"/bin/libggml-cpu-*.so; do
    cp -L "${library}" "${dest}/$(basename "${library}")"
    "${strip}" --strip-unneeded "${dest}/$(basename "${library}")"
done
cp "${build}/bin/llama-server" "${dest}/libllama-server.so"
"${strip}" --strip-unneeded "${dest}/libllama-server.so"
chmod 755 "${dest}/libllama-server.so"

python3 "${app}/tool/write_llama_native_manifest.py" "${dest}" \
    --ndk "${ANDROID_NDK_ROOT}" --build-dir "${build}" --source "${src}"
