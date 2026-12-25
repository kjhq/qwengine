# Modified for qwengine from cinference:CMakeLists.txt @ 383e5db. See NOTICE.
cmake_minimum_required(VERSION 3.28)

# Validate CMAKE_CUDA_ARCHITECTURES before CUDA compiler detection.
# Supported targets: Ampere (80, 86 / RTX 3090), Ada (89 / RTX 4090), Hopper (90),
# Blackwell (100, 100a, 120, 120a / RTX 5090, 121, 121a / DGX Spark GB10), optional -real/-virtual
# suffixes, or semicolon-separated multi-arch lists (e.g. "86;89;120a").
if(NOT DEFINED CMAKE_CUDA_ARCHITECTURES OR CMAKE_CUDA_ARCHITECTURES STREQUAL "")
  set(_qw_default_arch 120a)
  find_program(_qw_nvidia_smi nvidia-smi)
  if(_qw_nvidia_smi)
    execute_process(
      COMMAND "${_qw_nvidia_smi}" --query-gpu=compute_cap --format=csv,noheader
      OUTPUT_VARIABLE _qw_gpu_cap
      RESULT_VARIABLE _qw_smi_rc
      OUTPUT_STRIP_TRAILING_WHITESPACE
      ERROR_QUIET
    )
    if(_qw_smi_rc EQUAL 0)
      string(REGEX REPLACE "\n.*" "" _qw_gpu_cap "${_qw_gpu_cap}")
      string(STRIP "${_qw_gpu_cap}" _qw_gpu_cap)
      if(_qw_gpu_cap STREQUAL "12.1")
        set(_qw_default_arch 121a)
      elseif(_qw_gpu_cap STREQUAL "12.0")
        set(_qw_default_arch 120a)
      endif()
    endif()
  endif()
  set(CMAKE_CUDA_ARCHITECTURES "${_qw_default_arch}" CACHE STRING "CUDA architectures to build")
endif()

set(_qw_enable_sm90 0)
set(_qw_has_pre_sm90 0)
set(_qw_enable_fp8_mma 0)
foreach(_qw_arch IN LISTS CMAKE_CUDA_ARCHITECTURES)
  if(NOT _qw_arch MATCHES "^(80|86|89|90|90a|100|100a|120|120a|121|121a)(-(real|virtual))?$")
    message(FATAL_ERROR
      "Unsupported CMAKE_CUDA_ARCHITECTURES entry '${_qw_arch}' in '${CMAKE_CUDA_ARCHITECTURES}'. "
      "Supported architectures: 80, 86, 89, 90, 90a, 100, 100a, 120, 120a, 121, 121a (with optional -real/-virtual).")
  endif()
  string(REGEX REPLACE "^([0-9]+).*$" "\\1" _qw_arch_num "${_qw_arch}")
  if(_qw_arch_num GREATER_EQUAL 90)
    set(_qw_enable_sm90 1)
  else()
    set(_qw_has_pre_sm90 1)
  endif()
  if(_qw_arch_num GREATER_EQUAL 89)
    set(_qw_enable_fp8_mma 1)
  endif()
endforeach()

project(qwengine LANGUAGES C CXX CUDA)

add_compile_definitions(
  QWENGINE_ENABLE_SM90_FEATURES=${_qw_enable_sm90}
  QWENGINE_HAS_PRE_SM90=${_qw_has_pre_sm90}
  QWENGINE_ENABLE_FP8_MMA=${_qw_enable_fp8_mma}
)

option(QWENGINE_BUILD_TESTS "Build qwengine tests" OFF)
option(QWENGINE_BUILD_BENCH "Build qwengine-bench" ON)
option(QWENGINE_CCACHE "Compile through ccache when it is installed" ON)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CUDA_STANDARD 20)
set(CMAKE_CUDA_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

if(CMAKE_GENERATOR MATCHES "Ninja")
  set_property(GLOBAL PROPERTY JOB_POOLS qwengine_link=1)
  set(CMAKE_JOB_POOL_LINK qwengine_link)
endif()

# The project has no C++ modules, and scanning for them makes every C++ compile uncacheable.
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)

# Reuse unchanged objects across checkouts and worktrees. The base directory and NOHASHDIR keep
# the checkout path out of the cache key.
if(QWENGINE_CCACHE AND NOT WIN32)
  find_program(QWENGINE_CCACHE_PROGRAM ccache)
  if(QWENGINE_CCACHE_PROGRAM)
    foreach(_qw_lang IN ITEMS C CXX CUDA)
      if(NOT DEFINED CMAKE_${_qw_lang}_COMPILER_LAUNCHER)
        set(CMAKE_${_qw_lang}_COMPILER_LAUNCHER "${CMAKE_COMMAND}" -E env
          "CCACHE_BASEDIR=${CMAKE_SOURCE_DIR}" CCACHE_NOHASHDIR=1 "${QWENGINE_CCACHE_PROGRAM}")
      endif()
    endforeach()
  endif()
endif()

include(cmake/Dependencies.cmake)

add_subdirectory(src)
add_subdirectory(apps)
if(QWENGINE_BUILD_TESTS)
  enable_testing()
  add_subdirectory(tests)
endif()
