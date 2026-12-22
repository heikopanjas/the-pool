# the-pool

A modern C++26 thread pool implementation that provides efficient task-based parallelism with support for futures, backpressure control, and graceful shutdown.

## Features

- **Fixed-size thread pool** with configurable worker count
- **Configurable task queue** with a backpressure threshold (default: 10,000 tasks)
- **Dual enqueueing modes**:
  - `Enqueue()` - Blocking with timeout for normal task submission
  - `TryEnqueue()` - Non-blocking for high-throughput scenarios
- **Future-based results** using `std::future` for task return values
- **Synchronization primitives** - `WaitForAllTasks()` for coordination points
- **Thread-safe operations** with proper mutex and atomic variable usage
- **RAII design** - Automatic thread cleanup on destruction
- **Backpressure handling** to control queue growth

## Requirements

- CMake 3.30 or newer with `cxx_std_26` support for your compiler
- A compiler with C++26 mode and a standard library with threading support
- Native system threads, detected by CMake

The library uses only the C++ standard library and platform threading support in production.
The `ThreadPool::threadpool` target propagates the C++26 requirement to consumers.
CI uses GCC 14 and Clang 18 on Linux, Apple Clang on macOS, and clang-cl with the MSVC
toolchain on Windows.

## Building

Run [build.sh](build.sh) with Bash, CMake, and Ninja. With no arguments it builds
a static Debug library. Tests are opt-in so ordinary builds need no GoogleTest download.

```bash
./build.sh                         # Debug
./build.sh release                 # Release
./build.sh test                    # Build Debug and run all CTest tests
./build.sh test release --shared   # Test the shared Release library
./build.sh clean                   # Remove the static Debug build
./build.sh cleanall                # Remove all four script-managed builds
./build.sh rebuild release --test  # Clean, build and test static Release
./build.sh --help                  # Show all options
```

Each configuration has its own directory, such as `build/debug-static` or
`build/release-shared`. Use the same configuration and linkage options with `clean`
or `rebuild` to select the directory. `cleanall` removes both static and shared builds
for Debug and Release. It preserves separate coverage, sanitizer, and manual CMake trees.

Builds run in parallel by default using Ninja's automatic job count. Use `-j 4` to
limit the build to four jobs, `-j 1` for serial builds, and `--verbose` for detailed output.
Set `CXX` before the first build or a rebuild to choose a compiler.

### Testing and coverage

CI requires **100% line, branch, region, and function coverage** for the library.
Run the separate LLVM gate with Clang.

```sh
cmake -S . -B build/coverage -G Ninja -DCMAKE_CXX_COMPILER=clang++ -DTHREADPOOL_COVERAGE=ON
cmake --build build/coverage --target coverage
```

See the [testing guide](docs/testing.md) for offline builds, sanitizers, coverage
reports, and the throughput benchmark.

### Installation and packaging

After `./build.sh release`, use the corresponding build directory for installation
or CPack. The install step copies the library, headers, and CMake package configuration.

```bash
cmake --install build/release-static --prefix /usr/local
cmake --build build/release-static --target package_source
cmake --build build/release-static --target package
```

## Usage

### Basic Example

```cpp
#include "ThreadPool.h"
#include <iostream>

int main() {
    // Create a thread pool with 4 worker threads
    ThreadPool pool(4);

    // Enqueue a simple task
    auto result = pool.Enqueue([]() {
        return 42;
    });

    // Get the result
    std::cout << "Result: " << result.get() << std::endl;

    return 0;
}
```

### Enqueueing Tasks with Arguments

```cpp
#include "ThreadPool.h"
#include <iostream>

int multiply(int a, int b) {
    return a * b;
}

int main() {
    ThreadPool pool(4);

    // Enqueue a function with arguments
    auto future = pool.Enqueue(multiply, 6, 7);

    std::cout << "6 * 7 = " << future.get() << std::endl;

    return 0;
}
```

### Non-blocking Enqueue

```cpp
#include "ThreadPool.h"
#include <iostream>

int main() {
    ThreadPool pool(4, 100);  // Pool with max queue size of 100

    for (int i = 0; i < 1000; ++i) {
        if (!pool.TryEnqueue([i]() {
            std::cout << "Task " << i << std::endl;
        })) {
            std::cout << "Queue full, task " << i << " rejected" << std::endl;
            // Handle backpressure - maybe wait or log
        }
    }

    pool.WaitForAllTasks();
    return 0;
}
```

### Waiting for Task Completion

```cpp
#include "ThreadPool.h"
#include <iostream>
#include <chrono>
#include <tuple>

int main() {
    ThreadPool pool(4);

    // Enqueue multiple tasks
    for (int i = 0; i < 10; ++i) {
        std::ignore = pool.Enqueue([i]() {
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
            std::cout << "Task " << i << " completed" << std::endl;
        });
    }

    // Wait for all tasks to complete before proceeding
    pool.WaitForAllTasks();

    std::cout << "All tasks completed" << std::endl;
    return 0;
}
```

## API Reference

### Constructor

```cpp
ThreadPool(const size_t threadCount, const size_t maxQueueSize = 10'000)
```

Creates a thread pool with the specified number of worker threads and queue threshold.

**Parameters:**

- `threadCount` - Number of worker threads to create
- `maxQueueSize` - Threshold for pending tasks (default 10,000)

**Throws:**

- `std::system_error` if thread creation fails

### Enqueue

```cpp
template<class F, class... Args>
auto Enqueue(F&& f, Args&&... args) -> std::future<std::invoke_result_t<F, Args...>>
```

Enqueues a task for execution. If the queue is full, waits briefly (100ms timeout) before adding the task anyway to prevent deadlock.

**Parameters:**

- `f` - Callable object (function, lambda, functor)
- `args` - Arguments to pass to the callable

**Returns:**

- `std::future` containing the result of the task

**Throws:**

- `std::runtime_error` if the thread pool has been stopped

### TryEnqueue

```cpp
template<class F, class... Args>
bool TryEnqueue(F&& f, Args&&... args)
```

Attempts to enqueue a task without blocking. Returns immediately if the queue is full.

**Parameters:**

- `f` - Callable object (function, lambda, functor)
- `args` - Arguments to pass to the callable

**Returns:**

- `true` if the task was successfully enqueued
- `false` if the queue was full or the pool was stopped

### WaitForAllTasks

```cpp
void WaitForAllTasks()
```

Blocks until all enqueued tasks have been completed and all worker threads are idle. Useful for synchronization points where all previously submitted work must finish before proceeding.

## Design Notes

### Thread Safety

All public methods are thread-safe and can be called from multiple threads concurrently. Internal synchronization is handled using:

- `std::mutex` for protecting the task queue
- `std::atomic` for frequently-accessed flags (`stop_`, `activeTasks_`)
- Three condition variables for different synchronization needs:
  - `condition_` - Worker threads waiting for tasks
  - `finished_` - Callers waiting for all tasks to complete
  - `queueNotFull_` - Producers waiting for queue space

### Backpressure Control

The thread pool implements backpressure handling to slow producers when the queue fills.

- `Enqueue()` uses a 100ms timeout when the queue is full, then adds the task anyway to prevent deadlock while providing some backpressure
- `TryEnqueue()` returns `false` immediately if the queue is full, allowing the caller to implement custom backpressure strategies

### Performance Considerations

- **Move semantics**: Tasks are moved from the queue rather than copied
- **Lock-free execution**: Tasks execute outside of lock scope for maximum concurrency
- **Atomic counters**: Active task counter uses atomics to minimize lock contention
- **Condition variables**: Worker threads sleep when idle rather than busy-waiting

### Shutdown Behavior

The destructor:

1. Signals all worker threads to stop
2. Wakes up all waiting threads
3. Lets workers drain queued tasks and finish active work
4. Joins every worker before returning

Finish all calls into the pool before starting destruction.

## Integration with CMake Projects

### Using FetchContent (Recommended)

The easiest way to use this library is with CMake's FetchContent:

```cmake
include(FetchContent)
FetchContent_Declare(
    ThreadPool
    GIT_REPOSITORY https://github.com/heikopanjas/the-pool.git
    GIT_TAG v1.0.0
)
FetchContent_MakeAvailable(ThreadPool)

add_executable(my_app main.cpp)
target_link_libraries(my_app PRIVATE ThreadPool::threadpool)
```

### Using find_package (After Installation)

If you've installed the library system-wide:

```cmake
find_package(ThreadPool REQUIRED)

add_executable(my_app main.cpp)
target_link_libraries(my_app PRIVATE ThreadPool::threadpool)
```

## License

MIT License - Copyright (c) 2025 Heiko Panjas

See [LICENSE](LICENSE) file for details.

## Documentation

See the [software description](docs/software-description.md) and [software specification](docs/software-specification.md).

For detailed coding standards and project conventions, see [AGENTS.md](AGENTS.md).
