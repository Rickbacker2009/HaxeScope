#include <hxcpp.h>

#if defined(HX_WINDOWS)

#define _WIN32_WINNT 0x0601
#define PSAPI_VERSION 1

#include <windows.h>
#include <psapi.h>

extern "C" double haxescope_getWorkingSetBytes()
{
    PROCESS_MEMORY_COUNTERS_EX counters = {};
    counters.cb = sizeof(counters);

    if (!GetProcessMemoryInfo(
        GetCurrentProcess(),
        reinterpret_cast<PPROCESS_MEMORY_COUNTERS>(&counters),
        sizeof(counters)
    ))
    {
        return -1.0;
    }

    return static_cast<double>(counters.WorkingSetSize);
}

extern "C" double haxescope_getPrivateBytes()
{
    PROCESS_MEMORY_COUNTERS_EX counters = {};
    counters.cb = sizeof(counters);
    if (!GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PPROCESS_MEMORY_COUNTERS>(&counters), sizeof(counters)))
        return -1.0;
    return static_cast<double>(counters.PrivateUsage);
}

#elif defined(__linux__)

#include <stdio.h>
#include <unistd.h>

extern "C" double haxescope_getWorkingSetBytes()
{
    FILE* file = fopen("/proc/self/statm", "r");
    if (!file)
        return -1.0;

    long total = 0;
    long resident = 0;
    int read = fscanf(file, "%ld %ld", &total, &resident);
    fclose(file);

    return read == 2 ? static_cast<double>(resident) * sysconf(_SC_PAGESIZE) : -1.0;
}

extern "C" double haxescope_getPrivateBytes()
{
    return -1.0;
}

#else

extern "C" double haxescope_getWorkingSetBytes()
{
    return -1.0;
}

extern "C" double haxescope_getPrivateBytes()
{
    return -1.0;
}

#endif
