package haxescope.resources;

/** Immutable evidence for one registration attempt suppressed by registry deduplication. **/
class ResourceRegistrationDiagnostic
{
    public final kind:ResourceKind;
    /** Key supplied by the attempted registration. **/
    public final attemptedKey:String;
    /** Canonical retained entry key, or null if the attempt could not be linked to a retained entry. **/
    public final retainedKey:Null<String>;
    public final matchedByIdentity:Bool;
    public final matchedByKey:Bool;
    /** Distinct non-null identities were observed for this key during the active session. **/
    public final identityConflict:Bool;
    public final contentIdConflict:Bool;
    public final retainedContentId:Null<ResourceContentId>;
    public final attemptedContentId:Null<ResourceContentId>;
    private final conflictFields:Array<String>;

    public var metadataConflictFields(get, never):Array<String>;
    private function get_metadataConflictFields():Array<String> return conflictFields.copy();

    public function new(
        kind:ResourceKind,
        attemptedKey:String,
        retainedKey:Null<String>,
        matchedByIdentity:Bool,
        matchedByKey:Bool,
        identityConflict:Bool,
        contentIdConflict:Bool,
        retainedContentId:Null<ResourceContentId>,
        attemptedContentId:Null<ResourceContentId>,
        metadataConflictFields:Array<String>
    )
    {
        this.kind = kind;
        this.attemptedKey = attemptedKey;
        this.retainedKey = retainedKey;
        this.matchedByIdentity = matchedByIdentity;
        this.matchedByKey = matchedByKey;
        this.identityConflict = identityConflict;
        this.contentIdConflict = contentIdConflict;
        this.retainedContentId = retainedContentId;
        this.attemptedContentId = attemptedContentId;
        this.conflictFields = metadataConflictFields.copy();
    }
}
