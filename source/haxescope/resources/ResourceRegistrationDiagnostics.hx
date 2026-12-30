package haxescope.resources;

/** Immutable snapshot of duplicate-attempt counters and bounded detailed records. **/
class ResourceRegistrationDiagnostics
{
    public final identityDuplicateAttempts:Int;
    public final keyDuplicateAttempts:Int;
    public final identityConflictAttempts:Int;
    public final metadataConflictAttempts:Int;
    public final contentIdConflictAttempts:Int;
    /** True when at least one detail record was omitted since the last registry clear. **/
    public final detailedRecordsTruncated:Bool;
    private final detailRecords:Array<ResourceRegistrationDiagnostic>;

    public var records(get, never):Array<ResourceRegistrationDiagnostic>;
    private function get_records():Array<ResourceRegistrationDiagnostic> return detailRecords.copy();

    public function new(
        identityDuplicateAttempts:Int,
        keyDuplicateAttempts:Int,
        identityConflictAttempts:Int,
        metadataConflictAttempts:Int,
        contentIdConflictAttempts:Int,
        detailedRecordsTruncated:Bool,
        records:Array<ResourceRegistrationDiagnostic>
    )
    {
        if (identityDuplicateAttempts < 0 || keyDuplicateAttempts < 0 || identityConflictAttempts < 0
            || metadataConflictAttempts < 0 || contentIdConflictAttempts < 0)
            throw "ResourceRegistrationDiagnostics: counters must be non-negative";
        this.identityDuplicateAttempts = identityDuplicateAttempts;
        this.keyDuplicateAttempts = keyDuplicateAttempts;
        this.identityConflictAttempts = identityConflictAttempts;
        this.metadataConflictAttempts = metadataConflictAttempts;
        this.contentIdConflictAttempts = contentIdConflictAttempts;
        this.detailedRecordsTruncated = detailedRecordsTruncated;
        this.detailRecords = records.copy();
    }
}
