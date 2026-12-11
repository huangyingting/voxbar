cmake_minimum_required(VERSION 3.16)
project(voxbar_native LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Select which shared library to build in this CMake build directory:
#   - ai  : builds voxbar_ai (Whisper ASR, capability bit 1)
#   - llm : builds voxbar_llm (Llama.cpp GGUF LLM, capability bit 4)
# Keeping Whisper and Llama in separate shared libraries avoids duplicate ggml
# symbols while letting Dart FFI load both in-process on every platform with
# zero external .exe sidecars.
set(VOXBAR_TARGET "ai" CACHE STRING "Target shared library to build: ai or llm")
set(VOXBAR_WHISPER_DIR "" CACHE PATH "Path to whisper.cpp checkout to link statically into voxbar_ai")
set(VOXBAR_LLAMA_DIR "" CACHE PATH "Path to llama.cpp checkout to link statically into voxbar_llm")

function(voxbar_configure_common target_name output_name)
  set_target_properties(${target_name} PROPERTIES
    OUTPUT_NAME "${output_name}"
    C_VISIBILITY_PRESET hidden
  )
  if(WIN32)
    set_target_properties(${target_name} PROPERTIES PREFIX "")
  endif()
  if(MSVC)
    target_compile_options(${target_name} PRIVATE /W3)
  else()
    target_compile_options(${target_name} PRIVATE -Wall -Wextra)
  endif()
  if(ANDROID)
    target_link_libraries(${target_name} PRIVATE dl m log)
  elseif(UNIX AND NOT APPLE)
    target_link_libraries(${target_name} PRIVATE pthread dl m)
  endif()
endfunction()

if(VOXBAR_TARGET STREQUAL "ai")
  add_library(voxbar_ai SHARED voxbar_ffi_shim.c)
  voxbar_configure_common(voxbar_ai "voxbar_ai")

  if(VOXBAR_WHISPER_DIR AND EXISTS "${VOXBAR_WHISPER_DIR}/CMakeLists.txt")
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_STATIC ON CACHE BOOL "" FORCE)

    add_subdirectory("${VOXBAR_WHISPER_DIR}" "${CMAKE_BINARY_DIR}/whisper_build" EXCLUDE_FROM_ALL)

    target_compile_definitions(voxbar_ai PRIVATE VOXBAR_WITH_WHISPER=1)
    target_link_libraries(voxbar_ai PRIVATE whisper)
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
  endif()
else()
  message(FATAL_ERROR "Unsupported VOXBAR_TARGET='${VOXBAR_TARGET}'. Expected 'ai' or 'llm'.")
endif()

