package haxescope.core;

class MemorySample
{
    public final processRam:Float;
    public final privateBytes:Float;
    public final heapUsed:Float;
    public final heapReserved:Float;
    public final heapCurrent:Float;

    public function new(
        processRam:Float,
        heapUsed:Float,
        heapReserved:Float,
        heapCurrent:Float,
        privateBytes:Float = -1
    )
    {
        this.processRam = processRam;
        this.privateBytes = privateBytes;
        this.heapUsed = heapUsed;
        this.heapReserved = heapReserved;
        this.heapCurrent = heapCurrent;
    }
}