# Testing and quality gates

[Build](../.github/workflows/build.yml) calls the [quality workflow](../.github/workflows/quality.yml).
Coverage, sanitizers and release policy tests must pass before platform builds start.
Each platform runs CTest before packaging. The coverage report is a separate workflow
artifact. [Release](../.github/workflows/release.yml) reuses the successful builds.

## Release policy tests

From a repository checkout, run `python3 -B .github/scripts/test_release.py`.
The tests simulate GitHub CLI calls and use temporary package files. They cover
asset validation, tag conflicts, repeat runs, out-of-order builds and branch-specific
cleanup without credentials or network access.

## Functional and integration tests

Run from the repository root with CMake 3.30 or newer, Ninja and a C++26 compiler.
Use Bash on Linux and macOS.

```bash
./build.sh test
./build.sh test release
./build.sh rebuild --shared --test
```

On Windows, use Developer PowerShell with the MSVC toolset and Windows SDK.
CI tests both static and shared Release builds, including an installed consumer.

```powershell
.\build.ps1 test
.\build.ps1 test release
.\build.ps1 test release --shared
```

For offline testing, set `FETCHCONTENT_SOURCE_DIR_GOOGLETEST` to the absolute path
of an unpacked GoogleTest source tree. Both wrappers pass it to CMake for test builds.

The equivalent manual Release configuration below uses a separate build directory.
On Windows, add `-DCMAKE_C_COMPILER=cl.exe -DCMAKE_CXX_COMPILER=cl.exe` to the
first command so GoogleTest and the library use the same toolchain.

```sh
cmake -S . -B build/test -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build build/test
ctest --test-dir build/test --output-on-failure --no-tests=error
```

Tests are opt-in for standalone builds. CMake looks for GoogleTest 1.12 or later and
otherwise downloads the checksum-pinned 1.15.2 archive. For an offline build, pass
`-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST=/path/to/googletest` with an unpacked source tree.
Embedding the library with FetchContent or `add_subdirectory` skips the test configuration.

The [GoogleTest suite](../tests/ThreadPoolTests.cpp) checks argument and result handling,
task exceptions, FIFO dequeueing, saturation, waiter wakeups, nested submissions, shutdown,
and zero worker or queue sizes. The stress case uses six concurrent producers and checks
each of 24,000 tasks for exactly one execution. Each GoogleTest case has a 60-second
CTest timeout. The [consumer test](../tests/InstallTest.cmake) installs to an isolated
prefix, then builds and runs a separate CMake application using `find_package(ThreadPool)`.
The application checks the compiler language level without requesting C++26 itself.
It runs in ordinary builds so the installed library needs no instrumentation runtime.

## Exact coverage requirement

```sh
cmake -S . -B build/coverage -G Ninja -DCMAKE_CXX_COMPILER=clang++ -DTHREADPOOL_COVERAGE=ON
cmake --build build/coverage --target coverage
```

Use a static Clang build, matching `llvm-cov` and `llvm-profdata`, and Python 3.8 or
newer. Override `LLVM_COV` and `LLVM_PROFDATA` with absolute paths at configure time
if multiple toolchains are installed. CI uses Clang and LLVM 18 on Linux.

The [gate](../tests/coverage.py) runs the full test executable with fresh profile data,
then compares LLVM's integer counts for **lines, branches, regions, and functions**.
Every metric must reach **100%** in every production source listed on the `threadpool`
target, currently `ThreadPool.cpp` and `ThreadPool.h`. Missing files, missing branch data,
test failures, tool failures, and any missed count fail the target. Register new library
sources and headers on that target. Test code, dependencies, and generated version
constants are outside the measurement. LLVM reports template instantiations separately
from functions. The gate uses the function metric.

Inspect `build/coverage/coverage/html/index.html` for annotated source and
`build/coverage/coverage/summary.json` for raw counts. Running CTest alone does not
evaluate this gate. Full source coverage cannot establish that every thread interleaving
is safe.

## Sanitizers

Use separate build trees for the two instrumentation modes. Each runs the runtime suite.

```sh
cmake -S . -B build/asan -G Ninja -DCMAKE_CXX_COMPILER=clang++ -DTHREADPOOL_SANITIZER=address,undefined
cmake --build build/asan
ctest --test-dir build/asan --output-on-failure --no-tests=error

cmake -S . -B build/tsan -G Ninja -DCMAKE_CXX_COMPILER=clang++ -DTHREADPOOL_SANITIZER=thread
cmake --build build/tsan
ctest --test-dir build/tsan --output-on-failure --no-tests=error
```

## Throughput benchmark

```sh
cmake --build build/test --target threadpool_benchmark
./build/test/tests/threadpool_benchmark
```

The benchmark submits 100,000 small tasks per worker configuration and reports tasks
per second including the wait for completion. Compare runs on the same machine under
similar load. Throughput is informational and has no pass threshold.
