# the-pool software specification

This specification describes the behavior implemented by [ThreadPool.h](../ThreadPool.h)
and [ThreadPool.cpp](../ThreadPool.cpp) for version 1.1.0.
See the [software description](software-description.md) for build instructions and a usage example.

## Public interface

The CMake target requires C++26 for the library and its callers. Production code uses
only the standard library and operating system thread support.

The global class `ThreadPool` has the following public operations. It cannot be copied or moved.

```cpp
ThreadPool(const size_t threadCount, const size_t maxQueueSize = 10'000);
~ThreadPool();

template<class F, class... Args>
auto Enqueue(F&& f, Args&&... args) -> std::future<std::invoke_result_t<F, Args...>>;

template<class F, class... Args>
bool TryEnqueue(F&& f, Args&&... args);

void WaitForAllTasks();
```

The normal operating conditions are a successfully constructed pool, at least one worker,
and an owner that keeps the pool alive for the duration of all public method calls.
Completion and shutdown depend on tasks eventually returning or throwing.

## State and invariants

| Term | Definition |
| --- | --- |
| Worker count | Fixed number of threads created by the constructor, one task at a time per worker |
| Pending | Tasks accepted into the FIFO queue that no worker has taken yet |
| Active | Tasks taken by a worker for which completion bookkeeping has yet to finish |
| Full | Pending count is greater than or equal to `maxQueueSize` |
| Idle | Pending and active counts are both zero |
| Stopping | The destructor has set `stop_` to `true` |

The pool starts with an empty queue, zero active tasks, and `stop_ == false`.
The active count stays between zero and the worker count. Removing a pending task and
incrementing the active count occur in one critical section. A waiter therefore cannot
observe a false idle state during that transfer.

## Submission

### Admission rules

Each submission makes its admission decision under `queueMutex_`. The queue threshold
applies only to pending tasks. The following outcomes assume successful task construction
and queue insertion.

| State at the initial check | `Enqueue` | `TryEnqueue` |
| --- | --- | --- |
| Stopping | Throws `std::runtime_error("enqueue on stopped ThreadPool")` | Returns `false` |
| Running, below threshold | Appends one task and returns its future | Appends one task and returns `true` |
| Running, full | Waits for space or a stop signal with a 100 ms timeout, then throws if stopping or appends one task and returns its future | Returns `false` without appending a task |

Every successful insertion wakes one worker. A worker can run the callable before the
submitting thread receives its return value. A rejected task never runs.

The 100 ms interval applies to the condition-variable wait. Scheduling, lock acquisition,
and task preparation can add to elapsed time. If the wait times out while the queue is
still full, `Enqueue` inserts anyway. Repeated calls can grow the queue beyond the threshold.
`TryEnqueue` skips the wait for capacity but can block on the mutex.

The stopping checks are internal safeguards. Destruction initiates a stop.
`Enqueue` checks `stop_` after any capacity wait and before insertion. The owner must
finish concurrent API calls before starting destruction.

### Callable and result handling

- Both methods forward the callable and arguments to `std::bind`. The bound object must
  be callable with no further arguments. Ordinary arguments are stored by value after
  decay. Use `std::ref` or `std::cref` for explicit references and keep the referents
  alive through execution. Binding a move-only argument for a by-value parameter can
  fail because the stored argument is passed as an lvalue.
- `Enqueue` creates a packaged task and retrieves its future before locking the queue.
  For result type `R`, `std::future<R>::get()` retrieves the value or reference, or
  returns normally for `void`. If the callable throws, `get()` rethrows that exception.
  Discarding the future leaves the task scheduled.
- `TryEnqueue` checks admission before binding arguments. A rejected call does not move
  from forwarded arguments inside the pool. On acceptance it builds a `std::packaged_task<void()>`
  under the queue lock. The pool discards return values and exposes no future for exceptions.
  A `true` result confirms acceptance only.
- An exception thrown by a running callable is captured by its packaged task. The worker
  continues with completion bookkeeping and can take another task. Exceptions during
  submission, such as allocation or argument-copy failures, can propagate directly to
  the submitting thread from either method.

## Execution and synchronization

Workers take tasks in queue insertion order. Each accepted task is taken once by one worker
provided workers continue making progress. Concurrent producers have no defined ordering
before insertion. Worker selection, invocation order across workers, and completion order
are unspecified.

The queue mutex protects queue operations, changes to the stop flag, and transitions of
the active count. The stop flag and active count are also atomic. The worker releases the
mutex before invoking user code. The pool uses three condition variables. Each wait binds its predicate to the
pool using C++26 `std::bind_front<Predicate>(this)` when the standard library provides
that overload. Otherwise a lambda calls the same predicate under the same mutex.

| Variable | Wait predicate | Notification |
| --- | --- | --- |
| `condition_` | Stopping or at least one pending task | One worker on insertion, all workers on shutdown |
| `queueNotFull_` | Stopping or pending count below threshold | One producer after a worker takes a task, all producers on shutdown |
| `finished_` | Idle | All waiters when a worker records completion and observes idle |

`WaitForAllTasks()` returns immediately if the pool is idle. Otherwise, it waits until
it observes an empty queue and zero active tasks under the mutex. A future can become
ready before the worker records completion. The wait never consumes futures or reports
task exceptions.

Submissions during a wait can extend it indefinitely. Producers waiting for capacity
have no pending entry yet, and another thread may enqueue work as soon as the waiter
releases the mutex. For a stable batch boundary, coordinate producers before waiting.

## Shutdown

The destructor sets the stop flag under the queue mutex, wakes workers and producers,
then joins every worker. `GetNextTask()` tells a worker to exit only when the pool is
stopping **and** the queue is empty. With workers available, the pool therefore drains
accepted work during shutdown.

There is no public stop, cancellation, or timed join operation. A future retained by a
caller can still be read after the pool has finished destruction.

## Boundary cases and failure modes

| Condition | Behavior or caller obligation |
| --- | --- |
| `threadCount == 0` | Construction succeeds. No task can run. Waiting with pending tasks blocks indefinitely. Destroying the queue abandons pending packaged tasks, so retained futures report `std::future_errc::broken_promise`. |
| `maxQueueSize == 0` | The queue always counts as full. `TryEnqueue` rejects every task. Each ordinary `Enqueue` waits for the timeout before inserting. |
| Worker creation fails | Thread creation can throw `std::system_error`. If earlier workers are already joinable, constructor unwinding can call `std::terminate` because there is no partial-construction cleanup. |
| A worker calls `WaitForAllTasks()` on its own pool | The caller counts as active until it returns, so the wait cannot finish. |
| All workers wait for futures from queued tasks in the same pool | No worker remains to run those tasks. The submission timeout cannot resolve this deadlock. |
| A worker destroys its own pool | Joining the current thread can throw inside the destructor and terminate the process. Destroy the pool from an owning thread outside the pool. |

## Verification scenarios

See the [testing guide](testing.md) for automated checks and the coverage requirement. Use a promise to signal that a
worker has started and a second promise to release it. Use an external timeout to catch
hangs. Avoid relying on sleep durations to establish queue state.

| Scenario | Setup and action | Expected observation |
| --- | --- | --- |
| Results and errors | Submit a multiplication with arguments `6` and `7`, then a throwing callable via `Enqueue`. | The first future yields `42`. The second rethrows the task exception. |
| Admission and FIFO | With one worker and threshold one, hold the worker, then call `TryEnqueue` twice. Call `Enqueue` again before releasing the worker. | The two attempts return `true` and `false`. The third submission returns a future after the capacity timeout. On release the two accepted pending tasks run in insertion order. |
| Completion | Hold the only worker with an empty queue. Call `WaitForAllTasks()` from another thread, release the worker, then wait again after completion. | The first wait stays blocked until the task ends. The second returns immediately. |
| Exception isolation | Use `TryEnqueue` for a throwing task on an idle single-worker pool, then submit a calculation. | The attempt succeeds and the same worker runs the calculation. |
| Drain on destruction | Hold the only worker, enqueue a second task, and retain its future. Leave the pool's scope while an independent thread releases the worker. | Destruction waits for both tasks. The retained future yields the second task's result. |
