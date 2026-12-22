/// \file main.cpp
/// \copyright Copyright (c) Heiko Panjas
/// \license SPDX-License-Identifier: MIT

#include <ThreadPool.h>

// The installed target must propagate its language requirement to consumers.
#if defined(_MSVC_LANG)
static_assert(_MSVC_LANG > 202'302L);
#else
static_assert(__cplusplus > 202'302L);
#endif

int main()
{
    ThreadPool pool(2);
    return 42 == pool.Enqueue([](const int value) { return value * 7; }, 6).get() ? 0 : 1;
}
