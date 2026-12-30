package haxescope.tracking;

/**
    Explicit allocation counters. Nothing is intercepted: only `record` calls count.
    After a category exists, `record` does not allocate.
    Non-finite values and byte/count overflow throw before counters are changed.
**/
class AllocationTracker
{
    public var enabled:Bool = true;

    private final categories:Map<String, AllocationCategory> = new Map();

    public function new() {}

    public function record(category:String, bytes:Float = 0):Void
    {
        if (!enabled)
            return;
        if (!finite(bytes))
            throw "AllocationTracker: bytes must be finite";
        if (bytes < 0)
            throw "AllocationTracker: bytes must not be negative";

        var stats = categories.get(category);
        if (stats != null && stats.count >= 0x7fffffff)
            throw "AllocationTracker: count overflow";
        var currentBytes = stats == null ? 0.0 : stats.bytes;
        var nextBytes = currentBytes + bytes;
        if (!finite(nextBytes))
            throw "AllocationTracker: cumulative bytes overflow";
        var nextCount = stats == null ? 1 : stats.count + 1;

        if (stats == null)
        {
            stats = new AllocationCategory(category);
            categories.set(category, stats);
        }

        stats.count = nextCount;
        stats.bytes = nextBytes;
    }

    public function getCategory(name:String):Null<AllocationCategory>
    {
        var stats = categories.get(name);
        if (stats == null)
            return null;
        var copy = new AllocationCategory(stats.name);
        copy.count = stats.count;
        copy.bytes = stats.bytes;
        return copy;
    }

    public function iterator():Iterator<AllocationCategory>
    {
        var copies:Array<AllocationCategory> = [];
        for (stats in categories)
        {
            var copy = new AllocationCategory(stats.name);
            copy.count = stats.count;
            copy.bytes = stats.bytes;
            copies.push(copy);
        }
        return copies.iterator();
    }

    public function reset():Void
    {
        categories.clear();
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}

class AllocationCategory
{
    public final name:String;
    public var count:Int = 0;
    public var bytes:Float = 0;

    public function new(name:String)
    {
        this.name = name;
    }
}
