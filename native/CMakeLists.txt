cmake_minimum_required(VERSION 3.16)
project(voxbar_native LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

# Select which isolated shared library to build in this CMake build directory:
#   - whisper  : builds voxbar_whisper  (Whisper.cpp ASR, capability bit 1)
#   - llm      : builds voxbar_llm      (Llama.cpp GGUF LLM, capability bit 4)
#   - sherpa   : builds voxbar_sherpa   (sherpa-onnx multi-family ONNX ASR, capability bit 2)
#   - crispasr : builds voxbar_crispasr (CrispASR Cohere Transcribe 2.0 Nano GGUF, capability bit 8)
# Keeping each engine in its own shared library prevents duplicate GGML symbols
# (Whisper, Llama, and CrispASR use different GGML commits/configs such as
# GGML_MAX_NAME=128) while letting Dart FFI load all 4 in-process across
# Linux, Windows, Android, and iOS with zero external .exe sidecars.
set(VOXBAR_TARGET "whisper" CACHE STRING "Target shared library to build: whisper, llm, sherpa, or crispasr")
set(VOXBAR_WHISPER_DIR "" CACHE PATH "Path to whisper.cpp checkout to link statically into voxbar_whisper")
set(VOXBAR_LLAMA_DIR "" CACHE PATH "Path to llama.cpp checkout to link statically into voxbar_llm")
set(VOXBAR_SHERPA_INCLUDE_DIR "" CACHE PATH "Path to sherpa-onnx include directory")
set(VOXBAR_SHERPA_LIBS "" CACHE STRING "Semicolon-separated sherpa-onnx libraries")
set(VOXBAR_CRISPASR_DIR "" CACHE PATH "Path to CrispASR source checkout to link statically into voxbar_crispasr")
set(VOXBAR_CRISPASR_INCLUDE_DIR "" CACHE PATH "Path to prebuilt CrispASR include directory")
set(VOXBAR_CRISPASR_LIBS "" CACHE STRING "Semicolon-separated prebuilt CrispASR libraries")

function(voxbar_configure_common target_name output_name)
  set_target_properties(${target_name} PROPERTIES
    OUTPUT_NAME "${output_name}"
    C_VISIBILITY_PRESET hidden
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    MACOSX_RPATH ON
    INSTALL_NAME_DIR "@rpath"
  )
  if(WIN32)
    set_target_properties(${target_name} PROPERTIES PREFIX "")
  endif()
  if(MSVC)
    target_compile_options(${target_name} PRIVATE /W3)
  else()
    target_compile_options(${target_name} PRIVATE -Wall -Wextra)
  endif()
  if(APPLE)
    set_target_properties(${target_name} PROPERTIES
      BUILD_WITH_INSTALL_RPATH ON
      INSTALL_RPATH "@loader_path;@executable_path/Frameworks"
    )
  elseif(UNIX)
    target_link_options(${target_name} PRIVATE "-Wl,--exclude-libs,ALL")
    if(NOT ANDROID)
      set_target_properties(${target_name} PROPERTIES
        BUILD_WITH_INSTALL_RPATH ON
        BUILD_RPATH "$ORIGIN"
        INSTALL_RPATH "$ORIGIN"
      )
    endif()
  endif()
  if(ANDROID)
    target_link_libraries(${target_name} PRIVATE dl m log)
  elseif(UNIX AND NOT APPLE)
    target_link_libraries(${target_name} PRIVATE pthread dl m)
  endif()
endfunction()

if(VOXBAR_TARGET STREQUAL "whisper")
  add_library(voxbar_whisper SHARED voxbar_ffi_shim.c)
  voxbar_configure_common(voxbar_whisper "voxbar_whisper")

  if(VOXBAR_WHISPER_DIR AND EXISTS "${VOXBAR_WHISPER_DIR}/CMakeLists.txt")
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_STATIC ON CACHE BOOL "" FORCE)

    add_subdirectory("${VOXBAR_WHISPER_DIR}" "${CMAKE_BINARY_DIR}/whisper_build" EXCLUDE_FROM_ALL)

    target_compile_definitions(voxbar_whisper PRIVATE VOXBAR_WITH_WHISPER=1)
    target_link_libraries(voxbar_whisper PRIVATE whisper)
    set_target_properties(voxbar_whisper PROPERTIES LINKER_LANGUAGE CXX)
  endif()
elseif(VOXBAR_TARGET STREQUAL "llm")
  add_library(voxbar_llm SHARED voxbar_ffi_shim.c)
  voxbar_configure_common(voxbar_llm "voxbar_llm")

  if(VOXBAR_LLAMA_DIR AND EXISTS "${VOXBAR_LLAMA_DIR}/CMakeLists.txt")
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_STATIC ON CACHE BOOL "" FORCE)

    add_subdirectory("${VOXBAR_LLAMA_DIR}" "${CMAKE_BINARY_DIR}/llama_build" EXCLUDE_FROM_ALL)

    target_compile_definitions(voxbar_llm PRIVATE VOXBAR_WITH_LLAMA=1)
    target_link_libraries(voxbar_llm PRIVATE llama)
    set_target_properties(voxbar_llm PROPERTIES LINKER_LANGUAGE CXX)
  endif()
elseif(VOXBAR_TARGET STREQUAL "sherpa")
  add_library(voxbar_sherpa SHARED voxbar_ffi_shim.c)
  voxbar_configure_common(voxbar_sherpa "voxbar_sherpa")

  if(VOXBAR_SHERPA_INCLUDE_DIR AND VOXBAR_SHERPA_LIBS)
    target_include_directories(voxbar_sherpa PRIVATE "${VOXBAR_SHERPA_INCLUDE_DIR}")
    target_link_libraries(voxbar_sherpa PRIVATE ${VOXBAR_SHERPA_LIBS})
    target_compile_definitions(voxbar_sherpa PRIVATE
      VOXBAR_WITH_SHERPA_ONNX=1
      VOXBAR_WITH_SHERPA_COHERE=1
    )
    if(APPLE)
      target_link_libraries(voxbar_sherpa PRIVATE
        "-framework Foundation"
        "-framework Accelerate"
        "-framework CoreML"
      )
      set_target_properties(voxbar_sherpa PROPERTIES LINKER_LANGUAGE CXX)
    elseif(UNIX AND NOT ANDROID)
      list(GET VOXBAR_SHERPA_LIBS 0 _voxbar_sherpa_first_lib)
      get_filename_component(_voxbar_sherpa_lib_dir "${_voxbar_sherpa_first_lib}" DIRECTORY)
      if(_voxbar_sherpa_lib_dir)
        target_link_options(voxbar_sherpa PRIVATE
          "-Wl,-rpath-link,${_voxbar_sherpa_lib_dir}"
          "-Wl,--disable-new-dtags"
        )
      endif()
    endif()
  endif()
elseif(VOXBAR_TARGET STREQUAL "crispasr")
  add_library(voxbar_crispasr SHARED voxbar_ffi_shim.c)
  voxbar_configure_common(voxbar_crispasr "voxbar_crispasr")

  if(VOXBAR_CRISPASR_INCLUDE_DIR AND VOXBAR_CRISPASR_LIBS)
    target_include_directories(voxbar_crispasr PRIVATE "${VOXBAR_CRISPASR_INCLUDE_DIR}")
    target_compile_definitions(voxbar_crispasr PRIVATE VOXBAR_WITH_CRISPASR=1)
    if(ANDROID)
      target_link_libraries(voxbar_crispasr PRIVATE
        "-Wl,--start-group"
        ${VOXBAR_CRISPASR_LIBS}
        "-Wl,--end-group"
        log
        m
      )
      set_target_properties(voxbar_crispasr PROPERTIES LINKER_LANGUAGE CXX)
    else()
      target_link_libraries(voxbar_crispasr PRIVATE ${VOXBAR_CRISPASR_LIBS})
    endif()
    if(UNIX AND NOT APPLE AND NOT ANDROID)
      list(GET VOXBAR_CRISPASR_LIBS 0 _voxbar_crispasr_first_lib)
      get_filename_component(_voxbar_crispasr_lib_dir "${_voxbar_crispasr_first_lib}" DIRECTORY)
      set_target_properties(voxbar_crispasr PROPERTIES
        BUILD_WITH_INSTALL_RPATH ON
        BUILD_RPATH "$ORIGIN:$ORIGIN/crispasr"
        INSTALL_RPATH "$ORIGIN:$ORIGIN/crispasr"
      )
      if(_voxbar_crispasr_lib_dir)
        target_link_options(voxbar_crispasr PRIVATE
          "-Wl,-rpath-link,${_voxbar_crispasr_lib_dir}"
          "-Wl,--disable-new-dtags"
        )
      endif()
    endif()
  elseif(VOXBAR_CRISPASR_DIR AND EXISTS "${VOXBAR_CRISPASR_DIR}/CMakeLists.txt")
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(CRISPASR_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(CRISPASR_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(CRISPASR_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(CRISPASR_BUILD_SCNET_PROBE OFF CACHE BOOL "" FORCE)
    set(CRISPASR_OPUS OFF CACHE BOOL "" FORCE)
    set(CRISPASR_OPUS_FETCH OFF CACHE BOOL "" FORCE)
    set(CRISPASR_AMR OFF CACHE BOOL "" FORCE)
    set(CRISPASR_AMR_FETCH OFF CACHE BOOL "" FORCE)
    set(CRISPASR_NO_C2PA_NATIVE ON CACHE BOOL "" FORCE)
    set(CRISPASR_MEL_BLAS OFF CACHE BOOL "" FORCE)
    set(CRISPASR_CURL OFF CACHE BOOL "" FORCE)
    set(CRISPASR_SDL2 OFF CACHE BOOL "" FORCE)
    set(CRISPASR_FFMPEG OFF CACHE BOOL "" FORCE)
    set(CRISPASR_MEDIA_NDK OFF CACHE BOOL "" FORCE)
    set(CRISPASR_COREML OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_STATIC ON CACHE BOOL "" FORCE)
    set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)

    add_subdirectory("${VOXBAR_CRISPASR_DIR}" "${CMAKE_BINARY_DIR}/crispasr_build" EXCLUDE_FROM_ALL)

    target_compile_definitions(voxbar_crispasr PRIVATE VOXBAR_WITH_CRISPASR=1)
    target_include_directories(voxbar_crispasr PRIVATE "${VOXBAR_CRISPASR_DIR}/include")
    target_link_libraries(voxbar_crispasr PRIVATE crispasr-lib)
    set_target_properties(voxbar_crispasr PROPERTIES LINKER_LANGUAGE CXX)
    if(APPLE)
      target_link_libraries(voxbar_crispasr PRIVATE "-framework Foundation" "-framework Accelerate")
    endif()
  endif()
else()
  message(FATAL_ERROR "Unsupported VOXBAR_TARGET='${VOXBAR_TARGET}'. Expected 'whisper', 'llm', 'sherpa', or 'crispasr'.")
endif()

