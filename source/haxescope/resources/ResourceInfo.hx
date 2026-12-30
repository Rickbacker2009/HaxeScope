package haxescope.resources;

/** Immutable metadata for one inventory entry; it never retains the resource object. **/
class ResourceInfo
{
    public final kind:ResourceKind;
    public final key:String;
    public final source:Null<String>;
    public final width:Null<Int>;
    public final height:Null<Int>;
    /** Pixel layout when an adapter can establish it; null means unavailable. **/
    public final pixelFormat:Null<TexturePixelFormat>;
    /** Mipmap and GPU allocation data are unavailable unless separately measured. **/
    public final mipmapCount:Null<Int>;
    public final gpuAllocatedBytes:Null<Float>;
    /** Null when unavailable; zero is a valid known size. **/
    public final bytes:Null<Float>;
    public final sizeBasis:ResourceSizeBasis;
    /** Audio-only immutable metadata; null when not supplied or established. **/
    public final audioMetadata:Null<AudioMetadata>;
    /** Optional caller-attested namespaced content identifier. **/
    public final contentId:Null<ResourceContentId>;
    /** HaxeScope's first successful registration time, if a monotonic clock was configured. **/
    public final firstRegistered:Null<Float>;
    /** Most recent explicit registration or completed cache observation time. **/
    public final lastObserved:Null<Float>;
    /** Age at the latest lifecycle update; this is registry observation age, not resource creation age. **/
    public final ageSeconds:Null<Float>;
    public final observationStatus:ResourceObservationStatus;
    public final consecutiveAbsentScans:Int;
    /** Scope associated with the projected lifecycle status; use getScopeLifecycles for every scope. **/
    public final observationScope:Null<String>;

    public function new(
        kind:ResourceKind,
        key:String,
        source:Null<String>,
        width:Null<Int>,
        height:Null<Int>,
        bytes:Null<Float>,
        sizeBasis:ResourceSizeBasis,
        ?pixelFormat:Null<TexturePixelFormat>,
        ?mipmapCount:Null<Int>,
        ?gpuAllocatedBytes:Null<Float>,
        ?audioMetadata:Null<AudioMetadata>,
        ?firstRegistered:Null<Float>,
        ?lastObserved:Null<Float>,
        ?ageSeconds:Null<Float>,
        ?observationStatus:ResourceObservationStatus,
        consecutiveAbsentScans:Int = 0,
        ?observationScope:Null<String>,
        ?contentId:Null<ResourceContentId>
    )
    {
        this.kind = kind;
        this.key = key;
        this.source = source;
        this.width = width;
        this.height = height;
        this.bytes = bytes;
        this.sizeBasis = sizeBasis;
        this.pixelFormat = pixelFormat;
        this.mipmapCount = mipmapCount;
        this.gpuAllocatedBytes = gpuAllocatedBytes;
        this.audioMetadata = audioMetadata;
        this.contentId = contentId;
        this.firstRegistered = firstRegistered;
        this.lastObserved = lastObserved;
        this.ageSeconds = ageSeconds;
        this.observationStatus = observationStatus == null ? ResourceObservationStatus.Observed : observationStatus;
        this.consecutiveAbsentScans = consecutiveAbsentScans;
        this.observationScope = observationScope;
    }
}
