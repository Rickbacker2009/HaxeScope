package haxescope.stats;

import haxescope.core.MemorySample;

/** Whole-session statistics. Peaks are the highest sampled values, not every instant. **/
class MemoryStatistics
{
    private static inline var MAX_SAMPLE_COUNT:Int = 0x7fffffff;

    public final processRam:MetricStats = new MetricStats();
    public final privateBytes:MetricStats = new MetricStats();
    public final heapUsed:MetricStats = new MetricStats();
    public final heapReserved:MetricStats = new MetricStats();
    public final heapCurrent:MetricStats = new MetricStats();
    /** Seconds between consecutive samples. **/
    public final interval:MetricStats = new MetricStats();

    public var sampleCount(default, null):Int = 0;

    private var lastTime:Float = -1;

    public function new() {}

    public function add(time:Float, processRam:Float, heapUsed:Float, heapReserved:Float, heapCurrent:Float, privateBytes:Float = -1):Void
    {
        validateAdd(time, processRam, heapUsed, heapReserved, heapCurrent, privateBytes);
        addValidated(time, processRam, heapUsed, heapReserved, heapCurrent, privateBytes);
    }

    /** Preflights every statistic so a later metric rejection cannot leave earlier ones changed. **/
    @:allow(haxescope.core.Timeline)
    private function validateAdd(
        time:Float,
        processRam:Float,
        heapUsed:Float,
        heapReserved:Float,
        heapCurrent:Float,
        privateBytes:Float
    ):Void
    {
        if (!finite(time))
            throw "MemoryStatistics: time must be finite";
        if (sampleCount >= MAX_SAMPLE_COUNT)
            throw "MemoryStatistics: sample count overflow";
        if (lastTime >= 0)
            interval.validateAdd(time - lastTime);
        this.processRam.validateAdd(processRam);
        this.privateBytes.validateAdd(privateBytes);
        this.heapUsed.validateAdd(heapUsed);
        this.heapReserved.validateAdd(heapReserved);
        this.heapCurrent.validateAdd(heapCurrent);
    }

    /** Commits a sample after all interval, count, and metric checks have passed. **/
    @:allow(haxescope.core.Timeline)
    private function addValidated(
        time:Float,
        processRam:Float,
        heapUsed:Float,
        heapReserved:Float,
        heapCurrent:Float,
        privateBytes:Float
    ):Void
    {
        if (lastTime >= 0)
            interval.addValidated(time - lastTime);
        this.processRam.addValidated(processRam);
        this.privateBytes.addValidated(privateBytes);
        this.heapUsed.addValidated(heapUsed);
        this.heapReserved.addValidated(heapReserved);
        this.heapCurrent.addValidated(heapCurrent);
        lastTime = time;
        sampleCount++;
    }

    public function addSample(time:Float, sample:MemorySample):Void
    {
        add(time, sample.processRam, sample.heapUsed, sample.heapReserved, sample.heapCurrent, sample.privateBytes);
    }

    public function reset():Void
    {
        processRam.reset();
        privateBytes.reset();
        heapUsed.reset();
        heapReserved.reset();
        heapCurrent.reset();
        interval.reset();
        lastTime = -1;
        sampleCount = 0;
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}
