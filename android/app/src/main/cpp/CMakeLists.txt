cmake_minimum_required(VERSION 3.22.1)
project(llama_bridge)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# ---------------------------------------------------------------------------
# llama.cpp itself. This directory is NOT included in the zip -- clone it
# yourself (see fetch_llama_cpp.sh / README.md) so you control the exact
# pinned commit. It ships its own CMakeLists.txt that builds libllama +
# libggml as static libs.
# ---------------------------------------------------------------------------
add_subdirectory(llama.cpp)

# Reasonable mobile-friendly defaults. GGML_NATIVE must be OFF for Android
# cross-compilation (it tries to use -march=native for the *host* arch).
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP ON CACHE BOOL "" FORCE)

# ---------------------------------------------------------------------------
# Our thin bridge, compiled into the SAME shared library so Dart only ever
# has to dlopen one .so file.
# ---------------------------------------------------------------------------
add_library(llama_bridge SHARED
    llama_bridge.cpp
)

target_include_directories(llama_bridge PRIVATE
    llama.cpp/include
    llama.cpp/ggml/include
)

target_link_libraries(llama_bridge
    llama
    ggml
    android
    log
)

# Keep the binary lean.
target_compile_options(llama_bridge PRIVATE -O3 -fvisibility=hidden)
