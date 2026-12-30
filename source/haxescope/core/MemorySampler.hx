package haxescope.core;

class MemorySampler
{
    public static function capture():MemorySample
    {
        return new MemorySample(
            ProcessMonitor.getWorkingSetBytes(),
            MemoryMonitor.getHeapUsed(),
            MemoryMonitor.getHeapReserved(),
            MemoryMonitor.getHeapCurrent(),
            ProcessMonitor.getPrivateBytes()
        );
    }
}