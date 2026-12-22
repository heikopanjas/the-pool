cmake_minimum_required(VERSION 3.30)
project(ThreadPool VERSION 1.2.0 LANGUAGES CXX)
# No C++ modules are used. Avoid requiring a separate dependency scanner.
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)

set(CMAKE_CXX_EXTENSIONS OFF)

# Library source files
set(SOURCES
    ThreadPool.cpp
)

set(HEADERS
    ThreadPool.h
)

# Configure version header
configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/ThreadPoolVersion.h.in
    ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolVersion.h
    @ONLY
)

# Create library (shared or static based on BUILD_SHARED_LIBS)
add_library(threadpool ${SOURCES} ${HEADERS})
if(CMAKE_CXX_COMPILER_ID STREQUAL "MSVC" AND NOT "cxx_std_26" IN_LIST CMAKE_CXX_COMPILE_FEATURES)
    # Older CMake versions do not map MSVC's draft C++26 mode to cxx_std_26.
    include(CheckCXXSourceCompiles)
    block()
        set(CMAKE_REQUIRED_FLAGS "/std:c++latest")
        check_cxx_source_compiles("static_assert(_MSVC_LANG > 202302L); int main() {}" MSVC_HAS_CXX26)
        if(NOT MSVC_HAS_CXX26)
            message(FATAL_ERROR "Use an MSVC toolset with C++26 support in /std:c++latest mode")
        endif()
    endblock()
    target_compile_options(threadpool PUBLIC "$<$<COMPILE_LANG_AND_ID:CXX,MSVC>:/std:c++latest>")
else()
    target_compile_features(threadpool PUBLIC cxx_std_26)
endif()

if(WIN32 AND BUILD_SHARED_LIBS)
    set_target_properties(threadpool PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS ON)
endif()

# Create alias for FetchContent compatibility
# Allows consumers to use ThreadPool::threadpool with both find_package() and FetchContent
add_library(ThreadPool::threadpool ALIAS threadpool)

# Set include directories
target_include_directories(threadpool
    PUBLIC
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
        $<BUILD_INTERFACE:${CMAKE_CURRENT_BINARY_DIR}>
        $<INSTALL_INTERFACE:include>
)

# Link pthread library (required for std::thread)
find_package(Threads REQUIRED)
target_link_libraries(threadpool PUBLIC Threads::Threads)

# Set library properties
set_target_properties(threadpool PROPERTIES
    VERSION ${PROJECT_VERSION}
    SOVERSION 1
    PUBLIC_HEADER "${HEADERS}"
)

# Install rules
include(GNUInstallDirs)

install(TARGETS threadpool
    EXPORT ThreadPoolTargets
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
    PUBLIC_HEADER DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

# Install generated version header
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolVersion.h
    DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)

# Install export targets
install(EXPORT ThreadPoolTargets
    FILE ThreadPoolTargets.cmake
    NAMESPACE ThreadPool::
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/ThreadPool
)

# Create and install package config file
include(CMakePackageConfigHelpers)

configure_package_config_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/cmake/ThreadPoolConfig.cmake.in
    ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolConfig.cmake
    INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/ThreadPool
)

write_basic_package_version_file(
    ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolConfigVersion.cmake
    VERSION ${PROJECT_VERSION}
    COMPATIBILITY SameMajorVersion
)

install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolConfig.cmake
    ${CMAKE_CURRENT_BINARY_DIR}/ThreadPoolConfigVersion.cmake
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/ThreadPool
)

# Keep test-only dependencies out of FetchContent and add_subdirectory consumers.
if(CMAKE_SOURCE_DIR STREQUAL PROJECT_SOURCE_DIR)
    option(BUILD_TESTING "Build the ThreadPool test suite" OFF)
    option(THREADPOOL_COVERAGE "Require full LLVM source coverage" OFF)
    set(THREADPOOL_SANITIZER "" CACHE STRING "Sanitizer mode (address,undefined or thread)")
    if(BUILD_TESTING OR THREADPOOL_COVERAGE OR THREADPOOL_SANITIZER)
        enable_testing()
        add_subdirectory(tests)
    endif()
endif()

# CPack configuration for package generation
set(CPACK_PACKAGE_NAME "ThreadPool")
set(CPACK_PACKAGE_VENDOR "Heiko Panjas")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Modern C++26 thread pool library with futures and backpressure control")
set(CPACK_PACKAGE_VERSION ${PROJECT_VERSION})
set(CPACK_PACKAGE_VERSION_MAJOR ${PROJECT_VERSION_MAJOR})
set(CPACK_PACKAGE_VERSION_MINOR ${PROJECT_VERSION_MINOR})
set(CPACK_PACKAGE_VERSION_PATCH ${PROJECT_VERSION_PATCH})
set(CPACK_RESOURCE_FILE_LICENSE "${CMAKE_CURRENT_SOURCE_DIR}/LICENSE")
set(CPACK_RESOURCE_FILE_README "${CMAKE_CURRENT_SOURCE_DIR}/README.md")
set(CPACK_PACKAGE_CONTACT "heikopanjas@github")

# Source package configuration
set(CPACK_SOURCE_GENERATOR "TGZ;ZIP")
set(CPACK_SOURCE_PACKAGE_FILE_NAME "${CPACK_PACKAGE_NAME}-${CPACK_PACKAGE_VERSION}-src")
set(CPACK_SOURCE_IGNORE_FILES
    /.git/
    /.github/
    /build/
    /Build/
    /.cursor/
    /.vscode/
    /.idea/
    /.vs/
    /.DS_Store
    /CMakeLists.txt.user
    /.clangd/
    /.cache/
)

# Binary package generators (platform-specific)
set(CPACK_PACKAGE_FILE_NAME "${CPACK_PACKAGE_NAME}-${CPACK_PACKAGE_VERSION}-${CMAKE_SYSTEM_NAME}-${CMAKE_SYSTEM_PROCESSOR}")

if(UNIX AND NOT APPLE)
    # Linux: DEB and RPM packages
    list(APPEND CPACK_GENERATOR "TGZ" "DEB" "RPM")

    # Debian package configuration
    set(CPACK_DEBIAN_PACKAGE_MAINTAINER "Heiko Panjas")
    set(CPACK_DEBIAN_PACKAGE_SECTION "devel")
    set(CPACK_DEBIAN_PACKAGE_DEPENDS "libc6, libstdc++6")

    # RPM package configuration
    set(CPACK_RPM_PACKAGE_LICENSE "MIT")
    set(CPACK_RPM_PACKAGE_GROUP "Development/Libraries")
    set(CPACK_RPM_PACKAGE_REQUIRES "glibc, libstdc++")
elseif(APPLE)
    # macOS: TGZ archive
    list(APPEND CPACK_GENERATOR "TGZ")
elseif(WIN32)
    # Windows: ZIP archive
    list(APPEND CPACK_GENERATOR "ZIP")
endif()

include(CPack)
