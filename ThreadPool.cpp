///
/// \file ThreadPool.cpp
/// \brief Implementation of the ThreadPool class
///
/// \copyright Copyright (c) Heiko Panjas
/// \license SPDX-License-Identifier: MIT
///

#include "ThreadPool.h"

ThreadPool::ThreadPool(const size_t threadCount, const size_t maxQueueSize) : stop_(false), activeTasks_(0), maxQueueSize_(maxQueueSize)
{
    workers_.reserve(threadCount);
    for (size_t i = 0; i < threadCount; ++i)
    {
        workers_.emplace_back([this] {
            while (auto task = GetNextTask())
            {
                // A slot opens on dequeue. Run the task outside the queue lock.
                queueNotFull_.notify_one();
                task();
                NotifyTaskCompletion();
            }
        });
    }
}

ThreadPool::~ThreadPool()
{
    // Tell all threads they should exit when they next check for work
    SignalThreadsToStop();

    // Wait for each thread to finish its current task and exit
    // Without this join, threads could be terminated while still working
    for (std::thread& worker : workers_)
    {
        worker.join();
    }
}

void ThreadPool::SignalThreadsToStop()
{
    {
        std::lock_guard _(queueMutex_);
        stop_ = true;
    }

    condition_.notify_all();
    queueNotFull_.notify_all();
}

bool ThreadPool::HasWorkOrStopped() const
{
    return stop_ || false == tasks_.empty();
}

bool ThreadPool::HasSpaceOrStopped() const
{
    return stop_ || tasks_.size() < maxQueueSize_;
}

bool ThreadPool::IsIdle() const
{
    return tasks_.empty() && 0 == activeTasks_;
}

std::function<void()> ThreadPool::GetNextTask()
{
    // Lock the queue mutex to safely access the task queue
    std::unique_lock lock(queueMutex_);

    // Wait until either:
    // 1. The thread pool is being stopped (stop_ == true), or
    // 2. There's at least one task available in the queue (tasks_.empty() == false)
    // This predicate is checked whenever the condition variable is notified
    condition_.wait(lock, BindPredicate<&ThreadPool::HasWorkOrStopped>());

    // If the pool is stopping AND there are no tasks left to process,
    // return an empty function to signal that the worker should exit
    if (stop_ && tasks_.empty() == true)
    {
        return {}; // Return empty function to signal exit
    }

    // At this point, we know there's at least one task in the queue
    // Move (instead of copy) the task from the queue to optimize performance
    std::function<void()> task = std::move(tasks_.front());
    tasks_.pop();

    // Increment the count of active tasks - this is used by WaitForAllTasks
    // to know when all work is completed
    activeTasks_++;

    return task;
}

void ThreadPool::NotifyTaskCompletion()
{
    // Lock the queue mutex to safely access shared state
    std::lock_guard _(queueMutex_);

    // Decrement the count of active tasks
    activeTasks_--;

    // If there are no more tasks in the queue and no tasks currently executing,
    // notify any threads that might be waiting for all work to complete
    // This is primarily used by WaitForAllTasks
    if (IsIdle())
    {
        finished_.notify_all();
    }
}

void ThreadPool::WaitForAllTasks()
{
    // Lock the queue mutex to safely access shared state
    std::unique_lock lock(queueMutex_);

    // Wait until both conditions are true:
    // 1. No more tasks in the queue, and
    // 2. No tasks currently being executed by worker threads
    // The predicate is checked when the condition variable is notified
    // in NotifyTaskCompletion
    finished_.wait(lock, BindPredicate<&ThreadPool::IsIdle>());

    // When this function returns, all tasks have completed,
    // providing a synchronization point for the caller
}
