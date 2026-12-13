# ---------------------------------------------------------------------------
# JNI 桥 + llama.cpp（静态链入同一个 .so）
#
# 设计口径：
# 1. llama.cpp **静态**链接进 libtaskflow_llm.so，而不是再额外产出
#    libllama.so / libggml*.so 四个库。理由：
#    - 少四个 .so 就少四处 System.loadLibrary 顺序依赖；
#    - APK 里符号表只出现一份，strip 之后体积与动态链接近；
#    - 版本是钉死的（b12939），不需要各库独立升级。
# 2. llama.cpp 源码不进 Git（192 MB），由 third_party/README.md 记录获取与
#    校验方式。缺失时这里直接致命报错并给出可复制的命令，**不静默跳过**——
#    静默跳过会让构建"成功"但 APK 里没有推理能力。
# 3. 只编 arm64-v8a 与 x86_64：前者是真机目标，后者只为模拟器验证。
# ---------------------------------------------------------------------------
cmake_minimum_required(VERSION 3.22.1)
project(taskflow_llm CXX C)

set(LLAMA_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../third_party/llama.cpp")
if(NOT EXISTS "${LLAMA_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
        "找不到 llama.cpp 源码：${LLAMA_DIR}\n"
        "本仓库不提交该源码（解压后约 192 MB）。准备方式见 third_party/README.md，摘要：\n"
        "  1) 下载 tag b12939 源码包并核对 SHA-256 = 600D7B65...55AF\n"
        "  2) 解压出的 llama.cpp-b12939/ 放到 third_party/llama.cpp/\n")
endif()

# 在 add_subdirectory 之前用 FORCE 写死，避免 llama.cpp 的默认值（ON）生效。
set(BUILD_SHARED_LIBS       OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS       OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER      OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS       OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL              OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP             OFF CACHE BOOL "" FORCE)
set(GGML_CCACHE             OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_TESTS        OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES     OFF CACHE BOOL "" FORCE)
# 第一版按兼容性优先：不启用 armv8.2 fp16/dotprod，老 arm64 设备也能跑。
# 代价是 fp16 SIMD 路径未启用（见 third_party/README.md「已知取舍」）。
set(GGML_NATIVE             OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL         OFF CACHE BOOL "" FORCE)

add_subdirectory("${LLAMA_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/llama.cpp" EXCLUDE_FROM_ALL)

# 调试包也要让推理内核运行在优化模式：否则 JNI 是 -O2，llama/ggml
# 却默认 -O0，真机性能测试会被调试编译方式严重扭曲。保留调试符号。
foreach(llm_target llama ggml ggml-base ggml-cpu)
    if(TARGET ${llm_target})
        target_compile_options(${llm_target} PRIVATE $<$<CONFIG:Debug>:-O2>)
    endif()
endforeach()

add_library(taskflow_llm SHARED llama_jni.cpp)

target_compile_features(taskflow_llm PRIVATE cxx_std_17)
# 只藏符号，不关异常/RTTI：llama.cpp 内部用到了它们，关掉省不了多少体积，
# 反而可能在异常穿越边界时出问题。
target_compile_options(taskflow_llm PRIVATE -fvisibility=hidden -O2)

# 静态链 llama，使 JNI 符号不导出（-fvisibility=hidden 已挡住，双保险）。
target_link_libraries(taskflow_llm PRIVATE llama ${CMAKE_DL_LIBS} log)

# 把 llama 的静态库符号藏起来：导出表只留 JNI 入口，进一步缩小 strip 后的体积。
target_link_options(taskflow_llm PRIVATE
    "-Wl,--exclude-libs,ALL"
    "-Wl,--gc-sections"
    "-Wl,--no-undefined")
