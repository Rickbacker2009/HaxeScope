package haxescope.core;

#if cpp
import cpp.vm.Gc;
#end

/** Haxe heap metrics in bytes. Returns -1 on targets without support. **/
class MemoryMonitor
{
    // Estimated memory needed after the last collection.
    public static function getHeapUsed():Float
    {
        #if cpp
        return Gc.memInfo64(Gc.MEM_INFO_USAGE);
        #else
        return -1.0;
        #end
    }

    // Memory reserved by the GC.
    public static function getHeapReserved():Float
    {
        #if cpp
        return Gc.memInfo64(Gc.MEM_INFO_RESERVED);
        #else
        return -1.0;
        #end
    }

    // Memory currently in use, including uncollected garbage.
    public static function getHeapCurrent():Float
    {
        #if cpp
        return Gc.memInfo64(Gc.MEM_INFO_CURRENT);
        #else
        return -1.0;
        #end
    }

    public static function toMiB(bytes:Float):Float
    {
        return bytes / 1048576.0;
    }
}
