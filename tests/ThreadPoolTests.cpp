/// \file ThreadPoolTests.cpp
/// \copyright Copyright (c) Heiko Panjas
/// \license SPDX-License-Identifier: MIT

#include "ThreadPool.h"

#include <gtest/gtest.h>

#include <chrono>
#include <tuple>

class ThreadPoolTestAccess
{
public:
    static void Stop(ThreadPool& pool)
    {
        pool.SignalThreadsToStop();
    }
};

namespace {
using namespace std::chrono_literals;

static_assert(!std::is_copy_constructible_v<ThreadPool>);
static_assert(!std::is_move_constructible_v<ThreadPool>);

// Exercise all admission outcomes with the same callable type.
int Answer()
{
    return 42;
}

// Hold one worker until the test has established the desired queue state.
class WorkerGate
{
public:
    explicit WorkerGate(ThreadPool& pool)
    {
        std::promise<void> started;
        auto               ready = started.get_future();
        std::ignore              = pool.Enqueue([signal = std::move(started), gate = release_.get_future()]() mutable {
            signal.set_value();
            gate.wait();
        });
        ready.get();
    }

    ~WorkerGate()
    {
        release_.set_value();
    }

private:
    std::promise<void> release_;
};

TEST(Submission, ReturnsValuesReferencesAndVoid)
{
    ThreadPool pool(2);
    int        value     = 6;
    auto       product   = pool.Enqueue(std::multiplies<int>{}, value, 7);
    auto       reference = pool.Enqueue([](int& input) -> int& { return input; }, std::ref(value));
    EXPECT_EQ(&value, &reference.get());
    pool.Enqueue([](int& input) { ++input; }, std::ref(value)).get();
    EXPECT_EQ(7, value);
    EXPECT_EQ(42, product.get());
    EXPECT_EQ(9, pool.Enqueue([owned = std::make_unique<int>(9)] { return *owned; }).get());
}

TEST(Submission, ExceptionsDoNotKillTheWorker)
{
    ThreadPool pool(1);
    auto       failed = pool.Enqueue([] { throw std::runtime_error("task failure"); });
    EXPECT_THROW(failed.get(), std::runtime_error);
    EXPECT_TRUE(pool.TryEnqueue(Answer));
    EXPECT_TRUE(pool.TryEnqueue([] { throw std::logic_error("unobserved"); }));
    EXPECT_EQ(42, pool.Enqueue(Answer).get());
}

TEST(Backpressure, RejectsWithoutConsumingArgumentsAndAllowsOverflowAfterTimeout)
{
    std::vector<int> order;
    ThreadPool       pool(1, 1);
    {
        WorkerGate busy(pool);
        EXPECT_TRUE(pool.TryEnqueue([&] { order.push_back(1); }));
        auto rejected = std::make_unique<int>(2);
        EXPECT_FALSE(pool.TryEnqueue([](const auto&) {}, std::move(rejected)));
        EXPECT_NE(nullptr, rejected);
        const auto start    = std::chrono::steady_clock::now();
        auto       overflow = pool.Enqueue([&] { order.push_back(3); });
        EXPECT_GE(std::chrono::steady_clock::now() - start, 90ms);
        EXPECT_EQ(std::future_status::timeout, overflow.wait_for(0ms));
        EXPECT_FALSE(pool.TryEnqueue([&] { order.push_back(4); }));
    }
    pool.WaitForAllTasks();
    EXPECT_EQ((std::vector<int>{1, 3}), order);
}

TEST(Backpressure, WaitingProducerResumesWhenWorkerTakesQueuedTask)
{
    ThreadPool                    pool(1, 1);
    std::future<std::future<int>> producer;
    {
        WorkerGate busy(pool);
        std::ignore = pool.Enqueue([] {});
        std::promise<void> entering;
        auto               ready = entering.get_future();
        producer                 = std::async(std::launch::async, [&pool, signal = std::move(entering)]() mutable {
            signal.set_value();
            return pool.Enqueue(Answer);
        });
        ready.get();
        EXPECT_EQ(std::future_status::timeout, producer.wait_for(10ms));
    }
    EXPECT_EQ(42, producer.get().get());
}

TEST(Backpressure, SingleWorkerCanSubmitIntoItsOwnFullQueue)
{
    ThreadPool         pool(1, 1);
    std::promise<void> filled;
    auto               outer  = pool.Enqueue([&, gate = filled.get_future()] {
        gate.wait();
        // Only this worker can free the slot. Return the future to the caller
        // so the worker can drain the backlog after the admission timeout.
        return pool.Enqueue(Answer);
    });
    auto               queued = pool.Enqueue(Answer);
    filled.set_value();
    EXPECT_EQ(42, outer.get().get());
    EXPECT_EQ(42, queued.get());
}

TEST(Backpressure, ZeroCapacityAlwaysRejectsTryAndTimesOutEnqueue)
{
    ThreadPool pool(1, 0);
    EXPECT_FALSE(pool.TryEnqueue(Answer));
    EXPECT_EQ(42, pool.Enqueue(Answer).get());
}

TEST(Completion, AllWaitersObserveIdleWithAndWithoutPendingWork)
{
    ThreadPool pool(2);
    pool.WaitForAllTasks();
    std::vector<std::future<void>> waiters;
    {
        WorkerGate first(pool);
        {
            WorkerGate second(pool);
            for (int i = 0; i < 2; ++i)
            {
                waiters.push_back(std::async(std::launch::async, [&] { pool.WaitForAllTasks(); }));
                EXPECT_EQ(std::future_status::timeout, waiters.back().wait_for(10ms));
                std::ignore = pool.Enqueue([] {});
            }
        }
        // A worker can drain the backlog, but the first task is still active.
        pool.Enqueue([] {}).get();
        for (auto& waiter : waiters)
        {
            EXPECT_EQ(std::future_status::timeout, waiter.wait_for(0ms));
        }
    }
    for (auto& waiter : waiters)
    {
        waiter.get();
    }
}

TEST(Completion, NestedSubmissionCanRunOnAnotherWorker)
{
    ThreadPool pool(2);
    auto       outer = pool.Enqueue([&] { return pool.Enqueue([] { return 21; }).get() * 2; });
    EXPECT_EQ(42, outer.get());
}

TEST(Shutdown, RejectsNewWorkAndDrainsAlreadyAcceptedWork)
{
    ThreadPool       pool(1, 1);
    std::future<int> accepted;
    {
        WorkerGate busy(pool);
        accepted = pool.Enqueue(Answer);
        ThreadPoolTestAccess::Stop(pool);
        EXPECT_THROW(pool.Enqueue(Answer), std::runtime_error);
        EXPECT_FALSE(pool.TryEnqueue(Answer));
    }
    pool.WaitForAllTasks();
    EXPECT_EQ(42, accepted.get());
    EXPECT_THROW(pool.Enqueue(Answer), std::runtime_error);
    EXPECT_FALSE(pool.TryEnqueue(Answer));
}

TEST(Shutdown, StopRejectsProducerWaitingForCapacity)
{
    ThreadPool         pool(1, 1);
    WorkerGate         busy(pool);
    auto               accepted = pool.Enqueue(Answer);
    std::promise<void> entering;
    auto               ready    = entering.get_future();
    auto               producer = std::async(std::launch::async, [&pool, signal = std::move(entering)]() mutable {
        signal.set_value();
        return pool.Enqueue(Answer);
    });
    ready.get();
    EXPECT_EQ(std::future_status::timeout, producer.wait_for(10ms));
    ThreadPoolTestAccess::Stop(pool);
    EXPECT_THROW(producer.get(), std::runtime_error);
    EXPECT_EQ(std::future_status::timeout, accepted.wait_for(0ms));
}

TEST(Shutdown, RepeatedDestructionJoinsWorkersAndPreservesFutures)
{
    for (int iteration = 0; iteration < 50; ++iteration)
    {
        std::atomic<int> completed{0};
        std::future<int> last;
        {
            ThreadPool pool(2);
            for (int i = 0; i < 32; ++i)
            {
                std::ignore = pool.Enqueue([&] { ++completed; });
            }
            last = pool.Enqueue([iteration] { return iteration; });
        }
        EXPECT_EQ(32, completed.load());
        EXPECT_EQ(iteration, last.get());
    }
}

TEST(Shutdown, ZeroWorkersAbandonPendingFuture)
{
    std::future<void> pending;
    {
        ThreadPool pool(0);
        pending = pool.Enqueue([] {});
        EXPECT_EQ(std::future_status::timeout, pending.wait_for(0ms));
    }
    try
    {
        pending.get();
        FAIL() << "Expected a broken promise";
    }
    catch (const std::future_error& error)
    {
        EXPECT_EQ(std::future_errc::broken_promise, error.code());
    }
}

TEST(Stress, ConcurrentProducersRunEveryTaskExactlyOnce)
{
    constexpr size_t              producers   = 6;
    constexpr size_t              perProducer = 4'000;
    std::vector<std::atomic<int>> calls(producers * perProducer);
    ThreadPool                    pool(4, 64);
    std::vector<std::thread>      threads;
    for (size_t producer = 0; producer < producers; ++producer)
    {
        threads.emplace_back([&, producer] {
            for (size_t i = 0; i < perProducer; ++i)
            {
                const auto work = [&, index = producer * perProducer + i] { ++calls[index]; };
                if (false == pool.TryEnqueue(work))
                {
                    std::ignore = pool.Enqueue(work);
                }
            }
        });
    }
    for (auto& thread : threads)
    {
        thread.join();
    }
    pool.WaitForAllTasks();
    for (const auto& count : calls)
    {
        ASSERT_EQ(1, count.load());
    }
}
} // namespace
