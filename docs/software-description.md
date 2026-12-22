# the-pool software description

**the-pool** is a C++26 library for running independent tasks on a fixed group of worker threads.
An application creates a `ThreadPool`, submits functions or lambdas, and can continue working
while the pool executes them. Each instance owns its workers and a single queue in memory.
The application controls the pool's lifetime through ordinary C++ object scope.

This description covers version **1.2.0**, distributed under the
[MIT license](../LICENSE). The [software specification](software-specification.md) defines
the behavior of each operation, including overload, errors, and shutdown.

## Choosing how to submit work

| What the caller needs | Operation | When the queue is full |
| --- | --- | --- |
| A result or a way to observe a task exception | `Enqueue(f, args...)` returns a future | Waits for space for up to 100 ms, then queues the task even if still full |
| A decision about whether the pool accepted the task | `TryEnqueue(f, args...)` returns a Boolean | Returns `false` without waiting for space |

The default queue threshold is **10,000 pending tasks**. Workers free queue slots as soon
as they take tasks. For example, a pool with two busy workers and a threshold of three can
have three more tasks waiting before `TryEnqueue` starts rejecting submissions.
Use `TryEnqueue` for every submission if the queue must stay within the threshold.
The caller decides whether to retry, skip, or handle rejected work elsewhere.

## Example

The application below submits two calculations before reading either result. The workers
can run them concurrently. Each `get()` waits for its own calculation and propagates any
exception from that task. Leaving scope joins the workers.

```cpp
#include <ThreadPool.h>
#include <iostream>

int main()
{
    ThreadPool pool(2, 32);
    auto square = [](const int value) { return value * value; };

    auto first  = pool.Enqueue(square, 3);
    auto second = pool.Enqueue(square, 4);

    std::cout << first.get() + second.get() << '\n'; // 25
}
```

For a batch of tasks that update application state, finish submitting the batch and call
`WaitForAllTasks()` before reading the completed state. Tasks that write the same data
concurrently still need their own synchronization. A task submitted through `TryEnqueue`
must report its own errors if the application needs to see them.

## How work moves through the pool

1. The constructor starts the requested number of workers. Idle workers sleep on a condition variable.
2. A producer submits a callable and its arguments. The pool wraps accepted work in a
   `std::packaged_task`, puts it at the back of the queue, and wakes one worker.
3. A worker takes the oldest queued task, counts it as active, and signals that a queue
   slot has opened. It releases the queue lock before running the callable, so other
   workers and producers can continue. Multiple workers can finish out of order.
4. After execution, the worker decreases the active count. When the queue is empty and
   the active count reaches zero, the pool wakes all callers waiting for completion.
5. On destruction, workers finish active and queued work before exiting. The destructor
   joins them. A task that never returns can hold up shutdown indefinitely.

Choose at least one worker. Keep the pool alive while other threads use its API, and keep
referenced data alive until the tasks finish. If every worker waits for another task in
the same queue, the pool deadlocks. The library has no cancellation, priorities, or worker resizing.

## Building and using the library

Use a C++26 compiler, CMake 3.30 or newer, Ninja, and the platform thread library.

Use [build.sh](../build.sh) on Linux and macOS or [build.ps1](../build.ps1) on
Windows. Both default to static Debug builds. The Windows wrapper uses Microsoft
Visual C++ for the library and GoogleTest. Run the following direct CMake commands
from the repository root to build and install under a local prefix. On Windows,
use Developer PowerShell and add `-DCMAKE_CXX_COMPILER=cl.exe` when configuring.
Add `-DBUILD_SHARED_LIBS=ON` for a shared build.

```sh
cmake -S . -B build/manual -G Ninja
cmake --build build/manual
cmake --install build/manual --prefix "$PWD/build/install"
```

Save the example as `main.cpp` in a separate consumer project. Use the following
`CMakeLists.txt` and set `CMAKE_PREFIX_PATH` to the absolute installation prefix when
configuring that project. The installed package resolves its thread dependency automatically.

```cmake
cmake_minimum_required(VERSION 3.30)
project(Example LANGUAGES CXX)
find_package(ThreadPool CONFIG REQUIRED)
add_executable(example main.cpp)
target_link_libraries(example PRIVATE ThreadPool::threadpool)
```

The target propagates C++26 to the consumer. Projects that bring the sources in through `FetchContent` or `add_subdirectory` can link
the same `ThreadPool::threadpool` target. Include `ThreadPool.h` for the API. The generated
`ThreadPoolVersion.h` declares a namespace with the same name as the class, so including
both headers in one translation unit fails to compile.

## Repository and distribution

| Source | Responsibility |
| --- | --- |
| [ThreadPool.h](../ThreadPool.h) | Public class, shared state, and both submission templates |
| [ThreadPool.cpp](../ThreadPool.cpp) | Worker loop, queue access, completion tracking, and shutdown |
| [CMakeLists.txt](../CMakeLists.txt) | Library target, thread dependency, installation, and CPack configuration |
| [Version template](../ThreadPoolVersion.h.in) and [package template](../cmake/ThreadPoolConfig.cmake.in) | Generated version information and installed CMake package |
| [Build workflow](../.github/workflows/build.yml) | Builds and packages changes on `main`, `develop`, and `feature/**` and pull requests targeting those branches |
| [Release workflow](../.github/workflows/release.yml) | Publishes packages from a successful branch push at its tested commit |

CPack's `package` target produces Linux archives and packages (`.tar.gz`, `.deb`, `.rpm`),
macOS archives (`.tar.gz`), and Windows archives (`.zip`). The `package_source` target
produces `.tar.gz` and `.zip` source archives. Each platform packages after the
[quality checks](testing.md) and its own CTest run pass.

## Automated releases

After all four builds pass, the build workflow calls the release workflow on
branch pushes only. Pull requests, branch deletions and tag pushes never publish.
Linux GCC produces the source archives once. Both Linux compilers contribute
distinct binaries. The [publisher](../.github/scripts/release.py) checks for all
ten packages and reads the CMake version from the source archive filename.

- `main` publishes `vX.Y.Z`. Use a new project version for every new stable release.
  A slower build of an older version cannot replace a newer release as Latest.
- `develop` publishes `vX.Y.Z-develop.N` and keeps the five highest run numbers.
- `feature/**` publishes `vX.Y.Z-feature.name.N` and keeps the highest run number
  per branch. The tag uses a normalized name. Release notes record the exact branch
  and commit so branches with similar names have independent retention.

`N` is the Build workflow run number. Reruns reuse the tag. A matching published
release is left intact. Conflicting tags and drafts stop publication for review.
Only automated prereleases for the same branch and their tags expire after a
successful publication. Stable releases and manual releases stay in place.

Only the publishing job requests `contents: write`. The built-in GitHub token
can be blocked when the tested commit changes workflows relative to the default
branch. Land workflow changes on the default branch before retrying affected
releases. See [GitHub's release permissions](https://docs.github.com/en/rest/releases/releases#create-a-release).
