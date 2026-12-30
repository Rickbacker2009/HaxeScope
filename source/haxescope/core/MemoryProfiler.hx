
package haxescope.core;

class MemoryProfiler
{
    private var history:MemoryHistory;

    public function new(maxSamples:Int = 300)
    {
        history = new MemoryHistory(maxSamples);
    }

    public function capture():MemorySample
    {
        var sample = MemorySampler.capture();
        history.add(sample);

        return sample;
    }

    public function getLatest():Null<MemorySample>
    {
        return history.getLatest();
    }

    public function getSampleCount():Int
    {
        return history.getCount();
    }

    public function clearHistory():Void
    {
        history.clear();
    }
}
