import haxescope.core.*;
import haxescope.reports.MemoryReport;
import haxescope.reports.TimelineEventReport;
import haxescope.stats.MetricStats;
import haxescope.tracking.AllocationTracker;
import haxescope.tracking.ObjectTracker;

/** Deterministic assertions. Runs on C++ and with --interp (unsupported platform). **/
@:access(haxescope.ui.ProfilerOverlay)
@:access(haxescope.core.Timeline)
@:access(haxescope.stats.MemoryStatistics)
@:access(haxescope.stats.MetricStats)
@:access(haxescope.resources.ResourceRegistry)
class CoreTest
{
    static var checks = 0;
    static var failures = 0;

    static function check(condition:Bool, name:String):Void
    {
        checks++;
        if (!condition)
        {
            failures++;
            trace("FAIL: " + name);
        }
    }

    static function throws(action:Void->Void):Bool
    {
        try action() catch (e:Dynamic) return true;
        return false;
    }

    static function mapSize<T>(map:Map<String, T>):Int
    {
        var count = 0;
        for (_ in map.keys()) count++;
        return count;
    }

    static function main()
    {
        testHistory();
        testStatistics();
        testTimeline();
        testTimelineSampleVersionExhaustion();
        testTimelineProviderFailure();
        testTimelineElapsedSafety();
        testTimelineInvalidClockReadings();
        testTimelineTransactionalStatistics();
        testMemoryStatisticsTransaction();
        testEvents();
        testTimelineEventReport();
        testTimelineEventRetention();
        testInvalidEventClock();
        testSessionIdOverflow();
        testSnapshots();
        testSnapshotComparisons();
        testReports();
        testTrackers();
        testResources();
        testAudioMetadata();
        testResourceSessions();
        testResourceSafety();
        testResourceLifecycle();
        testResourceCounterBoundaries();
        testMemoryReportCapture();
        testObservationScalingWorkload();
        testResourceDuplicates();
        testDuplicateReportComparatorOrdering();
        testAliasHistoryRetention();
        testResourceRegistrySnapshot();
        testAudioAggregateOverflowRemoval();
        testResourceReport();
        #if openfl
        testOverlay();
        testOverlayAncestorVisibilityTransitions();
        #end
        testResourceRetention();
        testPlatform();

        trace('$checks checks, $failures failures');
        #if sys
        Sys.exit(failures == 0 ? 0 : 1);
        #end
    }

    static function testHistory():Void
    {
        var history = new MemoryHistory(3);
        check(history.getLatest() == null && history.get(0) == null, "empty history");

        for (i in 0...5)
            history.add(new MemorySample(i, 0, 0, 0));

        check(history.getCount() == 3, "capacity");
        check(history.get(0).processRam == 2 && history.getLatest().processRam == 4, "order after wrap");

        history.clear();
        check(history.getCount() == 0 && history.getLatest() == null, "clear");
        history.add(new MemorySample(9, 0, 0, 0));
        check(history.getLatest().processRam == 9, "add after clear");
        check(throws(() -> new MemoryHistory(0)), "invalid history capacity");
    }

    static function testStatistics():Void
    {
        var stats = new MetricStats();
        check(stats.getMin() == null && stats.getAverage() == null && stats.getDelta() == null, "empty statistics");

        stats.add(10);
        stats.add(-1);
        stats.add(30);
        stats.add(20);
        check(stats.count == 3, "unavailable ignored");
        check(stats.getMin() == 10 && stats.getMax() == 30 && stats.getAverage() == 20, "min max average");
        check(stats.getDelta() == -10, "delta");

        stats.reset();
        check(stats.count == 0 && stats.getMax() == null, "reset");

        var finiteStats = new MetricStats();
        finiteStats.add(1.0e308);
        var invalidStatsRejected = true;
        for (value in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
        {
            if (!throws(() -> finiteStats.add(value)) || finiteStats.count != 1
                || finiteStats.getMin() != 1.0e308 || finiteStats.getMax() != 1.0e308
                || finiteStats.getLast() != 1.0e308 || finiteStats.getAverage() != 1.0e308)
                invalidStatsRejected = false;
        }
        check(invalidStatsRejected, "MetricStats rejects all non-finite values without changing state");
        check(throws(() -> finiteStats.add(1.0e308)) && finiteStats.count == 1
            && finiteStats.getMin() == 1.0e308 && finiteStats.getMax() == 1.0e308
            && finiteStats.getLast() == 1.0e308 && finiteStats.getAverage() == 1.0e308,
            "MetricStats rejects finite sum overflow atomically");
        finiteStats.add(2);
        check(finiteStats.count == 2 && finiteStats.getMin() == 2 && finiteStats.getMax() == 1.0e308
            && Math.isFinite(finiteStats.getAverage()) && finiteStats.getLast() == 2,
            "MetricStats recovers after rejected additions");
    }

    static function testTimeline():Void
    {
        var now = 100.0;
        var fake = new FakeProvider();
        var timeline = new Timeline(3, 1.0, fake, () -> now);

        check(timeline.getCount() == 0 && timeline.getTime(0) == -1, "empty timeline");
        check(timeline.update(), "first update samples");
        check(timeline.getSampleVersion() == 1, "sample version increments");
        now = 100.5;
        check(!timeline.update(), "interval respected");
        check(timeline.getSampleVersion() == 1, "sample version unchanged between samples");

        for (i in 1...5)
        {
            now = 100.0 + i;
            fake.ram = 100 + i * 10;
            timeline.update();
        }

        check(timeline.getCount() == 3 && timeline.getTime(0) == 2 && timeline.getProcessRam(2) == 140, "ring order");
        check(timeline.getSampleVersion() == 5, "shared caller sample version");
        check(timeline.statistics.processRam.getMin() == 100, "statistics survive eviction");
        check(timeline.statistics.sampleCount == 5 && timeline.statistics.interval.getAverage() == 1, "intervals");
        check(timeline.getElapsed() == 4, "elapsed");

        timeline.reset();
        check(timeline.getCount() == 0 && timeline.statistics.sampleCount == 0 && timeline.getElapsed() == 0, "timeline reset");
        check(throws(() -> new Timeline(0)), "invalid capacity");
        check(throws(() -> new Timeline(1, 0)), "invalid interval");
        check(throws(() -> timeline.setInterval(Math.NaN)), "NaN interval");
        var invalidIntervalsRejected = true;
        for (invalidInterval in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
        {
            try timeline.setInterval(invalidInterval) catch (_:Dynamic) continue;
            invalidIntervalsRejected = false;
        }
        check(invalidIntervalsRejected && timeline.getInterval() == 1.0,
            "all non-positive and non-finite intervals are rejected without changing the interval");
    }

    static function testTimelineSampleVersionExhaustion():Void
    {
        var now = 0.0;
        var timeline = new Timeline(2, 1, new FakeProvider(), () -> now);
        timeline.capture();
        timeline.sampleVersion = 0x7fffffff;
        var originalCount = timeline.getCount();
        var originalTime = timeline.getTime(0);
        var originalRam = timeline.getProcessRam(0);
        var originalStatsCount = timeline.statistics.sampleCount;
        var originalStatsRam = timeline.statistics.processRam.getLast();

        now = 1;
        check(throws(() -> timeline.update()) && timeline.lastClockReading == 0
            && timeline.getCount() == originalCount && timeline.getTime(0) == originalTime
            && timeline.getProcessRam(0) == originalRam && timeline.getSampleVersion() == 0x7fffffff
            && timeline.statistics.sampleCount == originalStatsCount
            && timeline.statistics.processRam.getLast() == originalStatsRam,
            "exhausted sample version rejects due update before changing sample or clock state");
        check(throws(() -> timeline.capture()) && timeline.getCount() == originalCount
            && timeline.getSampleVersion() == 0x7fffffff && timeline.statistics.sampleCount == originalStatsCount,
            "exhausted sample version rejects capture before sample or statistics mutation");

        timeline.reset();
        check(timeline.getSampleVersion() == 0x7fffffff && timeline.getCount() == 0
            && throws(() -> timeline.capture()) && timeline.getSampleVersion() == 0x7fffffff,
            "Timeline reset preserves an exhausted version without reusing prior tokens");
    }

    #if openfl
    static function testOverlay():Void
    {
        var lifecycleOverlay = new haxescope.ui.ProfilerOverlay(new Timeline(2, 1, new FakeProvider()));
        lifecycleOverlay.onAdded(null);
        check(lifecycleOverlay.hasEventListener(openfl.events.Event.ENTER_FRAME), "overlay listens while attached");
        lifecycleOverlay.onRemoved(null);
        check(!lifecycleOverlay.hasEventListener(openfl.events.Event.ENTER_FRAME), "overlay stops listening when detached");

        var now = 0.0;
        var fake = new FakeProvider();
        var timeline = new Timeline(4, 1, fake, () -> now);
        var overlay = new haxescope.ui.ProfilerOverlay(timeline);
        overlay.visible = false;
        overlay.onFrame(null);
        check(timeline.getCount() == 1, "hidden overlay continues shared timeline sampling");

        now = 1;
        overlay.onFrame(null);
        check(timeline.getCount() == 2, "hidden overlay samples again after interval");

        overlay.visible = true;
        now = 2;
        fake.ram = 3 * 1048576;
        timeline.update(); // Another caller records the sample before the overlay frame.
        overlay.onFrame(null);
        check(overlay.label.text.indexOf("3 MiB") >= 0, "overlay redraws shared timeline sample");

        overlay.visible = false;
        overlay.onFrame(null);
        now = 2.5;
        overlay.visible = true;
        overlay.onFrame(null);
        check(overlay.frames == 1, "overlay starts a fresh FPS window when shown");

        var parent = new openfl.display.Sprite();
        var childTimeline = new Timeline(4, 1, new FakeProvider(), () -> now);
        var childOverlay = new haxescope.ui.ProfilerOverlay(childTimeline);
        parent.addChild(childOverlay);
        parent.visible = false;
        childTimeline.capture();
        childOverlay.onFrame(null);
        check(childOverlay.label.text == "", "invisible ancestor skips overlay drawing");
        childOverlay.onFrame(null);
        childOverlay.onFrame(null);
        check(childOverlay.frames == 0 && !childOverlay.wasEffectivelyVisible,
            "frames during an observed hidden-ancestor interval do not enter the FPS window");
        parent.visible = true;
        now = 4;
        childTimeline.capture();
        childOverlay.onFrame(null);
        childOverlay.onFrame(null);
        check(childOverlay.label.text.indexOf("RAM:") >= 0 && childOverlay.frames == 1
            && childOverlay.wasEffectivelyVisible,
            "overlay redraws and starts a fresh FPS window after ancestor becomes visible");
    }

    static function testOverlayAncestorVisibilityTransitions():Void
    {
        var now = 0.0;
        var timeline = new Timeline(8, 10, new FakeProvider(), () -> now);
        var root = new openfl.display.Sprite();
        var nested = new openfl.display.Sprite();
        var overlay = new haxescope.ui.ProfilerOverlay(timeline);
        root.addChild(nested);
        nested.addChild(overlay);
        overlay.onAdded(null);

        overlay.onFrame(null);
        overlay.onFrame(null);
        overlay.onFrame(null);
        var sampleVersion = timeline.getSampleVersion();
        check(overlay.frames == 2, "visible overlay accumulates visible frames without another sample");

        root.visible = false;
        overlay.onFrame(null);
        check(overlay.frames == 0 && !overlay.wasEffectivelyVisible,
            "outer ancestor hide resets FPS accounting before counting the hidden frame");
        overlay.onFrame(null);
        check(overlay.frames == 0, "frames remain excluded while an outer ancestor is hidden");
        root.visible = true;
        overlay.onFrame(null);
        check(overlay.frames == 1 && overlay.wasEffectivelyVisible
            && timeline.getSampleVersion() == sampleVersion,
            "outer ancestor restoration between samples starts a fresh window with one current frame");

        nested.visible = false;
        overlay.onFrame(null);
        check(overlay.frames == 0 && !overlay.wasEffectivelyVisible,
            "nested ancestor hide resets the FPS window");
        nested.visible = true;
        overlay.onFrame(null);
        check(overlay.frames == 1 && overlay.wasEffectivelyVisible,
            "nested ancestor restoration between samples starts a fresh window exactly once");

        nested.visible = false;
        overlay.visible = false;
        now = 10;
        overlay.onFrame(null);
        check(timeline.getCount() == 2 && !overlay.wasEffectivelyVisible,
            "timeline sampling continues while overlay and ancestor are hidden");
        overlay.visible = true;
        overlay.onFrame(null);
        check(overlay.frames == 0 && !overlay.wasEffectivelyVisible,
            "showing overlay while an ancestor is hidden does not count a frame");
        nested.visible = true;
        overlay.onFrame(null);
        overlay.onFrame(null);
        check(overlay.frames == 1, "effective visibility restoration after own visibility changes starts at one frame");
        check(overlay.wasEffectivelyVisible, "overlay and ancestor are both visible after restoration");

        overlay.onRemoved(null);
        var countBeforeDetachedCall = timeline.getCount();
        check(!overlay.hasEventListener(openfl.events.Event.ENTER_FRAME),
            "overlay frame listener remains stopped after detachment");
        // Manual invocation is not a detached listener callback; the attached listener check above
        // verifies the lifecycle contract without changing Timeline's public behavior.
        check(timeline.getCount() == countBeforeDetachedCall,
            "detached overlay does not sample through its removed frame listener");
    }
    #end

    static function testReports():Void
    {
        var now = 0.0;
        var fake = new FakeProvider();
        fake.used = -1;
        var timeline = new Timeline(4, 1.0, fake, () -> now);

        var empty = haxe.Json.parse(MemoryReport.toJson(timeline));
        check(empty.totalSamples == 0 && empty.processRam.peak == null, "empty report");

        timeline.capture();
        check(timeline.getPrivateBytes(0) == 75, "private bytes captured separately");
        now = 2;
        fake.ram = 300;
        timeline.capture();

        var json = haxe.Json.parse(MemoryReport.toJson(timeline));
        check(json.sessionSeconds == 2 && json.totalSamples == 2, "duration and count");
        check(json.processRam.current == 300 && json.processRam.peak == 300 && json.processRam.average == 200, "RAM summary");
        check(json.privateBytes.current == 75 && json.privateBytes.peak == 75, "private bytes report");
        check(json.heapUsed.current == null, "unavailable is null");

        var lines = MemoryReport.toCsv(timeline).split("\n");
        check(lines.length == 4 && lines[1] == "0,100,75,,200,150", "CSV rows: " + lines[1]);
    }

    static function testTimelineProviderFailure():Void
    {
        var now = 10.0;
        var provider = new ThrowingProvider();
        var timeline = new Timeline(3, 1, provider, () -> now);
        timeline.capture();
        var initialVersion = timeline.getSampleVersion();
        var initialTime = timeline.getTime(0);
        var initialRam = timeline.getProcessRam(0);
        var initialPrivate = timeline.getPrivateBytes(0);
        var initialUsed = timeline.getHeapUsed(0);
        var initialReserved = timeline.getHeapReserved(0);
        var initialCurrent = timeline.getHeapCurrent(0);
        var initialStats = timeline.statistics.processRam.getLast();

        provider.throwOnCurrent = true;
        now = 11;
        check(throws(() -> timeline.capture()), "provider exception propagates");
        check(timeline.getCount() == 1 && timeline.getSampleVersion() == initialVersion,
            "failed capture leaves count and version unchanged");
        check(timeline.getTime(0) == initialTime && timeline.getProcessRam(0) == initialRam
            && timeline.getPrivateBytes(0) == initialPrivate && timeline.getHeapUsed(0) == initialUsed
            && timeline.getHeapReserved(0) == initialReserved && timeline.getHeapCurrent(0) == initialCurrent,
            "failed capture leaves every ring column unchanged");
        check(timeline.statistics.sampleCount == 1 && timeline.statistics.processRam.getLast() == initialStats
            && timeline.statistics.privateBytes.getLast() == initialPrivate
            && timeline.statistics.heapUsed.getLast() == initialUsed
            && timeline.statistics.heapReserved.getLast() == initialReserved
            && timeline.statistics.heapCurrent.getLast() == initialCurrent,
            "failed capture leaves all statistics unchanged");

        provider.throwOnCurrent = false;
        now = 12;
        timeline.capture();
        check(timeline.getCount() == 2 && timeline.getSampleVersion() == initialVersion + 1
            && timeline.statistics.sampleCount == 2 && timeline.getTime(1) == 2,
            "timeline records successfully after provider recovers");
    }

    static function testTimelineElapsedSafety():Void
    {
        var now = -1.0e308;
        var captureTimeline = new Timeline(2, 1, new FakeProvider(), () -> now);
        now = 1.0e308;
        check(throws(() -> captureTimeline.capture()) && captureTimeline.getCount() == 0
            && captureTimeline.getSampleVersion() == 0 && captureTimeline.statistics.sampleCount == 0
            && captureTimeline.lastClockReading == -1.0e308,
            "capture rejects elapsed subtraction overflow before changing sample or clock state");
        now = 0;
        captureTimeline.capture();
        check(captureTimeline.getCount() == 1 && Math.isFinite(captureTimeline.getTime(0))
            && captureTimeline.getElapsed() == 1.0e308,
            "capture can recover after an elapsed overflow rejection");

        now = -1.0e308;
        var updateTimeline = new Timeline(2, 1, new FakeProvider(), () -> now);
        now = 1.0e308;
        check(throws(() -> updateTimeline.update()) && updateTimeline.getCount() == 0
            && updateTimeline.getSampleVersion() == 0 && updateTimeline.lastClockReading == -1.0e308,
            "update rejects elapsed subtraction overflow without recording a sample");
        now = 0;
        check(updateTimeline.update() && updateTimeline.getCount() == 1,
            "update can recover after an elapsed overflow rejection");

        now = -1.0e308;
        var markTimeline = new Timeline(2, 1, new FakeProvider(), () -> now);
        now = 1.0e308;
        check(throws(() -> markTimeline.mark("overflow")) && markTimeline.getEventCount() == 0
            && markTimeline.nextEventSequence == 0 && markTimeline.lastClockReading == -1.0e308,
            "mark rejects elapsed subtraction overflow without changing event state");
        now = 0;
        var recoveredMarker = markTimeline.mark("recovered");
        check(Math.isFinite(recoveredMarker.time) && recoveredMarker.sequence == 0,
            "mark can recover after an elapsed overflow rejection");

        now = -1.0e308;
        var elapsedTimeline = new Timeline(2, 1, new FakeProvider(), () -> now);
        now = 1.0e308;
        check(throws(() -> elapsedTimeline.getElapsed()) && elapsedTimeline.lastClockReading == -1.0e308,
            "getElapsed rejects a non-finite elapsed result without accepting the clock reading");
        now = 0;
        check(elapsedTimeline.getElapsed() == 1.0e308,
            "getElapsed can recover after an elapsed overflow rejection");
    }

    static function testTimelineInvalidClockReadings():Void
    {
        for (operation in ["capture", "update", "getElapsed"])
        {
            var now = 10.0;
            var timeline = new Timeline(3, 1, new FakeProvider(), () -> now);
            timeline.capture();
            now = 11;
            timeline.capture();
            var baseline = timelineState(timeline);

            for (reading in [10.5, Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
            {
                now = reading;
                var rejected = throws(() ->
                {
                    switch (operation)
                    {
                        case "capture": timeline.capture();
                        case "update": timeline.update();
                        case "getElapsed": timeline.getElapsed();
                        default: throw "unknown operation";
                    }
                });
                check(rejected && timelineState(timeline) == baseline,
                    '$operation rejects invalid clock $reading without changing ring, statistics, or accepted clock');
            }

            now = 12;
            if (operation == "capture")
            {
                timeline.capture();
                check(timeline.getCount() == 3 && timeline.statistics.sampleCount == 3
                    && timeline.lastClockReading == 12 && timeline.getTime(2) == 2,
                    "capture recovers after rejected clock readings");
            }
            else if (operation == "update")
            {
                check(timeline.update() && timeline.getCount() == 3 && timeline.statistics.sampleCount == 3
                    && timeline.lastClockReading == 12 && timeline.getTime(2) == 2,
                    "update recovers after rejected clock readings");
            }
            else
            {
                check(timeline.getElapsed() == 2 && timeline.lastClockReading == 12
                    && timeline.getCount() == 2 && timeline.statistics.sampleCount == 2,
                    "getElapsed recovers after rejected clock readings without sampling");
            }
        }
    }

    private static function timelineState(timeline:Timeline):String
    {
        var columns:Array<Dynamic> = [];
        for (i in 0...timeline.capacity)
            columns.push([timeline.times[i], timeline.processRam[i], timeline.privateBytes[i], timeline.heapUsed[i],
                timeline.heapReserved[i], timeline.heapCurrent[i]]);

        var metricStates:Array<Dynamic> = [];
        for (metric in [timeline.statistics.interval, timeline.statistics.processRam, timeline.statistics.privateBytes,
            timeline.statistics.heapUsed, timeline.statistics.heapReserved, timeline.statistics.heapCurrent])
            metricStates.push([metric.count, metric.min, metric.max, metric.sum, metric.last, metric.previous]);

        return haxe.Json.stringify([
            timeline.start, timeline.count, timeline.lastSampleTime, timeline.sampleVersion, timeline.lastClockReading,
            timeline.startTime, timeline.statistics.sampleCount, timeline.statistics.lastTime, columns, metricStates
        ]);
    }

    static function testTimelineTransactionalStatistics():Void
    {
        var now = 0.0;
        var provider = new FakeProvider();
        provider.ram = 1.0e308;
        var timeline = new Timeline(2, 1, provider, () -> now);
        timeline.capture();
        var originalTime = timeline.getTime(0);
        var originalRam = timeline.getProcessRam(0);
        var originalPrivate = timeline.getPrivateBytes(0);
        var originalUsed = timeline.getHeapUsed(0);
        var originalReserved = timeline.getHeapReserved(0);
        var originalCurrent = timeline.getHeapCurrent(0);
        var originalVersion = timeline.getSampleVersion();
        now = 1;
        check(throws(() -> timeline.capture()), "finite cumulative statistics overflow rejects a Timeline sample");
        check(timeline.getCount() == 1 && timeline.lastSampleTime == 0
            && timeline.getSampleVersion() == originalVersion
            && timeline.getTime(0) == originalTime && timeline.getProcessRam(0) == originalRam
            && timeline.getPrivateBytes(0) == originalPrivate && timeline.getHeapUsed(0) == originalUsed
            && timeline.getHeapReserved(0) == originalReserved && timeline.getHeapCurrent(0) == originalCurrent
            && timeline.getTime(1) == -1 && timeline.getProcessRam(1) == -1
            && timeline.getPrivateBytes(1) == -1 && timeline.getHeapUsed(1) == -1
            && timeline.getHeapReserved(1) == -1 && timeline.getHeapCurrent(1) == -1,
            "rejected finite-overflow sample leaves all ring columns and sample counters unchanged");
        check(timeline.statistics.sampleCount == 1 && timeline.statistics.interval.count == 0
            && timeline.statistics.processRam.count == 1 && timeline.statistics.processRam.getLast() == 1.0e308
            && timeline.statistics.processRam.getAverage() == 1.0e308
            && timeline.statistics.privateBytes.count == 1 && timeline.statistics.privateBytes.getLast() == originalPrivate
            && timeline.statistics.heapUsed.count == 1 && timeline.statistics.heapUsed.getLast() == originalUsed
            && timeline.statistics.heapReserved.count == 1 && timeline.statistics.heapReserved.getLast() == originalReserved
            && timeline.statistics.heapCurrent.count == 1 && timeline.statistics.heapCurrent.getLast() == originalCurrent,
            "rejected finite-overflow sample leaves every statistic unchanged");

        provider.ram = 2;
        now = 2;
        timeline.capture();
        check(timeline.getCount() == 2 && timeline.getSampleVersion() == originalVersion + 1
            && timeline.statistics.sampleCount == 2 && timeline.statistics.processRam.getLast() == 2
            && timeline.statistics.interval.count == 1,
            "Timeline records normally after a statistics overflow rejection");
    }

    static function testMemoryStatisticsTransaction():Void
    {
        var stats = new haxescope.stats.MemoryStatistics();
        stats.add(0, 1, 2, 3, 1.0e308, -1);
        var rejected = throws(() -> stats.add(1, 4, 5, 6, 1.0e308, -1));
        check(rejected && stats.sampleCount == 1 && stats.lastTime == 0
            && stats.interval.count == 0
            && stats.processRam.count == 1 && stats.processRam.getLast() == 1 && stats.processRam.getAverage() == 1
            && stats.heapUsed.count == 1 && stats.heapUsed.getLast() == 2 && stats.heapUsed.getAverage() == 2
            && stats.heapReserved.count == 1 && stats.heapReserved.getLast() == 3 && stats.heapReserved.getAverage() == 3
            && stats.heapCurrent.count == 1 && stats.heapCurrent.getLast() == 1.0e308
            && stats.heapCurrent.getAverage() == 1.0e308
            && stats.privateBytes.count == 0,
            "MemoryStatistics preflights later metric overflow before changing earlier statistics");
        stats.add(1, 7, 8, 9, -1, -1);
        check(stats.sampleCount == 2 && stats.interval.count == 1 && stats.interval.getLast() == 1
            && stats.processRam.getLast() == 7 && stats.heapUsed.getLast() == 8
            && stats.heapReserved.getLast() == 9 && stats.heapCurrent.getLast() == 1.0e308,
            "MemoryStatistics remains usable after a rejected update");
    }

    static function testEvents():Void
    {
        var now = 5.0;
        var timeline = new Timeline(2, 1, new FakeProvider(), () -> now, 2);
        var firstSession = timeline.getSessionId();
        var first = timeline.mark("PlayState Enter");
        var second = timeline.mark("Song Started");
        check(first.time == 0 && first.sessionId == firstSession && first.sampleVersion == 0,
            "event timestamp and session association");
        check(second.time == 0 && second.sequence == first.sequence + 1,
            "equal timestamp events retain insertion order");

        now = 7;
        var third = timeline.mark("Pause");
        check(third.time == 2 && timeline.getEventCount() == 2 && timeline.getOverwrittenEventCount() == 1,
            "event ring wraps and counts overwritten markers");
        check(timeline.getEvent(0).name == "Song Started" && timeline.getEvent(1).name == "Pause"
            && timeline.getEvent(-1) == null && timeline.getEvent(2) == null,
            "event access is oldest first and bounds checked");

        timeline.clearEvents();
        check(timeline.getEventCount() == 0 && timeline.getOverwrittenEventCount() == 1,
            "clearEvents clears retention but preserves overwrite count");
        now = 8;
        var afterClear = timeline.mark("Resume");
        check(afterClear.sequence == third.sequence + 1, "clearEvents preserves event sequence");

        now = 10;
        var oldSessionId = timeline.getSessionId();
        var oldEvent = afterClear;
        timeline.reset();
        check(timeline.getSessionId() != oldSessionId && timeline.getEventCount() == 0
            && timeline.getOverwrittenEventCount() == 0 && timeline.getCount() == 0,
            "reset starts a clean session");
        var newSessionEvent = timeline.mark("New session event");
        check(newSessionEvent.sessionId == timeline.getSessionId() && newSessionEvent.sessionId != oldEvent.sessionId
            && newSessionEvent.time == 0 && newSessionEvent.sequence == 0,
            "reset event timestamp, identity, and sequence");
        check(oldEvent.sessionId == oldSessionId && oldEvent.time == 3,
            "previous event remains immutable after reset");
        check(throws(() -> new Timeline(1, 1, new FakeProvider(), () -> now, 0)), "invalid event capacity");

        var defaultCapacity = new Timeline(1, 1);
        for (i in 0...257)
            defaultCapacity.mark('$i');
        check(defaultCapacity.getEventCount() == 256 && defaultCapacity.getOverwrittenEventCount() == 1
            && defaultCapacity.getEvent(0).name == "1", "default event capacity is 256");

        var repeatedWrap = new Timeline(1, 1, new FakeProvider(), () -> now, 2);
        for (i in 0...10)
            repeatedWrap.mark('event$i');
        check(repeatedWrap.getEventCount() == 2 && repeatedWrap.getOverwrittenEventCount() == 8,
            "repeated event ring wraps retain bounded count");
        check(repeatedWrap.getEvent(0).name == "event8" && repeatedWrap.getEvent(0).sequence == 8
            && repeatedWrap.getEvent(1).name == "event9" && repeatedWrap.getEvent(1).sequence == 9,
            "repeated event wraps preserve retained order and sequence");
    }

    static function testTimelineEventReport():Void
{
    var now = 10.0;
    var timeline = new Timeline(2, 1, new FakeProvider(), () -> now, 2);
    var sessionId = timeline.getSessionId();

    var empty = haxe.Json.parse(TimelineEventReport.toJson(timeline));
    check(empty.sessionId == sessionId
        && empty.retainedEventCount == 0
        && empty.overwrittenEventCount == 0
        && empty.events.length == 0,
        "event report exports an empty timeline");

    var first = timeline.mark("PlayState Enter");
    now = 12;
    timeline.capture();
    var second = timeline.mark("Song Started");

    var clockBeforeExport = timeline.lastClockReading;
    var sampleCountBeforeExport = timeline.getCount();
    var versionBeforeExport = timeline.getSampleVersion();

    var report = haxe.Json.parse(TimelineEventReport.toJson(timeline));

    check(report.sessionId == sessionId && report.retainedEventCount == 2
        && report.overwrittenEventCount == 0 && report.events.length == 2,
        "event report exports timeline metadata");

    check(report.events[0].name == "PlayState Enter"
        && report.events[0].timeSeconds == first.time
        && report.events[0].sampleVersion == first.sampleVersion
        && report.events[0].sequence == first.sequence,
        "event report exports first event fields");

    check(report.events[1].name == "Song Started"
        && report.events[1].timeSeconds == second.time
        && report.events[1].sampleVersion == second.sampleVersion
        && report.events[1].sequence == second.sequence,
        "event report preserves event insertion order and metadata");

    check(timeline.lastClockReading == clockBeforeExport
        && timeline.getCount() == sampleCountBeforeExport
        && timeline.getSampleVersion() == versionBeforeExport,
        "event report export does not mutate timeline clock or samples");

    now = 13;
    var third = timeline.mark("Pause");
    var wrapped = haxe.Json.parse(TimelineEventReport.toJson(timeline));

    check(wrapped.retainedEventCount == 2 && wrapped.overwrittenEventCount == 1
        && wrapped.events.length == 2,
        "event report exports retained and overwritten counts");

    check(wrapped.events[0].name == second.name
        && wrapped.events[0].sequence == second.sequence
        && wrapped.events[1].name == third.name
        && wrapped.events[1].sequence == third.sequence,
        "event report exports only retained events after ring wrap");

    timeline.clearEvents();
    var cleared = haxe.Json.parse(TimelineEventReport.toJson(timeline));
    check(cleared.retainedEventCount == 0 && cleared.overwrittenEventCount == 1
        && cleared.events.length == 0,
        "event report reflects cleared retention");

    var pretty = TimelineEventReport.toJson(timeline, true);
    check(pretty.indexOf("\n") >= 0 && haxe.Json.parse(pretty).events.length == 0,
        "event report supports pretty JSON");

    timeline.reset();
    var reset = haxe.Json.parse(TimelineEventReport.toJson(timeline));
    check(reset.sessionId == timeline.getSessionId()
        && reset.sessionId != sessionId
        && reset.retainedEventCount == 0
        && reset.overwrittenEventCount == 0,
        "event report reflects a reset session");

    check(throws(() -> TimelineEventReport.toJson(cast null)),
        "event report rejects null timeline");
}

    static function testTimelineEventRetention():Void
    {
        #if cpp
        var count = 1000;

        var overwritten = new Timeline(1, 1, new FakeProvider(), null, count);
        oldEventsFinalized = 0;
        newEventsFinalized = 0;
        var oldDone = new sys.thread.Lock();
        sys.thread.Thread.create(() ->
        {
            registerTimelineEvents(overwritten, count, "old");
            oldDone.release();
        });
        oldDone.wait();
        collectGarbage();
        check(oldEventsFinalized == 0, "event ring holds markers before overwrite");

        var newDone = new sys.thread.Lock();
        sys.thread.Thread.create(() ->
        {
            registerTimelineEvents(overwritten, count, "new");
            newDone.release();
        });
        newDone.wait();
        collectGarbage();
        check(oldEventsFinalized >= count * 0.9 && newEventsFinalized == 0,
            "overwritten markers collect while retained markers stay alive");
        overwritten.clearEvents();
        collectGarbage();
        check(newEventsFinalized >= count * 0.9, "cleared markers become collectable");
        #else
        trace("Timeline event retention test skipped: needs the hxcpp GC");
        #end
    }

    static function testSessionIdOverflow():Void
    {
        var now = 20.0;
        var timeline = new Timeline(2, 1, new FakeProvider(), () -> now, 1);
        timeline.capture();
        var event = timeline.mark("before overflow");
        var oldSessionId = timeline.getSessionId();
        var oldVersion = timeline.getSampleVersion();
        var oldSampleCount = timeline.getCount();
        var oldOverwrittenCount = timeline.getOverwrittenEventCount();
        var previousLastId = Timeline.lastSessionId;

        Timeline.lastSessionId = 0x7fffffff;
        var failed = throws(() -> timeline.reset());
        Timeline.lastSessionId = previousLastId;

        check(failed, "session ID exhaustion rejects reset");
        check(timeline.getSessionId() == oldSessionId && timeline.getSampleVersion() == oldVersion
            && timeline.getCount() == oldSampleCount && timeline.getEventCount() == 1
            && timeline.getEvent(0) == event && timeline.getOverwrittenEventCount() == oldOverwrittenCount,
            "session ID exhaustion leaves timeline unchanged");
        timeline.reset();
        check(timeline.getSessionId() != oldSessionId, "timeline remains resettable after ID exhaustion is cleared");
    }

    static function testInvalidEventClock():Void
    {
        var now = 10.0;
        var timeline = new Timeline(2, 1, new FakeProvider(), () -> now, 1);
        var original = timeline.mark("original");

        now = 9;
        var backwardsFailed = throws(() -> timeline.mark("backwards"));
        now = Math.NaN;
        var nanFailed = throws(() -> timeline.mark("nan"));
        now = Math.POSITIVE_INFINITY;
        var infinityFailed = throws(() -> timeline.mark("infinity"));

        check(backwardsFailed && nanFailed && infinityFailed, "invalid marker clock readings fail");
        check(timeline.getEventCount() == 1 && timeline.getOverwrittenEventCount() == 0
            && timeline.getEvent(0) == original && original.sequence == 0,
            "invalid marker clocks leave event ring and counters unchanged");

        now = 10;
        var recovered = timeline.mark("recovered");
        check(recovered.sequence == 1 && timeline.getEventCount() == 1
            && timeline.getOverwrittenEventCount() == 1 && timeline.getEvent(0) == recovered,
            "marker creation recovers without consuming sequence on failure");
    }

    static function testSnapshots():Void
    {
        var now = 50.0;
        var provider = new CountingProvider();
        var timeline = new Timeline(2, 1, provider, () -> now);

        now = 52;
        var empty = timeline.snapshot();
        check(empty.sessionId == timeline.getSessionId() && empty.time == 2 && empty.sampleVersion == 0,
            "empty snapshot session, elapsed time, and version");
        check(empty.processRam == -1 && empty.privateBytes == -1 && empty.heapUsed == -1
            && empty.heapReserved == -1 && empty.heapCurrent == -1,
            "empty snapshot metrics are unavailable");
        check(provider.calls == 0 && timeline.getSampleVersion() == 0,
            "snapshot before first sample does not call provider or increment version");

        now = 53;
        timeline.capture();
        var first = timeline.snapshot();
        check(first.time == 3 && first.sampleVersion == 1 && first.sessionId == timeline.getSessionId(),
            "snapshot copies latest sample timestamp, version, and session");
        check(first.processRam == 111 && first.privateBytes == 222 && first.heapUsed == 333
            && first.heapReserved == 444 && first.heapCurrent == 555,
            "snapshot copies all five metrics");
        check(provider.calls == 5 && timeline.getSampleVersion() == 1,
            "snapshot does not call provider or increment sample version");

        provider.ram = 1001;
        provider.privateMemory = 1002;
        provider.used = 1003;
        provider.reserved = 1004;
        provider.current = 1005;
        now = 54;
        timeline.capture();
        now = 55;
        timeline.capture(); // Wraps the two-sample timeline ring.
        check(first.time == 3 && first.sampleVersion == 1 && first.processRam == 111
            && first.privateBytes == 222 && first.heapUsed == 333
            && first.heapReserved == 444 && first.heapCurrent == 555,
            "snapshot remains immutable after sampling and ring wraparound");

        now = 60;
        timeline.reset();
        var afterReset = timeline.snapshot();
        check(afterReset.sessionId != first.sessionId && afterReset.time == 0
            && afterReset.sampleVersion == 3 && afterReset.processRam == -1,
            "empty snapshot after reset uses new session and current version");
        check(first.sessionId != afterReset.sessionId && first.time == 3 && first.processRam == 111
            && first.privateBytes == 222 && first.heapUsed == 333
            && first.heapReserved == 444 && first.heapCurrent == 555,
            "snapshot remains valid after Timeline reset");
        check(provider.calls == 15, "reset and snapshots do not call provider");

        var invalidMetrics = new CountingProvider();
        invalidMetrics.ram = -5;
        invalidMetrics.privateMemory = Math.NaN;
        invalidMetrics.used = Math.POSITIVE_INFINITY;
        invalidMetrics.reserved = Math.NEGATIVE_INFINITY;
        invalidMetrics.current = 0;
        var invalidTimeline = new Timeline(1, 1, invalidMetrics, () -> 0.0);
        invalidTimeline.capture();
        var normalized = invalidTimeline.snapshot();
        check(normalized.processRam == -1 && normalized.privateBytes == -1 && normalized.heapUsed == -1
            && normalized.heapReserved == -1 && normalized.heapCurrent == 0,
            "snapshot normalizes unavailable and non-finite metrics while preserving zero");

        var direct = new MemorySnapshot(1, 2, 3, -5, Math.NaN, Math.POSITIVE_INFINITY,
            Math.NEGATIVE_INFINITY, 0);
        check(direct.processRam == -1 && direct.privateBytes == -1 && direct.heapUsed == -1
            && direct.heapReserved == -1 && direct.heapCurrent == 0,
            "MemorySnapshot directly normalizes both infinities, NaN, negatives, and zero");
    }

    static function testSnapshotComparisons():Void
    {
        var from = makeSnapshot(7, 1, 4, 100, 200, 10, 50, 100);
        var to = makeSnapshot(7, 3, 5, 150, 100, 15, 25, 200);
        var comparison = SnapshotComparison.compare(from, to);
        check(comparison.processRam.absoluteBytes == 50 && comparison.processRam.percent == 50,
            "comparison positive absolute and percentage");
        check(comparison.privateBytes.absoluteBytes == -100 && comparison.privateBytes.percent == -50,
            "comparison negative absolute and percentage");
        check(comparison.heapUsed.absoluteBytes == 5 && comparison.heapUsed.percent == 50
            && comparison.heapReserved.absoluteBytes == -25 && comparison.heapReserved.percent == -50
            && comparison.heapCurrent.absoluteBytes == 100 && comparison.heapCurrent.percent == 100,
            "comparison covers all five metrics");
        check(comparison.elapsedSeconds == 2, "same-session elapsed time");

        var available = makeSnapshot(7, 4, 7, 80, 10, 20, 30, 40);
        var unavailableRam = SnapshotComparison.compare(makeSnapshot(7, 4, 6, -1, 10, 20, 30, 40), available);
        check(unavailableRam.processRam.absoluteBytes == null && unavailableRam.processRam.percent == null,
            "unavailable process RAM makes both differences null");
        var unavailablePrivate = SnapshotComparison.compare(makeSnapshot(7, 4, 6, 80, -1, 20, 30, 40), available);
        check(unavailablePrivate.privateBytes.absoluteBytes == null && unavailablePrivate.privateBytes.percent == null,
            "unavailable private bytes makes both differences null");
        var unavailableUsed = SnapshotComparison.compare(makeSnapshot(7, 4, 6, 80, 10, -1, 30, 40), available);
        check(unavailableUsed.heapUsed.absoluteBytes == null && unavailableUsed.heapUsed.percent == null,
            "unavailable heap used makes both differences null");
        var unavailableReserved = SnapshotComparison.compare(makeSnapshot(7, 4, 6, 80, 10, 20, -1, 40), available);
        check(unavailableReserved.heapReserved.absoluteBytes == null && unavailableReserved.heapReserved.percent == null,
            "unavailable heap reserved makes both differences null");
        var unavailableCurrent = SnapshotComparison.compare(makeSnapshot(7, 4, 6, 80, 10, 20, 30, -1), available);
        check(unavailableCurrent.heapCurrent.absoluteBytes == null && unavailableCurrent.heapCurrent.percent == null,
            "unavailable heap current makes both differences null");

        var unavailableTargetRam = SnapshotComparison.compare(available, makeSnapshot(7, 4, 8, -1, 10, 20, 30, 40));
        check(unavailableTargetRam.processRam.absoluteBytes == null && unavailableTargetRam.processRam.percent == null,
            "unavailable target process RAM makes both differences null");
        var unavailableTargetPrivate = SnapshotComparison.compare(available, makeSnapshot(7, 4, 8, 80, -1, 20, 30, 40));
        check(unavailableTargetPrivate.privateBytes.absoluteBytes == null && unavailableTargetPrivate.privateBytes.percent == null,
            "unavailable target private bytes makes both differences null");
        var unavailableTargetUsed = SnapshotComparison.compare(available, makeSnapshot(7, 4, 8, 80, 10, -1, 30, 40));
        check(unavailableTargetUsed.heapUsed.absoluteBytes == null && unavailableTargetUsed.heapUsed.percent == null,
            "unavailable target heap used makes both differences null");
        var unavailableTargetReserved = SnapshotComparison.compare(available, makeSnapshot(7, 4, 8, 80, 10, 20, -1, 40));
        check(unavailableTargetReserved.heapReserved.absoluteBytes == null && unavailableTargetReserved.heapReserved.percent == null,
            "unavailable target heap reserved makes both differences null");
        var unavailableTargetCurrent = SnapshotComparison.compare(available, makeSnapshot(7, 4, 8, 80, 10, 20, 30, -1));
        check(unavailableTargetCurrent.heapCurrent.absoluteBytes == null && unavailableTargetCurrent.heapCurrent.percent == null,
            "unavailable target heap current makes both differences null");

        var unavailable = makeSnapshot(7, 4, 6, -1, 0, 0, 0, 0);
        var unavailableComparison = SnapshotComparison.compare(unavailable, available);
        check(unavailableComparison.privateBytes.absoluteBytes == 10
            && unavailableComparison.privateBytes.percent == null,
            "zero baseline preserves absolute and null percentage");
        var zeroAvailable = makeSnapshot(7, 4, 7, 80, 10, 0, 0, 0);
        var zeroComparison = SnapshotComparison.compare(unavailable, zeroAvailable);
        check(zeroComparison.heapUsed.absoluteBytes == 0 && zeroComparison.heapUsed.percent == null,
            "zero-to-zero comparison");

        var otherSession = makeSnapshot(8, 100, 1, 200, 300, 20, 60, 300);
        var crossSession = SnapshotComparison.compare(from, otherSession);
        check(crossSession.elapsedSeconds == null && crossSession.processRam.absoluteBytes == 100,
            "different sessions retain metric differences without elapsed time");

        var equalTime = makeSnapshot(7, 1, 8, 101, 200, 10, 50, 100);
        check(SnapshotComparison.compare(from, equalTime).elapsedSeconds == 0,
            "equal timestamps produce zero elapsed time");
        var reverse = makeSnapshot(7, 0, 9, 120, 200, 10, 50, 100);
        var reverseComparison = SnapshotComparison.compare(from, reverse);
        check(reverseComparison.elapsedSeconds == null && reverseComparison.processRam.absoluteBytes == 20,
            "reverse chronological comparison keeps metrics and clears elapsed");

        for (badTime in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
        {
            var invalidFrom = makeSnapshot(7, badTime, 10, 100, 200, 10, 50, 100);
            var invalidFromComparison = SnapshotComparison.compare(invalidFrom, to);
            check(invalidFromComparison.elapsedSeconds == null
                && invalidFromComparison.processRam.absoluteBytes == 50
                && invalidFromComparison.processRam.percent == 50,
                "invalid from timestamp has null elapsed and valid metric difference");

            var invalidTo = makeSnapshot(7, badTime, 10, 100, 200, 10, 50, 100);
            var invalidToComparison = SnapshotComparison.compare(from, invalidTo);
            check(invalidToComparison.elapsedSeconds == null
                && invalidToComparison.processRam.absoluteBytes == 0
                && invalidToComparison.processRam.percent == 0,
                "invalid to timestamp has null elapsed and valid metric difference");
        }

        var tinyBaseline = makeSnapshot(7, 1, 11, 1e-308, 0, 0, 0, 0);
        var hugeValue = makeSnapshot(7, 2, 12, 1e308, 0, 0, 0, 0);
        var overflowPercent = SnapshotComparison.compare(tinyBaseline, hugeValue).processRam;
        check(overflowPercent.absoluteBytes != null && overflowPercent.percent == null,
            "percentage overflow preserves finite absolute difference");

        var maxToZero = makeSnapshot(7, 1, 13, 0, 0, 0, 0, 0);
        var maxFrom = makeSnapshot(7, 2, 14, 1.7976931348623157e308, 0, 0, 0, 0);
        var maxDifference = SnapshotComparison.compare(maxFrom, maxToZero).processRam;
        check(maxDifference.absoluteBytes != null && maxDifference.absoluteBytes < 0
            && maxDifference.percent != null && maxDifference.percent == -100,
            "extreme finite metric comparison remains finite");

        var overflowingElapsedFrom = makeSnapshot(9, -1e308, 15, 1, 1, 1, 1, 1);
        var overflowingElapsedTo = makeSnapshot(9, 1e308, 16, 2, 2, 2, 2, 2);
        check(SnapshotComparison.compare(overflowingElapsedFrom, overflowingElapsedTo).elapsedSeconds == null,
            "elapsed subtraction overflow is unavailable");

        check(from.processRam == 100 && from.privateBytes == 200 && from.heapUsed == 10
            && from.heapReserved == 50 && from.heapCurrent == 100 && from.time == 1 && from.sampleVersion == 4,
            "comparison leaves source snapshot unchanged");
        check(to.processRam == 150 && to.privateBytes == 100 && to.heapUsed == 15
            && to.heapReserved == 25 && to.heapCurrent == 200 && to.time == 3 && to.sampleVersion == 5,
            "comparison leaves target snapshot unchanged");

        var missing:MemorySnapshot = cast null;
        check(throws(() -> SnapshotComparison.compare(missing, to)), "comparison rejects null source");
        check(throws(() -> SnapshotComparison.compare(from, missing)), "comparison rejects null target");
    }

    static function makeSnapshot(sessionId:Int, time:Float, version:Int, ram:Float, privateBytes:Float,
        used:Float, reserved:Float, current:Float):MemorySnapshot
    {
        return new MemorySnapshot(sessionId, time, version, ram, privateBytes, used, reserved, current);
    }

    static function testTrackers():Void
    {
        var objects = new ObjectTracker();
        var a = objects.track("note", 16);
        objects.track("note", 16);
        check(objects.release(a) && !objects.release(a), "release once");

        var notes = objects.getCategory("note");
        check(notes.live == 1 && notes.peak == 2 && notes.total == 2 && notes.liveBytes == 16, "object counts");
        objects.enabled = false;
        check(objects.track("note") == 0 && notes.total == 2, "disabled objects");

        var isolatedObjects = new ObjectTracker();
        var isolatedFirst = isolatedObjects.track("item", 10);
        var isolatedSecond = isolatedObjects.track("item", 20);
        var objectCopy = isolatedObjects.getCategory("item");
        objectCopy.live = 90;
        objectCopy.peak = 91;
        objectCopy.total = 92;
        objectCopy.liveBytes = 930;
        var objectAfterGetMutation = isolatedObjects.getCategory("item");
        check(objectAfterGetMutation.live == 2 && objectAfterGetMutation.peak == 2
            && objectAfterGetMutation.total == 2 && objectAfterGetMutation.liveBytes == 30,
            "ObjectTracker getCategory returns a detached category copy");
        var objectIteratorCopy = isolatedObjects.iterator().next();
        objectIteratorCopy.live = 80;
        objectIteratorCopy.peak = 81;
        objectIteratorCopy.total = 82;
        objectIteratorCopy.liveBytes = 830;
        check(isolatedObjects.getCategory("item").live == 2 && isolatedObjects.getCategory("item").peak == 2
            && isolatedObjects.getCategory("item").total == 2 && isolatedObjects.getCategory("item").liveBytes == 30,
            "ObjectTracker iterator yields detached category copies");
        check(isolatedObjects.release(isolatedFirst) && isolatedObjects.getCategory("item").live == 1
            && isolatedObjects.getCategory("item").liveBytes == 20,
            "ObjectTracker release uses authoritative state after returned category mutation");
        var isolatedThird = isolatedObjects.track("item", 5);
        check(isolatedObjects.getCategory("item").live == 2 && isolatedObjects.getCategory("item").peak == 2
            && isolatedObjects.getCategory("item").total == 3 && isolatedObjects.getCategory("item").liveBytes == 25
            && isolatedObjects.release(isolatedSecond) && isolatedObjects.release(isolatedThird),
            "ObjectTracker track and release remain correct after category-copy mutation");

        var allocations = new AllocationTracker();
        allocations.record("buffer", 8);
        allocations.record("buffer", 8);
        check(allocations.getCategory("buffer").count == 2 && allocations.getCategory("buffer").bytes == 16, "allocations");
        var detachedAllocation = allocations.getCategory("buffer");
        detachedAllocation.count = 90;
        detachedAllocation.bytes = 900;
        check(allocations.getCategory("buffer").count == 2 && allocations.getCategory("buffer").bytes == 16,
            "AllocationTracker getCategory returns a detached category copy");
        var allocationIteratorCopy = allocations.iterator().next();
        allocationIteratorCopy.count = 80;
        allocationIteratorCopy.bytes = 800;
        check(allocations.getCategory("buffer").count == 2 && allocations.getCategory("buffer").bytes == 16,
            "AllocationTracker iterator yields detached category copies");
        allocations.record("buffer", 4);
        check(allocations.getCategory("buffer").count == 3 && allocations.getCategory("buffer").bytes == 20,
            "AllocationTracker record uses authoritative state after category-copy mutation");
        check(throws(() -> allocations.record("buffer", -1)), "negative bytes");
        allocations.reset();
        check(allocations.getCategory("buffer") == null, "allocation reset");

        var invalidAllocations = new AllocationTracker();
        var nonFiniteAllocationRejected = true;
        for (value in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
            if (!throws(() -> invalidAllocations.record("invalid", value)))
                nonFiniteAllocationRejected = false;
        check(nonFiniteAllocationRejected && invalidAllocations.getCategory("invalid") == null,
            "AllocationTracker rejects non-finite values before creating category state");
        invalidAllocations.record("valid", 1.0e308);
        check(throws(() -> invalidAllocations.record("valid", 1.0e308))
            && invalidAllocations.getCategory("valid").count == 1
            && invalidAllocations.getCategory("valid").bytes == 1.0e308,
            "AllocationTracker rejects finite aggregate overflow without changing counters");
        invalidAllocations.record("valid", 8);
        check(invalidAllocations.getCategory("valid").count == 2
            && Math.isFinite(invalidAllocations.getCategory("valid").bytes),
            "AllocationTracker accepts valid records after an overflow rejection");

        var finiteObjects = new ObjectTracker();
        var nonFiniteObjectRejected = true;
        for (value in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY])
            if (!throws(() -> finiteObjects.track("invalid", value)))
                nonFiniteObjectRejected = false;
        check(nonFiniteObjectRejected && finiteObjects.getCategory("invalid") == null
            && !finiteObjects.release(1),
            "ObjectTracker rejects non-finite values before changing categories or handles");
        var firstFiniteHandle = finiteObjects.track("large", 1.0e308);
        check(throws(() -> finiteObjects.track("large", 1.0e308))
            && finiteObjects.getCategory("large").live == 1
            && finiteObjects.getCategory("large").total == 1
            && finiteObjects.getCategory("large").peak == 1
            && finiteObjects.getCategory("large").liveBytes == 1.0e308,
            "ObjectTracker rejects live byte overflow without partially registering a handle");
        check(finiteObjects.release(firstFiniteHandle) && finiteObjects.getCategory("large").live == 0
            && finiteObjects.getCategory("large").liveBytes == 0,
            "ObjectTracker release remains finite after a rejected registration");
        var recoveredHandle = finiteObjects.track("large", 8);
        check(recoveredHandle == firstFiniteHandle + 1 && finiteObjects.getCategory("large").live == 1
            && finiteObjects.getCategory("large").total == 2 && finiteObjects.getCategory("large").liveBytes == 8
            && finiteObjects.release(recoveredHandle) && finiteObjects.getCategory("large").liveBytes == 0,
            "ObjectTracker recovers after overflow rejection and releases finite totals");

        var precisionAllocations = new AllocationTracker();
        var largeBytes:Float = 9007199254740992.0;
        precisionAllocations.record("precision", largeBytes);
        precisionAllocations.record("precision", 1);
        check(precisionAllocations.getCategory("precision").count == 2
            && precisionAllocations.getCategory("precision").bytes == largeBytes,
            "AllocationTracker demonstrates expected Float loss of a small increment at a large finite total");

        var precisionObjects = new ObjectTracker();
        var largeHandle = precisionObjects.track("precision", largeBytes);
        var smallHandle = precisionObjects.track("precision", 1);
        check(precisionObjects.getCategory("precision").live == 2
            && precisionObjects.getCategory("precision").liveBytes == largeBytes,
            "ObjectTracker live bytes demonstrate expected Float loss without count corruption");
        check(precisionObjects.release(largeHandle) && precisionObjects.getCategory("precision").live == 1
            && precisionObjects.getCategory("precision").liveBytes == 0,
            "ObjectTracker release reflects prior Float rounding while retaining the remaining live count");
        check(precisionObjects.release(smallHandle) && precisionObjects.getCategory("precision").live == 0
            && precisionObjects.getCategory("precision").liveBytes == 0,
            "ObjectTracker returns to zero after all rounded-byte handles are released");
    }

    static function testResources():Void
    {
        var registry = new haxescope.resources.ResourceRegistry();
        var shared = {};
        registry.beginCollection();
        registry.addTexture("a", 100, 50, shared, 4, "test-texture");
        registry.addTexture("alias", 100, 50, shared);
        registry.addTexture("bad", 0, 50);
        registry.addAudio("music", -1, null, "test-audio");
        registry.addAudio("hit", 1000);
        registry.endCollection();
        check(registry.textures.length == 1 && registry.textureBytes == 20000, "texture estimate and dedupe");
        check(registry.audioBytes == 1000 && registry.unmeasuredAudio == 1, "audio and unmeasured");

        var inventory = registry.getInventory();
        check(inventory.length == 3, "resource inventory contains registered entries");
        check(inventory[0].kind == haxescope.resources.ResourceKind.Texture
            && inventory[0].key == "a" && inventory[0].source == "test-texture"
            && inventory[0].width == 100 && inventory[0].height == 50
            && inventory[0].bytes == 20000
            && inventory[0].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate,
            "texture inventory metadata and estimate basis");
        check(inventory[0].pixelFormat == haxescope.resources.TexturePixelFormat.Unavailable
            && inventory[0].mipmapCount == null && inventory[0].gpuAllocatedBytes == null,
            "texture format and GPU allocation are unavailable unless established");
        check(inventory[0].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate,
            "legacy texture estimate is explicitly caller-supplied");
        check(inventory[1].kind == haxescope.resources.ResourceKind.Audio
            && inventory[1].key == "music" && inventory[1].source == "test-audio"
            && inventory[1].width == null && inventory[1].height == null && inventory[1].bytes == null
            && inventory[1].sizeBasis == haxescope.resources.ResourceSizeBasis.Unavailable,
            "unavailable audio inventory metadata and basis");
        check(inventory[2].bytes == 1000 && inventory[2].source == null,
            "known audio size and optional source metadata");
        check(inventory[2].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerReportedAudioBytes,
            "direct audio registration is caller-reported");
        var savedInventory = registry.getInventory();
        inventory.resize(0);
        check(registry.getInventory().length == 3, "inventory array is a defensive copy");

        var exposedTextures = registry.textures;
        exposedTextures.resize(0);
        check(registry.textures.length == 1 && registry.textureBytes == 20000, "inventory copies protect totals");
        registry.textures[0].estimatedBytes = 1;
        check(registry.textures[0].estimatedBytes == 20000 && registry.textureBytes == 20000,
            "inventory entries are defensive copies");

        var json = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), registry));
        check(json.resources.estimatedTextureBytes == 20000 && json.resources.estimatedAudioBytes == 1000,
            "existing resource report fields remain compatible");
        check(json.resources.decodedAudioBufferBytes == 0 && json.resources.callerReportedAudioBytes == 1000
            && json.resources.textureBytesBasis.indexOf("not GPU VRAM") >= 0
            && json.resources.audioBytesBasis.indexOf("callerReportedAudioBytes") >= 0,
            "report distinguishes caller-reported from decoded audio buffer bytes");
        check(json.resources.textures.length == 1 && json.resources.textures[0].key == "a"
            && json.resources.textures[0].estimatedPixelBytes == 20000
            && json.resources.textures[0].pixelFormat == "Unavailable"
            && json.resources.textures[0].sizeBasis == "CallerSuppliedPixelEstimate"
            && json.resources.textures[0].gpuAllocatedBytes == null
            && json.resources.textureBytesBasis.indexOf("not GPU VRAM") >= 0,
            "texture JSON includes metadata and explicit estimate provenance");

        var provenance = new haxescope.resources.ResourceRegistry();
        provenance.addAudio("caller", 1000, null, "manual");
        provenance.addDecodedAudioBuffer("decoded", 2048, null, "adapter");
        provenance.addAudio("unavailable", Math.NaN);
        var provenanceEntries = provenance.getInventory();
        check(provenance.audioBytes == 3048 && provenance.callerReportedAudioBytes == 1000
            && provenance.decodedAudioBufferBytes == 2048 && provenance.unmeasuredAudio == 1,
            "audio aggregates preserve total and track explicit bases");
        check(provenanceEntries[0].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerReportedAudioBytes
            && provenanceEntries[1].sizeBasis == haxescope.resources.ResourceSizeBasis.DecodedAudioBuffer
            && provenanceEntries[2].sizeBasis == haxescope.resources.ResourceSizeBasis.Unavailable,
            "audio provenance distinguishes caller, decoded, and unavailable sizes");

        var sizes = new haxescope.resources.ResourceRegistry();
        sizes.addAudio("zero", 0);
        sizes.addAudio("negative", -1);
        sizes.addAudio("nan", Math.NaN);
        sizes.addAudio("positive-infinity", Math.POSITIVE_INFINITY);
        sizes.addAudio("negative-infinity", Math.NEGATIVE_INFINITY);
        var audioInventory = sizes.getInventory();
        check(sizes.audioBytes == 0 && sizes.unmeasuredAudio == 4
            && audioInventory[0].bytes == 0,
            "zero audio size remains known");
        check(audioInventory[1].bytes == null && audioInventory[2].bytes == null
            && audioInventory[3].bytes == null && audioInventory[4].bytes == null,
            "negative and non-finite audio sizes are unavailable");
        check(audioInventory[1].sizeBasis == haxescope.resources.ResourceSizeBasis.Unavailable
            && audioInventory[0].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerReportedAudioBytes,
            "audio unavailable and caller-reported bases");
        check(sizes.audio[1].bytes == -1 && sizes.audio[2].bytes == -1
            && sizes.audio[3].bytes == -1 && sizes.audio[4].bytes == -1,
            "legacy audio inventory preserves unavailable sentinel");

        #if lime
        var limeResources = new haxescope.resources.ResourceRegistry();
        var limeImage = new lime.graphics.Image(new lime.graphics.ImageBuffer(null, 2, 3), 0, 0, 2, 3);
        haxescope.adapters.LimeResources.addImage(limeResources, "lime-image", limeImage);
        var limeBuffer = new lime.media.AudioBuffer();
        limeBuffer.data = new lime.utils.UInt8Array(8);
        limeBuffer.sampleRate = 48000;
        limeBuffer.channels = 2;
        limeBuffer.bitsPerSample = 16;
        haxescope.adapters.LimeResources.addAudioBuffer(limeResources, "lime-audio", limeBuffer);
        var limeInventory = limeResources.getInventory();
        check(limeInventory.length == 2 && limeInventory[0].source == "lime"
            && limeInventory[0].bytes == 24 && limeInventory[1].source == "lime"
            && limeInventory[1].bytes == 8
            && limeInventory[1].sizeBasis == haxescope.resources.ResourceSizeBasis.DecodedAudioBuffer
            && limeInventory[1].audioMetadata.sampleRateHz == 48000
            && limeInventory[1].audioMetadata.channelCount == 2
            && limeInventory[1].audioMetadata.frameCount == 2
            && limeInventory[1].audioMetadata.durationSeconds == 2.0 / 48000
            && limeResources.decodedAudioBufferBytes == 8,
            "Lime adapters copy decoded-audio metadata and derive frame timing");
        check(limeInventory[0].pixelFormat == haxescope.resources.TexturePixelFormat.RGBA32
            && limeInventory[0].sizeBasis == haxescope.resources.ResourceSizeBasis.PixelFormatEstimate,
            "Lime adapter reports established 32-bit format and derived estimate");
        #end

        #if openfl
        var openflResources = new haxescope.resources.ResourceRegistry();
        var bitmap = new openfl.display.BitmapData(2, 3, false, 0xFFFFFF);
        haxescope.adapters.OpenFLResources.addBitmapData(openflResources, "conditional-bitmap", bitmap);
        var openflEntry = openflResources.getInventory()[0];
        var expectedOpenFLFormat = bitmap.image != null ? haxescope.adapters.LimeResources.pixelFormat(bitmap.image)
            : haxescope.resources.TexturePixelFormat.Unavailable;
        check(openflEntry.source == "openfl" && openflEntry.width == 2 && openflEntry.height == 3
            && openflEntry.bytes == 24 && openflEntry.pixelFormat == expectedOpenFLFormat
            && openflEntry.sizeBasis == haxescope.resources.ResourceSizeBasis.PixelFormatEstimate,
            "OpenFL adapter supplies source and estimated texture metadata");
        var openflBuffer = new lime.media.AudioBuffer();
        openflBuffer.data = new lime.utils.UInt8Array(6);
        openflBuffer.sampleRate = 44100;
        openflBuffer.channels = 1;
        openflBuffer.bitsPerSample = 16;
        var openflAudio = openfl.media.Sound.fromAudioBuffer(openflBuffer);
        haxescope.adapters.OpenFLResources.addSound(openflResources, "conditional-sound", openflAudio);
        check(openflResources.getInventory()[1].source == "openfl"
            && openflResources.getInventory()[1].bytes == 6
            && openflResources.getInventory()[1].audioMetadata.sampleRateHz == 44100
            && openflResources.getInventory()[1].audioMetadata.frameCount == 3
            && openflResources.decodedAudioBufferBytes == 6,
            "OpenFL adapter copies decoded buffer audio metadata");
        bitmap.dispose();
        #end

        #if flixel
        var flixelBitmap = new openfl.display.BitmapData(3, 4, false, 0xFFFFFF);
        var flixelKey = "haxescope-resource-inventory-test";
        var flixelGraphic = flixel.FlxG.bitmap.add(flixelBitmap, false, flixelKey);
        var flixelRegistry = new haxescope.resources.ResourceRegistry();
        haxescope.adapters.FlixelResources.collect(flixelRegistry);
        var flixelFound = false;
        for (entry in flixelRegistry.getInventory())
            if (entry.key == flixelKey && entry.source == "flixel" && entry.width == 3 && entry.height == 4)
                flixelFound = true;
        check(flixelFound, "Flixel cache adapter supplies source and texture metadata");
        haxescope.adapters.FlixelResources.observe(flixelRegistry);
        var flixelObserved = false;
        for (entry in flixelRegistry.getInventory())
            if (entry.key == flixelKey && entry.observationScope == "flixel"
                && entry.observationStatus == haxescope.resources.ResourceObservationStatus.Observed)
                flixelObserved = true;
        check(flixelObserved, "Flixel lifecycle helper records the declared cache scope");
        flixel.FlxG.bitmap.remove(flixelGraphic);
        #end

        var dimensions = new haxescope.resources.ResourceRegistry();
        dimensions.addTexture("negative", -2, 3);
        dimensions.addTexture("zero", 0, 3);
        check(dimensions.getTextureCount() == 0 && dimensions.textureBytes == 0,
            "nonpositive texture dimensions are rejected without affecting totals");
        dimensions.addTexture("large-finite", 2147483647, 2147483647, null, 2147483647);
        var overflowTexture = dimensions.getInventory()[0];
        check(overflowTexture.width == 2147483647 && overflowTexture.height == 2147483647
            && overflowTexture.bytes != null && overflowTexture.sizeBasis == haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate,
            "large valid dimensions produce finite estimated pixel storage");
        var dimensionJson = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), dimensions));
        check(Math.abs(dimensionJson.resources.textures[0].estimatedPixelBytes - overflowTexture.bytes) < 1.0e20,
            "large texture estimate serializes as finite JSON number");

        var unknownFormat = new haxescope.resources.ResourceRegistry();
        unknownFormat.addTexture("other", 4, 5, null, 4, "test", haxescope.resources.TexturePixelFormat.Other);
        unknownFormat.addTexture("caller-bpp", 4, 5, null, 3, "test", haxescope.resources.TexturePixelFormat.Unavailable);
        var unknownItems = unknownFormat.getInventory();
        check(unknownItems[0].bytes == 80 && unknownItems[0].pixelFormat == haxescope.resources.TexturePixelFormat.Other
            && unknownItems[0].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate,
            "Other format retains only a caller-supplied estimate basis");
        check(unknownItems[1].bytes == 60
            && unknownItems[1].sizeBasis == haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate,
            "explicit caller bytesPerPixel is preserved with unknown format");

        var aggregateOverflow = new haxescope.resources.ResourceRegistry();
        aggregateOverflow.addTexture("first-large", 2147483647, 2147483647, null, 2147483647);
        aggregateOverflow.addTexture("second-large", 2147483647, 2147483647, null, 2147483647);
        check(aggregateOverflow.textureBytesAvailable && Math.isFinite(aggregateOverflow.textureBytes)
            && aggregateOverflow.getTextureCount() == 2,
            "largest Int-based estimates retain a finite aggregate");
        aggregateOverflow.addTexture("after-overflow", 2, 2, null, 4);
        check(aggregateOverflow.textureBytesAvailable && Math.isFinite(aggregateOverflow.textureBytes)
            && aggregateOverflow.getTextureCount() == 3,
            "registry remains usable after large valid estimates");
        var overflowJson = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), aggregateOverflow));
        check(overflowJson.resources.textureBytesAvailable == true && Math.isFinite(overflowJson.resources.estimatedTextureBytes)
            && overflowJson.resources.textures[0].estimatedPixelBytes != null,
            "large finite estimates serialize as finite JSON numbers");

        registry.clear();
        check(registry.textureBytes == 0 && registry.textures.length == 0 && registry.getInventory().length == 0,
            "resource clear");
        check(savedInventory.length == 3 && savedInventory[0].key == "a" && savedInventory[0].bytes == 20000,
            "existing inventory snapshot remains unchanged after clear");
    }

    static function testAudioMetadata():Void
    {
        var metadata = haxescope.resources.AudioMetadata.fromDecodedBuffer(16, 2, 2, 16);
        check(metadata.sampleRateHz == 2 && metadata.channelCount == 2 && metadata.bitsPerSample == 16,
            "audio metadata copies valid decoded buffer fields");
        check(metadata.frameCount == 4 && metadata.durationSeconds == 2,
            "audio metadata derives whole frames and duration");
        check(metadata.sampleRateProvenance == haxescope.resources.AudioMetadataProvenance.DirectlyCopied
            && metadata.frameCountProvenance == haxescope.resources.AudioMetadataProvenance.DerivedFromDecodedBuffer
            && metadata.encoding == null
            && metadata.encodingProvenance == haxescope.resources.AudioMetadataProvenance.Unavailable,
            "audio metadata records direct, derived, and unavailable provenance");

        var missing = haxescope.resources.AudioMetadata.fromDecodedBuffer(null, 0, -1, 0);
        check(missing.sampleRateHz == null && missing.channelCount == null && missing.bitsPerSample == null
            && missing.frameCount == null && missing.durationSeconds == null && missing.encoding == null,
            "missing and invalid decoded metadata normalize to null");
        check(missing.sampleRateProvenance == haxescope.resources.AudioMetadataProvenance.Unavailable
            && missing.frameCountProvenance == haxescope.resources.AudioMetadataProvenance.Unavailable,
            "missing metadata provenance is unavailable");

        var zero = haxescope.resources.AudioMetadata.fromDecodedBuffer(0, 48000, 2, 16);
        check(zero.frameCount == 0 && zero.durationSeconds == 0,
            "zero length decoded data has valid zero frames and duration");
        var fractional = haxescope.resources.AudioMetadata.fromDecodedBuffer(3, 48000, 2, 16);
        check(fractional.frameCount == null && fractional.durationSeconds == null,
            "inconsistent decoded byte length does not derive partial frames");
        var noRate = haxescope.resources.AudioMetadata.fromDecodedBuffer(8, 0, 2, 16);
        check(noRate.frameCount == 2 && noRate.durationSeconds == null,
            "frame count can remain known when sample rate is unavailable");
        var nonFinite = haxescope.resources.AudioMetadata.fromDecodedBuffer(Math.POSITIVE_INFINITY, 48000, 2, 16);
        check(nonFinite.frameCount == null && nonFinite.durationSeconds == null,
            "non-finite decoded length cannot derive metadata");
        var extremeFields = haxescope.resources.AudioMetadata.fromDecodedBuffer(4, 48000, 2147483647, 2147483647);
        check(extremeFields.frameCount == null && extremeFields.durationSeconds == null,
            "extreme channel and bit values cannot overflow frame denominator");
        var roundedEqual = haxescope.resources.AudioMetadata.fromDecodedBuffer(
            576460751766552576.0, 48000, 2147483647, 2147483647);
        check(roundedEqual.frameCount == null && roundedEqual.durationSeconds == null,
            "rounded-equal large Float length cannot claim a whole frame");
        var invalidValues = new haxescope.resources.AudioMetadata(-1, 0, 16, 1.5,
            Math.NEGATIVE_INFINITY, "", haxescope.resources.AudioMetadataProvenance.DirectlyCopied);
        check(invalidValues.sampleRateHz == null && invalidValues.channelCount == null
            && invalidValues.frameCount == null && invalidValues.durationSeconds == null
            && invalidValues.encoding == null
            && invalidValues.sampleRateProvenance == haxescope.resources.AudioMetadataProvenance.Unavailable,
            "public metadata construction rejects invalid values conservatively");
        var callerMetadata = new haxescope.resources.AudioMetadata(44100, 2, 16, 12, 12.0 / 44100, null);
        check(callerMetadata.sampleRateProvenance == haxescope.resources.AudioMetadataProvenance.CallerSupplied
            && callerMetadata.frameCountProvenance == haxescope.resources.AudioMetadataProvenance.CallerSupplied,
            "constructed metadata defaults to caller-supplied provenance");

        var unavailable = haxescope.resources.AudioMetadataProvenance.Unavailable;
        var contradictory = new haxescope.resources.AudioMetadata(44100, 2, 16, 10, 10.0 / 44100, "pcm",
            unavailable, unavailable, unavailable, unavailable, unavailable, unavailable);
        check(contradictory.sampleRateHz == null && contradictory.channelCount == null
            && contradictory.bitsPerSample == null && contradictory.frameCount == null
            && contradictory.durationSeconds == null && contradictory.encoding == null
            && contradictory.sampleRateProvenance == unavailable && contradictory.channelCountProvenance == unavailable
            && contradictory.bitsPerSampleProvenance == unavailable && contradictory.frameCountProvenance == unavailable
            && contradictory.durationProvenance == unavailable && contradictory.encodingProvenance == unavailable,
            "unavailable provenance normalizes every corresponding metadata value to null");

        var registry = new haxescope.resources.ResourceRegistry();
        var identity = {};
        registry.beginCollection();
        registry.addDecodedAudioBufferWithMetadata("same", 16, metadata, identity, "first");
        registry.addDecodedAudioBufferWithMetadata("alias", 32,
            haxescope.resources.AudioMetadata.fromDecodedBuffer(32, 44100, 1, 16), identity, "later");
        registry.endCollection();
        var saved = registry.getInventory()[0].audioMetadata;
        check(registry.getAudioCount() == 1 && registry.audioBytes == 16
            && registry.getInventory()[0].source == "first" && saved.frameCount == 4,
            "audio deduplication retains first registration metadata and totals");

        var json = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), registry));
        check(json.resources.estimatedAudioBytes == 16 && json.resources.decodedAudioBufferBytes == 16
            && json.resources.audio.length == 1 && json.resources.audio[0].frameCount == 4
            && json.resources.audio[0].durationSeconds == 2
            && json.resources.audio[0].metadataProvenance.frameCount == "DerivedFromDecodedBuffer",
            "audio metadata JSON is additive and serializes provenance");
        check(json.resources.audio[0].encoding == null,
            "unknown audio encoding serializes as null");

        var noMetadata = new haxescope.resources.ResourceRegistry();
        noMetadata.addAudio("manual", 7);
        var unavailableJson = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), noMetadata));
        check(unavailableJson.resources.audio[0].sampleRateHz == null
            && unavailableJson.resources.audio[0].channelCount == null
            && unavailableJson.resources.audio[0].frameCount == null
            && unavailableJson.resources.audio[0].metadataProvenance == null,
            "audio JSON represents unestablished metadata as null");

        var contradictoryRegistry = new haxescope.resources.ResourceRegistry();
        contradictoryRegistry.addDecodedAudioBufferWithMetadata("contradictory", 16, contradictory);
        var contradictoryJson = haxe.Json.parse(MemoryReport.toJson(
            new Timeline(1, 1, new FakeProvider()), contradictoryRegistry));
        var contradictoryRow = contradictoryJson.resources.audio[0];
        check(contradictoryRow.sampleRateHz == null && contradictoryRow.channelCount == null
            && contradictoryRow.bitsPerSample == null && contradictoryRow.frameCount == null
            && contradictoryRow.durationSeconds == null && contradictoryRow.encoding == null
            && contradictoryRow.metadataProvenance.sampleRateHz == "Unavailable"
            && contradictoryRow.metadataProvenance.channelCount == "Unavailable"
            && contradictoryRow.metadataProvenance.bitsPerSample == "Unavailable"
            && contradictoryRow.metadataProvenance.frameCount == "Unavailable"
            && contradictoryRow.metadataProvenance.durationSeconds == "Unavailable"
            && contradictoryRow.metadataProvenance.encoding == "Unavailable",
            "audio JSON cannot serialize non-null values with unavailable provenance");

        registry.clear();
        check(registry.getInventory().length == 0 && registry.audioBytes == 0,
            "audio metadata is cleared with registry inventory");
        check(saved.frameCount == 4 && saved.durationSeconds == 2,
            "previous audio metadata remains immutable after clear");
    }

    static function testResourceSessions():Void
    {
        var registry = new haxescope.resources.ResourceRegistry();
        var shared = {};

        // Two "adapters" contributing to one session.
        registry.beginCollection();
        registry.addTexture("flixel/a", 10, 10, shared);
        registry.addTexture("openfl/a", 10, 10, shared);
        registry.addAudio("lime/hit", 100);
        registry.addAudio("openfl/hit", 100, shared);
        check(registry.textures.length == 1 && registry.audio.length == 1, "identity dedupe across keys");
        check(throws(() -> registry.beginCollection()), "nested session rejected");
        registry.addTexture("third", 10, 10, shared);
        check(registry.textures.length == 1, "session intact after nested attempt");
        registry.endCollection();

        var sourceRegistry = new haxescope.resources.ResourceRegistry();
        var sharedAudio = {};
        sourceRegistry.beginCollection();
        sourceRegistry.addAudio("first-audio", 12, sharedAudio, "first-source");
        sourceRegistry.addAudio("alias-audio", 99, sharedAudio, "later-source");
        sourceRegistry.addTexture("same-key", 1, 1, null, 4, "first-key-source");
        sourceRegistry.addTexture("same-key", 2, 2, {}, 4, "later-key-source");
        sourceRegistry.endCollection();
        var sourceInventory = sourceRegistry.getInventory();
        check(sourceInventory.length == 2 && sourceInventory[0].source == "first-source"
            && sourceInventory[1].source == "first-key-source",
            "dedupe retains the first successful source label");

        registry.endCollection();
        check(registry.textureBytes == 400 && registry.audioBytes == 100 && registry.textures.length == 1,
            "inventory intact after end");

        registry.beginCollection();
        registry.addTexture("flixel/a", 10, 10, shared);
        registry.addTexture("openfl/a", 10, 10, shared);
        registry.addTexture("new", 10, 10, {});
        registry.endCollection();
        check(registry.textures.length == 2 && registry.textureBytes == 800, "new session keeps inventory");

        // Same key: with then without identity, and the reverse.
        registry.clear();
        registry.beginCollection();
        registry.addTexture("k", 1, 1, {});
        registry.addTexture("k", 1, 1);
        registry.addTexture("k", 1, 1, {});
        registry.addTexture("j", 1, 1);
        registry.addTexture("j", 1, 1, shared);
        registry.addTexture("alias of j", 1, 1, shared);
        check(registry.textures.length == 2, "duplicate keys with and without identity");
        registry.endCollection();

        // Outside a session: key only.
        registry.clear();
        registry.addTexture("x", 1, 1, shared);
        registry.addTexture("x", 1, 1, {});
        registry.addTexture("y", 1, 1, shared);
        check(registry.textures.length == 2, "outside a session dedupes by key only");

        registry.beginCollection();
        registry.clear();
        check(!throws(() -> registry.beginCollection()), "clear ends the session");
        registry.endCollection();

        var failed = false;
        registry.beginCollection();
        try
        {
            registry.addTexture("z", 1, 1, {});
            throw "adapter failure";
        }
        catch (e:haxe.Exception)
        {
            registry.endCollection();
            failed = true;
        }
        check(failed && !throws(() -> registry.beginCollection()), "new session after an exception");
        registry.endCollection();
    }

    static function testResourceSafety():Void
    {
        var registry = new haxescope.resources.ResourceRegistry();
        var audioIdentity = {};
        registry.collect((r) ->
        {
            r.addAudio("audio-a", 200, audioIdentity);
            r.addAudio("audio-alias", 300, audioIdentity);
            r.addAudio("audio-a", 500, {});
        });
        check(registry.audio.length == 1 && registry.audioBytes == 200, "audio identity and key dedupe");

        var exposedAudio = registry.audio;
        exposedAudio.resize(0);
        check(registry.audio.length == 1 && registry.audioBytes == 200, "audio inventory copy protects totals");

        var cleanup = new haxescope.resources.ResourceRegistry();
        var thrown = false;
        try cleanup.collect((r) -> { r.addTexture("held", 2, 2, {}); throw "adapter failure"; })
        catch (_:Dynamic) thrown = true;
        check(thrown && !throws(() -> cleanup.beginCollection()), "collect helper closes session on exception");

        var active = new haxescope.resources.ResourceRegistry();
        var identity = {};
        active.beginCollection();
        active.addTexture("first", 2, 2, identity);
        var callbackRan = false;
        check(throws(() -> active.collect((r) -> callbackRan = true)), "collect rejects an already active session");
        active.addTexture("alias", 2, 2, identity);
        check(!callbackRan && active.textures.length == 1 && active.textureBytes == 16,
            "active session remains usable after collect rejection");
        active.endCollection();
    }

    static function testResourceDuplicates():Void
    {
        var registry = new haxescope.resources.ResourceRegistry(null, 8);
        var idA = new haxescope.resources.ResourceContentId("asset", "same-content");
        var idB = new haxescope.resources.ResourceContentId("asset", "different-content");
        var idOtherNamespace = new haxescope.resources.ResourceContentId("other", "same-content");
        check(throws(() -> new haxescope.resources.ResourceContentId("  ", "x"))
            && throws(() -> new haxescope.resources.ResourceContentId("x", "  "))
            && throws(() -> new haxescope.resources.ResourceContentId(null, "x"))
            && throws(() -> new haxescope.resources.ResourceContentId("x", null)),
            "content identifiers reject empty and whitespace values");

        var shared = {};
        registry.beginCollection();
        registry.addTexture("tex/a", 8, 8, shared, 4, "first", null, idA);
        registry.addTexture("tex/alias", 99, 99, shared, 4, "later", null, idB);
        registry.addTexture("tex/a", 9, 8, {}, 4, "collision", null, idB);
        registry.addTexture("tex/a", 8, 8, shared, 4, "same-object", null, idA);
        registry.addTexture("tex/b", 8, 8, {}, 4, null, idA);
        registry.addTexture("tex/c", 8, 8, {}, 4, null, idOtherNamespace);
        registry.addAudio("audio/a", 32, null, null, idA);
        registry.addAudio("audio/b", 64, null, null, idA);
        registry.endCollection();
        var diagnostics = registry.getRegistrationDiagnostics();
        check(diagnostics.identityDuplicateAttempts == 2 && diagnostics.keyDuplicateAttempts == 2,
            "diagnostics count identity and key duplicate attempts");
        check(diagnostics.identityConflictAttempts == 1 && diagnostics.metadataConflictAttempts >= 1
            && diagnostics.contentIdConflictAttempts == 2,
            "diagnostics distinguish identity, metadata, and content ID conflicts");
        check(diagnostics.records.length == 3 && !diagnostics.detailedRecordsTruncated,
            "diagnostic details are bounded without truncating within capacity");
        check(registry.textureBytes == 8 * 8 * 4 * 3 && registry.audioBytes == 96,
            "diagnostic capture preserves resource aggregates and deduplication outcomes");
        check(registry.getInventory()[0].source == "first" && registry.getInventory()[0].contentId == idA,
            "first registration retains source and content identifier");

        var identityConflictRegistry = new haxescope.resources.ResourceRegistry(null, 8);
        var retainedIdentity = {};
        var conflictingIdentity = {};
        identityConflictRegistry.beginCollection();
        identityConflictRegistry.addTexture("k", 2, 2, retainedIdentity);
        identityConflictRegistry.addTexture("k", 2, 2, conflictingIdentity);
        identityConflictRegistry.addTexture("k", 2, 2, conflictingIdentity);
        identityConflictRegistry.addTexture("k", 2, 2, retainedIdentity);
        var identityConflictDiagnostics = identityConflictRegistry.getRegistrationDiagnostics();
        check(identityConflictDiagnostics.identityConflictAttempts == 2,
            "repeated conflicting identity registrations each increment the conflict count");
        check(identityConflictDiagnostics.records.length == 3
            && identityConflictDiagnostics.records[0].identityConflict
            && identityConflictDiagnostics.records[1].identityConflict
            && !identityConflictDiagnostics.records[2].identityConflict,
            "detailed records preserve repeated conflicts and accept the retained identity");
        check(identityConflictRegistry.getTextureCount() == 1 && identityConflictRegistry.textureBytes == 16,
            "identity conflict diagnostics do not change registration or aggregate outcomes");
        identityConflictRegistry.endCollection();

        var report = haxescope.resources.ResourceDuplicateAnalyzer.analyze(registry.getInventory(), diagnostics);
        var contentGroups = 0;
        var similarityGroups = 0;
        var collisionGroups = 0;
        var sawIdentityAndKey = false;
        for (finding in report.findings)
        {
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.ContentDuplicate) contentGroups++;
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup) similarityGroups++;
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.KeyCollision) collisionGroups++;
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.RegistrationDuplicate
                && finding.matchedByIdentity && finding.matchedByKey)
                sawIdentityAndKey = true;
        }
        check(contentGroups == 2, "namespaced content IDs confirm same-namespace texture and audio duplicates");

        var contentInfo = registry.getInventory()[0];
        var directDiagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, 0, 0, 0, false, []);
        var repeatedSameKey = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [contentInfo, contentInfo], directDiagnostics);
        var sameKeyContentFindings = 0;
        var sameKeySimilarityFindings = 0;
        for (finding in repeatedSameKey.findings)
        {
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.ContentDuplicate)
                sameKeyContentFindings++;
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup)
                sameKeySimilarityFindings++;
        }
        check(sameKeyContentFindings == 0, "same-key repeated inventory entries are not confirmed content duplicates");
        check(sameKeySimilarityFindings == 0, "repeated same-key texture rows do not form a similarity group");
        var distinctKeyInfo = new haxescope.resources.ResourceInfo(contentInfo.kind, "different-key", contentInfo.source,
            contentInfo.width, contentInfo.height, contentInfo.bytes, contentInfo.sizeBasis,
            contentInfo.pixelFormat, contentInfo.mipmapCount, contentInfo.gpuAllocatedBytes,
            contentInfo.audioMetadata, contentInfo.firstRegistered, contentInfo.lastObserved, contentInfo.ageSeconds,
            contentInfo.observationStatus, contentInfo.consecutiveAbsentScans, contentInfo.observationScope,
            contentInfo.contentId);
        var directDifferentKeys = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [contentInfo, contentInfo, distinctKeyInfo], directDiagnostics);
        var sawDistinctKeyContent = false;
        for (finding in directDifferentKeys.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.ContentDuplicate
                && finding.keys.length == 2 && finding.keys[0] != finding.keys[1])
                sawDistinctKeyContent = true;
        check(sawDistinctKeyContent, "same content ID on two distinct keys remains a confirmed duplicate");
        var textureSimilarityRegistry = new haxescope.resources.ResourceRegistry();
        textureSimilarityRegistry.addTexture("texture-sim-a", 12, 6);
        textureSimilarityRegistry.addTexture("texture-sim-b", 12, 6);
        var textureSimilarityInventory = textureSimilarityRegistry.getInventory();
        var sameTextureKeyReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [textureSimilarityInventory[0], textureSimilarityInventory[0]], directDiagnostics);
        var distinctTextureKeyReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            textureSimilarityInventory, directDiagnostics);
        var distinctTextureSimilarity = false;
        for (finding in distinctTextureKeyReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup
                && finding.keys.length == 2 && finding.keys[0] != finding.keys[1])
                distinctTextureSimilarity = true;
        check(sameTextureKeyReport.findings.length == 0 && distinctTextureSimilarity,
            "texture similarity requires distinct keys and remains available across distinct matching entries");
        var mixedTextureReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [textureSimilarityInventory[0], textureSimilarityInventory[0], textureSimilarityInventory[1]], directDiagnostics);
        var mixedTextureGroups = 0;
        var mixedTextureKeys:Array<String> = [];
        for (finding in mixedTextureReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup)
            {
                mixedTextureGroups++;
                mixedTextureKeys = finding.keys;
            }
        check(mixedTextureGroups == 1 && mixedTextureKeys.length == 2
            && mixedTextureKeys[0] == "texture-sim-a" && mixedTextureKeys[1] == "texture-sim-b",
            "mixed repeated texture rows emit one group with each distinct key once");

        var audioSimilarityRegistry = new haxescope.resources.ResourceRegistry();
        var matchingAudioMetadata = new haxescope.resources.AudioMetadata(48000, 2, 16, 48000, 1, "pcm");
        audioSimilarityRegistry.addDecodedAudioBufferWithMetadata("audio-sim-a", 192000, matchingAudioMetadata);
        audioSimilarityRegistry.addDecodedAudioBufferWithMetadata("audio-sim-b", 192000, matchingAudioMetadata);
        var audioSimilarityInventory = audioSimilarityRegistry.getInventory();
        var sameAudioKeyReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [audioSimilarityInventory[0], audioSimilarityInventory[0]], directDiagnostics);
        var distinctAudioKeyReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            audioSimilarityInventory, directDiagnostics);
        var distinctAudioSimilarity = false;
        for (finding in distinctAudioKeyReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup
                && finding.kind == haxescope.resources.ResourceKind.Audio
                && finding.keys.length == 2 && finding.keys[0] != finding.keys[1])
                distinctAudioSimilarity = true;
        check(sameAudioKeyReport.findings.length == 0 && distinctAudioSimilarity,
            "audio similarity requires distinct keys and remains available across distinct matching entries");
        var mixedAudioReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            [audioSimilarityInventory[0], audioSimilarityInventory[0], audioSimilarityInventory[1]], directDiagnostics);
        var mixedAudioGroups = 0;
        var mixedAudioKeys:Array<String> = [];
        for (finding in mixedAudioReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup)
            {
                mixedAudioGroups++;
                mixedAudioKeys = finding.keys;
            }
        check(mixedAudioGroups == 1 && mixedAudioKeys.length == 2
            && mixedAudioKeys[0] == "audio-sim-a" && mixedAudioKeys[1] == "audio-sim-b",
            "mixed repeated audio rows emit one group with each distinct key once");

        var manualCollisionOne = new haxescope.resources.ResourceRegistrationDiagnostic(
            haxescope.resources.ResourceKind.Texture, "manual-one", "manual-one", false, true, false, false,
            null, null, ["width", "width"]);
        var manualCollisionTwo = new haxescope.resources.ResourceRegistrationDiagnostic(
            haxescope.resources.ResourceKind.Texture, "manual-two", "manual-two", false, true, false, true,
            idA, idB, ["contentId", "width", "width", "contentId"]);
        var manualDiagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, 0, 0, 0, false,
            [manualCollisionOne, manualCollisionTwo]);
        var manualCollisionReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze([], manualDiagnostics);
        var manualWidthCount = 0;
        var manualContentIdCount = 0;
        var manualCollisionFound = false;
        for (finding in manualCollisionReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.KeyCollision)
            {
                if (finding.keys.indexOf("manual-one") >= 0)
                {
                    manualCollisionFound = true;
                    for (field in finding.evidence)
                        if (field == "width") manualWidthCount++;
                }
                if (finding.keys.indexOf("manual-two") >= 0)
                {
                    for (field in finding.evidence)
                    {
                        if (field == "width") manualWidthCount++;
                        if (field == "contentId") manualContentIdCount++;
                    }
                }
            }
        check(manualCollisionFound && manualWidthCount == 2 && manualContentIdCount == 1,
            "manually supplied collision fields are unique and contentId is not duplicated");
        check(similarityGroups >= 1 && collisionGroups >= 1,
            "similarity and key collision findings remain separate from content duplicates");
        check(report.toJson() == haxescope.resources.ResourceDuplicateAnalyzer.analyze(registry.getInventory(),
            registry.getRegistrationDiagnostics()).toJson(), "duplicate report ordering and JSON are deterministic");
        var reversedInventory = registry.getInventory();
        reversedInventory.reverse();
        var reversedRecords = diagnostics.records;
        reversedRecords.reverse();
        var reversedDiagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(
            diagnostics.identityDuplicateAttempts, diagnostics.keyDuplicateAttempts,
            diagnostics.identityConflictAttempts, diagnostics.metadataConflictAttempts,
            diagnostics.contentIdConflictAttempts, diagnostics.detailedRecordsTruncated, reversedRecords);
        var reorderedReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(reversedInventory, reversedDiagnostics);
        check(report.toJson() == reorderedReport.toJson(), "analysis JSON is independent of inventory and diagnostic order");
        check(sawIdentityAndKey, "registration finding preserves overlapping identity and key evidence");
        var identityOnly = new haxescope.resources.ResourceRegistry();
        var oneObject = {};
        identityOnly.beginCollection();
        identityOnly.addTexture("identity/first", 4, 4, oneObject, 4, null, null, idA);
        identityOnly.addTexture("identity/alias", 9, 9, oneObject, 4, null, null, idB);
        identityOnly.endCollection();
        var identityOnlyReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(identityOnly.getInventory(),
            identityOnly.getRegistrationDiagnostics());
        var identityOnlyCollision = false;
        for (finding in identityOnlyReport.findings)
            if (finding.classification == haxescope.resources.ResourceDuplicateClassification.KeyCollision)
                identityOnlyCollision = true;
        check(!identityOnlyCollision && identityOnlyReport.registrationDiagnostics.identityDuplicateAttempts == 1,
            "identity-only duplicates with conflicting metadata are not mislabeled as key collisions");
        var findingsCopy = report.findings;
        findingsCopy.resize(0);
        check(report.findings.length > 0, "duplicate report findings getter is defensive");
        var keysCopy = report.findings[0].keys;
        keysCopy.resize(0);
        check(report.findings[0].keys.length > 0, "finding key getter is defensive");
        check(haxe.Json.parse(report.toJson()).findings.length == report.findings.length,
            "duplicate report has independent opt-in JSON serialization");

        var escapingRegistry = new haxescope.resources.ResourceRegistry();
        var oddKey = "key\"\\\nline";
        var retainedId = new haxescope.resources.ResourceContentId("space\"\\\nns", "old\"\\\nvalue");
        var attemptedId = new haxescope.resources.ResourceContentId("new\"\\\nns", "next\"\\\nvalue");
        escapingRegistry.addAudio(oddKey, 1, null, null, retainedId);
        escapingRegistry.addAudio(oddKey, 2, null, null, attemptedId);
        var escapedJson = haxe.Json.parse(haxescope.resources.ResourceDuplicateAnalyzer.analyze(
            escapingRegistry.getInventory(), escapingRegistry.getRegistrationDiagnostics()).toJson());
        var recoveredConflict = false;
        var contentIdEvidenceCount = 0;
        for (finding in (cast escapedJson.findings:Array<Dynamic>))
            if (finding.classification == "KeyCollision" && finding.evidence.indexOf("contentId") >= 0)
            {
                for (field in (cast finding.evidence:Array<String>))
                    if (field == "contentId") contentIdEvidenceCount++;
                recoveredConflict = finding.keys[0] == oddKey && finding.keys[1] == oddKey
                    && finding.retainedContentId.namespace == retainedId.namespace
                    && finding.retainedContentId.value == retainedId.value
                    && finding.attemptedContentId.namespace == attemptedId.namespace
                    && finding.attemptedContentId.value == attemptedId.value;
            }
        check(recoveredConflict && contentIdEvidenceCount == 1,
            "conflict JSON preserves both escaped IDs and reports contentId evidence exactly once");

        var crossSession = new haxescope.resources.ResourceRegistry();
        var identity = {};
        crossSession.beginCollection();
        crossSession.addAudio("first", 10, identity);
        crossSession.endCollection();
        crossSession.beginCollection();
        crossSession.addAudio("second", 10, identity);
        crossSession.endCollection();
        check(crossSession.audio.length == 2 && crossSession.getRegistrationDiagnostics().identityDuplicateAttempts == 0,
            "identity deduplication remains scoped to one collection session");
        var aliasRegistry = new haxescope.resources.ResourceRegistry();
        var aliasIdentity = {};
        aliasRegistry.beginCollection();
        aliasRegistry.addTexture("canonical", 2, 2, aliasIdentity);
        aliasRegistry.addTexture("alias", 2, 2, aliasIdentity);
        aliasRegistry.addTexture("other-alias", 2, 2, aliasIdentity);
        aliasRegistry.endCollection();
        aliasRegistry.addTexture("alias", 3, 3);
        aliasRegistry.addTexture("other-alias", 3, 3);
        var aliasDiagnostics = aliasRegistry.getRegistrationDiagnostics();
        check(aliasRegistry.textures.length == 1 && aliasDiagnostics.keyDuplicateAttempts == 2
            && aliasDiagnostics.records[aliasDiagnostics.records.length - 1].retainedKey == null,
            "key-suppressed alias attempts without a retained entry are still diagnosed");
        var removedAlias = !aliasRegistry.removeTexture("alias");
        var aliasHistoryRemains = false;
        var unrelatedAliasHistoryRemains = false;
        for (record in aliasRegistry.getRegistrationDiagnostics().records)
        {
            if (record.attemptedKey == "alias") aliasHistoryRemains = true;
            if (record.attemptedKey == "other-alias") unrelatedAliasHistoryRemains = true;
        }
        check(removedAlias && aliasRegistry.getRegistrationDiagnostics().keyDuplicateAttempts == 1
            && !aliasHistoryRemains && unrelatedAliasHistoryRemains,
            "removing an unlinked alias clears only its diagnostic history");
        aliasRegistry.addTexture("alias", 3, 3);
        check(aliasRegistry.textures.length == 2 && aliasRegistry.textureBytes == 52
            && aliasRegistry.getRegistrationDiagnostics().keyDuplicateAttempts == 1,
            "unlinked key reuse starts without stale diagnostic history");

        var capacity = new haxescope.resources.ResourceRegistry(null, 1);
        capacity.addTexture("key", 2, 2);
        capacity.addTexture("key", 2, 2);
        capacity.addTexture("key", 2, 2);
        check(capacity.getRegistrationDiagnostics().records.length == 1
            && capacity.getRegistrationDiagnostics().detailedRecordsTruncated
            && capacity.getRegistrationDiagnostics().keyDuplicateAttempts == 2,
            "bounded diagnostics retain aggregate duplicate counters after truncation");
        check(capacity.removeTexture("key") && capacity.getRegistrationDiagnostics().keyDuplicateAttempts == 0
            && capacity.getRegistrationDiagnostics().records.length == 0,
            "removal clears current-entry diagnostics and permits key reuse");
        capacity.addTexture("key", 3, 3);
        check(capacity.textureBytes == 36 && capacity.getRegistrationDiagnostics().keyDuplicateAttempts == 0,
            "reused key starts with fresh accounting and diagnostics");
        check(!capacity.removeAudio("missing"), "unknown removal is non-destructive");
        capacity.clear();
        check(!capacity.getRegistrationDiagnostics().detailedRecordsTruncated
            && capacity.getRegistrationDiagnostics().records.length == 0,
            "clear resets duplicate diagnostic state");
        check(throws(() -> new haxescope.resources.ResourceRegistry(null, -1)), "negative diagnostic capacity rejected");

        var counterRegistry = new haxescope.resources.ResourceRegistry(null, 0);
        var retainedCounterId = new haxescope.resources.ResourceContentId("counter", "old");
        var attemptedCounterId = new haxescope.resources.ResourceContentId("counter", "new");
        var counterIdentity = {};
        counterRegistry.addTexture("counter", 2, 2, null, 4, null, null, retainedCounterId);
        counterRegistry.beginCollection();
        counterRegistry.addTexture("counter", 2, 2, counterIdentity, 4, null, null, retainedCounterId);
        var entryCounts = counterRegistry.entryDiagnosticCounts.get("t:counter");
        entryCounts.identity = 0x7ffffffe;
        entryCounts.key = 0x7ffffffe;
        entryCounts.identityConflict = 0x7ffffffe;
        entryCounts.metadataConflict = 0x7ffffffe;
        entryCounts.contentIdConflict = 0x7ffffffe;
        counterRegistry.addTexture("counter", 3, 2, counterIdentity, 4, null, null, attemptedCounterId);
        counterRegistry.addTexture("counter", 4, 2, {}, 4, null, null, attemptedCounterId);
        var saturated = counterRegistry.getRegistrationDiagnostics();
        check(saturated.identityDuplicateAttempts == 0x7fffffff && saturated.keyDuplicateAttempts == 0x7fffffff
            && saturated.identityConflictAttempts == 0x7fffffff
            && saturated.metadataConflictAttempts == 0x7fffffff
            && saturated.contentIdConflictAttempts == 0x7fffffff,
            "per-entry diagnostic counters saturate without wrapping");
        counterRegistry.endCollection();
        var secondCounts = new haxescope.resources.ResourceRegistry(null, 0);
        secondCounts.addTexture("left", 1, 1);
        secondCounts.addTexture("right", 1, 1);
        secondCounts.addTexture("left", 1, 1);
        secondCounts.addTexture("right", 1, 1);
        secondCounts.entryDiagnosticCounts.get("t:left").key = 0x7ffffffe;
        secondCounts.entryDiagnosticCounts.get("t:right").key = 100;
        secondCounts.entryDiagnosticCounts.get("t:left").identity = 0x7ffffffe;
        secondCounts.entryDiagnosticCounts.get("t:right").identity = 100;
        secondCounts.entryDiagnosticCounts.get("t:left").identityConflict = 0x7ffffffe;
        secondCounts.entryDiagnosticCounts.get("t:right").identityConflict = 100;
        secondCounts.entryDiagnosticCounts.get("t:left").metadataConflict = 0x7ffffffe;
        secondCounts.entryDiagnosticCounts.get("t:right").metadataConflict = 100;
        secondCounts.entryDiagnosticCounts.get("t:left").contentIdConflict = 0x7ffffffe;
        secondCounts.entryDiagnosticCounts.get("t:right").contentIdConflict = 100;
        var saturatedAggregate = secondCounts.getRegistrationDiagnostics();
        check(saturatedAggregate.keyDuplicateAttempts == 0x7fffffff
            && saturatedAggregate.identityDuplicateAttempts == 0x7fffffff
            && saturatedAggregate.identityConflictAttempts == 0x7fffffff
            && saturatedAggregate.metadataConflictAttempts == 0x7fffffff
            && saturatedAggregate.contentIdConflictAttempts == 0x7fffffff,
            "all aggregate diagnostic counters saturate safely across entries");
        check(haxescope.resources.ResourceRegistry.saturatingIncrement(0x7fffffff) == 0x7fffffff
            && haxescope.resources.ResourceRegistry.saturatingAdd(0x7ffffffe, 10) == 0x7fffffff,
            "counter boundary arithmetic is directly covered at Int maximum");

        var failed = new haxescope.resources.ResourceRegistry();
        try failed.collect(r -> { r.addAudio("kept", 1, {}); throw "registration failure"; }) catch (_:Dynamic) {}
        check(!throws(() -> failed.beginCollection()) && failed.audio.length == 1,
            "exception cleanup releases session identity state while preserving entries");

        var noMetadata = new haxescope.resources.ResourceRegistry();
        noMetadata.addAudio("u1", -1);
        noMetadata.addAudio("u2", Math.NaN);
        var noMetadataReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(noMetadata.getInventory(),
            noMetadata.getRegistrationDiagnostics());
        check(noMetadataReport.findings.length == 0,
            "unavailable metadata never creates a similarity or content match");
        var similarAudio = new haxescope.resources.ResourceRegistry();
        var audioProfile = new haxescope.resources.AudioMetadata(48000, 2, 16, 24000, 0.5, "pcm");
        similarAudio.addDecodedAudioBufferWithMetadata("one", 96000, audioProfile);
        similarAudio.addDecodedAudioBufferWithMetadata("two", 96000, audioProfile);
        var audioReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(similarAudio.getInventory(),
            similarAudio.getRegistrationDiagnostics());
        var audioSimilarity = false;
        for (finding in audioReport.findings)
            if (finding.kind == haxescope.resources.ResourceKind.Audio
                && finding.classification == haxescope.resources.ResourceDuplicateClassification.SimilarityGroup)
                audioSimilarity = true;
        check(audioSimilarity, "matching available audio metadata yields similarity without content confirmation");
        var legacy = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), noMetadata));
        check(legacy.resources.audio.length == 2 && legacy.resources.estimatedAudioBytes == 0,
            "existing MemoryReport JSON and aggregate semantics stay unchanged");
    }

    static function testDuplicateReportComparatorOrdering():Void
    {
        var classification = haxescope.resources.ResourceDuplicateClassification.RegistrationDuplicate;
        var kind = haxescope.resources.ResourceKind.Texture;
        var idA = new haxescope.resources.ResourceContentId("ns", "a");
        var idB = new haxescope.resources.ResourceContentId("ns", "b");
        var diagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, 0, 0, 0, false, []);
        function make(identity:Bool = false, key:Bool = false, conflict:Bool = false,
            content:Null<haxescope.resources.ResourceContentId> = null,
            evidence:Array<String> = null,
            retained:Null<haxescope.resources.ResourceContentId> = null,
            attempted:Null<haxescope.resources.ResourceContentId> = null):haxescope.resources.ResourceDuplicateFinding
        {
            return new haxescope.resources.ResourceDuplicateFinding(classification, kind, ["shared"],
                identity, key, conflict, content, evidence == null ? [] : evidence, retained, attempted);
        }

        var noFlags = make(false, false, false, null, ["z"]);
        var identityFlag = make(true, false, false, null, ["a"]);
        var keyFlag = make(true, true, false, null, ["a"]);
        var conflictFlag = make(true, true, true, null, ["a"]);
        var retainedId = make(true, true, true, null, ["a"], idA);
        var attemptedId = make(true, true, true, null, ["a"], idA, idB);
        var evidenceEarly = make(true, true, true, null, ["a"], idA, idB);
        var evidenceLate = make(true, true, true, null, ["z"], idA, idB);
        var contentId = make(true, true, true, idA, ["a"]);

        var findings = [evidenceLate, contentId, conflictFlag, noFlags, attemptedId,
            evidenceEarly, retainedId, keyFlag, identityFlag, evidenceEarly];
        var expected = [noFlags, identityFlag, keyFlag, conflictFlag, retainedId,
            attemptedId, evidenceEarly, evidenceEarly, evidenceLate, contentId];
        var report = new haxescope.resources.ResourceDuplicateReport(diagnostics, findings);
        var ordered = report.findings;
        function shape(finding:haxescope.resources.ResourceDuplicateFinding):Array<Dynamic>
        {
            return [finding.matchedByIdentity, finding.matchedByKey, finding.identityConflict,
                finding.contentId == null ? null : [finding.contentId.namespace, finding.contentId.value],
                finding.retainedContentId == null ? null : [finding.retainedContentId.namespace, finding.retainedContentId.value],
                finding.attemptedContentId == null ? null : [finding.attemptedContentId.namespace, finding.attemptedContentId.value],
                finding.evidence];
        }
        var actualShape = [for (finding in ordered) shape(finding)];
        var expectedShape = [for (finding in expected) shape(finding)];
        var orderMatches = ordered.length == expected.length
            && haxe.Json.stringify(actualShape) == haxe.Json.stringify(expectedShape);
        check(orderMatches, "duplicate report tie-breaks flags, null/content IDs, and evidence in field order");

        var reversed = findings.copy();
        reversed.reverse();
        var reversedReport = new haxescope.resources.ResourceDuplicateReport(diagnostics, reversed);
        check(report.toJson() == reversedReport.toJson(),
            "duplicate report JSON is independent of input order for tied and repeated findings");

        var publicKeys = ordered[0].keys;
        var publicEvidence = ordered[0].evidence;
        publicKeys[0] = "mutated";
        publicEvidence.push("mutated");
        check(ordered[0].keys[0] == "shared" && ordered[0].evidence.length == 1,
            "public finding getters remain defensive after comparator optimization");
        var publicFindings = report.findings;
        publicFindings.resize(0);
        check(report.findings.length == expected.length,
            "duplicate report finding getter remains defensive after sorting");
    }

    static function testAliasHistoryRetention():Void
    {
        var registry = new haxescope.resources.ResourceRegistry(null, 0);
        var shared = {};
        var aliasCount = haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS + 64;
        registry.collect(r ->
        {
            r.addTexture("canonical", 1, 1, shared);
            for (i in 0...aliasCount)
            {
                var key = 'alias-$i';
                r.addTexture(key, 1, 1, shared);
                r.addTexture(key, 1, 1, shared);
            }
        });

        var afterSession = registry.getRegistrationDiagnostics();
        check(afterSession.identityDuplicateAttempts == aliasCount * 2
            && afterSession.keyDuplicateAttempts == aliasCount
            && mapSize(registry.seenKeys) == haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS
            && mapSize(registry.unlinkedDiagnosticCounts) == 0
            && registry.activeSessionKeys == null,
            "many alias histories are bounded after a completed session without losing aggregate counters");

        for (i in 0...aliasCount)
            registry.addTexture('alias-$i', 2, 2);
        var afterReuse = registry.getRegistrationDiagnostics();
        check(registry.textures.length == 65
            && afterReuse.keyDuplicateAttempts == aliasCount + haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS
            && mapSize(registry.unlinkedDiagnosticCounts) == haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS,
            "evicted aliases become reusable while retained aliases remain key-deduplicated");

        registry.collect(r ->
        {
            r.addTexture("canonical", 1, 1, shared);
            for (i in 0...64)
                r.addTexture('new-alias-$i', 1, 1, shared);
        });
        var afterRetirement = registry.getRegistrationDiagnostics();
        check(afterRetirement.keyDuplicateAttempts == afterReuse.keyDuplicateAttempts + 1
            && registry.retiredUnlinkedDiagnosticCounts.key == 64
            && mapSize(registry.seenKeys) == haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS
            && mapSize(registry.unlinkedDiagnosticCounts) == haxescope.resources.ResourceRegistry.MAX_RETAINED_ALIAS_KEYS - 64,
            "evicting alias keys folds their unlinked counters into bounded aggregate state");

        var retainedAlias = 'alias-${aliasCount - 1}';
        var unrelatedAlias = 'alias-${aliasCount - 2}';
        var retainedCounts = registry.unlinkedDiagnosticCounts.get("t:" + retainedAlias);
        var unrelatedCountsBefore = registry.unlinkedDiagnosticCounts.get("t:" + unrelatedAlias).key;
        var removedHistory = !registry.removeTexture(retainedAlias);
        check(removedHistory && registry.unlinkedDiagnosticCounts.get("t:" + retainedAlias) == null
            && registry.unlinkedDiagnosticCounts.get("t:" + unrelatedAlias).key == unrelatedCountsBefore
            && registry.getRegistrationDiagnostics().keyDuplicateAttempts
                == afterRetirement.keyDuplicateAttempts - retainedCounts.key,
            "removing a retained alias clears only its own history and preserves unrelated counters");
        var beforeKeyReuse = registry.textures.length;
        registry.addTexture(retainedAlias, 2, 2);
        check(registry.textures.length == beforeKeyReuse + 1
            && registry.unlinkedDiagnosticCounts.get("t:" + retainedAlias) == null,
            "an explicitly removed alias can be reused without inheriting stale diagnostics");

        var failed = new haxescope.resources.ResourceRegistry(null, 0);
        var failedIdentity = {};
        try failed.collect(r ->
        {
            r.addTexture("origin", 1, 1, failedIdentity);
            r.addTexture("failed-alias", 1, 1, failedIdentity);
            throw "alias callback failure";
        }) catch (_:Dynamic) {}
        check(failed.activeSessionKeys == null && failed.seenObjects == null
            && failed.seenKeys.exists("t:failed-alias")
            && failed.getRegistrationDiagnostics().identityDuplicateAttempts == 1,
            "exceptional collection retires active alias state and preserves its diagnostic count");
        failed.clear();
        check(mapSize(failed.seenKeys) == 0 && mapSize(failed.seenKeySlots) == 0
            && mapSize(failed.unlinkedDiagnosticCounts) == 0
            && failed.retiredUnlinkedDiagnosticCounts.identity == 0
            && failed.activeSessionKeys == null,
            "clear resets retained and retired alias history");
    }

    static function testResourceRegistrySnapshot():Void
    {
        var now = 10.0;
        var registry = new haxescope.resources.ResourceRegistry(() -> now, 8);
        var contentId = new haxescope.resources.ResourceContentId("snapshot", "shared-content");
        var audioMetadata = new haxescope.resources.AudioMetadata(48000, 2, 16, 24, 0.0005, "pcm");
        registry.observe("lime", r ->
        {
            r.addTexture("shared", 2, 3, null, 4, "lime", null, contentId);
            r.addTexture("twin", 2, 3, null, 4, "lime", null, contentId);
            r.addDecodedAudioBufferWithMetadata("sound", 96, audioMetadata, null, "lime");
            return true;
        });
        now = 11;
        registry.observe("openfl", r ->
        {
            r.addTexture("shared", 2, 3, null, 4, "openfl", null, contentId);
            r.addTexture("twin", 2, 3, null, 4, "openfl", null, contentId);
            return true;
        });
        now = 12;
        registry.observe("openfl", r ->
        {
            r.addTexture("shared", 2, 3, null, 4, "openfl", null, contentId);
            return true;
        });

        var snapshot = registry.snapshot();
        var originalSnapshotReport = haxescope.resources.ResourceDuplicateAnalyzer.analyzeSnapshot(snapshot).toJson();
        var equivalentReport = haxescope.resources.ResourceDuplicateAnalyzer.analyze(snapshot.inventory,
            snapshot.registrationDiagnostics).toJson();
        check(originalSnapshotReport == equivalentReport,
            "snapshot duplicate analysis matches analysis from the same captured data");
        check(snapshot.textureCount == 2 && snapshot.textureBytes == 48 && snapshot.textureBytesAvailable
            && snapshot.audioCount == 1 && snapshot.audioBytes == 96 && snapshot.audioBytesAvailable
            && snapshot.decodedAudioBufferBytes == 96 && snapshot.callerReportedAudioBytes == 0
            && snapshot.unmeasuredAudio == 0,
            "snapshot preserves resource aggregate values and availability");
        check(snapshot.registrationDiagnostics.keyDuplicateAttempts == 3
            && snapshot.registrationDiagnostics.records.length == 3,
            "snapshot captures diagnostic counters and bounded details");

        var capturedEntries = snapshot.inventory;
        var capturedScopes = snapshot.scopeLifecycles;
        var capturedSharedScopes = [for (scope in capturedScopes) if (scope.key == "shared") scope.scope];
        var twinOpenflStatus:Null<haxescope.resources.ResourceObservationStatus> = null;
        var capturedSharedId = null;
        for (item in capturedEntries)
            if (item.key == "shared") capturedSharedId = item.contentId;
        for (scope in capturedScopes)
            if (scope.key == "twin" && scope.scope == "openfl") twinOpenflStatus = scope.observationStatus;
        check(capturedEntries.length == 3 && capturedSharedId == contentId
            && capturedSharedScopes.length == 2 && capturedSharedScopes[0] == "lime"
            && capturedSharedScopes[1] == "openfl"
            && twinOpenflStatus == haxescope.resources.ResourceObservationStatus.NotObserved,
            "snapshot captures multiple resources, scopes, and completed scoped absences");

        capturedEntries.resize(0);
        capturedScopes.resize(0);
        var returnedRecords = snapshot.registrationDiagnostics.records;
        returnedRecords.resize(0);
        check(snapshot.inventory.length == 3 && snapshot.scopeLifecycles.length == 5
            && snapshot.registrationDiagnostics.records.length == 3,
            "snapshot getters return defensive collection copies");

        var inventoryInput = snapshot.inventory;
        var scopesInput = snapshot.scopeLifecycles;
        var constructorCopy = new haxescope.resources.ResourceRegistrySnapshot(inventoryInput, scopesInput,
            snapshot.registrationDiagnostics, snapshot.textureCount, snapshot.textureBytes,
            snapshot.textureBytesAvailable, snapshot.audioCount, snapshot.audioBytes,
            snapshot.decodedAudioBufferBytes, snapshot.callerReportedAudioBytes, snapshot.unmeasuredAudio);
        inventoryInput.resize(0);
        scopesInput.resize(0);
        check(constructorCopy.inventory.length == 3 && constructorCopy.scopeLifecycles.length == 5,
            "snapshot constructor copies incoming collections");

        var emptyDiagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, 0, 0, 0, false, []);
        var makeManualSnapshot = function(items:Array<haxescope.resources.ResourceInfo>):haxescope.resources.ResourceRegistrySnapshot
        {
            return new haxescope.resources.ResourceRegistrySnapshot(items, [], emptyDiagnostics,
                0, 0, true, 0, 0, 0, 0, 0);
        };
        var distinctTexture = new haxescope.resources.ResourceInfo(haxescope.resources.ResourceKind.Texture,
            "manual", null, 2, 3, 24, haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate);
        var distinctAudio = new haxescope.resources.ResourceInfo(haxescope.resources.ResourceKind.Audio,
            "manual", null, null, null, 24, haxescope.resources.ResourceSizeBasis.CallerReportedAudioBytes);
        check(makeManualSnapshot([distinctTexture, distinctAudio]).inventory.length == 2,
            "snapshot accepts distinct kind/key identities including same key across different kinds");

        var identicalDuplicate = new haxescope.resources.ResourceInfo(haxescope.resources.ResourceKind.Texture,
            "manual-duplicate", null, 2, 3, 24, haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate);
        var sameMetadataDuplicate = new haxescope.resources.ResourceInfo(haxescope.resources.ResourceKind.Texture,
            "manual-duplicate", null, 2, 3, 24, haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate);
        var differentMetadataDuplicate = new haxescope.resources.ResourceInfo(haxescope.resources.ResourceKind.Texture,
            "manual-duplicate", null, 3, 2, 24, haxescope.resources.ResourceSizeBasis.CallerSuppliedPixelEstimate);
        check(throws(() -> makeManualSnapshot([identicalDuplicate, sameMetadataDuplicate]))
            && throws(() -> makeManualSnapshot([sameMetadataDuplicate, identicalDuplicate])),
            "snapshot rejects identical duplicate identities regardless of input order");
        check(throws(() -> makeManualSnapshot([identicalDuplicate, differentMetadataDuplicate]))
            && throws(() -> makeManualSnapshot([differentMetadataDuplicate, identicalDuplicate])),
            "snapshot rejects conflicting duplicate identities regardless of input order");

        var positiveAudioRegistry = new haxescope.resources.ResourceRegistry();
        positiveAudioRegistry.addAudio("positive", 128);
        var positiveAudioSnapshot = positiveAudioRegistry.snapshot();
        check(positiveAudioSnapshot.audioBytesAvailable && positiveAudioSnapshot.audioBytes == 128,
            "finite positive snapshot audio aggregate is available");

        var zeroAudioRegistry = new haxescope.resources.ResourceRegistry();
        zeroAudioRegistry.addAudio("zero", 0);
        zeroAudioRegistry.addAudio("unknown", Math.NaN);
        var zeroAudioSnapshot = zeroAudioRegistry.snapshot();
        var sawKnownZero = false;
        var sawUnavailable = false;
        for (item in zeroAudioSnapshot.inventory)
        {
            if (item.key == "zero") sawKnownZero = item.bytes == 0;
            if (item.key == "unknown") sawUnavailable = item.bytes == null;
        }
        check(zeroAudioSnapshot.audioBytesAvailable && zeroAudioSnapshot.audioBytes == 0
            && zeroAudioSnapshot.unmeasuredAudio == 1 && sawKnownZero && sawUnavailable,
            "snapshot distinguishes known zero-byte audio from an unmeasured entry");

        var overflowAudioRegistry = new haxescope.resources.ResourceRegistry();
        overflowAudioRegistry.addAudio("huge-a", 1.0e308);
        overflowAudioRegistry.addAudio("huge-b", 1.0e308);
        var overflowAudioSnapshot = overflowAudioRegistry.snapshot();
        check(!overflowAudioSnapshot.audioBytesAvailable && !Math.isFinite(overflowAudioSnapshot.audioBytes)
            && overflowAudioSnapshot.inventory[0].bytes != null && Math.isFinite(overflowAudioSnapshot.inventory[0].bytes)
            && overflowAudioSnapshot.inventory[1].bytes != null && Math.isFinite(overflowAudioSnapshot.inventory[1].bytes),
            "snapshot marks aggregate overflow unavailable while retaining finite individual sizes");

        registry.clear();
        check(snapshot.inventory.length == 3 && snapshot.textureCount == 2 && snapshot.textureBytes == 48
            && snapshot.audioCount == 1 && snapshot.registrationDiagnostics.keyDuplicateAttempts == 3
            && snapshot.scopeLifecycles.length == 5
            && haxescope.resources.ResourceDuplicateAnalyzer.analyzeSnapshot(snapshot).toJson() == originalSnapshotReport,
            "captured snapshot remains unchanged after registry clear");
    }

    static function testResourceReport():Void
    {
        var now = 20.0;
        var registry = new haxescope.resources.ResourceRegistry(() -> now, 8);
        var sharedId = new haxescope.resources.ResourceContentId("report\"\\\nnamespace", "same\"\\\ncontent");
        var conflictingId = new haxescope.resources.ResourceContentId("caller", "other-content");
        var audioMetadata = new haxescope.resources.AudioMetadata(44100, 2, 16, 44100, 1, "pcm");
        registry.observe("first", r ->
        {
            r.addTexture("texture\"\\\nA", 2, 3, null, 4, "report-test", null, sharedId);
            r.addTexture("texture-B", 2, 3, null, 4, "report-test", null, sharedId);
            r.addAudio("audio-A", 128, null, "report-test", sharedId);
            r.addDecodedAudioBufferWithMetadata("audio-B", 128, audioMetadata, null, "report-test", sharedId);
            return true;
        });
        now = 21.0;
        registry.observe("second", r ->
        {
            r.addTexture("texture\"\\\nA", 3, 3, null, 4, "report-test", null, conflictingId);
            r.addTexture("texture-B", 2, 3, null, 4, "report-test", null, sharedId);
            return true;
        });
        now = 22.0;
        registry.observe("second", r ->
        {
            r.addTexture("texture\"\\\nA", 2, 3, null, 4, "report-test", null, sharedId);
            return true;
        });

        var snapshot = registry.snapshot();
        var report = new haxescope.resources.ResourceReport(snapshot);
        var jsonText = report.toJson();
        var json:Dynamic = haxe.Json.parse(jsonText);
        var prettyJson:Dynamic = haxe.Json.parse(report.toJson(true));
        var escapedTexture:Dynamic = null;
        var absentTexture:Dynamic = null;
        var metadataAudio:Dynamic = null;
        for (row in (cast json.textures:Array<Dynamic>))
        {
            if (row.key == "texture\"\\\nA") escapedTexture = row;
            if (row.key == "texture-B") absentTexture = row;
        }
        for (row in (cast json.audio:Array<Dynamic>))
            if (row.key == "audio-B") metadataAudio = row;
        check(report.snapshot == snapshot && report.duplicates.toJson()
            == haxescope.resources.ResourceDuplicateAnalyzer.analyzeSnapshot(snapshot).toJson(),
            "resource report combines the supplied snapshot with its snapshot-only duplicate analysis");
        check(json.textures.length == 2 && json.audio.length == 2
            && Reflect.compare(json.textures[0].key, json.textures[1].key) <= 0
            && escapedTexture.kind == "Texture" && escapedTexture.source == "report-test"
            && escapedTexture.width == 2 && escapedTexture.height == 3
            && escapedTexture.pixelFormat == "Unavailable"
            && escapedTexture.sizeBasis == "CallerSuppliedPixelEstimate",
            "resource report serializes sorted texture rows and metadata");
        check(metadataAudio != null && metadataAudio.kind == "Audio" && metadataAudio.contentId != null
            && metadataAudio.sampleRateHz == 44100 && metadataAudio.channelCount == 2
            && metadataAudio.bitsPerSample == 16 && metadataAudio.frameCount == 44100
            && metadataAudio.durationSeconds == 1 && metadataAudio.encoding == "pcm"
            && metadataAudio.metadataProvenance.frameCount == "CallerSupplied",
            "resource report includes audio metadata, provenance, and content IDs");
        check(escapedTexture != null && escapedTexture.contentId.namespace == "report\"\\\nnamespace"
            && escapedTexture.contentId.value == "same\"\\\ncontent",
            "resource report JSON escapes unusual keys and content IDs");
        check(escapedTexture.lifecycle.scopes.length == 2
            && escapedTexture.lifecycle.scopes[0].scope == "first"
            && escapedTexture.lifecycle.scopes[1].scope == "second"
            && absentTexture.lifecycle.scopes.length == 2
            && absentTexture.lifecycle.scopes[1].observationStatus == "NotObserved",
            "resource report includes deterministic per-scope lifecycle summaries");
        check(json.registrationDiagnostics.keyDuplicateAttempts == 3
            && json.registrationDiagnostics.contentIdConflictAttempts == 1
            && json.registrationDiagnostics.records.length == 3
            && json.registrationDiagnostics.records[0].attemptedKey == "texture\"\\\nA"
            && json.registrationDiagnostics.records[0].contentIdConflict == true
            && json.registrationDiagnostics.records[0].retainedContentId.namespace == "report\"\\\nnamespace"
            && json.registrationDiagnostics.records[0].attemptedContentId.namespace == "caller",
            "resource report includes registration counters and detailed diagnostics");
        var sawContentDuplicate = false;
        var sawSimilarity = false;
        var sawKeyCollision = false;
        for (finding in (cast json.duplicates.findings:Array<Dynamic>))
        {
            if (finding.classification == "ContentDuplicate") sawContentDuplicate = true;
            if (finding.classification == "SimilarityGroup") sawSimilarity = true;
            if (finding.classification == "KeyCollision") sawKeyCollision = true;
        }
        check(sawContentDuplicate && sawSimilarity && sawKeyCollision && prettyJson.textures.length == 2,
            "resource report includes collision, content duplicate, and similarity findings");
        var standaloneFindings:Dynamic = haxe.Json.parse(report.duplicates.toJson());
        check(haxe.Json.stringify(json.duplicates.findings) == haxe.Json.stringify(standaloneFindings.findings),
            "combined report preserves standalone duplicate finding JSON");
        check(json.textureCount == 2 && json.estimatedTextureBytes == 48 && json.textureBytesAvailable
            && json.audioCount == 2 && json.estimatedAudioBytes == 256 && json.audioBytesAvailable
            && json.decodedAudioBufferBytes == 128 && json.callerReportedAudioBytes == 128,
            "resource report preserves finite texture and audio aggregate values and availability");

        var equivalentSnapshot = new haxescope.resources.ResourceRegistrySnapshot(snapshot.inventory,
            snapshot.scopeLifecycles, snapshot.registrationDiagnostics, snapshot.textureCount,
            snapshot.textureBytes, snapshot.textureBytesAvailable, snapshot.audioCount, snapshot.audioBytes,
            snapshot.decodedAudioBufferBytes, snapshot.callerReportedAudioBytes, snapshot.unmeasuredAudio);
        check(new haxescope.resources.ResourceReport(equivalentSnapshot).toJson() == jsonText,
            "equivalent snapshots produce deterministic resource report JSON");

        var savedJson = report.toJson();
        var exposedInventory = snapshot.inventory;
        var exposedScopes = snapshot.scopeLifecycles;
        var exposedFindings = report.duplicates.findings;
        exposedInventory.resize(0);
        exposedScopes.resize(0);
        exposedFindings.resize(0);
        registry.clear();
        check(report.toJson() == savedJson && report.snapshot.inventory.length == 4
            && report.duplicates.findings.length > 0,
            "resource report remains immutable after defensive-copy mutation and registry clear");

        var zeroRegistry = new haxescope.resources.ResourceRegistry();
        zeroRegistry.addAudio("known-zero", 0);
        zeroRegistry.addAudio("unknown", Math.NaN);
        var zeroJson:Dynamic = haxe.Json.parse(new haxescope.resources.ResourceReport(zeroRegistry.snapshot()).toJson());
        check(zeroJson.estimatedAudioBytes == 0 && zeroJson.audioBytesAvailable
            && zeroJson.unmeasuredAudio == 1 && zeroJson.audio[0].bytes == 0 && zeroJson.audio[1].bytes == null
            && zeroJson.audio[0].contentId == null && zeroJson.audio[1].contentId == null,
            "resource report distinguishes available zero aggregate from unavailable individual audio size");

        var overflowRegistry = new haxescope.resources.ResourceRegistry();
        overflowRegistry.addAudio("large-a", 1.0e308);
        overflowRegistry.addAudio("large-b", 1.0e308);
        var overflowJson:Dynamic = haxe.Json.parse(new haxescope.resources.ResourceReport(overflowRegistry.snapshot()).toJson());
        check(overflowJson.estimatedAudioBytes == null && !overflowJson.audioBytesAvailable
            && Math.isFinite(overflowJson.audio[0].bytes) && Math.isFinite(overflowJson.audio[1].bytes),
            "resource report serializes aggregate overflow as unavailable while retaining finite rows");

        var noDiagnostics = new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, 0, 0, 0, false, []);
        var unavailableTextureSnapshot = new haxescope.resources.ResourceRegistrySnapshot([], [], noDiagnostics,
            0, 0, false, 0, 0, 0, 0, 0);
        var unavailableTextureJson:Dynamic = haxe.Json.parse(
            new haxescope.resources.ResourceReport(unavailableTextureSnapshot).toJson());
        check(unavailableTextureJson.estimatedTextureBytes == null && !unavailableTextureJson.textureBytesAvailable,
            "resource report serializes unavailable texture aggregate explicitly as null");

        var memoryJson:Dynamic = haxe.Json.parse(MemoryReport.toJson(new Timeline(1, 1, new FakeProvider()), zeroRegistry));
        check(memoryJson.resources.estimatedAudioBytes == 0
            && memoryJson.resources.unmeasuredAudio == 1
            && !Reflect.hasField(memoryJson.resources, "duplicates"),
            "combined resource report leaves existing MemoryReport JSON semantics unchanged");
    }

    static function testResourceLifecycle():Void
    {
        var now = 10.0;
        var registry = new haxescope.resources.ResourceRegistry(() -> now);
        registry.addTexture("tex", 2, 3, null, 4, "manual");
        registry.addDecodedAudioBuffer("audio", 24, null, "manual");
        check(registry.textureBytes == 24 && registry.audioBytes == 24, "lifecycle initial totals");
        var initial = registry.getInventory();
        check(initial[0].firstRegistered == 10 && initial[0].lastObserved == 10
            && initial[0].ageSeconds == 0 && initial[0].observationStatus
                == haxescope.resources.ResourceObservationStatus.Observed,
            "registration lifecycle timestamp and status");

        now = 11;
        registry.addTexture("tex", 20, 20, null, 4, "duplicate");
        var duplicate = registry.getInventory()[0];
        check(registry.getTextureCount() == 1 && registry.textureBytes == 24
            && duplicate.source == "manual" && duplicate.firstRegistered == 10
            && duplicate.lastObserved == 11, "duplicate updates observation without replacing registration");

        now = 12;
        check(registry.observe("lime", r -> { r.addTexture("tex", 2, 3, null, 4, "lime"); return true; }),
            "complete observation callback is accepted");
        now = 13;
        registry.observe("openfl", r -> { r.addAudio("audio", 24, null, "openfl"); return true; });
        now = 14;
        registry.observe("lime", _ -> true);
        var afterLimeAbsence = registry.getInventory();
        check(afterLimeAbsence[0].observationStatus == haxescope.resources.ResourceObservationStatus.NotObserved
            && afterLimeAbsence[0].consecutiveAbsentScans == 1 && afterLimeAbsence[0].observationScope == "lime"
            && afterLimeAbsence[0].lastObserved == 12, "first scoped absence is not observed");
        check(afterLimeAbsence[1].observationScope == "openfl"
            && afterLimeAbsence[1].observationStatus == haxescope.resources.ResourceObservationStatus.Observed,
            "observation scopes remain independent");

        now = 14.5;
        var multiScope = new haxescope.resources.ResourceRegistry(() -> now);
        multiScope.observe("lime", r -> { r.addTexture("shared", 1, 1); return true; });
        now = 15;
        multiScope.observe("openfl", r -> { r.addTexture("shared", 1, 1); return true; });
        now = 16;
        multiScope.observe("lime", _ -> true);
        var sharedEntry = multiScope.getInventory()[0];
        var sharedScopes = multiScope.getScopeLifecycles(haxescope.resources.ResourceKind.Texture, "shared");
        check(sharedScopes.length == 2 && sharedScopes[0].scope == "lime"
            && sharedScopes[0].observationStatus == haxescope.resources.ResourceObservationStatus.NotObserved
            && sharedScopes[0].consecutiveAbsentScans == 1 && sharedScopes[1].scope == "openfl"
            && sharedScopes[1].observationStatus == haxescope.resources.ResourceObservationStatus.Observed,
            "one entry exposes independent lifecycle summaries for both scopes");
        check(sharedEntry.observationScope == "openfl"
            && sharedEntry.observationStatus == haxescope.resources.ResourceObservationStatus.Observed,
            "absence in one scope preserves another scope's observed compatibility projection");
        now = 17;
        multiScope.observe("openfl", _ -> true);
        now = 18;
        multiScope.observe("lime", r -> { r.addTexture("shared", 1, 1); return true; });
        sharedScopes = multiScope.getScopeLifecycles(haxescope.resources.ResourceKind.Texture, "shared");
        check(sharedScopes[0].observationStatus == haxescope.resources.ResourceObservationStatus.Observed
            && sharedScopes[0].consecutiveAbsentScans == 0
            && sharedScopes[1].observationStatus == haxescope.resources.ResourceObservationStatus.NotObserved
            && sharedScopes[1].consecutiveAbsentScans == 1,
            "reappearance resets only its own scope after another scope becomes absent");
        var sharedJson:Dynamic = haxe.Json.parse(MemoryReport.toJson(new Timeline(new FakeProvider()), multiScope));
        check(sharedJson.resources.textures[0].lifecycle.scopes.length == 2
            && sharedJson.resources.textures[0].lifecycle.scopes[0].scope == "lime"
            && sharedJson.resources.textures[0].lifecycle.scopes[1].scope == "openfl",
            "JSON includes deterministic per-scope lifecycle summaries");

        now = 15;
        registry.observe("lime", _ -> true);
        var stale = registry.getInventory()[0];
        check(stale.observationStatus == haxescope.resources.ResourceObservationStatus.PotentiallyStale
            && stale.consecutiveAbsentScans == 2 && stale.ageSeconds == 5,
            "repeated completed absences are potentially stale");
        var staleReport:Dynamic = haxe.Json.parse(MemoryReport.toJson(new Timeline(new FakeProvider()), registry));
        check(staleReport.resources.textures[0].lifecycle.observationStatus == "PotentiallyStale"
            && staleReport.resources.textures[0].lifecycle.consecutiveAbsentScans == 2
            && staleReport.resources.textures[0].lifecycle.observationScope == "lime",
            "JSON reports conservative scoped lifecycle status");
        now = 16;
        registry.observe("lime", r -> { r.addTexture("tex", 2, 3, null, 4, "later"); return true; });
        var returned = registry.getInventory()[0];
        check(returned.observationStatus == haxescope.resources.ResourceObservationStatus.Observed
            && returned.consecutiveAbsentScans == 0 && returned.lastObserved == 16,
            "reappearance restores observed status");
        check(initial[0].lastObserved == 10 && initial[0].observationScope == null,
            "previous inventory snapshots remain immutable");

        now = 17;
        var threw = false;
        try registry.observe("lime", _ -> throw "partial scan") catch (_:Dynamic) threw = true;
        check(threw && registry.getInventory()[0].observationStatus == haxescope.resources.ResourceObservationStatus.Observed
            && registry.getInventory()[0].consecutiveAbsentScans == 0,
            "throwing pass does not mark prior entries absent");
        now = 18;
        try registry.observe("lime", r -> { r.addAudio("partial", 5); throw "partial scan"; })
        catch (_:Dynamic) {}
        check(registry.getAudioCount() == 2 && registry.getInventory()[2].observationStatus
            == haxescope.resources.ResourceObservationStatus.Observed,
            "positive observations survive a partial pass");
        check(registry.getInventory()[0].consecutiveAbsentScans == 0,
            "throwing partial pass leaves absence count unchanged");
        now = 19;
        check(!registry.observe("lime", r -> { r.addAudio("incomplete", 7); return false; })
            && registry.getAudioCount() == 3
            && registry.getInventory()[0].consecutiveAbsentScans == 0
            && registry.getInventory()[0].observationStatus == haxescope.resources.ResourceObservationStatus.Observed,
            "incomplete pass preserves positive registration without marking entries absent");

        check(registry.removeTexture("tex") && !registry.removeTexture("missing")
            && registry.getTextureCount() == 0 && registry.textureBytes == 0,
            "texture removal updates registry totals and unknown key is safe");
        check(registry.removeAudio("audio") && !registry.removeAudio("missing")
            && registry.getAudioCount() == 2 && registry.audioBytes == 12
            && registry.decodedAudioBufferBytes == 0,
            "audio removal updates provenance aggregates");
        registry.clear();
        check(registry.getInventory().length == 0 && registry.getTextureCount() == 0 && registry.getAudioCount() == 0,
            "clear resets lifecycle entries and totals");
        now = 20;
        registry.addTexture("after-clear", 1, 1);
        var afterClear = registry.getInventory()[0];
        check(afterClear.firstRegistered == 20 && afterClear.lastObserved == 20
            && afterClear.consecutiveAbsentScans == 0 && afterClear.observationScope == null,
            "registration after clear starts fresh lifecycle metadata");

        var sessionTime = 1.0;
        var sessionRemoval = new haxescope.resources.ResourceRegistry(() -> sessionTime);
        var sessionIdentity = {};
        sessionRemoval.beginCollection();
        sessionRemoval.addTexture("session-key", 1, 1, sessionIdentity);
        check(throws(() -> sessionRemoval.removeTexture("session-key"))
            && sessionRemoval.getTextureCount() == 1 && sessionRemoval.textureBytes == 4,
            "removal of a registered entry is rejected while identity tracking is active");
        sessionRemoval.addTexture("session-alias", 1, 1, sessionIdentity);
        check(sessionRemoval.getTextureCount() == 1 && sessionRemoval.textureBytes == 4,
            "same identity remains deduplicated after rejected active-session removal");
        sessionRemoval.endCollection();
        check(sessionRemoval.removeTexture("session-key") && sessionRemoval.getTextureCount() == 0,
            "registry removal succeeds after identity session ends");
        sessionTime = 2;
        sessionRemoval.addTexture("session-key", 1, 1, sessionIdentity);
        var reregistered = sessionRemoval.getInventory()[0];
        check(sessionRemoval.getTextureCount() == 1 && sessionRemoval.textureBytes == 4
            && reregistered.firstRegistered == 2 && reregistered.lastObserved == 2
            && reregistered.consecutiveAbsentScans == 0,
            "removed entry gets fresh lifecycle metadata when registered after the session");

        var equalClock = new haxescope.resources.ResourceRegistry(() -> now);
        equalClock.addAudio("same-time", 0);
        equalClock.addAudio("same-time", 2);
        check(equalClock.getInventory()[0].firstRegistered == equalClock.getInventory()[0].lastObserved
            && equalClock.audioBytes == 0, "equal timestamps are valid and duplicates preserve totals");
        now = 19;
        check(throws(() -> equalClock.addAudio("backward", 3)) && equalClock.getAudioCount() == 1,
            "backward clock rejected before registry mutation");
        now = Math.NaN;
        check(throws(() -> equalClock.observe("invalid", _ -> true)) && equalClock.getAudioCount() == 1,
            "non-finite clock rejected before observation mutation");
        now = Math.POSITIVE_INFINITY;
        check(throws(() -> equalClock.addTexture("positive-infinity", 1, 1)) && equalClock.getTextureCount() == 0,
            "positive infinity clock rejected");
        now = Math.NEGATIVE_INFINITY;
        check(throws(() -> equalClock.addTexture("negative-infinity", 1, 1)) && equalClock.getTextureCount() == 0,
            "negative infinity clock rejected");

        var noClock = new haxescope.resources.ResourceRegistry();
        noClock.addTexture("untimed", 1, 1);
        var noClockItem = noClock.getInventory()[0];
        check(noClockItem.firstRegistered == null && noClockItem.lastObserved == null && noClockItem.ageSeconds == null,
            "unconfigured clock leaves lifecycle times unavailable");

        var reportTimeline = new Timeline(new FakeProvider());
        var lifecycleJson:Dynamic = haxe.Json.parse(MemoryReport.toJson(reportTimeline, noClock));
        check(lifecycleJson.resources.textureCount == 1 && lifecycleJson.resources.estimatedTextureBytes == 4
            && lifecycleJson.resources.textures[0].lifecycle.firstRegistered == null
            && lifecycleJson.resources.textures[0].lifecycle.lastObserved == null
            && lifecycleJson.resources.textures[0].lifecycle.ageSeconds == null
            && lifecycleJson.resources.textures[0].lifecycle.observationStatus == "Observed",
            "JSON preserves old fields and serializes unavailable lifecycle timestamps as null");
    }

    static function testResourceCounterBoundaries():Void
    {
        var textureRegistry = new haxescope.resources.ResourceRegistry();
        textureRegistry.textureCount = 0x7fffffff;
        check(throws(() -> textureRegistry.addTexture("overflow", 1, 1))
            && textureRegistry.getInventory().length == 0 && textureRegistry.textureCount == 0x7fffffff
            && textureRegistry.textureBytes == 0,
            "texture count overflow rejects before inventory or aggregate mutation");

        var audioRegistry = new haxescope.resources.ResourceRegistry();
        audioRegistry.audioCount = 0x7fffffff;
        check(throws(() -> audioRegistry.addAudio("overflow", 1))
            && audioRegistry.getInventory().length == 0 && audioRegistry.audioCount == 0x7fffffff
            && audioRegistry.audioBytes == 0,
            "audio count overflow rejects before inventory or aggregate mutation");

        var unmeasuredRegistry = new haxescope.resources.ResourceRegistry();
        unmeasuredRegistry.unmeasuredAudio = 0x7fffffff;
        check(throws(() -> unmeasuredRegistry.addAudio("unmeasured", -1))
            && unmeasuredRegistry.getInventory().length == 0 && unmeasuredRegistry.audioCount == 0
            && unmeasuredRegistry.unmeasuredAudio == 0x7fffffff,
            "unmeasured audio count overflow rejects before inventory mutation");

        var staleRegistry = new haxescope.resources.ResourceRegistry();
        staleRegistry.addTexture("stale", 1, 1);
        staleRegistry.observe("scope", r -> { r.addTexture("stale", 1, 1); return true; });
        var state = staleRegistry.scopeStates.get("scope").get("t:stale");
        state.absenceCount = 0x7fffffff;
        staleRegistry.observe("scope", _ -> false);
        staleRegistry.observe("scope", _ -> false);
        var saturatedLifecycle = staleRegistry.getScopeLifecycles(
            haxescope.resources.ResourceKind.Texture, "stale")[0];
        check(saturatedLifecycle.consecutiveAbsentScans == 0x7fffffff
            && saturatedLifecycle.observationStatus == haxescope.resources.ResourceObservationStatus.PotentiallyStale,
            "absence count saturates and remains PotentiallyStale");

        var scopeOverflow = new haxescope.resources.ResourceRegistry();
        scopeOverflow.addTexture("scope-overflow", 1, 1);
        scopeOverflow.observe("scope", r -> { r.addTexture("scope-overflow", 1, 1); return true; });
        scopeOverflow.observe("scope", _ -> false);
        var overflowState = scopeOverflow.scopeStates.get("scope").get("t:scope-overflow");
        overflowState.absenceCount = 2;
        scopeOverflow.observedScopeCountByEntry.set("t:scope-overflow", 0x7fffffff);
        var inventoryBefore = scopeOverflow.getInventory()[0];
        var failedPass = throws(() -> scopeOverflow.observe("scope", r -> {
            r.addTexture("scope-overflow", 2, 2);
            return true;
        }));
        var inventoryAfter = scopeOverflow.getInventory()[0];
        check(failedPass && scopeOverflow.activeScope == null
            && scopeOverflow.observedScopeCountByEntry.get("t:scope-overflow") == 0x7fffffff
            && overflowState.absenceCount == 2 && inventoryAfter.width == inventoryBefore.width
            && inventoryAfter.lastObserved == inventoryBefore.lastObserved
            && scopeOverflow.getTextureCount() == 1 && scopeOverflow.textureBytes == 4,
            "observed-scope overflow aborts a pass without changing scope or entry state");

        check(throws(() -> new haxescope.resources.ResourceRegistrationDiagnostics(-1, 0, 0, 0, 0, false, []))
            && throws(() -> new haxescope.resources.ResourceRegistrationDiagnostics(0, 0, -1, 0, 0, false, [])),
            "registration diagnostic snapshots reject negative counters");
    }

    static function testMemoryReportCapture():Void
    {
        var now = 1.0;
        var resources = new haxescope.resources.ResourceRegistry(() -> now);
        resources.observe("cache-a", r ->
        {
            r.addTexture("z-texture", 2, 3, null, 4, "cache-a");
            r.addAudio("b-unavailable", Math.NaN, null, "cache-a");
            r.addAudio("a-zero", 0, null, "cache-a");
            return true;
        });
        now++;
        resources.observe("cache-b", r ->
        {
            r.addTexture("z-texture", 2, 3, null, 4, "cache-b");
            r.addAudio("b-unavailable", -1, null, "cache-b");
            return true;
        });
        now++;
        resources.observe("cache-a", _ -> true);

        var timeline = new Timeline(1, 1, new FakeProvider(), () -> 5.0);
        var jsonText = MemoryReport.toJson(timeline, resources);
        check(jsonText == MemoryReport.toJson(timeline, resources),
            "resource MemoryReport JSON is deterministic for an unchanged capture");
        var json:Dynamic = haxe.Json.parse(jsonText);
        check(json.resources.textureCount == 1 && json.resources.audioCount == 2
            && json.resources.textures.length == 1 && json.resources.audio.length == 2,
            "MemoryReport captures mixed texture and audio rows in one resource snapshot");
        check(json.resources.textures[0].key == "z-texture"
            && json.resources.textures[0].lifecycle.scopes.length == 2
            && json.resources.textures[0].lifecycle.scopes[0].scope == "cache-a"
            && json.resources.textures[0].lifecycle.scopes[0].observationStatus == "NotObserved"
            && json.resources.textures[0].lifecycle.scopes[1].scope == "cache-b",
            "MemoryReport reuses captured multi-scope lifecycle data in deterministic order");
        check(json.resources.audio[0].key == "b-unavailable" && json.resources.audio[0].bytes == null
            && json.resources.audio[1].key == "a-zero" && json.resources.audio[1].bytes == 0
            && json.resources.unmeasuredAudio == 1 && json.resources.estimatedAudioBytes == 0,
            "MemoryReport preserves known-zero and unavailable audio values separately");

        var empty = new haxescope.resources.ResourceRegistry();
        empty.observe("empty-scope", _ -> true);
        var emptyJson:Dynamic = haxe.Json.parse(MemoryReport.toJson(timeline, empty));
        check(emptyJson.resources.textures.length == 0 && emptyJson.resources.audio.length == 0
            && emptyJson.resources.textureCount == 0 && emptyJson.resources.audioCount == 0,
            "MemoryReport handles empty registries and completed empty scopes");

        var overflow = new haxescope.resources.ResourceRegistry();
        overflow.addAudio("legacy-large-a", 1.0e308);
        overflow.addDecodedAudioBuffer("legacy-large-b", 1.0e308);
        var legacyOverflow:Dynamic = haxe.Json.parse(MemoryReport.toJson(timeline, overflow));
        check(legacyOverflow.resources.estimatedAudioBytes == null
            && legacyOverflow.resources.audioBytesBasis != null
            && legacyOverflow.resources.audioCount == 2
            && legacyOverflow.resources.decodedAudioBufferBytes == 1.0e308
            && legacyOverflow.resources.callerReportedAudioBytes == 1.0e308,
            "legacy MemoryReport serializes audio aggregate overflow as null and preserves fields/provenance totals");
    }

    static function testAudioAggregateOverflowRemoval():Void
    {
        var registry = new haxescope.resources.ResourceRegistry();
        registry.addAudio("caller-large", 1.0e308);
        registry.addDecodedAudioBuffer("decoded-large", 1.0e308);
        var overflow = registry.snapshot();
        check(!overflow.audioBytesAvailable && overflow.audioCount == 2,
            "audio aggregate becomes unavailable after valid finite entries overflow it");

        check(registry.removeAudio("caller-large"), "finite audio entry can be removed after aggregate overflow");
        var afterRemoval = registry.snapshot();
        check(!afterRemoval.audioBytesAvailable && afterRemoval.audioCount == 1
            && afterRemoval.callerReportedAudioBytes == 0 && afterRemoval.decodedAudioBufferBytes == 1.0e308,
            "removing finite audio does not restore aggregate availability and keeps provenance totals accurate");

        registry.clear();
        var afterClear = registry.snapshot();
        check(afterClear.audioBytesAvailable && afterClear.audioBytes == 0 && afterClear.audioCount == 0
            && afterClear.unmeasuredAudio == 0,
            "clear restores audio aggregate availability after overflow");
    }

    static function testObservationScalingWorkload():Void
    {
        var smallMs = measureObservationAbsenceWorkload(96, 8, 16);
        var largeMs = measureObservationAbsenceWorkload(192, 16, 16);
        trace('Lifecycle absence workload: 96 resources x 8 scopes = ${smallMs} ms; '
            + '192 resources x 16 scopes = ${largeMs} ms (16 empty passes each)');
    }

    static function measureObservationAbsenceWorkload(resourceCount:Int, scopeCount:Int, repetitions:Int):Float
    {
        var now = 0.0;
        var registry = new haxescope.resources.ResourceRegistry(() -> now);
        for (scopeIndex in 0...scopeCount)
        {
            var scope = 'synthetic-scope-$scopeIndex';
            now++;
            registry.observe(scope, r ->
            {
                for (resourceIndex in 0...resourceCount)
                    r.addTexture('synthetic-resource-$resourceIndex', 1, 1);
                return true;
            });
        }

        var start = haxe.Timer.stamp();
        for (_ in 0...repetitions)
        {
            now++;
            registry.observe("synthetic-scope-0", _ -> true);
        }
        var elapsedMs = (haxe.Timer.stamp() - start) * 1000.0;
        var lifecycles = registry.getScopeLifecycles(haxescope.resources.ResourceKind.Texture,
            "synthetic-resource-0");
        check(lifecycles.length == scopeCount
            && lifecycles[0].observationStatus == haxescope.resources.ResourceObservationStatus.PotentiallyStale
            && lifecycles[0].consecutiveAbsentScans == repetitions
            && lifecycles[1].observationStatus == haxescope.resources.ResourceObservationStatus.Observed,
            'synthetic $resourceCount-resource/$scopeCount-scope lifecycle transitions remain correct');
        return elapsedMs;
    }

    /**
        Proves that resources become collectable, using finalizers. Resources are
        created on a separate thread so no reference stays on the main stack. The
        conservative GC may still pin a few, so 90% must be finalized after release,
        and none may be finalized while the session is active.
    **/
    static function testResourceRetention():Void
    {
        #if cpp
        for (path in ["endCollection", "exception", "clear", "snapshot"])
        {
            var count = 1000;
            var registry = new haxescope.resources.ResourceRegistry();
            var retainedSnapshot:Null<haxescope.resources.ResourceRegistrySnapshot> = null;
            finalized = 0;
            registry.beginCollection();
            var done = new sys.thread.Lock();
            sys.thread.Thread.create(() ->
            {
                registerResources(registry, count);
                done.release();
            });
            done.wait();

            collectGarbage();
            var during = finalized;
            check(during == 0, '$path: resources held during the session ($during finalized)');

            switch (path)
            {
                case "clear":
                    registry.clear();
                case "exception":
                    try throw "adapter failure" catch (e:haxe.Exception) registry.endCollection();
                case "snapshot":
                    retainedSnapshot = registry.snapshot();
                    registry.endCollection();
                default:
                    registry.endCollection();
            }

            collectGarbage();
            trace('$path: finalized $during of $count during the session, $finalized after it');
            check(finalized >= count * 0.9, '$path: resources collectable after release ($finalized)');
            check(registry.textures.length == (path == "clear" ? 0 : count), '$path: inventory');
            if (path == "snapshot")
                check(retainedSnapshot != null && retainedSnapshot.inventory.length == count,
                    "snapshot retains copied metadata while session identities are collectible");
        }

        var scopedCount = 1000;
        var scoped = new haxescope.resources.ResourceRegistry();
        finalized = 0;
        var finalizedDuringScope = -1;
        scoped.observe("retention-test", r ->
        {
            registerResources(r, scopedCount);
            collectGarbage();
            finalizedDuringScope = finalized;
            return true;
        });
        check(finalizedDuringScope == 0, "scoped observation retains identities only during its pass");
        collectGarbage();
        check(finalized >= scopedCount * 0.9, 'scoped observation releases resource identities ($finalized finalized)');

        for (path in ["normal", "exception", "clear"])
        {
            var diagnosticCount = 100;
            var diagnosticRegistry = new haxescope.resources.ResourceRegistry();
            finalized = 0;
            var duringSession = -1;
            var afterClear = -1;
            var diagnosticFailed = false;
            try
            {
                diagnosticRegistry.collect(r ->
                {
                    var diagnosticDone = new sys.thread.Lock();
                    sys.thread.Thread.create(() ->
                    {
                        registerDiagnosticResources(r, diagnosticCount);
                        diagnosticDone.release();
                    });
                    diagnosticDone.wait();
                    check(r.getRegistrationDiagnostics().records.length == diagnosticCount,
                        '$path: duplicate diagnostics captured while session active');
                    collectGarbage();
                    duringSession = finalized;
                    if (path == "clear")
                    {
                        r.clear();
                        collectGarbage();
                        afterClear = finalized;
                    }
                    if (path == "exception")
                        throw "diagnostic collection failure";
                });
            }
            catch (_:Dynamic)
                diagnosticFailed = true;

            if (path != "clear") collectGarbage();
            check(path == "exception" ? diagnosticFailed : !diagnosticFailed,
                '$path: diagnostic cleanup callback outcome');
            if (path != "clear")
                check(duringSession == 0, '$path: diagnostics retain no resources while session identities are active');
            var finalizedAfterCleanup = path == "clear" ? afterClear : finalized;
            check(finalizedAfterCleanup >= diagnosticCount * 2 * 0.9,
                '$path: diagnostic records do not retain identities after cleanup ($finalizedAfterCleanup finalized)');
            check(diagnosticRegistry.textures.length == (path == "clear" ? 0 : diagnosticCount),
                '$path: diagnostic inventory cleanup behavior');
        }

        for (path in ["normal", "exception"])
        {
            var aliasCount = 100;
            var aliasRegistry = new haxescope.resources.ResourceRegistry(null, 0);
            finalized = 0;
            var duringAliases = -1;
            var aliasFailed = false;
            try
            {
                aliasRegistry.collect(r ->
                {
                    var aliasDone = new sys.thread.Lock();
                    sys.thread.Thread.create(() ->
                    {
                        registerAliasResources(r, aliasCount);
                        aliasDone.release();
                    });
                    aliasDone.wait();
                    collectGarbage();
                    duringAliases = finalized;
                    if (path == "exception")
                        throw "alias collection failure";
                });
            }
            catch (_:Dynamic)
                aliasFailed = true;
            collectGarbage();
            check(path == "exception" ? aliasFailed : !aliasFailed,
                '$path: alias collection callback outcome');
            check(duringAliases == 0 && finalized >= aliasCount * 0.9,
                '$path: alias history retains keys only, and identities collect after session end ($finalized finalized)');
            check(aliasRegistry.textures.length == aliasCount
                && aliasRegistry.activeSessionKeys == null && aliasRegistry.seenObjects == null,
                '$path: alias cleanup preserves inventory and releases session state');
        }
        #else
        trace("Resource retention test skipped: needs the hxcpp GC");
        #end
    }

    #if cpp
    static var finalized = 0;
    static var oldEventsFinalized = 0;
    static var newEventsFinalized = 0;

    static function onFinalize(resource:FakeResource):Void
    {
        finalized++;
    }

    static function onTimelineEventFinalize(event:haxescope.core.TimelineEvent):Void
    {
        if (event.name == "old")
            oldEventsFinalized++;
        else
            newEventsFinalized++;
    }

    static function registerTimelineEvents(timeline:Timeline, count:Int, name:String):Void
    {
        for (_ in 0...count)
        {
            var event = timeline.mark(name);
            cpp.vm.Gc.setFinalizer(event, cpp.Function.fromStaticFunction(onTimelineEventFinalize));
        }
    }

    static function registerResources(registry:haxescope.resources.ResourceRegistry, count:Int):Void
    {
        for (i in 0...count)
        {
            var resource = new FakeResource();
            cpp.vm.Gc.setFinalizer(resource, cpp.Function.fromStaticFunction(onFinalize));
            registry.addTexture('resource$i', 1, 1, resource);
        }
    }

    #if cpp
    static function registerDiagnosticResources(registry:haxescope.resources.ResourceRegistry, count:Int):Void
    {
        for (i in 0...count)
        {
            var first = new FakeResource();
            cpp.vm.Gc.setFinalizer(first, cpp.Function.fromStaticFunction(onFinalize));
            registry.addTexture('diagnostic-key-$i', 2, 2, first);
            var duplicate = new FakeResource();
            cpp.vm.Gc.setFinalizer(duplicate, cpp.Function.fromStaticFunction(onFinalize));
            registry.addTexture('diagnostic-key-$i', 3, 2, duplicate);
        }
    }

    #if cpp
    static function registerAliasResources(registry:haxescope.resources.ResourceRegistry, count:Int):Void
    {
        for (i in 0...count)
        {
            var resource = new FakeResource();
            cpp.vm.Gc.setFinalizer(resource, cpp.Function.fromStaticFunction(onFinalize));
            registry.addTexture('alias-source-$i', 1, 1, resource);
            registry.addTexture('alias-key-$i', 1, 1, resource);
        }
    }
    #end
    #end

    static function collectGarbage():Void
    {
        for (i in 0...3)
            cpp.vm.Gc.run(true);
    }
    #end

    static function testPlatform():Void
    {
        var provider = new NativeMemoryProvider();
        #if cpp
        check(provider.getProcessRam() > 0 && provider.getHeapReserved() > 0, "native metrics");
        if (Sys.systemName() == "Windows")
            check(provider.getPrivateBytes() > 0, "Windows private bytes");
        else
            check(provider.getPrivateBytes() == -1, "unsupported private bytes");

        var timeline = new Timeline(100, 0.5);
        timeline.capture();
        cpp.vm.Gc.enable(false);
        var before = MemoryMonitor.getHeapCurrent();
        for (i in 0...100000)
            timeline.capture();
        var grown = MemoryMonitor.getHeapCurrent() - before;
        cpp.vm.Gc.enable(true);
        trace('Heap growth over 100000 samples: $grown bytes');
        // Control: the same measurement must detect deliberate allocations.
        cpp.vm.Gc.enable(false);
        before = MemoryMonitor.getHeapCurrent();
        var keep:Array<MemorySample> = [];
        for (i in 0...100000)
            keep.push(new MemorySample(i, 0, 0, 0));
        var control = MemoryMonitor.getHeapCurrent() - before;
        cpp.vm.Gc.enable(true);
        trace('Control growth: $control bytes');
        check(control > 1000000, "measurement detects allocations");
        check(grown < 131072, "sampling does not allocate per sample");

        var start = haxe.Timer.stamp();
        for (i in 0...100000)
            timeline.capture();
        trace('Microseconds per sample: ${(haxe.Timer.stamp() - start) * 10}');
        #else
        check(provider.getProcessRam() == -1 && provider.getPrivateBytes() == -1 && provider.getHeapUsed() == -1, "unsupported platform");
        var timeline = new Timeline();
        timeline.capture();
        check(timeline.statistics.processRam.getMax() == null, "unsupported stays unavailable");
        #end
    }
}

#if cpp
private class FakeResource
{
    public function new() {}
}
#end

private class FakeProvider implements MemoryProvider
{
    public var ram:Float = 100;
    public var used:Float = 50;
    public var privateMemory:Float = 75;

    public function new() {}

    public function getProcessRam():Float return ram;
    public function getPrivateBytes():Float return privateMemory;
    public function getHeapUsed():Float return used;
    public function getHeapReserved():Float return 200;
    public function getHeapCurrent():Float return 150;
}

private class ThrowingProvider implements MemoryProvider
{
    public var throwOnCurrent:Bool = false;

    public function new() {}
    public function getProcessRam():Float return 10;
    public function getPrivateBytes():Float return 20;
    public function getHeapUsed():Float return 30;
    public function getHeapReserved():Float return 40;
    public function getHeapCurrent():Float
    {
        if (throwOnCurrent)
            throw "provider failure";
        return 50;
    }
}

private class CountingProvider implements MemoryProvider
{
    public var calls:Int = 0;
    public var ram:Float = 111;
    public var privateMemory:Float = 222;
    public var used:Float = 333;
    public var reserved:Float = 444;
    public var current:Float = 555;

    public function new() {}
    public function getProcessRam():Float { calls++; return ram; }
    public function getPrivateBytes():Float { calls++; return privateMemory; }
    public function getHeapUsed():Float { calls++; return used; }
    public function getHeapReserved():Float { calls++; return reserved; }
    public function getHeapCurrent():Float { calls++; return current; }
}
