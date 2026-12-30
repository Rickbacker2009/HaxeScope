package haxescope.reports;

import haxe.Json;
import haxescope.core.Timeline;
import haxescope.core.TimelineEvent;

/** Exports retained Timeline event markers as an independent JSON report. **/
class TimelineEventReport
{
    public static function toJson(timeline:Timeline, pretty:Bool = false):String
    {
        if (timeline == null)
            throw "TimelineEventReport: timeline cannot be null";

        var eventCount = timeline.getEventCount();
        var events:Array<Dynamic> = [];

        for (i in 0...eventCount)
        {
            var event:Null<TimelineEvent> = timeline.getEvent(i);
            if (event == null)
                continue;

            events.push({
                name: event.name,
                timeSeconds: event.time,
                sampleVersion: event.sampleVersion,
                sequence: event.sequence
            });
        }

        var data:Dynamic = {
            sessionId: timeline.getSessionId(),
            retainedEventCount: eventCount,
            overwrittenEventCount: timeline.getOverwrittenEventCount(),
            events: events
        };

        return Json.stringify(data, null, pretty ? "  " : null);
    }
}