package haxescope.core;

/** Default provider: Windows and Linux process RAM, hxcpp heap, -1 elsewhere. **/
class NativeMemoryProvider implements MemoryProvider
{
    public function new() {}

    public function getProcessRam():Float return ProcessMonitor.getWorkingSetBytes();
    public function getPrivateBytes():Float return ProcessMonitor.getPrivateBytes();
    public function getHeapUsed():Float return MemoryMonitor.getHeapUsed();
    public function getHeapReserved():Float return MemoryMonitor.getHeapReserved();
    public function getHeapCurrent():Float return MemoryMonitor.getHeapCurrent();
}
