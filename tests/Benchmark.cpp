/// \file Benchmark.cpp
/// \copyright Copyright (c) Heiko Panjas
/// \license SPDX-License-Identifier: MIT

#include "ThreadPool.h"

#include <chrono>
#include <iostream>
#include <tuple>

int main()
{
    constexpr size_t taskCount = 100'000;
    for (const size_t workers : {1, 2, 4})
    {
        ThreadPool          pool(workers);
        std::atomic<size_t> completed{0};
        const auto          start = std::chrono::steady_clock::now();
        for (size_t i = 0; i < taskCount; ++i)
        {
            std::ignore = pool.Enqueue([&completed] { completed.fetch_add(1, std::memory_order_relaxed); });
        }
        pool.WaitForAllTasks();
        const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - start;
        if (taskCount != completed)
        {
            return 1;
        }
        std::cout << workers << " workers, " << taskCount / elapsed.count() << " tasks/second\n";
    }
}
