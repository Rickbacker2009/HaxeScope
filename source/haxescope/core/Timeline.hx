package haxescope.core;

import haxe.ds.Vector;
import haxescope.stats.MemoryStatistics;

/**
    Time-based sampling into preallocated columns: recording a sample creates no
    objects. Old samples are overwritten once full, but `statistics` keeps
    covering the whole session.

    Call `update()` every frame; it only samples when the interval has elapsed.
    Indices go from 0 (oldest stored) to `getCount() - 1` (newest).

    Custom clocks must return finite, nondecreasing seconds for the lifetime of
    the Timeline. Invalid readings throw before the operation changes its data.
    Each Timeline session receives a process-unique Int ID; reset throws once
    the ID space is exhausted rather than reusing an ID.
**/
class Timeline
{
    private static var lastSessionId:Int = 0;
    private static inline var MAX_SESSION_ID:Int = 0x7fffffff;
    private static inline var MAX_SAMPLE_VERSION:Int = 0x7fffffff;

    public final statistics:MemoryStatistics = new MemoryStatistics();

    private final provider:MemoryProvider;
    private final clock:Null<Void->Float>;
    private final capacity:Int;
    private final eventCapacity:Int;
    private final events:Array<Null<TimelineEvent>>;

    private final times:Vector<Float>;
    private final processRam:Vector<Float>;
    private final privateBytes:Vector<Float>;
    private final heapUsed:Vector<Float>;
    private final heapReserved:Vector<Float>;
    private final heapCurrent:Vector<Float>;

    private var interval:Float = 0;
    private var startTime:Float = 0;
    private var lastSampleTime:Float = -1;
    private var start:Int = 0;
    private var count:Int = 0;
    private var sampleVersion:Int = 0;
    private var sessionId:Int = 0;
    private var lastClockReading:Float = 0;
    private var eventStart:Int = 0;
    private var eventCount:Int = 0;
    private var overwrittenEventCount:Int = 0;
    private var nextEventSequence:Int = 0;
    private var eventSequenceExhausted:Bool = false;

    /**
        @param capacity Maximum stored samples.
        @param interval Minimum seconds between automatic samples.
        @param clock Monotonic seconds source; defaults to haxe.Timer.stamp.
        @param eventCapacity Maximum retained event markers; defaults to 256.
    **/
    public function new(capacity:Int = 600, interval:Float = 0.5, ?provider:MemoryProvider, ?clock:Void->Float, eventCapacity:Int = 256)
    {
        if (capacity < 1)
            throw "Timeline: capacity must be at least 1";
        if (eventCapacity <= 0)
            throw "Timeline: event capacity must be greater than 0";

        this.capacity = capacity;
        this.eventCapacity = eventCapacity;
        this.provider = provider != null ? provider : new NativeMemoryProvider();
        this.clock = clock;
        setInterval(interval);

        var initialTime = clock == null ? haxe.Timer.stamp() : clock();
        validateClock(initialTime, initialTime);
        lastClockReading = initialTime;
        startTime = initialTime;
        sessionId = allocateSessionId();

        times = new Vector(capacity);
        processRam = new Vector(capacity);
        privateBytes = new Vector(capacity);
        heapUsed = new Vector(capacity);
        heapReserved = new Vector(capacity);
        heapCurrent = new Vector(capacity);
        events = [for (_ in 0...eventCapacity) null];
    }

    public function setInterval(seconds:Float):Void
    {
        if (!finite(seconds) || !(seconds > 0))
            throw "Timeline: interval must be finite and greater than 0";

        interval = seconds;
    }

    public function getInterval():Float return interval;

    /** Samples if the interval elapsed. Returns true when a sample was recorded. **/
    public function update():Bool
    {
        var previousClockReading = lastClockReading;
        var time = now();
        if (lastSampleTime >= 0 && time - lastSampleTime < interval)
            return false;

        // `now()` accepts normal clock progress, but exhaustion rejects the
        // sample itself. Restore that accepted-clock field so the rejection is
        // atomic from the Timeline caller's perspective.
        if (sampleVersion >= MAX_SAMPLE_VERSION)
        {
            lastClockReading = previousClockReading;
            ensureSampleVersionAvailable();
        }
        record(time);
        return true;
    }

    /** Records immediately, ignoring the interval. **/
    public function capture():Void
    {
        ensureSampleVersionAvailable();
        record(now());
    }

    // A function value returns Dynamic in hxcpp, so the default timer is called directly.
    // Custom clocks must be finite and nondecreasing for the Timeline's lifetime.
    private inline function now():Float
    {
        var value = clock == null ? haxe.Timer.stamp() : clock();
        validateClock(value, lastClockReading);
        var elapsed = value - startTime;
        validateElapsed(elapsed);
        lastClockReading = value;
        return elapsed;
    }

    private static inline function validateElapsed(elapsed:Float):Void
    {
        if (!finite(elapsed) || elapsed < 0)
            throw "Timeline: elapsed time must be finite and nonnegative";
    }

    private static function validateClock(value:Float, previous:Float):Void
    {
        if (Math.isNaN(value) || value == Math.POSITIVE_INFINITY || value == Math.NEGATIVE_INFINITY)
            throw "Timeline: clock must return a finite value";
        if (value < previous)
            throw "Timeline: clock must not move backwards";
    }

    private static function allocateSessionId():Int
    {
        if (lastSessionId >= MAX_SESSION_ID)
            throw "Timeline: session ID space exhausted";
        lastSessionId++;
        return lastSessionId;
    }

    /** Records a named marker at the current session-relative clock time. **/
    public function mark(name:String):TimelineEvent
    {
        if (name == null || name.length == 0)
            throw "Timeline: event name must not be empty";
        if (eventSequenceExhausted)
            throw "Timeline: event sequence space exhausted";

        var elapsed = now();
        var marker = new TimelineEvent(sessionId, name, elapsed, sampleVersion, nextEventSequence);
        var index = (eventStart + eventCount) % eventCapacity;

        if (eventCount < eventCapacity)
            eventCount++;
        else
        {
            eventStart = (eventStart + 1) % eventCapacity;
            if (overwrittenEventCount < MAX_SESSION_ID)
                overwrittenEventCount++;
        }
        events[index] = marker;

        if (nextEventSequence == MAX_SESSION_ID)
            eventSequenceExhausted = true;
        else
            nextEventSequence++;

        return marker;
    }

    /** Number of currently retained events. **/
    public function getEventCount():Int return eventCount;
    /** Cumulative overwritten events, saturating at Int max; reset clears it, clearEvents does not. **/
    public function getOverwrittenEventCount():Int return overwrittenEventCount;
    public function getSessionId():Int return sessionId;

    /** Copies the newest recorded sample without calling the provider. **/
    public function snapshot():MemorySnapshot
    {
        if (count == 0)
            return new MemorySnapshot(sessionId, getElapsed(), sampleVersion, -1, -1, -1, -1, -1);

        var index = (start + count - 1) % capacity;
        return new MemorySnapshot(
            sessionId,
            times[index],
            sampleVersion,
            processRam[index],
            privateBytes[index],
            heapUsed[index],
            heapReserved[index],
            heapCurrent[index]
        );
    }

    /** Returns the oldest retained event at index 0, or null for invalid indices. **/
    public function getEvent(index:Int):Null<TimelineEvent>
    {
        if (index < 0 || index >= eventCount)
            return null;
        return events[(eventStart + index) % eventCapacity];
    }

    /** Clears retained events without changing the overwrite count or sequence. **/
    public function clearEvents():Void
    {
        for (i in 0...eventCount)
            events[(eventStart + i) % eventCapacity] = null;
        eventStart = 0;
        eventCount = 0;
    }

    private function record(time:Float):Void
    {
        ensureSampleVersionAvailable();
        // Collect the entire provider sample before changing the ring or statistics.
        var ram = available(provider.getProcessRam());
        var privateMemory = available(provider.getPrivateBytes());
        var used = available(provider.getHeapUsed());
        var reserved = available(provider.getHeapReserved());
        var current = available(provider.getHeapCurrent());

        // Preflight every statistic before committing the ring. addValidated() cannot
        // reject after this point, so ring and aggregate state move together.
        statistics.validateAdd(time, ram, used, reserved, current, privateMemory);

        var index = (start + count) % capacity;
        var nextStart = count < capacity ? start : (start + 1) % capacity;
        var nextCount = count < capacity ? count + 1 : count;

        times[index] = time;
        processRam[index] = ram;
        privateBytes[index] = privateMemory;
        heapUsed[index] = used;
        heapReserved[index] = reserved;
        heapCurrent[index] = current;
        start = nextStart;
        count = nextCount;
        lastSampleTime = time;

        statistics.addValidated(time, ram, used, reserved, current, privateMemory);
        sampleVersion++;
    }

    private inline function ensureSampleVersionAvailable():Void
    {
        if (sampleVersion >= MAX_SAMPLE_VERSION)
            throw "Timeline: sample version space exhausted";
    }

    // Negative and NaN provider values use the same unavailable convention as -1.
    private static inline function available(value:Float):Float
    {
        if (!(value >= 0) || value == Math.POSITIVE_INFINITY || value == Math.NEGATIVE_INFINITY)
            return -1;
        return value;
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }

    public function getCount():Int return count;
    /** Monotonic process-lifetime sample token; recording rejects at Int max rather than reusing it. **/
    public function getSampleVersion():Int return sampleVersion;
    public function getCapacity():Int return capacity;

    /** Seconds since creation or the last `reset()`. **/
    public function getElapsed():Float return now();

    // Column accessors return -1 for invalid indices and unavailable metrics.
    public function getTime(index:Int):Float return read(times, index);
    public function getProcessRam(index:Int):Float return read(processRam, index);
    public function getPrivateBytes(index:Int):Float return read(privateBytes, index);
    public function getHeapUsed(index:Int):Float return read(heapUsed, index);
    public function getHeapReserved(index:Int):Float return read(heapReserved, index);
    public function getHeapCurrent(index:Int):Float return read(heapCurrent, index);

    private function read(column:Vector<Float>, index:Int):Float
    {
        if (index < 0 || index >= count)
            return -1;

        return column[(start + index) % capacity];
    }

    /** Clears samples and statistics and restarts the session clock. **/
    public function reset():Void
    {
        // Validate and reserve the new identity before changing any session state.
        var clockTime = clock == null ? haxe.Timer.stamp() : clock();
        validateClock(clockTime, lastClockReading);
        var nextSession = allocateSessionId();

        start = 0;
        count = 0;
        lastSampleTime = -1;
        statistics.reset();
        startTime = clockTime;
        lastClockReading = clockTime;
        sessionId = nextSession;
        clearEvents();
        overwrittenEventCount = 0;
        nextEventSequence = 0;
        eventSequenceExhausted = false;
    }
}
