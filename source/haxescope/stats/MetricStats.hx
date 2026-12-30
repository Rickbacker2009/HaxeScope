package haxescope.stats;

/**
    Running statistics of one metric, O(1) per value and without allocations.
    Negative values mean "unavailable" and are ignored. Non-finite values and
    additions that overflow the finite sum throw before changing any state.
**/
class MetricStats
{
    private static inline var MAX_COUNT:Int = 0x7fffffff;

    public var count(default, null):Int = 0;

    private var min:Float = 0;
    private var max:Float = 0;
    private var sum:Float = 0;
    private var last:Float = 0;
    private var previous:Float = 0;

    public function new() {}

    public function add(value:Float):Void
    {
        validateAdd(value);
        addValidated(value);
    }

    /** Checks whether addValidated can commit this value without throwing. **/
    @:allow(haxescope.stats.MemoryStatistics)
    private function validateAdd(value:Float):Void
    {
        if (!finite(value))
            throw "MetricStats: value must be finite";
        if (value < 0)
            return;

        var nextSum = sum + value;
        if (!finite(nextSum))
            throw "MetricStats: cumulative sum overflow";
        if (count >= MAX_COUNT)
            throw "MetricStats: sample count overflow";
    }

    /** Commits a value already checked by validateAdd. **/
    @:allow(haxescope.stats.MemoryStatistics)
    private function addValidated(value:Float):Void
    {
        if (value < 0)
            return;
        var nextSum = sum + value;
        if (count == 0 || value < min) min = value;
        if (count == 0 || value > max) max = value;

        previous = last;
        last = value;
        sum = nextSum;
        count++;
    }

    public function getMin():Null<Float> return count == 0 ? null : min;
    public function getMax():Null<Float> return count == 0 ? null : max;
    public function getAverage():Null<Float> return count == 0 ? null : sum / count;
    public function getLast():Null<Float> return count == 0 ? null : last;

    /** Change between the two most recent available values. **/
    public function getDelta():Null<Float> return count < 2 ? null : last - previous;

    public function reset():Void
    {
        count = 0;
        min = max = sum = last = previous = 0;
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}
