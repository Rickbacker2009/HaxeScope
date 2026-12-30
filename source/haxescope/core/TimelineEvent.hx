package haxescope.core;

/** Immutable marker recorded in a Timeline's event ring. **/
class TimelineEvent
{
    public final sessionId:Int;
    public final name:String;
    /** Seconds from the start of the associated Timeline session. **/
    public final time:Float;
    public final sampleVersion:Int;
    /** Monotonic insertion order within one Timeline session. **/
    public final sequence:Int;

    public function new(sessionId:Int, name:String, time:Float, sampleVersion:Int, sequence:Int)
    {
        this.sessionId = sessionId;
        this.name = name;
        this.time = time;
        this.sampleVersion = sampleVersion;
        this.sequence = sequence;
    }
}
