
package haxescope.core;

#if cpp
@:cppFileCode('
extern "C" double haxescope_getWorkingSetBytes();
extern "C" double haxescope_getPrivateBytes();
')
#end

@:build(haxescope.macros.NativeBuild.processMemory())
class ProcessMonitor
{
    /** Resident memory of this process in bytes, or -1 where unavailable. **/
    #if cpp
    @:functionCode("
        return haxescope_getWorkingSetBytes();
    ")
    #end
    public static function getWorkingSetBytes():Float
    {
        return -1.0;
    }

    public static function getWorkingSetMiB():Float
    {
        var bytes = getWorkingSetBytes();

        if (bytes < 0)
            return -1.0;

        return bytes / 1048576.0;
    }

    /** Committed private memory in bytes, or -1 where unavailable. **/
    #if cpp
    @:functionCode("return haxescope_getPrivateBytes();")
    #end
    public static function getPrivateBytes():Float return -1.0;

    public static function toMiB(bytes:Float):Float
    {
        return bytes / 1048576.0;
    }
}
