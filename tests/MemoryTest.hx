
import haxescope.core.MemoryMonitor;
import haxescope.core.ProcessMonitor;
import haxescope.core.MemorySampler;
import haxescope.core.MemoryHistory;
import haxescope.core.MemoryProfiler;
import cpp.vm.Gc;

class MemoryTest
{
    static function printMemory(label:String):Void
    {
        trace("=== " + label + " ===");

        trace("Heap Used: " +
            MemoryMonitor.toMiB(MemoryMonitor.getHeapUsed()) + " MiB");

        trace("Heap Reserved: " +
            MemoryMonitor.toMiB(MemoryMonitor.getHeapReserved()) + " MiB");

        trace("Heap Current: " +
            MemoryMonitor.toMiB(MemoryMonitor.getHeapCurrent()) + " MiB");
    }

    static function main()
    {
        trace("Process RAM: " +
        ProcessMonitor.getWorkingSetMiB() + " MiB");

        var sample = MemorySampler.capture();

        trace("========== HaxeScope Sample ==========");
        trace("Process RAM: " + MemoryMonitor.toMiB(sample.processRam) + " MiB");
        trace("Heap Used: " + MemoryMonitor.toMiB(sample.heapUsed) + " MiB");
        trace("Heap Reserved: " + MemoryMonitor.toMiB(sample.heapReserved) + " MiB");
        trace("Heap Current: " + MemoryMonitor.toMiB(sample.heapCurrent) + " MiB");
        trace("=======================================");

        var history = new MemoryHistory();

        history.add(sample);

        trace("========== Memory History ==========");
        trace("Samples: " + history.getCount());

        var latest = history.getLatest();

        if (latest != null)
        {
            trace("Latest Process RAM: " +
            MemoryMonitor.toMiB(latest.processRam) + " MiB");
        }

        trace("====================================");

        var limitedHistory = new MemoryHistory(3);

        for (i in 0...5)
        {
            limitedHistory.add(MemorySampler.capture());
        }

        trace("========== Limited History ==========");
        trace("Expected Samples: 3");
        trace("Actual Samples: " + limitedHistory.getCount());
        trace("======================================");


        trace("Process Monitor: " +
        ProcessMonitor.toMiB(1048576) + " MiB");

        printMemory("Initial");

        var objects:Array<String> = [];

        for (i in 0...100000)
        {
            objects.push("HaxeScope allocation test " + i);
        }

        printMemory("After Allocation");

        objects = [];
        Gc.run(true);

        printMemory("After First GC");

        Gc.run(true);

        printMemory("After Second GC");


        trace("========== MemoryProfiler Test ==========");

        var profiler = new MemoryProfiler(5);

        for (i in 0...10)
        {
            profiler.capture();
        }

        trace("Expected Samples: 5");
        trace("Actual Samples: " + profiler.getSampleCount());

        var latest = profiler.getLatest();

        trace("Latest Sample Exists: " + (latest != null));

        profiler.clearHistory();

        trace("Samples After Clear: " + profiler.getSampleCount());

        trace("=========================================");

    }
}
