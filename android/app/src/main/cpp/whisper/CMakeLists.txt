cmake_minimum_required(VERSION 3.10)

project(vocaphone_whisper)

set(CMAKE_CXX_STANDARD 17)
set(WHISPER_LIB_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../third_party/whisper.cpp)
# Normalised away from the ".." segments, because -ffile-prefix-map below has to
# match the path the compiler actually receives, and that one is always resolved.
get_filename_component(WHISPER_LIB_DIR "${WHISPER_LIB_DIR}" ABSOLUTE)

if(NOT EXISTS "${WHISPER_LIB_DIR}/src/whisper.cpp")
    message(FATAL_ERROR "whisper.cpp source is missing from android/third_party/whisper.cpp")
endif()

file(READ "${WHISPER_LIB_DIR}/CMakeLists.txt" WHISPER_CMAKE)
string(REGEX MATCH "project\\(\\\"whisper\\.cpp\\\" VERSION ([0-9]+\\.[0-9]+\\.[0-9]+)" VERSION_MATCH "${WHISPER_CMAKE}")
if(CMAKE_MATCH_1)
    set(WHISPER_VERSION ${CMAKE_MATCH_1})
else()
    set(WHISPER_VERSION "unknown")
endif()

# whisper-aneforge.cpp is Apple's Neural Engine path from 1.9.6 on. Off Apple it
# compiles to three empty stubs, which whisper.cpp still links against.
set(SOURCE_FILES
    ${WHISPER_LIB_DIR}/src/whisper.cpp
    ${WHISPER_LIB_DIR}/src/aneforge/whisper-aneforge.cpp
    ${CMAKE_CURRENT_SOURCE_DIR}/jni.c
)

find_library(LOG_LIB log)
include(FetchContent)

# Reproducible builds. F-Droid recompiles this native code on its own
# buildserver and compares the result byte for byte with the APK we sign, so
# nothing here may depend on where the checkout happens to sit or on what the
# builder's git can tell us. Three things did, and all three land in .rodata,
# where stripping cannot reach them:
#
#  1. GGML_ABORT and WHISPER_ASSERT expand to __FILE__, so every translation
#     unit carried the compiling machine's absolute source path.
#  2. clang records a source location per OpenMP region and does *not* apply
#     -ffile-prefix-map to those strings, so they carried the path too. ggml
#     has a complete non-OpenMP path -- its own thread pool in ggml-cpu.c,
#     which is what upstream's own Android example builds -- so this drops
#     OpenMP rather than shipping a library nobody else can reproduce. It also
#     drops libomp.so from the APK.
#  3. ggml runs `git rev-parse --short HEAD` at configure time and bakes the
#     answer into libggml-base.so as GGML_COMMIT. An abbreviated hash is only
#     as long as the local object count requires, so two correct checkouts of
#     the same commit disagree -- ours prints eight characters, a partial clone
#     may print seven. Seeding GIT_EXE makes ggml's find_program a no-op, which
#     leaves the version we parsed from whisper.cpp's own CMakeLists standing.
#
# These have to be set here, at directory scope and before ggml is pulled in,
# so that they cover ggml's targets as well as ours.
add_compile_options(
    # Dictation performance must not depend on whether a developer installed a
    # debug or release APK. Keep native inference optimized while retaining the
    # debug symbols supplied by the build type.
    -O3
    -ffile-prefix-map=${WHISPER_LIB_DIR}=/whisper.cpp
    -ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=/vocaphone
    -ffile-prefix-map=${CMAKE_BINARY_DIR}=/build
    -no-canonical-prefixes
)
if(DEFINED ANDROID_NDK)
    add_compile_options(-ffile-prefix-map=${ANDROID_NDK}=/ndk)
endif()

# 16 KB page size support, which Play requires of every app targeting Android
# 15 or newer and which devices shipping with Android 15+ -- the 2026 Snapdragon
# flagships among them -- have switched to.
#
# The linker aligns a shared library's PT_LOAD segments to 4 KB unless told
# otherwise, and Android's loader refuses to map a library whose segments are
# aligned below the running kernel's page size. `dlopen` then fails outright, so
# `System.loadLibrary("whisper")` in WhisperLib's initializer throws and
# on-device transcription is unavailable on the whole device class.
#
# Nothing was catching it. Every prebuilt library the project ships -- ONNX
# Runtime, sherpa-onnx, the AndroidX ones -- already arrives 16 KB aligned, and
# AGP page-aligns the APK's zip entries by itself, so the only 4 KB segments in
# a release build were in the libraries compiled right here. NDK r28 makes this
# the default for 64-bit ABIs; the flag is what r27 needs, and it is written at
# directory scope so ggml's own targets take it too.
#
# 32-bit ABIs are deliberately excluded, matching what r28 does: their page size
# is unchanged, and the padding would be dead weight in the APK.
if(ANDROID_ABI STREQUAL "arm64-v8a" OR ANDROID_ABI STREQUAL "x86_64")
    add_link_options(-Wl,-z,max-page-size=16384)
endif()

set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GIT_EXE "" CACHE FILEPATH "Disabled: ggml must not read git for GGML_COMMIT" FORCE)
set(GGML_BUILD_COMMIT "whisper-v${WHISPER_VERSION}")

# One library, built for the architecture baseline every device of an ABI is
# guaranteed to have.
#
# There used to be a `whisper_v8fp16_va` variant tried first at load time, with a
# plain `whisper` behind it as a fallback. The fallback was never real: both
# linked the same `libggml-cpu.so`, so whichever wrapper loaded, the kernels that
# do the work were the same ones — and once those carried `-march=armv8.2-a+fp16`
# they emitted `fmla v.8h` and friends, which are undefined on an ARMv8.0 CPU.
# Loading a shared library does not check the instruction set, so an older arm64
# phone linked successfully and then died on SIGILL partway through a dictation,
# with no way to fall back.
#
# Dropping the flag measured ~1% on a Snapdragon 845 (median 1437 ms against
# 1463 ms for a two-second dictation), because ggml's hot paths are integer NEON
# and only fifteen fp16 arithmetic instructions existed in the whole library.
# That is not a trade worth a crash on hardware we cannot test.
function(build_whisper target_name)
    add_library(${target_name} SHARED ${SOURCE_FILES})
    target_compile_definitions(${target_name} PUBLIC GGML_USE_CPU)
    target_compile_definitions(${target_name} PRIVATE WHISPER_VERSION="${WHISPER_VERSION}")

    if(NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
        target_compile_options(${target_name} PRIVATE -O3 -fvisibility=hidden -fvisibility-inlines-hidden)
        target_compile_options(${target_name} PRIVATE -ffunction-sections -fdata-sections)
        target_link_options(${target_name} PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL -flto)
    endif()

    # arm64 ships one ggml CPU backend per instruction-set tier instead of a
    # single baseline one. ggml compiles each tier's feature check without the
    # tier's own architecture flags, so an unsupported backend scores zero and is
    # declined rather than executed — the runtime dispatch the old library-name
    # guessing only pretended to do. Every other ABI keeps the built-in backend.
    if(ANDROID_ABI STREQUAL "arm64-v8a")
        set(GGML_BACKEND_DL ON CACHE BOOL "" FORCE)
        set(GGML_CPU_ALL_VARIANTS ON CACHE BOOL "" FORCE)
        # The variants are CMake MODULE libraries, which Android Gradle only
        # packages from the directory it already collects the shared ones from.
        set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_LIBRARY_OUTPUT_DIRECTORY})
    endif()

    FetchContent_Declare(ggml SOURCE_DIR ${WHISPER_LIB_DIR}/ggml)
    FetchContent_MakeAvailable(ggml)
    target_include_directories(${target_name} PRIVATE
        ${WHISPER_LIB_DIR}
        ${WHISPER_LIB_DIR}/src
        ${WHISPER_LIB_DIR}/include
        ${WHISPER_LIB_DIR}/ggml/include
        ${WHISPER_LIB_DIR}/ggml/src
        ${WHISPER_LIB_DIR}/ggml/src/ggml-cpu
    )
    target_link_libraries(${target_name} ${LOG_LIB} android ggml)
endfunction()

build_whisper(whisper)

# The grammar model's bridge to ONNX Runtime, for the full and x flavors only:
# they pass VOCAPHONE_GRAMMAR, and they are the ones that ship
# libonnxruntime.so. fdroid does not, so its native build -- and the
# reproducible APK -- is exactly what it was. The bridge opens ONNX Runtime with
# dlopen rather than linking it, so an ABI without the prebuilt library (the
# x86_64 emulator) still builds and the feature reports itself unavailable.
option(VOCAPHONE_GRAMMAR "Build the grammar model's ONNX Runtime bridge" OFF)
if(VOCAPHONE_GRAMMAR)
    set(GRAMMAR_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../grammar)
    get_filename_component(GRAMMAR_DIR "${GRAMMAR_DIR}" ABSOLUTE)
    add_library(vocaphone_grammar SHARED ${GRAMMAR_DIR}/grammar_jni.c)
    target_include_directories(vocaphone_grammar PRIVATE ${GRAMMAR_DIR}/onnxruntime-1.28.0)
    target_compile_options(vocaphone_grammar PRIVATE -ffile-prefix-map=${GRAMMAR_DIR}=/grammar)
    target_link_libraries(vocaphone_grammar ${LOG_LIB} dl)
endif()

# Telegram's TinyASR, for the full and x flavors only, like the grammar bridge
# above. It is Rust with no dependencies, built from native/tinyasr by the
# compiler its rust-toolchain.toml pins; rustup fetches that on first use. Every
# flavor and build type shares one cargo directory, because the library is the
# same for all of them. fdroid leaves this off, so its build needs no Rust.
option(VOCAPHONE_TINYASR "Build the TinyASR engine (needs rustup)" OFF)
# Nor does x86_64: TinyASR is offered where sherpa-onnx is, which is Arm only.
if(VOCAPHONE_TINYASR AND NOT ANDROID_ABI STREQUAL "x86_64")
    set(RUST_FEATURES "")
    if(ANDROID_ABI STREQUAL "arm64-v8a")
        set(RUST_TARGET aarch64-linux-android)
    elseif(ANDROID_ABI STREQUAL "armeabi-v7a")
        set(RUST_TARGET armv7-linux-androideabi)
        # The NDK assumes NEON on every 32-bit Arm phone; Rust has to be told.
        set(RUST_FEATURES " -Ctarget-feature=+neon")
    else()
        message(FATAL_ERROR "No Rust target for ${ANDROID_ABI}")
    endif()

    # Gradle's daemon may have been started without the shell's PATH.
    find_program(CARGO cargo HINTS "$ENV{CARGO_HOME}/bin" "$ENV{HOME}/.cargo/bin")
    if(NOT CARGO)
        message(FATAL_ERROR "cargo is missing. TinyASR is written in Rust: install rustup from https://rustup.rs")
    endif()

    get_filename_component(TINYASR_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../native/tinyasr" ABSOLUTE)
    get_filename_component(TINYASR_JNI_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../tinyasr" ABSOLUTE)
    get_filename_component(TINYASR_BUILD "${CMAKE_CURRENT_SOURCE_DIR}/../../../../build/tinyasr" ABSOLUTE)
    # The first cargo to run has rustup install the compiler. Gradle configures
    # and builds the ABIs at the same time, and two installs at once break each
    # other, so it happens here, one at a time.
    file(MAKE_DIRECTORY ${TINYASR_BUILD})
    file(LOCK ${TINYASR_BUILD}/rustup.lock GUARD PROCESS TIMEOUT 900)
    execute_process(
        COMMAND ${CMAKE_COMMAND} -E env --unset=RUSTUP_TOOLCHAIN ${CARGO} --version
        WORKING_DIRECTORY ${TINYASR_DIR}
        RESULT_VARIABLE CARGO_STATUS
        ERROR_VARIABLE CARGO_ERROR
        OUTPUT_QUIET)
    file(LOCK ${TINYASR_BUILD}/rustup.lock RELEASE)
    if(NOT CARGO_STATUS EQUAL 0)
        message(FATAL_ERROR "rustup could not install the compiler TinyASR is built with:\n${CARGO_ERROR}")
    endif()

    set(TINYASR_LIBRARY ${TINYASR_BUILD}/${RUST_TARGET}/release/libvocaphone_tinyasr.a)
    file(GLOB_RECURSE TINYASR_SOURCES CONFIGURE_DEPENDS
        ${TINYASR_DIR}/src/*.rs ${TINYASR_DIR}/vendor/src/*.rs)
    add_custom_command(
        OUTPUT ${TINYASR_LIBRARY}
        COMMAND ${CMAKE_COMMAND} -E env
            --unset=RUSTUP_TOOLCHAIN
            "CARGO_TARGET_DIR=${TINYASR_BUILD}"
            "RUSTFLAGS=--remap-path-prefix=${TINYASR_DIR}=/tinyasr${RUST_FEATURES}"
            ${CARGO} build --release --lib --locked --target ${RUST_TARGET}
        WORKING_DIRECTORY ${TINYASR_DIR}
        DEPENDS ${TINYASR_SOURCES} ${TINYASR_DIR}/Cargo.toml ${TINYASR_DIR}/Cargo.lock
            ${TINYASR_DIR}/rust-toolchain.toml ${TINYASR_DIR}/vendor/Cargo.toml
        COMMENT "Building TinyASR for ${RUST_TARGET}"
        VERBATIM)
    add_library(vocaphone_tinyasr SHARED ${TINYASR_JNI_DIR}/tinyasr_jni.c ${TINYASR_LIBRARY})
    target_include_directories(vocaphone_tinyasr PRIVATE ${TINYASR_DIR}/include)
    target_compile_options(vocaphone_tinyasr PRIVATE
        -fvisibility=hidden -ffile-prefix-map=${TINYASR_JNI_DIR}=/tinyasr-jni)
    target_link_options(vocaphone_tinyasr PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL)
    target_link_libraries(vocaphone_tinyasr ${TINYASR_LIBRARY} ${LOG_LIB} dl m)
endif()
