package haxescope.core;

/** Fixed-capacity ring buffer of samples: adding never shifts elements. **/
class MemoryHistory
{
    private var samples:Array<MemorySample>;
    private var maxSamples:Int;
    private var start:Int = 0;

    public function new(maxSamples:Int = 300)
    {
        if (maxSamples < 1)
            throw "MemoryHistory: maxSamples must be at least 1";

        this.samples = [];
        this.maxSamples = maxSamples;
    }

    public function add(sample:MemorySample):Void
    {
        if (samples.length < maxSamples)
        {
            samples.push(sample);
        }
        else
        {
            samples[start] = sample;
            start = (start + 1) % maxSamples;
        }
    }

    /** 0 is the oldest sample. Returns null when out of range. **/
    public function get(index:Int):Null<MemorySample>
    {
        if (index < 0 || index >= samples.length)
            return null;

        return samples[(start + index) % samples.length];
    }

    public function getLatest():Null<MemorySample>
    {
        return get(samples.length - 1);
    }

    public function getCount():Int
    {
        return samples.length;
    }

    public function getCapacity():Int
    {
        return maxSamples;
    }

    public function clear():Void
    {
        samples = [];
        start = 0;
    }
}
