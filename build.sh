#!/usr/bin/env bash
# Copyright (c) Heiko Panjas
# SPDX-License-Identifier: MIT

set -euo pipefail

usage() {
    cat <<'HELP'
Build the-pool on Linux or macOS with CMake and Ninja.

Usage: ./build.sh [build|test|clean|rebuild] [debug|release] [options]
       ./build.sh cleanall

  build             Configure and build the library (default)
  test              Build the library and tests, then run CTest
  clean             Remove only the selected build directory
  cleanall          Remove all four build directories managed by this script
  rebuild           Clean, configure and build from scratch

  -d, --debug       Build with debug information (default)
  -r, --release     Build with release optimizations
      --static      Build a static library (default)
      --shared      Build a shared library
  -t, --test        Run tests after build or rebuild
  -j, --jobs N      Override Ninja's automatic parallelism (use 1 for serial)
  -v, --verbose     Show compiler commands and test output
  -h, --help        Show this help

Examples:
  ./build.sh
  ./build.sh test release
  ./build.sh rebuild --shared --test -j 4
  ./build.sh clean release
  ./build.sh cleanall

Outputs go to build/{debug,release}-{static,shared} beside this script.
Set CXX before configuring a new build to select a compiler.
Set FETCHCONTENT_SOURCE_DIR_GOOGLETEST to an unpacked GoogleTest source
directory to run tests offline.
HELP
}

fail() {
    printf 'build.sh: %s\n' "$*" >&2
    exit 2
}

action=
config=
linkage=
testing=OFF
verbose=OFF
jobs=

while (($#)); do
    case "$1" in
        build | rebuild | clean | cleanall)
            [[ -z "$action" ]] || fail "Choose one of build, rebuild, clean or cleanall."
            action=$1
            ;;
        test | -t | --test) testing=ON ;;
        debug | -d | --debug | release | -r | --release)
            [[ -z "$config" ]] || fail "Choose either debug or release."
            case "$1" in
                debug | -d | --debug) config=debug ;;
                *) config=release ;;
            esac
            ;;
        --static | --shared)
            [[ -z "$linkage" ]] || fail "Choose either --static or --shared."
            linkage=${1#--}
            ;;
        -j | --jobs | -j?* | --jobs=*)
            case "$1" in
                -j | --jobs)
                    shift
                    jobs=${1:-}
                    ;;
                -j*) jobs=${1#-j} ;;
                --jobs=*) jobs=${1#--jobs=} ;;
            esac
            [[ "$jobs" =~ ^[1-9][0-9]*$ ]] || fail "Job count must be a positive integer."
            ;;
        -v | --verbose) verbose=ON ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "Unknown argument '$1'. Run ./build.sh --help for usage." ;;
    esac
    shift
done

action=${action:-build}
if [[ "$action" == cleanall && (-n "$config" || -n "$linkage" || "$testing" == ON) ]]; then
    fail "Use cleanall without configuration, linkage or test options."
fi
config=${config:-debug}
linkage=${linkage:-static}
root=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
output="$root/build/$config-$linkage"
outputs=("$output")
if [[ "$action" == cleanall ]]; then
    outputs=("$root/build/"{debug,release}-{static,shared})
fi

# Validate every selected directory before removing any of them.
for directory in "${outputs[@]}"; do
    marker="$directory/.the-pool-build"
    if [[ -L "$directory" || -L "$marker" || (-e "$directory" && ! -f "$marker") ]]; then
        fail "Refusing to modify an unmanaged build directory: $directory"
    fi
done

if [[ "$action" == clean || "$action" == cleanall ]]; then
    [[ "$testing" == OFF ]] || fail "Use rebuild --test to clean, build and run tests."
else
    for tool in cmake ninja; do
        command -v "$tool" >/dev/null || fail "Missing required tool: $tool"
    done
    if [[ "$testing" == ON ]]; then
        command -v ctest >/dev/null || fail "Missing required tool: ctest"
    fi
fi

if [[ "$action" == clean || "$action" == cleanall || "$action" == rebuild ]]; then
    printf 'Cleaning %s\n' "${outputs[@]}"
    rm -rf -- "${outputs[@]}"
    if [[ "$action" != rebuild ]]; then
        exit 0
    fi
fi

if [[ ! -d "$output" ]]; then
    mkdir -p "$root/build"
    mkdir "$output"
    touch "$output/.the-pool-build"
fi

build_type=Debug
shared=OFF
if [[ "$config" == release ]]; then build_type=Release; fi
if [[ "$linkage" == shared ]]; then shared=ON; fi

configure_args=(-S "$root" -B "$output" -G Ninja
    "-DCMAKE_BUILD_TYPE=$build_type" "-DBUILD_SHARED_LIBS=$shared" "-DBUILD_TESTING=$testing")
build_args=(--build "$output" --parallel)
test_args=(--test-dir "$output" --output-on-failure --no-tests=error)

if [[ "$testing" == ON && -n "${FETCHCONTENT_SOURCE_DIR_GOOGLETEST:-}" ]]; then
    configure_args+=("-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST:PATH=$FETCHCONTENT_SOURCE_DIR_GOOGLETEST")
fi
if [[ -n "$jobs" ]]; then build_args+=("$jobs"); fi
if [[ "$verbose" == ON ]]; then
    build_args+=(--verbose)
    test_args+=(--verbose)
fi

printf 'Building %s %s library in %s\n' "$build_type" "$linkage" "$output"
cmake "${configure_args[@]}"
cmake "${build_args[@]}"
if [[ "$testing" == ON ]]; then
    ctest "${test_args[@]}"
fi
