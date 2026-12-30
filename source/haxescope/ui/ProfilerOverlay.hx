package haxescope.ui;

#if openfl
import haxescope.core.Timeline;
import openfl.display.Sprite;
import openfl.events.Event;
import openfl.text.TextField;
import openfl.text.TextFormat;

/**
    Optional overlay: FPS, process RAM, heap, peaks and a history graph.
    Add it with `addChild`. It drives the shared timeline while on stage, even
    while hidden, and redraws only when the timeline sample version changes.
**/
class ProfilerOverlay extends Sprite
{
    private static inline var WIDTH = 240;
    private static inline var TEXT_HEIGHT = 80;
    private static inline var GRAPH_HEIGHT = 60;

    public final timeline:Timeline;

    private final label:TextField = new TextField();
    private final graph:Sprite = new Sprite();
    private var frames:Int = 0;
    private var lastRefresh:Float = 0;
    private var renderedVersion:Int = -1;
    private var wasOverlayVisible:Bool = false;
    private var wasEffectivelyVisible:Bool = false;

    public function new(?timeline:Timeline)
    {
        super();
        this.timeline = timeline != null ? timeline : new Timeline(120, 0.5);
        mouseEnabled = false;
        mouseChildren = false;

        graphics.beginFill(0x000000, 0.65);
        graphics.drawRect(0, 0, WIDTH, TEXT_HEIGHT + GRAPH_HEIGHT);
        graphics.endFill();

        label.defaultTextFormat = new TextFormat("_typewriter", 12, 0xFFFFFF);
        label.width = WIDTH;
        label.height = TEXT_HEIGHT;
        label.selectable = false;
        addChild(label);

        graph.y = TEXT_HEIGHT;
        addChild(graph);

        addEventListener(Event.ADDED_TO_STAGE, onAdded);
        addEventListener(Event.REMOVED_FROM_STAGE, onRemoved);
    }

    private function onAdded(_:Event):Void
    {
        frames = 0;
        lastRefresh = haxe.Timer.stamp();
        renderedVersion = -1;
        wasOverlayVisible = false;
        wasEffectivelyVisible = false;
        addEventListener(Event.ENTER_FRAME, onFrame);
    }

    private function onRemoved(_:Event):Void
    {
        removeEventListener(Event.ENTER_FRAME, onFrame);
    }

    private function onFrame(_:Event):Void
    {
        timeline.update();
        var now = haxe.Timer.stamp();
        if (!visible)
        {
            frames = 0;
            lastRefresh = now;
            wasOverlayVisible = false;
            wasEffectivelyVisible = false;
            return;
        }

        var overlayJustShown = !wasOverlayVisible;
        wasOverlayVisible = true;
        // Visibility can change between samples. Check the existing parent chain
        // before accounting for this frame; the walk allocates no temporary state.
        var effectivelyVisible = hasVisibleAncestors();
        if (!effectivelyVisible)
        {
            if (wasEffectivelyVisible || overlayJustShown)
            {
                frames = 0;
                lastRefresh = now;
            }
            wasEffectivelyVisible = false;
            return;
        }

        var resumed = overlayJustShown || !wasEffectivelyVisible;
        if (resumed)
        {
            frames = 0;
            lastRefresh = now;
        }
        wasEffectivelyVisible = true;
        frames++;

        var version = timeline.getSampleVersion();
        if (version == renderedVersion)
            return;

        var elapsed = now - lastRefresh;
        var fps = !resumed && elapsed > 0 ? Math.round(frames / elapsed) : 0;
        frames = 0;
        if (!resumed)
            lastRefresh = now;
        renderedVersion = version;

        var stats = timeline.statistics;
        label.text = "FPS: " + fps
            + "\nRAM:  " + mib(stats.processRam.getLast()) + "  peak " + mib(stats.processRam.getMax())
            + "\nHeap: " + mib(stats.heapCurrent.getLast()) + "  peak " + mib(stats.heapCurrent.getMax())
            + "\nGraph: green RAM, blue heap";

        drawGraph();
    }

    // Check the parent chain only when a new sample would otherwise redraw.
    private function hasVisibleAncestors():Bool
    {
        var ancestor = parent;
        while (ancestor != null)
        {
            if (!ancestor.visible)
                return false;
            ancestor = ancestor.parent;
        }
        return true;
    }

    private function drawGraph():Void
    {
        graph.graphics.clear();
        var peak = larger(timeline.statistics.processRam.getMax(), timeline.statistics.heapCurrent.getMax());
        if (peak <= 0)
            return;

        drawLine(0x55FF77, peak, true);
        drawLine(0x55AAFF, peak, false);
    }

    private function drawLine(color:Int, peak:Float, processRam:Bool):Void
    {
        var step = timeline.getCapacity() > 1 ? WIDTH / (timeline.getCapacity() - 1) : 0;
        var drawing = false;
        graph.graphics.lineStyle(1, color);

        for (i in 0...timeline.getCount())
        {
            var current:Float = processRam ? timeline.getProcessRam(i) : timeline.getHeapCurrent(i);
            if (current < 0)
            {
                drawing = false;
                continue;
            }

            var y = GRAPH_HEIGHT - (current / peak) * (GRAPH_HEIGHT - 2);
            if (drawing)
                graph.graphics.lineTo(i * step, y);
            else
                graph.graphics.moveTo(i * step, y);
            drawing = true;
        }
    }

    private static function larger(a:Null<Float>, b:Null<Float>):Float
    {
        return Math.max(a == null ? 0 : a, b == null ? 0 : b);
    }

    private static function mib(bytes:Null<Float>):String
    {
        return bytes == null ? "n/a" : Std.string(Math.round(bytes / 104857.6) / 10) + " MiB";
    }
}
#end
