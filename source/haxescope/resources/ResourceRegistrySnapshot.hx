package haxescope.resources;

/** Immutable, framework-independent capture of resource registry metadata and totals. **/
class ResourceRegistrySnapshot
{
    private final inventoryEntries:Array<ResourceInfo>;
    private final lifecycleEntries:Array<ResourceScopeLifecycle>;

    public var inventory(get, never):Array<ResourceInfo>;
    public var scopeLifecycles(get, never):Array<ResourceScopeLifecycle>;

    public final registrationDiagnostics:ResourceRegistrationDiagnostics;
    public final textureCount:Int;
    public final textureBytes:Float;
    public final textureBytesAvailable:Bool;
    public final audioCount:Int;
    public final audioBytes:Float;
    /** False when the known-size audio aggregate overflowed to a non-finite value. **/
    public final audioBytesAvailable:Bool;
    public final decodedAudioBufferBytes:Float;
    public final callerReportedAudioBytes:Float;
    public final unmeasuredAudio:Int;

    public function new(
        inventory:Array<ResourceInfo>,
        scopeLifecycles:Array<ResourceScopeLifecycle>,
        registrationDiagnostics:ResourceRegistrationDiagnostics,
        textureCount:Int,
        textureBytes:Float,
        textureBytesAvailable:Bool,
        audioCount:Int,
        audioBytes:Float,
        decodedAudioBufferBytes:Float,
        callerReportedAudioBytes:Float,
        unmeasuredAudio:Int
    )
    {
        if (inventory == null) throw "ResourceRegistrySnapshot: inventory cannot be null";
        if (scopeLifecycles == null) throw "ResourceRegistrySnapshot: lifecycle summaries cannot be null";
        if (registrationDiagnostics == null) throw "ResourceRegistrySnapshot: diagnostics cannot be null";

        inventoryEntries = inventory.copy();
        inventoryEntries.sort(compareInfo);
        for (i in 1...inventoryEntries.length)
            if (compareInfo(inventoryEntries[i - 1], inventoryEntries[i]) == 0)
                throw "ResourceRegistrySnapshot: duplicate (kind, key) inventory identity";

        lifecycleEntries = scopeLifecycles.copy();
        lifecycleEntries.sort(compareLifecycle);
        this.registrationDiagnostics = registrationDiagnostics;
        this.textureCount = textureCount;
        this.textureBytes = textureBytes;
        this.textureBytesAvailable = textureBytesAvailable;
        this.audioCount = audioCount;
        this.audioBytes = audioBytes;
        this.audioBytesAvailable = Math.isFinite(audioBytes);
        this.decodedAudioBufferBytes = decodedAudioBufferBytes;
        this.callerReportedAudioBytes = callerReportedAudioBytes;
        this.unmeasuredAudio = unmeasuredAudio;
    }

    private function get_inventory():Array<ResourceInfo> return inventoryEntries.copy();
    private function get_scopeLifecycles():Array<ResourceScopeLifecycle> return lifecycleEntries.copy();

    private static function compareInfo(a:ResourceInfo, b:ResourceInfo):Int
    {
        var kind = Reflect.compare(Std.string(a.kind), Std.string(b.kind));
        return kind != 0 ? kind : Reflect.compare(a.key, b.key);
    }

    private static function compareLifecycle(a:ResourceScopeLifecycle, b:ResourceScopeLifecycle):Int
    {
        var kind = Reflect.compare(Std.string(a.kind), Std.string(b.kind));
        if (kind != 0) return kind;
        var key = Reflect.compare(a.key, b.key);
        return key != 0 ? key : Reflect.compare(a.scope, b.scope);
    }
}
