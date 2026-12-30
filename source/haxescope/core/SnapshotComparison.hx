package haxescope.core;

/** Immutable differences between two memory snapshots. **/
class SnapshotComparison
{
    public final from:MemorySnapshot;
    public final to:MemorySnapshot;
    public final elapsedSeconds:Null<Float>;

    public final processRam:MetricDifference;
    public final privateBytes:MetricDifference;
    public final heapUsed:MetricDifference;
    public final heapReserved:MetricDifference;
    public final heapCurrent:MetricDifference;

    private function new(from:MemorySnapshot, to:MemorySnapshot)
    {
        this.from = from;
        this.to = to;
        elapsedSeconds = elapsed(from, to);

        processRam = difference(from.processRam, to.processRam);
        privateBytes = difference(from.privateBytes, to.privateBytes);
        heapUsed = difference(from.heapUsed, to.heapUsed);
        heapReserved = difference(from.heapReserved, to.heapReserved);
        heapCurrent = difference(from.heapCurrent, to.heapCurrent);
    }

    /** Compares immutable values without reading a Timeline or provider. **/
    public static function compare(from:MemorySnapshot, to:MemorySnapshot):SnapshotComparison
    {
        if (from == null || to == null)
            throw "SnapshotComparison: snapshots must not be null";
        return new SnapshotComparison(from, to);
    }

    private static function difference(fromValue:Float, toValue:Float):MetricDifference
    {
        if (!available(fromValue) || !available(toValue))
            return new MetricDifference(null, null);

        var absolute = toValue - fromValue;
        if (!finite(absolute))
            return new MetricDifference(null, null);

        if (fromValue == 0)
            return new MetricDifference(absolute, null);

        var percent = absolute / fromValue * 100;
        return new MetricDifference(absolute, finite(percent) ? percent : null);
    }

    private static function elapsed(from:MemorySnapshot, to:MemorySnapshot):Null<Float>
    {
        if (from.sessionId != to.sessionId || !finite(from.time) || !finite(to.time) || to.time < from.time)
            return null;

        var seconds = to.time - from.time;
        return finite(seconds) ? seconds : null;
    }

    private static inline function available(value:Float):Bool
    {
        return value >= 0 && finite(value);
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}
