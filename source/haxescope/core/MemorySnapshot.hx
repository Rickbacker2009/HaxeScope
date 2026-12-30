package haxescope.core;

/** Immutable copy of one Timeline sample. Metric values are bytes or -1 if unavailable. **/
class MemorySnapshot
{
    public final sessionId:Int;
    /** Seconds since the start of `sessionId`. **/
    public final time:Float;
    public final sampleVersion:Int;
    public final processRam:Float;
    public final privateBytes:Float;
    public final heapUsed:Float;
    public final heapReserved:Float;
    public final heapCurrent:Float;

    public function new(
        sessionId:Int,
        time:Float,
        sampleVersion:Int,
        processRam:Float,
        privateBytes:Float,
        heapUsed:Float,
        heapReserved:Float,
        heapCurrent:Float
    )
    {
        this.sessionId = sessionId;
        this.time = time;
        this.sampleVersion = sampleVersion;
        this.processRam = normalize(processRam);
        this.privateBytes = normalize(privateBytes);
        this.heapUsed = normalize(heapUsed);
        this.heapReserved = normalize(heapReserved);
        this.heapCurrent = normalize(heapCurrent);
    }

    private static inline function normalize(value:Float):Float
    {
        if (!(value >= 0) || value == Math.POSITIVE_INFINITY || value == Math.NEGATIVE_INFINITY)
            return -1;
        return value;
    }
}
