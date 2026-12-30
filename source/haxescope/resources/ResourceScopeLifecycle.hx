package haxescope.resources;

/** Immutable lifecycle summary for one inventory entry in one explicit observation scope. **/
class ResourceScopeLifecycle
{
    public final kind:ResourceKind;
    public final key:String;
    public final scope:String;
    public final firstRegistered:Null<Float>;
    public final lastObserved:Null<Float>;
    /** Age at the latest lifecycle update in this scope; it is not a live counter. **/
    public final ageSeconds:Null<Float>;
    public final observationStatus:ResourceObservationStatus;
    public final consecutiveAbsentScans:Int;

    public function new(
        kind:ResourceKind,
        key:String,
        scope:String,
        firstRegistered:Null<Float>,
        lastObserved:Null<Float>,
        ageSeconds:Null<Float>,
        observationStatus:ResourceObservationStatus,
        consecutiveAbsentScans:Int
    )
    {
        this.kind = kind;
        this.key = key;
        this.scope = scope;
        this.firstRegistered = firstRegistered;
        this.lastObserved = lastObserved;
        this.ageSeconds = ageSeconds;
        this.observationStatus = observationStatus;
        this.consecutiveAbsentScans = consecutiveAbsentScans;
    }
}
