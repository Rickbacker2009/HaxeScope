package haxescope.core;

/** Signed byte and percentage difference for one metric. Null means unavailable. **/
class MetricDifference
{
    public final absoluteBytes:Null<Float>;
    public final percent:Null<Float>;

    public function new(absoluteBytes:Null<Float>, percent:Null<Float>)
    {
        this.absoluteBytes = finiteOrNull(absoluteBytes);
        this.percent = finiteOrNull(percent);
    }

    private static function finiteOrNull(value:Null<Float>):Null<Float>
    {
        if (value == null)
            return null;
        var number:Float = value;
        if (Math.isNaN(number) || number == Math.POSITIVE_INFINITY || number == Math.NEGATIVE_INFINITY)
            return null;
        return number;
    }
}
