// The operating system's figure for what is left of this thread's stack.
//
// The stack guard (r_compat.h, #93) takes its budget from R's Cstack_info().
// Where R does not know (Cstack_info() gives NA, as when R runs embedded or
// the stack is unlimited), the guard asks the OS instead. A translation unit
// of its own, with no R headers, so <windows.h> and its macros reach nothing
// else in the package.

#include "r_compat.h"

#include <cstddef>
#include <cstdint>

#if defined(_WIN32)
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
#elif defined(__APPLE__) || defined(__linux__)
#  include <pthread.h>
#endif

std::uintptr_t zusmt::os_stack_remaining(std::uintptr_t here) {
#if defined(_WIN32)
    // The stack is one reservation; its allocation base is the low end, and
    // the stack grows down towards it.
    MEMORY_BASIC_INFORMATION info;
    if (VirtualQuery(reinterpret_cast<void const *>(here), &info, sizeof info) == 0) return 0;
    std::uintptr_t const low = reinterpret_cast<std::uintptr_t>(info.AllocationBase);
    return here > low ? here - low : 0;
#elif defined(__APPLE__)
    // pthread_get_stackaddr_np() is the high end, the stack's start.
    pthread_t const self = pthread_self();
    std::uintptr_t const high = reinterpret_cast<std::uintptr_t>(pthread_get_stackaddr_np(self));
    std::size_t const size = pthread_get_stacksize_np(self);
    if (high == 0 || size == 0 || size > high) return 0;
    std::uintptr_t const low = high - size;
    return here > low && here <= high ? here - low : 0;
#elif defined(__linux__)
    // glibc and musl both have pthread_getattr_np(); for the main thread it
    // reports the stack rlimit, as R does.
    pthread_attr_t attr;
    if (pthread_getattr_np(pthread_self(), &attr) != 0) return 0;
    void * addr = nullptr;
    std::size_t size = 0;
    int const rc = pthread_attr_getstack(&attr, &addr, &size);
    pthread_attr_destroy(&attr);
    if (rc != 0 || addr == nullptr) return 0;
    std::uintptr_t const low = reinterpret_cast<std::uintptr_t>(addr);
    return here > low && here - low <= size ? here - low : 0;
#else
    (void) here;
    return 0;
#endif
}
