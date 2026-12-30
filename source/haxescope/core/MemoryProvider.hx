package haxescope.core;

/** Source of memory metrics in bytes. Return -1 for anything unavailable. **/
interface MemoryProvider
{
    function getProcessRam():Float;
    function getPrivateBytes():Float;
    function getHeapUsed():Float;
    function getHeapReserved():Float;
    function getHeapCurrent():Float;
}
