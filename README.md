# the-pool

**the-pool** is a C++26 library for running independent tasks on a fixed set of
worker threads. Submit a function and get a future, or ask the pool to reject
work when its queue fills. Each `ThreadPool` owns its workers and drains accepted
work when it goes out of scope.

The library uses only the C++ standard library and platform threads. It builds
on Linux, macOS and Windows.

## Quick start

Use **CMake 3.30 or newer**, Ninja and a C++26 toolchain with thread support.
Run the commands from the repository root. Use Bash on Linux or macOS and
PowerShell on Windows.

### 1. Build and install locally

On Linux or macOS, run [build.sh](build.sh).

```bash
./build.sh release
cmake --install build/release-static --prefix "$PWD/build/install"
mkdir -p build/example
```

On Windows, install the Visual Studio C++ Build Tools and Windows SDK.
Run [build.ps1](build.ps1) in Developer PowerShell for Visual Studio.
Use a recent MSVC toolset with C++26 support.

```powershell
.\build.ps1 release
cmake --install build/release-static --prefix "$PWD/build/install"
New-Item -ItemType Directory -Force -Path build/example
```

### 2. Submit two tasks

Save this as `build/example/main.cpp`. Submitting both calculations before
calling `get()` lets the workers run them concurrently.

```cpp
#include <iostream>
#include <ThreadPool.h>

int main()
{
    ThreadPool pool(2);
    const auto square = [](const int value) { return value * value; };

    auto first  = pool.Enqueue(square, 3);
    auto second = pool.Enqueue(square, 4);

    std::cout << first.get() + second.get() << '\n';
}
```

### 3. Link and run

Save this as `build/example/CMakeLists.txt`. The imported target supplies the
include paths, C++26 requirement and thread dependency.

```cmake
cmake_minimum_required(VERSION 3.30)
project(Example LANGUAGES CXX)
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)

find_package(ThreadPool CONFIG REQUIRED)
add_executable(example main.cpp)
target_link_libraries(example PRIVATE ThreadPool::threadpool)
```

```sh
cmake -S build/example -B build/example-build -G Ninja -DCMAKE_PREFIX_PATH="$PWD/build/install"
cmake --build build/example-build
```

Run `./build/example-build/example` on Linux or macOS, or
`.\build\example-build\example.exe` on Windows. The program prints `25`.
Leaving scope joins both workers.

## Choosing how to submit work

`ThreadPool(threadCount, maxQueueSize)` starts a fixed number of workers.
The second argument defaults to **10,000 pending tasks**. A task frees its
queue slot as soon as a worker takes it. For example, `ThreadPool pool(2, 3)`
can have two tasks running and three waiting before the next `TryEnqueue` fails.

| Operation | Return value | When the queue is full |
| --- | --- | --- |
| `Enqueue(f, args...)` | A `std::future` for the result or exception | Waits for space or a stop signal with a 100 ms timeout. If still running, queues the task even after timeout. |
| `TryEnqueue(f, args...)` | `true` if accepted, `false` if full or stopping | Rejects the task without waiting for space. It can still wait for the queue mutex. |

Use `Enqueue` when you need the result. Calling `get()` rethrows any exception
from the task. Discarding the future leaves the task scheduled. The 100 ms
timeout applies only to the capacity wait, so a call can take longer and the
queue can grow beyond its threshold. If the pool is stopping, `Enqueue`
throws `std::runtime_error`.

Use **`TryEnqueue` for every submission** if the pending count must stay within
the threshold. A rejected call leaves forwarded arguments untouched. An accepted
task must report its own errors if the caller needs to observe them.

### Handling a full queue

This example computes rejected work on the submitting thread. Each calculation
writes to a different array element. The caller waits for the workers before
reading the results.

```cpp
#include <array>
#include <cstddef>
#include <iostream>
#include <ThreadPool.h>

int main()
{
    std::array<std::size_t, 100> squares{};
    ThreadPool                   pool(2, 8);

    for (std::size_t i = 0; i < squares.size(); ++i)
    {
        const auto calculate = [&squares, i] { squares[i] = i * i; };
        if (false == pool.TryEnqueue(calculate))
        {
            calculate();
        }
    }

    pool.WaitForAllTasks();
    std::cout << squares.back() << '\n'; // 9801
}
```

### Ordering, waiting and shutdown

- Workers dequeue tasks in FIFO order and run them outside the queue lock.
  With multiple workers, tasks can start and finish out of order.
- Both submission methods bind arguments by value after decay. Use `std::ref`
  or `std::cref` for references. Keep referenced objects alive through execution
  and synchronize concurrent access to shared data.
- `WaitForAllTasks()` returns when the queue is empty and no tasks are active.
  Finish submitting a batch before waiting. Other producers can extend a wait
  or submit new work immediately after the pool becomes idle.
- Use at least one worker. A worker that calls `WaitForAllTasks()` on its own
  pool deadlocks. The same can happen if every worker waits for a future that
  requires another task from that pool.
- The pool cannot be copied or moved. Finish all API calls before destroying it
  from an owning thread outside the pool. Destruction waits for accepted tasks
  and joins every worker. There is no cancellation or timed shutdown.

See the [software specification](docs/software-specification.md) for the full
API, exception behavior, zero-size cases and synchronization guarantees.

## Build options

[build.sh](build.sh) and [build.ps1](build.ps1) accept the same arguments and
default to a static Debug build. Each combination of Debug or Release and
static or shared linkage has its own output directory.

```bash
./build.sh                         # build/debug-static
./build.sh release --shared        # build/release-shared
./build.sh test                    # Build and test static Debug
./build.sh test release --shared   # Build and test shared Release
./build.sh rebuild release --test  # Recreate and test static Release
./build.sh clean release --shared  # Remove only build/release-shared
./build.sh cleanall                # Remove all four wrapper-managed builds
./build.sh --help
```

On Linux and macOS, set `CXX` before the first configure or a rebuild to
choose a compiler. On Windows, use Windows PowerShell 5.1 or PowerShell 7.
The script selects Microsoft's `cl.exe` for C++ and for GoogleTest's C compiler.
If `cl.exe` is missing from the current shell, the script uses `vswhere` to
initialize an x64 Visual Studio developer environment.

```powershell
.\build.ps1 test release
.\build.ps1 rebuild --shared --test -j 4
.\build.ps1 clean --shared
.\build.ps1 --help
```

Ninja selects the parallel job count by default. Use `-j 4` to limit it or
`--verbose` to see compiler commands and test output. Both wrappers leave
separate manual, coverage and sanitizer build directories alone.

### Direct CMake build

These commands work without either wrapper. On Windows, use Developer
PowerShell and append `-DCMAKE_C_COMPILER=cl.exe -DCMAKE_CXX_COMPILER=cl.exe`
to the configure command. Use a fresh build directory when changing compilers.

```sh
cmake -S . -B build/manual -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build build/manual
ctest --test-dir build/manual --output-on-failure --no-tests=error
```

Add `-DBUILD_SHARED_LIBS=ON` for a shared library. Omit `-DBUILD_TESTING=ON`
for a library-only build.

### Embedding the library

To build from source inside another CMake project, replace the quick start's
`find_package` call with `add_subdirectory(path/to/the-pool)` or the following
`FetchContent` block. For the Git checkout, pass
`-DTHREADPOOL_REVISION=<published-tag-or-commit>` when configuring the parent
project. Prefer a stable tag or full commit SHA for long-lived dependencies.

```cmake
include(FetchContent)
FetchContent_Declare(
    ThreadPool
    GIT_REPOSITORY https://github.com/heikopanjas/the-pool.git
    GIT_TAG "${THREADPOOL_REVISION}"
)
FetchContent_MakeAvailable(ThreadPool)
```

Both methods provide `ThreadPool::threadpool` and skip the library's test
configuration. Use `ThreadPool.h` for the public API. The generated
`ThreadPoolVersion.h` declares a namespace named `ThreadPool`, so including
both headers in the same translation unit causes a name conflict.

## Testing and quality checks

Standalone tests use CTest and GoogleTest. CMake looks for GoogleTest 1.12+
and otherwise fetches the checksum-pinned 1.15.2 archive. For offline tests,
set `FETCHCONTENT_SOURCE_DIR_GOOGLETEST` to the absolute path of an unpacked
GoogleTest tree before running `./build.sh test` or `.\build.ps1 test`. With direct CMake commands,
pass `-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST=/absolute/path/to/googletest` at
configure time. Ordinary test builds also install the library and run a
separate consumer against the installed package.

The coverage target requires a separate static Clang build, matching
`llvm-cov` and `llvm-profdata`, and Python 3.8+. It requires **100% line,
branch, region and function coverage in each production file**.

```sh
cmake -S . -B build/coverage -G Ninja -DCMAKE_CXX_COMPILER=clang++ -DTHREADPOOL_COVERAGE=ON
cmake --build build/coverage --target coverage
```

CI also runs AddressSanitizer with UndefinedBehaviorSanitizer on Linux,
ThreadSanitizer on macOS and offline release policy tests. The
[testing guide](docs/testing.md) covers separate sanitizer builds, coverage
reports and the optional throughput benchmark.

## Packages and releases

After `./build.sh release` or `.\build.ps1 release`, use CPack to create binary
and source packages.

```sh
cmake --build build/release-static --target package
cmake --build build/release-static --target package_source
```

| CI platform | Compiler | Binary packages |
| --- | --- | --- |
| Ubuntu 24.04 | GCC 14 and Clang 18 | Separate `.tar.gz`, `.deb` and `.rpm` files per compiler |
| macOS | Apple Clang | `.tar.gz` |
| Windows | Microsoft Visual C++ (`cl.exe`) | `.zip` |

The [build workflow](.github/workflows/build.yml) runs on pushes and pull requests
targeting the branches below. Each platform runs CTest before packaging the
static Release library. Windows also tests the DLL and its installed consumer.
Linux GCC creates the `.tar.gz` and `.zip` source archives.

After all checks and builds pass, the [release workflow](.github/workflows/release.yml)
tags the tested commit and publishes its packages to [GitHub Releases](https://github.com/heikopanjas/the-pool/releases).
Pull requests and tag pushes never publish releases.

| Branch | Example tag | Retention |
| --- | --- | --- |
| `main` | `v1.2.0` | All stable releases |
| `develop` | `v1.2.0-develop.42` | Five most recent prereleases |
| `feature/task-priorities` | `v1.2.0-feature.task-priorities.43` | One prerelease per feature branch |

The base version comes from [CMakeLists.txt](CMakeLists.txt). Each new stable
release needs an unused version. Prerelease tags include the workflow run
number and expire with their releases. See the [release policy](docs/software-description.md#automated-releases)
for reruns and cleanup.

## Further reading

- [Software description](docs/software-description.md)
- [Software specification](docs/software-specification.md)
- [Testing guide](docs/testing.md)
- [Project conventions](AGENTS.md) and [change history](UPDATES.md)

## License

[MIT](LICENSE) © 2025 Heiko Panjas
