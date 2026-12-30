package haxescope.tracking;

/**
    Counts manually instrumented objects by user-defined category. Only what you
    report is tracked: hxcpp offers no way to enumerate every live object.
    No references are held, so tracking never keeps an object alive.
    Non-finite values and byte/count overflow throw before tracker state changes.
    Handle allocation stops explicitly when the positive Int handle space is exhausted.
**/
class ObjectTracker
{
    public var enabled:Bool = true;

    private final categories:Map<String, TrackedCategory> = new Map();
    private final handles:Map<Int, TrackedObject> = new Map();
    private var nextHandle:Int = 1;

    public function new() {}

    /** Returns a handle for `release`, or 0 when disabled. `bytes` is your own estimate. **/
    public function track(category:String, bytes:Float = 0):Int
    {
        if (!enabled)
            return 0;
        if (!finite(bytes))
            throw "ObjectTracker: bytes must be finite";
        if (bytes < 0)
            throw "ObjectTracker: bytes must not be negative";
        if (nextHandle <= 0)
            throw "ObjectTracker: handle space exhausted";

        var stats = categories.get(category);
        var currentLive = stats == null ? 0 : stats.live;
        var currentTotal = stats == null ? 0 : stats.total;
        var currentBytes = stats == null ? 0.0 : stats.liveBytes;
        if (currentLive >= 0x7fffffff || currentTotal >= 0x7fffffff)
            throw "ObjectTracker: object count overflow";
        var nextLiveBytes = currentBytes + bytes;
        if (!finite(nextLiveBytes))
            throw "ObjectTracker: live byte total overflow";

        if (stats == null)
        {
            stats = new TrackedCategory(category);
        }

        var tracked = new TrackedObject(stats, bytes);
        stats.live = currentLive + 1;
        stats.total = currentTotal + 1;
        stats.liveBytes = nextLiveBytes;
        if (stats.live > stats.peak)
            stats.peak = stats.live;

        var handle = nextHandle;
        handles.set(handle, tracked);
        if (stats.total == 1)
            categories.set(category, stats);
        nextHandle = handle == 0x7fffffff ? 0 : handle + 1;
        return handle;
    }

    /** Returns false for unknown or already released handles. Works while disabled. **/
    public function release(handle:Int):Bool
    {
        var object = handles.get(handle);
        if (object == null)
            return false;

        var nextLiveBytes = object.category.live == 1 ? 0 : object.category.liveBytes - object.bytes;
        if (!finite(nextLiveBytes))
            throw "ObjectTracker: release would produce a non-finite live byte total";
        if (object.category.live <= 0 || nextLiveBytes < 0)
            throw "ObjectTracker: release would make live accounting invalid";

        handles.remove(handle);
        object.category.live--;
        object.category.liveBytes = object.category.live == 0 ? 0 : nextLiveBytes;
        return true;
    }

    public function getCategory(name:String):Null<TrackedCategory>
    {
        var stats = categories.get(name);
        if (stats == null)
            return null;
        var copy = new TrackedCategory(stats.name);
        copy.live = stats.live;
        copy.peak = stats.peak;
        copy.total = stats.total;
        copy.liveBytes = stats.liveBytes;
        return copy;
    }

    public function iterator():Iterator<TrackedCategory>
    {
        var copies:Array<TrackedCategory> = [];
        for (stats in categories)
        {
            var copy = new TrackedCategory(stats.name);
            copy.live = stats.live;
            copy.peak = stats.peak;
            copy.total = stats.total;
            copy.liveBytes = stats.liveBytes;
            copies.push(copy);
        }
        return copies.iterator();
    }

    public function clear():Void
    {
        categories.clear();
        handles.clear();
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}

class TrackedCategory
{
    public final name:String;
    public var live:Int = 0;
    public var peak:Int = 0;
    public var total:Int = 0;
    public var liveBytes:Float = 0;

    public function new(name:String)
    {
        this.name = name;
    }
}

private class TrackedObject
{
    public final category:TrackedCategory;
    public final bytes:Float;

    public function new(category:TrackedCategory, bytes:Float)
    {
        this.category = category;
        this.bytes = bytes;
    }
}
