find_package(GTest 1.12 CONFIG QUIET)
if(NOT GTest_FOUND)
    include(FetchContent)
    if(POLICY CMP0135)
        cmake_policy(SET CMP0135 NEW)
    endif()
    set(BUILD_GMOCK OFF CACHE BOOL "" FORCE)
    set(INSTALL_GTEST OFF CACHE BOOL "" FORCE)
    set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
    FetchContent_Declare(googletest
        URL https://codeload.github.com/google/googletest/tar.gz/refs/tags/v1.15.2
        URL_HASH SHA256=7b42b4d6ed48810c5362c265a17faebe90dc2373c885e5216439d37927f02926
    )
    block()
        # A Windows DLL build only needs the library under test to be shared.
        if(WIN32)
            set(BUILD_SHARED_LIBS OFF)
        endif()
        FetchContent_MakeAvailable(googletest)
    endblock()
endif()

if(WIN32 AND BUILD_SHARED_LIBS)
    # CTest discovery and the benchmark must find threadpool.dll at startup.
    set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}")
endif()

add_executable(threadpool_tests ThreadPoolTests.cpp)
target_link_libraries(threadpool_tests PRIVATE ThreadPool::threadpool GTest::gtest_main)
include(GoogleTest)
gtest_discover_tests(threadpool_tests PROPERTIES TIMEOUT 60 DISCOVERY_MODE PRE_TEST)

if(THREADPOOL_COVERAGE)
    if(THREADPOOL_SANITIZER OR BUILD_SHARED_LIBS OR NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang")
        message(FATAL_ERROR "Coverage requires a separate static Clang build without sanitizers")
    endif()
    find_package(Python3 3.8 REQUIRED COMPONENTS Interpreter)
    get_filename_component(compiler_dir "${CMAKE_CXX_COMPILER}" DIRECTORY)
    if(CMAKE_CXX_COMPILER_ID STREQUAL "AppleClang")
        execute_process(COMMAND xcrun --find llvm-cov OUTPUT_VARIABLE apple_cov
            OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
        get_filename_component(compiler_dir "${apple_cov}" DIRECTORY)
    endif()
    string(REGEX MATCH "^[0-9]+" llvm_major "${CMAKE_CXX_COMPILER_VERSION}")
    find_program(LLVM_COV NAMES llvm-cov-${llvm_major} llvm-cov HINTS "${compiler_dir}" REQUIRED)
    find_program(LLVM_PROFDATA NAMES llvm-profdata-${llvm_major} llvm-profdata HINTS "${compiler_dir}" REQUIRED)
    foreach(target threadpool threadpool_tests)
        target_compile_options(${target} PRIVATE -O0 -fprofile-instr-generate -fcoverage-mapping -fprofile-update=atomic)
    endforeach()
    target_link_options(threadpool_tests PRIVATE -fprofile-instr-generate)
    get_target_property(coverage_sources threadpool SOURCES)
    add_custom_target(coverage
        COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/coverage.py"
                "${LLVM_COV}" "${LLVM_PROFDATA}" "$<TARGET_FILE:threadpool_tests>"
                "${PROJECT_BINARY_DIR}/coverage" ${coverage_sources}
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        DEPENDS threadpool_tests
        VERBATIM USES_TERMINAL
    )
elseif(THREADPOOL_SANITIZER)
    if(NOT THREADPOOL_SANITIZER MATCHES "^(address,undefined|thread)$")
        message(FATAL_ERROR "Choose address,undefined or thread")
    endif()
    foreach(target threadpool threadpool_tests)
        target_compile_options(${target} PRIVATE -fsanitize=${THREADPOOL_SANITIZER} -fno-sanitize-recover=all -fno-omit-frame-pointer)
        target_link_options(${target} PRIVATE -fsanitize=${THREADPOOL_SANITIZER})
    endforeach()
else()
    add_test(NAME InstalledConsumer COMMAND "${CMAKE_COMMAND}"
        "-DBUILD_DIR=${PROJECT_BINARY_DIR}" "-DGENERATOR=${CMAKE_GENERATOR}"
        "-DCOMPILER=${CMAKE_CXX_COMPILER}" "-DCONFIG=$<CONFIG>"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/InstallTest.cmake")
    set_tests_properties(InstalledConsumer PROPERTIES TIMEOUT 120)
    add_executable(threadpool_benchmark EXCLUDE_FROM_ALL Benchmark.cpp)
    target_link_libraries(threadpool_benchmark PRIVATE ThreadPool::threadpool)
endif()
