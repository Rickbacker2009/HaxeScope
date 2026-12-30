package haxescope.resources;

/** Immutable duplicate or similarity finding. **/
class ResourceDuplicateFinding
{
    public final classification:ResourceDuplicateClassification;
    public final kind:ResourceKind;
    public final matchedByIdentity:Bool;
    public final matchedByKey:Bool;
    public final identityConflict:Bool;
    public final contentId:Null<ResourceContentId>;
    /** Both IDs are populated when a registration reports conflicting content identifiers. **/
    public final retainedContentId:Null<ResourceContentId>;
    public final attemptedContentId:Null<ResourceContentId>;
    @:allow(haxescope.resources.ResourceDuplicateReport)
    private final findingKeys:Array<String>;
    @:allow(haxescope.resources.ResourceDuplicateReport)
    private final evidenceFields:Array<String>;

    public var keys(get, never):Array<String>;
    public var evidence(get, never):Array<String>;
    private function get_keys():Array<String> return findingKeys.copy();
    private function get_evidence():Array<String> return evidenceFields.copy();

    public function new(
        classification:ResourceDuplicateClassification,
        kind:ResourceKind,
        keys:Array<String>,
        matchedByIdentity:Bool = false,
        matchedByKey:Bool = false,
        identityConflict:Bool = false,
        ?contentId:ResourceContentId,
        ?evidence:Array<String>,
        ?retainedContentId:ResourceContentId,
        ?attemptedContentId:ResourceContentId
    )
    {
        this.classification = classification;
        this.kind = kind;
        this.findingKeys = keys.copy();
        this.findingKeys.sort(Reflect.compare);
        this.matchedByIdentity = matchedByIdentity;
        this.matchedByKey = matchedByKey;
        this.identityConflict = identityConflict;
        this.contentId = contentId;
        this.retainedContentId = retainedContentId;
        this.attemptedContentId = attemptedContentId;
        this.evidenceFields = evidence == null ? [] : evidence.copy();
        this.evidenceFields.sort(Reflect.compare);
    }
}
