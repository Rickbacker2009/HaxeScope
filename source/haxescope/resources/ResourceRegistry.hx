package haxescope.resources;

import haxe.ds.ObjectMap;

/**
    Snapshot of texture and audio resources with estimated sizes.
    Texture figures are width * height * bytes per pixel, not measured GPU memory.
    Adapter audio figures may be decoded buffer sizes, not total audio device memory.
    Direct `addAudio` values are caller-reported byte counts unless unavailable.
    Refresh on demand (`clear` then collect), never every frame.

    Deduplication by `identity` only works inside a collection session. Calls
    made outside one still register, but are deduplicated by key only and the
    identity is not stored. No session is ever started automatically.

    A session holds strong references to identities. Prefer `collect`, which
    releases them on both normal return and exceptions (Haxe 4.2.5 has no `finally`):

    ```haxe
    registry.collect(function (registry) {
        OpenFLResources.collect(registry);
        FlixelResources.collect(registry);
    });
    ```

    Identities are forgotten between sessions, so one object registered again
    under a different key in a later session is counted again.

    For a deduplicated entry, `source` is the source on the first successful
    registration. Later registrations do not replace or append source labels.
**/
class ResourceRegistry
{
    /** Maximum number of unlinked alias keys retained after a collection session. **/
    private static inline var MAX_RETAINED_ALIAS_KEYS:Int = 256;
    private static inline var MAX_COUNTER_VALUE:Int = 0x7fffffff;

    private final inventory:Array<ResourceInfo> = [];
    private var textureCount:Int = 0;
    private var audioCount:Int = 0;
    /** Returns a copy so callers cannot change inventory without updating totals. **/
    public var textures(get, never):Array<TextureInfo>;
    public var audio(get, never):Array<AudioInfo>;
    public var textureBytes(default, null):Float = 0;
    /** False after any otherwise-valid texture estimate would overflow the aggregate; clear() restores it. **/
    public var textureBytesAvailable(default, null):Bool = true;
    /** Sum of the audio buffers whose size is known. **/
    public var audioBytes(default, null):Float = 0;
    /** Sum of known audio bytes explicitly registered as decoded buffer payloads. **/
    public var decodedAudioBufferBytes(default, null):Float = 0;
    /** Sum of known audio byte counts supplied through addAudio(). **/
    public var callerReportedAudioBytes(default, null):Float = 0;
    public var unmeasuredAudio(default, null):Int = 0;

    /** Non-null only while a collection session is active. **/
    private var seenObjects:Null<ObjectMap<{}, String>> = null;
    /** Bounded FIFO of alias tombstones retained between explicit sessions. **/
    private var seenKeys:Map<String, Bool> = new Map();
    private var seenKeyOrder:Array<Null<String>> = [];
    private var seenKeySlots:Map<String, Int> = new Map();
    private var nextSeenKeySlot:Int = 0;
    /** Alias keys remain exact for the active session and are retired at its end. **/
    private var activeSessionKeys:Null<Map<String, Bool>> = null;
    private var activeSessionKeyOrder:Array<String> = [];
    /** Session-only key-to-object evidence; cleared with seenObjects at session end. **/
    private var sessionIdentityByEntry:Map<String, {}> = new Map();
    private final diagnosticCapacity:Int;
    private var diagnosticRecords:Array<ResourceRegistrationDiagnostic> = [];
    private var diagnosticsTruncated:Bool = false;
    private var entryDiagnosticCounts:Map<String, ResourceDiagnosticCounts> = new Map();
    private var unlinkedDiagnosticCounts:Map<String, ResourceDiagnosticCounts> = new Map();
    /** Counts for alias histories retired from the bounded per-key maps. **/
    private var retiredUnlinkedDiagnosticCounts:ResourceDiagnosticCounts = new ResourceDiagnosticCounts();

    private final monotonicClock:Null<Void->Float>;
    private var lastClockValue:Null<Float> = null;
    private var entryById:Map<String, Int> = new Map();
    private var scopeStates:Map<String, Map<String, ResourceObservationState>> = new Map();
    /** Number of scopes currently observing each entry; maintained with scope state transitions. **/
    private var observedScopeCountByEntry:Map<String, Int> = new Map();
    private var activeScope:Null<String> = null;
    private var activeScopeTime:Null<Float> = null;
    private var activeScopeObserved:Null<Map<String, Bool>> = null;
    private var lastSeenIndex:Null<Int> = null;
    private var lastKeyIndex:Null<Int> = null;
    private var lastMatchedByKey:Bool = false;
    private var lastMatchedByIdentity:Bool = false;
    private var lastIdentityConflict:Bool = false;

    /** The optional clock must be monotonic. With no clock, lifecycle timestamps and ages are null. **/
    public function new(?monotonicClock:Void->Float, diagnosticCapacity:Int = 256)
    {
        if (diagnosticCapacity < 0)
            throw "ResourceRegistry: diagnostic capacity cannot be negative";
        this.monotonicClock = monotonicClock;
        this.diagnosticCapacity = diagnosticCapacity;
        seenKeyOrder.resize(MAX_RETAINED_ALIAS_KEYS);
    }

    private function get_textures():Array<TextureInfo>
    {
        var result:Array<TextureInfo> = [];
        for (item in inventory)
            if (item.kind == ResourceKind.Texture)
                result.push({
                    key: item.key,
                    width: item.width == null ? 0 : item.width,
                    height: item.height == null ? 0 : item.height,
                    estimatedBytes: item.bytes == null ? -1 : item.bytes
                });
        return result;
    }

    private function get_audio():Array<AudioInfo>
    {
        var result:Array<AudioInfo> = [];
        for (item in inventory)
            if (item.kind == ResourceKind.Audio)
                result.push({key: item.key, bytes: item.bytes == null ? -1 : item.bytes});
        return result;
    }

    /** Returns a new array of immutable metadata; no resource objects are retained. **/
    public function getInventory():Array<ResourceInfo>
    {
        return inventory.copy();
    }

    /** Captures immutable resource, lifecycle, diagnostic, and aggregate state on demand. **/
    public function snapshot():ResourceRegistrySnapshot
    {
        var lifecycleByEntry:Map<String, Array<ResourceScopeLifecycle>> = new Map();
        for (scope => states in scopeStates)
        {
            for (id => state in states)
            {
                var index = entryById.get(id);
                if (index == null)
                    continue;

                var item = inventory[index];
                var status = state.absenceCount == 0 ? ResourceObservationStatus.Observed
                    : state.absenceCount == 1 ? ResourceObservationStatus.NotObserved
                    : ResourceObservationStatus.PotentiallyStale;
                var summaries = lifecycleByEntry.get(id);
                if (summaries == null)
                {
                    summaries = [];
                    lifecycleByEntry.set(id, summaries);
                }
                summaries.push(new ResourceScopeLifecycle(item.kind, item.key, scope,
                    item.firstRegistered, state.lastObserved, state.ageSeconds, status, state.absenceCount));
            }
        }

        var lifecycle:Array<ResourceScopeLifecycle> = [];
        for (item in inventory)
        {
            var summaries = lifecycleByEntry.get(entryId(item.kind, item.key));
            if (summaries != null)
                for (summary in summaries)
                    lifecycle.push(summary);
        }

        return new ResourceRegistrySnapshot(inventory, lifecycle, getRegistrationDiagnostics(),
            textureCount, textureBytes, textureBytesAvailable, audioCount, audioBytes,
            decodedAudioBufferBytes, callerReportedAudioBytes, unmeasuredAudio);
    }

    /** Returns current duplicate-attempt counters and bounded detail records. **/
    public function getRegistrationDiagnostics():ResourceRegistrationDiagnostics
    {
        var identity = 0;
        var key = 0;
        var identityConflicts = 0;
        var metadataConflicts = 0;
        var contentConflicts = 0;
        for (counts in entryDiagnosticCounts)
        {
            identity = saturatingAdd(identity, counts.identity);
            key = saturatingAdd(key, counts.key);
            identityConflicts = saturatingAdd(identityConflicts, counts.identityConflict);
            metadataConflicts = saturatingAdd(metadataConflicts, counts.metadataConflict);
            contentConflicts = saturatingAdd(contentConflicts, counts.contentIdConflict);
        }
        for (counts in unlinkedDiagnosticCounts)
        {
            identity = saturatingAdd(identity, counts.identity);
            key = saturatingAdd(key, counts.key);
            identityConflicts = saturatingAdd(identityConflicts, counts.identityConflict);
            metadataConflicts = saturatingAdd(metadataConflicts, counts.metadataConflict);
            contentConflicts = saturatingAdd(contentConflicts, counts.contentIdConflict);
        }
        identity = saturatingAdd(identity, retiredUnlinkedDiagnosticCounts.identity);
        key = saturatingAdd(key, retiredUnlinkedDiagnosticCounts.key);
        identityConflicts = saturatingAdd(identityConflicts, retiredUnlinkedDiagnosticCounts.identityConflict);
        metadataConflicts = saturatingAdd(metadataConflicts, retiredUnlinkedDiagnosticCounts.metadataConflict);
        contentConflicts = saturatingAdd(contentConflicts, retiredUnlinkedDiagnosticCounts.contentIdConflict);
        return new ResourceRegistrationDiagnostics(identity, key, identityConflicts,
            metadataConflicts, contentConflicts, diagnosticsTruncated, diagnosticRecords);
    }

    /** Returns immutable, deterministically ordered lifecycle summaries for all observed scopes of an entry. **/
    public function getScopeLifecycles(kind:ResourceKind, key:String):Array<ResourceScopeLifecycle>
    {
        var result:Array<ResourceScopeLifecycle> = [];
        var index = entryById.get(entryId(kind, key));
        if (index == null)
            return result;

        var item = inventory[index];
        var scopes:Array<String> = [];
        for (scope => states in scopeStates)
            if (states.exists(entryId(kind, key)))
                scopes.push(scope);
        scopes.sort(Reflect.compare);
        for (scope in scopes)
        {
            var state = scopeStates.get(scope).get(entryId(kind, key));
            var status = state.absenceCount == 0 ? ResourceObservationStatus.Observed
                : state.absenceCount == 1 ? ResourceObservationStatus.NotObserved
                : ResourceObservationStatus.PotentiallyStale;
            result.push(new ResourceScopeLifecycle(kind, key, scope, item.firstRegistered,
                state.lastObserved, state.ageSeconds, status, state.absenceCount));
        }
        return result;
    }

    /** Captures every stored scope summary in one traversal for the on-demand JSON report. **/
    @:allow(haxescope.reports.MemoryReport)
    private function getAllScopeLifecycles():Array<ResourceScopeLifecycle>
    {
        var result:Array<ResourceScopeLifecycle> = [];
        for (scope => states in scopeStates)
        {
            for (id => state in states)
            {
                var index = entryById.get(id);
                if (index == null)
                    continue;
                var item = inventory[index];
                var status = state.absenceCount == 0 ? ResourceObservationStatus.Observed
                    : state.absenceCount == 1 ? ResourceObservationStatus.NotObserved
                    : ResourceObservationStatus.PotentiallyStale;
                result.push(new ResourceScopeLifecycle(item.kind, item.key, scope,
                    item.firstRegistered, state.lastObserved, state.ageSeconds, status, state.absenceCount));
            }
        }
        result.sort(function (a, b)
        {
            var kind = Reflect.compare(Std.string(a.kind), Std.string(b.kind));
            if (kind != 0) return kind;
            var key = Reflect.compare(a.key, b.key);
            return key != 0 ? key : Reflect.compare(a.scope, b.scope);
        });
        return result;
    }

    public inline function getTextureCount():Int return textureCount;
    public inline function getAudioCount():Int return audioCount;

    /** Starts identity tracking. Throws if a session is already active, leaving it untouched. **/
    public function beginCollection():Void
    {
        if (seenObjects != null)
            throw "ResourceRegistry: a collection session is already active";

        seenObjects = new ObjectMap();
        activeSessionKeys = new Map();
        activeSessionKeyOrder = [];
    }

    /** Releases all identity references and keeps the inventory. Does nothing without a session. **/
    public function endCollection():Void
    {
        if (seenObjects == null)
            return;

        // Emptied first, so a stale stack reference to the map cannot keep resources alive.
        seenObjects.clear();
        seenObjects = null;
        if (activeSessionKeys != null)
        {
            for (key in activeSessionKeyOrder)
                if (activeSessionKeys.exists(key))
                    rememberAliasKey(key);
            activeSessionKeys.clear();
            activeSessionKeys = null;
            activeSessionKeyOrder.resize(0);
        }
        sessionIdentityByEntry = new Map();
    }

    /** Runs one or more adapters and always releases session identities, including on exceptions. **/
    public function collect(action:ResourceRegistry->Void):Void
    {
        beginCollection();
        try
        {
            action(this);
        }
        catch (error:Dynamic)
        {
            endCollection();
            throw error;
        }
        endCollection();
    }

    /**
        Runs a declared, complete observation of one scope. Entries absent from the scope are
        classified only after the callback returns true. Entries discovered before an exception
        or an incomplete result remain positive observations, while no absence state is changed.
        Returns whether the pass was complete.
    **/
    public function observe(scope:String, action:ResourceRegistry->Bool):Bool
    {
        if (scope == null || scope.length == 0)
            throw "ResourceRegistry: observation scope must be non-empty";
        if (activeScope != null)
            throw "ResourceRegistry: an observation pass is already active";

        var observedAt = readTimestamp();
        beginCollection();
        acceptTimestamp(observedAt);
        activeScope = scope;
        activeScopeTime = observedAt;
        activeScopeObserved = new Map();
        var completed = false;
        try
        {
            completed = action(this);
        }
        catch (error:Dynamic)
        {
            finishObservation(false);
            endCollection();
            throw error;
        }
        finishObservation(completed);
        endCollection();
        return completed;
    }

    /** Removes one texture entry from this registry only; an active identity session must end first. **/
    public function removeTexture(key:String):Bool return remove(ResourceKind.Texture, key);

    /** Removes one audio entry from this registry only; an active identity session must end first. **/
    public function removeAudio(key:String):Bool return remove(ResourceKind.Audio, key);

    private function remove(kind:ResourceKind, key:String):Bool
    {
        var id = entryId(kind, key);
        var index = entryById.get(id);
        if (index == null)
        {
            // An identity-deduplicated alias can have diagnostic history without its own entry.
            // Removing that key clears retained history, while returning false to preserve the
            // meaning that no inventory entry was removed. Already-retired aggregate history is
            // intentionally cumulative and cannot be attributed to one key.
            forgetAliasKey(id);
            if (activeSessionKeys != null)
                activeSessionKeys.remove(id);
            unlinkedDiagnosticCounts.remove(id);
            diagnosticRecords = [for (record in diagnosticRecords)
                if (record.kind != kind || (record.retainedKey != key && record.attemptedKey != key)) record];
            return false;
        }
        if (seenObjects != null)
            throw "ResourceRegistry: end the collection session before removing an entry";

        var item = inventory[index];
        inventory.splice(index, 1);
        entryById.remove(id);
        forgetAliasKey(id);
        if (activeSessionKeys != null)
            activeSessionKeys.remove(id);
        sessionIdentityByEntry.remove(id);
        entryDiagnosticCounts.remove(id);
        unlinkedDiagnosticCounts.remove(id);
        diagnosticRecords = [for (record in diagnosticRecords)
            if (record.kind != kind || (record.retainedKey != key && record.attemptedKey != key)) record];
        for (states in scopeStates)
            states.remove(id);
        observedScopeCountByEntry.remove(id);
        rebuildEntryIndexes();

        if (kind == ResourceKind.Texture)
        {
            textureCount--;
            if (item.bytes != null && textureBytesAvailable)
                textureBytes -= item.bytes;
        }
        else
        {
            audioCount--;
            if (item.bytes == null)
                unmeasuredAudio--;
            else
            {
                audioBytes -= item.bytes;
                if (item.sizeBasis == ResourceSizeBasis.DecodedAudioBuffer)
                    decodedAudioBufferBytes -= item.bytes;
                else if (item.sizeBasis == ResourceSizeBasis.CallerReportedAudioBytes)
                    callerReportedAudioBytes -= item.bytes;
            }
        }
        return true;
    }

    /**
        `identity` avoids counting one resource twice when it is cached under several keys.
        It is only used during a collection session.
    **/
    public function addTexture(
        key:String,
        width:Int,
        height:Int,
        ?identity:{},
        bytesPerPixel:Int = 4,
        ?source:String,
        ?pixelFormat:TexturePixelFormat,
        ?contentId:ResourceContentId
    ):Void
    {
        // Keep the existing rejection behavior for invalid dimensions and stride.
        if (width <= 0 || height <= 0 || bytesPerPixel <= 0)
            return;

        var id = entryId(ResourceKind.Texture, key);
        var duplicate = wouldBeDuplicate(id, identity);
        if (!duplicate && textureCount >= MAX_COUNTER_VALUE)
            throw "ResourceRegistry: texture count overflow";
        preflightObservedScopeIncrement(id, identity);
        var observedAt = activeScope != null ? activeScopeTime : readTimestamp();
        var format = pixelFormat == null ? TexturePixelFormat.Unavailable : pixelFormat;
        var estimateBpp = bytesPerPixel;
        var basis = ResourceSizeBasis.CallerSuppliedPixelEstimate;
        if (pixelFormat != null)
        {
            switch (pixelFormat)
            {
                case RGBA32 | BGRA32 | ARGB32:
                    estimateBpp = 4;
                    basis = ResourceSizeBasis.PixelFormatEstimate;
                case Other | Unavailable | RGB24 | RGB565 | Alpha8:
                    estimateBpp = 0;
                    if (pixelFormat == TexturePixelFormat.Other || pixelFormat == TexturePixelFormat.Unavailable)
                    {
                        estimateBpp = bytesPerPixel;
                        basis = ResourceSizeBasis.CallerSuppliedPixelEstimate;
                    }
                    else
                        basis = ResourceSizeBasis.Unavailable;
            }
        }
        var bytes:Null<Float> = null;
        var estimate:Float = width;
        estimate *= height;
        estimate *= estimateBpp;
        if (finite(estimate))
        {
            if (basis != ResourceSizeBasis.Unavailable)
                bytes = estimate;
        }
        else
            basis = ResourceSizeBasis.Unavailable;

        if (markSeen(id, identity))
        {
            recordDuplicate(ResourceKind.Texture, key, width, height, bytes, basis, format, null, contentId);
            if (lastSeenIndex != null)
                noteObserved(lastSeenIndex, observedAt);
            if (activeScope == null)
                acceptTimestamp(observedAt);
            return;
        }

        var committedBasis = bytes == null ? ResourceSizeBasis.Unavailable : basis;
        if (bytes != null && textureBytesAvailable && !finite(textureBytes + bytes))
        {
            textureBytesAvailable = false;
            textureBytes = 0;
        }
        var index = inventory.length;
        inventory.push(new ResourceInfo(ResourceKind.Texture, key, source, width, height, bytes,
            committedBasis, format, null, null, null, observedAt, observedAt,
            observedAt == null ? null : 0.0, ResourceObservationStatus.Observed,
            0, activeScope, contentId));
        entryById.set(id, index);
        rememberIdentity(identity, id);
        if (activeScope != null)
            noteObserved(index, observedAt);
        else
            acceptTimestamp(observedAt);
        textureCount++;
        if (bytes != null && textureBytesAvailable)
            textureBytes += bytes;
    }

    /**
        Registers a caller-reported byte count. Negative and non-finite values
        are unavailable; zero is a known size. Use addDecodedAudioBuffer when
        the count comes from a decoded buffer's byteLength.
    **/
    public function addAudio(key:String, bytes:Float, ?identity:{}, ?source:String, ?contentId:ResourceContentId):Void
    {
        registerAudio(key, bytes, identity, source, false, null, contentId);
    }

    /** Registers a byteLength obtained directly from a decoded audio buffer. **/
    public function addDecodedAudioBuffer(key:String, bytes:Float, ?identity:{}, ?source:String, ?contentId:ResourceContentId):Void
    {
        registerAudio(key, bytes, identity, source, true, null, contentId);
    }

    /** Registers decoded payload bytes and immutable metadata copied from that decoded buffer. **/
    public function addDecodedAudioBufferWithMetadata(
        key:String,
        bytes:Float,
        metadata:AudioMetadata,
        ?identity:{},
        ?source:String,
        ?contentId:ResourceContentId
    ):Void
    {
        registerAudio(key, bytes, identity, source, true, metadata, contentId);
    }

    private function registerAudio(
        key:String,
        bytes:Float,
        identity:Null<{}>,
        source:Null<String>,
        decodedBuffer:Bool,
        metadata:Null<AudioMetadata>,
        contentId:Null<ResourceContentId>
    ):Void
    {
        var id = entryId(ResourceKind.Audio, key);
        var known = bytes >= 0 && finite(bytes);
        var duplicate = wouldBeDuplicate(id, identity);
        if (!duplicate && audioCount >= MAX_COUNTER_VALUE)
            throw "ResourceRegistry: audio count overflow";
        if (!duplicate && !known && unmeasuredAudio >= MAX_COUNTER_VALUE)
            throw "ResourceRegistry: unmeasured audio count overflow";
        preflightObservedScopeIncrement(id, identity);
        var observedAt = activeScope != null ? activeScopeTime : readTimestamp();
        var candidateBytes:Null<Float> = known ? bytes : null;
        var candidateBasis = !known ? ResourceSizeBasis.Unavailable
            : decodedBuffer ? ResourceSizeBasis.DecodedAudioBuffer : ResourceSizeBasis.CallerReportedAudioBytes;
        if (markSeen(id, identity))
        {
            recordDuplicate(ResourceKind.Audio, key, null, null, candidateBytes, candidateBasis, null, metadata, contentId);
            if (lastSeenIndex != null)
                noteObserved(lastSeenIndex, observedAt);
            if (activeScope == null)
                acceptTimestamp(observedAt);
            return;
        }

        var basis = candidateBasis;
        var index = inventory.length;
        inventory.push(new ResourceInfo(ResourceKind.Audio, key, source, null, null, known ? bytes : null,
            basis, null, null, null, metadata, observedAt, observedAt,
            observedAt == null ? null : 0.0, ResourceObservationStatus.Observed,
            0, activeScope, contentId));
        entryById.set(id, index);
        rememberIdentity(identity, id);
        if (activeScope != null)
            noteObserved(index, observedAt);
        else
            acceptTimestamp(observedAt);
        audioCount++;
        if (known)
        {
            audioBytes += bytes;
            if (decodedBuffer)
                decodedAudioBufferBytes += bytes;
            else
                callerReportedAudioBytes += bytes;
        }
        else
            unmeasuredAudio++;
    }

    /** Erases the inventory and ends any active session. **/
    public function clear():Void
    {
        endCollection();
        inventory.resize(0);
        textureCount = 0;
        audioCount = 0;
        textureBytes = 0;
        textureBytesAvailable = true;
        audioBytes = 0;
        decodedAudioBufferBytes = 0;
        callerReportedAudioBytes = 0;
        unmeasuredAudio = 0;
        seenKeys = new Map();
        seenKeyOrder = [];
        seenKeyOrder.resize(MAX_RETAINED_ALIAS_KEYS);
        seenKeySlots = new Map();
        nextSeenKeySlot = 0;
        activeSessionKeys = null;
        activeSessionKeyOrder = [];
        sessionIdentityByEntry = new Map();
        diagnosticRecords = [];
        diagnosticsTruncated = false;
        entryDiagnosticCounts = new Map();
        unlinkedDiagnosticCounts = new Map();
        retiredUnlinkedDiagnosticCounts = new ResourceDiagnosticCounts();
        entryById = new Map();
        scopeStates = new Map();
        observedScopeCountByEntry = new Map();
        activeScope = null;
        activeScopeTime = null;
        activeScopeObserved = null;
    }

    private function markSeen(key:String, identity:Null<{}>):Bool
    {
        var index = entryById.get(key);
        lastKeyIndex = index;
        var seen = seenKeys.exists(key) || (activeSessionKeys != null && activeSessionKeys.exists(key)) || index != null;
        lastMatchedByKey = seen;
        lastMatchedByIdentity = false;
        lastIdentityConflict = false;

        if (identity != null && seenObjects != null)
        {
            if (seenObjects.exists(identity))
            {
                lastMatchedByIdentity = true;
                seen = true;
                var identityId = seenObjects.get(identity);
                index = entryById.get(identityId);
                // The same incoming identity can be repeated after it first
                // conflicted with the identity retained for this key. Keep
                // comparing against the attempted key's retained identity,
                // rather than treating a session identity match as proof that
                // the key's original identity also matched.
                if (lastKeyIndex != null)
                {
                    var retainedIdentity = sessionIdentityByEntry.get(key);
                    if (retainedIdentity == null)
                        sessionIdentityByEntry.set(key, identity);
                    else
                        lastIdentityConflict = retainedIdentity != identity;
                }
            }
            else
            {
                if (index != null)
                {
                    var retainedIdentity = sessionIdentityByEntry.get(key);
                    if (retainedIdentity == null)
                        sessionIdentityByEntry.set(key, identity);
                    else
                        lastIdentityConflict = retainedIdentity != identity;
                    seenObjects.set(identity, key);
                }
            }
        }

        // Only unlinked aliases need a tombstone: retained inventory keys are already
        // recognized through entryById. Active-session history stays exact until cleanup.
        if (seen && lastKeyIndex == null)
        {
            if (activeSessionKeys != null)
            {
                if (!activeSessionKeys.exists(key))
                    activeSessionKeyOrder.push(key);
                activeSessionKeys.set(key, true);
            }
            else
                rememberAliasKey(key);
        }

        lastSeenIndex = index;
        return seen;
    }

    /** Predicts markSeen() without changing its session or diagnostic state. **/
    private function wouldBeDuplicate(key:String, identity:Null<{}>):Bool
    {
        if (entryById.exists(key) || seenKeys.exists(key)
            || (activeSessionKeys != null && activeSessionKeys.exists(key)))
            return true;
        return identity != null && seenObjects != null && seenObjects.exists(identity);
    }

    /** Checks the exact scope-presence counter before registration mutates anything. **/
    private function preflightObservedScopeIncrement(key:String, identity:Null<{}>):Void
    {
        if (activeScope == null)
            return;

        var index = entryById.get(key);
        if (identity != null && seenObjects != null && seenObjects.exists(identity))
            index = entryById.get(seenObjects.get(identity));
        if (index == null)
            return;

        var item = inventory[index];
        var itemId = entryId(item.kind, item.key);
        var states = scopeStates.get(activeScope);
        var priorState = states == null ? null : states.get(itemId);
        if (priorState == null || priorState.absenceCount > 0)
        {
            var count = observedScopeCountByEntry.get(itemId);
            if (count != null && count >= MAX_COUNTER_VALUE)
                throw "ResourceRegistry: observed scope count overflow";
        }
    }

    private function rememberAliasKey(key:String):Void
    {
        if (seenKeys.exists(key))
            return;

        var slot = nextSeenKeySlot;
        var evicted = seenKeyOrder[slot];
        if (evicted != null && seenKeySlots.get(evicted) == slot)
        {
            seenKeySlots.remove(evicted);
            seenKeys.remove(evicted);
            var retired = unlinkedDiagnosticCounts.get(evicted);
            if (retired != null)
            {
                addDiagnosticCounts(retiredUnlinkedDiagnosticCounts, retired);
                unlinkedDiagnosticCounts.remove(evicted);
            }
        }

        seenKeyOrder[slot] = key;
        seenKeySlots.set(key, slot);
        seenKeys.set(key, true);
        nextSeenKeySlot = (slot + 1) % MAX_RETAINED_ALIAS_KEYS;
    }

    private function forgetAliasKey(key:String):Void
    {
        var slot = seenKeySlots.get(key);
        if (slot != null)
        {
            seenKeyOrder[slot] = null;
            seenKeySlots.remove(key);
        }
        seenKeys.remove(key);
    }

    private static function addDiagnosticCounts(target:ResourceDiagnosticCounts, value:ResourceDiagnosticCounts):Void
    {
        target.identity = saturatingAdd(target.identity, value.identity);
        target.key = saturatingAdd(target.key, value.key);
        target.identityConflict = saturatingAdd(target.identityConflict, value.identityConflict);
        target.metadataConflict = saturatingAdd(target.metadataConflict, value.metadataConflict);
        target.contentIdConflict = saturatingAdd(target.contentIdConflict, value.contentIdConflict);
    }

    private function rememberIdentity(identity:Null<{}>, id:String):Void
    {
        if (identity != null && seenObjects != null)
        {
            seenObjects.set(identity, id);
            if (!sessionIdentityByEntry.exists(id))
                sessionIdentityByEntry.set(id, identity);
        }
    }

    private function recordDuplicate(
        kind:ResourceKind,
        attemptedKey:String,
        width:Null<Int>,
        height:Null<Int>,
        bytes:Null<Float>,
        attemptedBasis:ResourceSizeBasis,
        pixelFormat:Null<TexturePixelFormat>,
        audioMetadata:Null<AudioMetadata>,
        attemptedContentId:Null<ResourceContentId>
    ):Void
    {
        var index = lastSeenIndex;
        if (index == null || index < 0 || index >= inventory.length)
        {
            var unlinkedId = entryId(kind, attemptedKey);
            var counts = unlinkedDiagnosticCounts.get(unlinkedId);
            if (counts == null)
            {
                counts = new ResourceDiagnosticCounts();
                unlinkedDiagnosticCounts.set(unlinkedId, counts);
            }
            if (lastMatchedByIdentity) counts.identity = saturatingIncrement(counts.identity);
            if (lastMatchedByKey) counts.key = saturatingIncrement(counts.key);
            if (lastIdentityConflict) counts.identityConflict = saturatingIncrement(counts.identityConflict);
            if (diagnosticRecords.length < diagnosticCapacity)
                diagnosticRecords.push(new ResourceRegistrationDiagnostic(kind, attemptedKey, null,
                    lastMatchedByIdentity, lastMatchedByKey, lastIdentityConflict, false, null,
                    attemptedContentId, []));
            else
                diagnosticsTruncated = true;
            return;
        }
        var retained = inventory[index];
        var fields:Array<String> = [];
        compareMetadata(retained, kind, width, height, bytes, attemptedBasis, pixelFormat, audioMetadata, fields);
        if (lastKeyIndex != null && lastKeyIndex != index)
            compareMetadata(inventory[lastKeyIndex], kind, width, height, bytes, attemptedBasis, pixelFormat, audioMetadata, fields);
        fields.sort(Reflect.compare);
        var contentConflict = (retained.contentId != null && attemptedContentId != null
            && (retained.contentId.namespace != attemptedContentId.namespace || retained.contentId.value != attemptedContentId.value));
        if (lastKeyIndex != null && lastKeyIndex != index)
        {
            var keyContentId = inventory[lastKeyIndex].contentId;
            if (keyContentId != null && attemptedContentId != null
                && (keyContentId.namespace != attemptedContentId.namespace || keyContentId.value != attemptedContentId.value))
                contentConflict = true;
        }
        if (contentConflict) fields.push("contentId");
        var id = entryId(kind, retained.key);
        var counts = entryDiagnosticCounts.get(id);
        if (counts == null)
        {
            counts = new ResourceDiagnosticCounts();
            entryDiagnosticCounts.set(id, counts);
        }
        if (lastMatchedByIdentity) counts.identity = saturatingIncrement(counts.identity);
        if (lastMatchedByKey) counts.key = saturatingIncrement(counts.key);
        if (lastIdentityConflict) counts.identityConflict = saturatingIncrement(counts.identityConflict);
        if (fields.length > 0) counts.metadataConflict = saturatingIncrement(counts.metadataConflict);
        if (contentConflict) counts.contentIdConflict = saturatingIncrement(counts.contentIdConflict);

        if (diagnosticRecords.length < diagnosticCapacity)
            diagnosticRecords.push(new ResourceRegistrationDiagnostic(kind, attemptedKey, retained.key,
                lastMatchedByIdentity, lastMatchedByKey, lastIdentityConflict, contentConflict,
                retained.contentId, attemptedContentId, fields));
        else
            diagnosticsTruncated = true;
    }

    private static function compareMetadata(
        retained:ResourceInfo,
        kind:ResourceKind,
        width:Null<Int>,
        height:Null<Int>,
        bytes:Null<Float>,
        attemptedBasis:ResourceSizeBasis,
        pixelFormat:Null<TexturePixelFormat>,
        audioMetadata:Null<AudioMetadata>,
        fields:Array<String>
    ):Void
    {
        if (kind == ResourceKind.Texture)
        {
            if (retained.width != width && !fields.contains("width")) fields.push("width");
            if (retained.height != height && !fields.contains("height")) fields.push("height");
            if (knownPixelFormat(retained.pixelFormat) && knownPixelFormat(pixelFormat) && retained.pixelFormat != pixelFormat
                && !fields.contains("pixelFormat")) fields.push("pixelFormat");
        }
        if (retained.bytes != null && bytes != null && retained.bytes != bytes && !fields.contains("bytes")) fields.push("bytes");
        if (retained.sizeBasis != ResourceSizeBasis.Unavailable && attemptedBasis != ResourceSizeBasis.Unavailable
            && retained.sizeBasis != attemptedBasis && !fields.contains("sizeBasis")) fields.push("sizeBasis");
        if (kind == ResourceKind.Audio && retained.audioMetadata != null && audioMetadata != null)
        {
            var a = retained.audioMetadata;
            if (differentKnown(a.sampleRateHz, audioMetadata.sampleRateHz) && !fields.contains("sampleRateHz")) fields.push("sampleRateHz");
            if (differentKnown(a.channelCount, audioMetadata.channelCount) && !fields.contains("channelCount")) fields.push("channelCount");
            if (differentKnown(a.bitsPerSample, audioMetadata.bitsPerSample) && !fields.contains("bitsPerSample")) fields.push("bitsPerSample");
            if (differentKnown(a.frameCount, audioMetadata.frameCount) && !fields.contains("frameCount")) fields.push("frameCount");
            if (differentKnown(a.durationSeconds, audioMetadata.durationSeconds) && !fields.contains("durationSeconds")) fields.push("durationSeconds");
            if (differentKnown(a.encoding, audioMetadata.encoding) && !fields.contains("encoding")) fields.push("encoding");
        }
    }

    private static function knownPixelFormat(format:Null<TexturePixelFormat>):Bool
    {
        if (format == null) return false;
        return switch (format) { case RGBA32 | BGRA32 | ARGB32 | RGB24 | RGB565 | Alpha8: true; case Other | Unavailable: false; };
    }

    private static function differentKnown<T>(a:Null<T>, b:Null<T>):Bool return a != null && b != null && a != b;

    /** Diagnostic counters saturate at the largest non-negative Haxe Int value. **/
    private static inline function saturatingIncrement(value:Int):Int
        return value < 0x7fffffff ? value + 1 : 0x7fffffff;

    private static inline function saturatingAdd(a:Int, b:Int):Int
    {
        if (a >= 0x7fffffff || b >= 0x7fffffff || b > 0x7fffffff - a)
            return 0x7fffffff;
        return a + b;
    }

    private function noteObserved(index:Int, observedAt:Null<Float>):Void
    {
        var previous = inventory[index];
        var id = entryId(previous.kind, previous.key);
        var states = activeScope == null ? null : scopeStates.get(activeScope);
        var priorState = states == null ? null : states.get(id);
        var incrementsScopeCount = activeScope != null && (priorState == null || priorState.absenceCount > 0);
        var observedScopeCount = observedScopeCountByEntry.get(id);
        if (incrementsScopeCount && observedScopeCount != null && observedScopeCount >= MAX_COUNTER_VALUE)
            throw "ResourceRegistry: observed scope count overflow";

        var first = previous.firstRegistered;
        var last = observedAt == null ? previous.lastObserved : observedAt;
        var age:Null<Float> = first != null && observedAt != null ? observedAt - first : previous.ageSeconds;
        if (age != null && (!finite(age) || age < 0))
            age = null;
        var absenceCount = 0;
        var status = ResourceObservationStatus.Observed;
        var scope = activeScope;
        if (scope != null)
        {
            if (states == null)
            {
                states = new Map();
                scopeStates.set(scope, states);
            }
            if (incrementsScopeCount)
                observedScopeCountByEntry.set(id, observedScopeCount == null ? 1 : observedScopeCount + 1);
            states.set(id, new ResourceObservationState(last, age, 0));
            if (activeScopeObserved != null)
                activeScopeObserved.set(id, true);
        }
        inventory[index] = copyWithLifecycle(previous, first, last, age, status, absenceCount, scope);
    }

    private function finishObservation(completed:Bool):Void
    {
        var scope = activeScope;
        var observed = activeScopeObserved;
        var time = activeScopeTime;
        if (completed && scope != null)
        {
            var states = scopeStates.get(scope);
            if (states != null)
            {
                for (id => state in states)
                {
                    if (observed != null && observed.exists(id))
                        continue;
                    var index = entryById.get(id);
                    if (index == null)
                        continue;
                    if (state.absenceCount == 0)
                    {
                        var observedScopeCount = observedScopeCountByEntry.get(id);
                        if (observedScopeCount != null)
                        {
                            if (observedScopeCount <= 1)
                                observedScopeCountByEntry.remove(id);
                            else
                                observedScopeCountByEntry.set(id, observedScopeCount - 1);
                        }
                    }
                    // Absence counts are evidence counters: saturation keeps a
                    // stale entry stale without allowing signed wraparound.
                    if (state.absenceCount < MAX_COUNTER_VALUE)
                        state.absenceCount++;
                    var status = state.absenceCount == 1
                        ? ResourceObservationStatus.NotObserved : ResourceObservationStatus.PotentiallyStale;
                    var previous = inventory[index];
                    var age:Null<Float> = previous.firstRegistered != null && time != null
                        ? time - previous.firstRegistered : previous.ageSeconds;
                    if (age != null && (!finite(age) || age < 0)) age = null;
                    state.ageSeconds = age;
                    var observedElsewhere = observedScopeCountByEntry.exists(id);
                    if (observedElsewhere)
                        continue;
                    inventory[index] = copyWithLifecycle(previous, previous.firstRegistered, state.lastObserved,
                        age, status, state.absenceCount, scope);
                }
            }
        }
        activeScope = null;
        activeScopeTime = null;
        activeScopeObserved = null;
    }

    private function readTimestamp():Null<Float>
    {
        if (monotonicClock == null)
            return null;
        var value = monotonicClock();
        if (!finite(value) || (lastClockValue != null && value < lastClockValue))
            throw "ResourceRegistry: monotonic clock returned an invalid or backward timestamp";
        return value;
    }

    private function acceptTimestamp(value:Null<Float>):Void
    {
        if (value != null)
            lastClockValue = value;
    }

    private function rebuildEntryIndexes():Void
    {
        entryById = new Map();
        for (i in 0...inventory.length)
            entryById.set(entryId(inventory[i].kind, inventory[i].key), i);
    }

    private static inline function entryId(kind:ResourceKind, key:String):String
        return (kind == ResourceKind.Texture ? "t:" : "a:") + key;

    private static function copyWithLifecycle(
        item:ResourceInfo,
        first:Null<Float>,
        last:Null<Float>,
        age:Null<Float>,
        status:ResourceObservationStatus,
        absenceCount:Int,
        scope:Null<String>
    ):ResourceInfo
    {
        return new ResourceInfo(item.kind, item.key, item.source, item.width, item.height, item.bytes, item.sizeBasis,
            item.pixelFormat, item.mipmapCount, item.gpuAllocatedBytes, item.audioMetadata,
            first, last, age, status, absenceCount, scope, item.contentId);
    }

    private static inline function finite(value:Float):Bool
    {
        return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
    }
}

private class ResourceObservationState
{
    public var lastObserved:Null<Float>;
    public var ageSeconds:Null<Float>;
    public var absenceCount:Int;
    public function new(lastObserved:Null<Float>, ageSeconds:Null<Float>, absenceCount:Int)
    {
        this.lastObserved = lastObserved;
        this.ageSeconds = ageSeconds;
        this.absenceCount = absenceCount;
    }
}

private class ResourceDiagnosticCounts
{
    public var identity:Int = 0;
    public var key:Int = 0;
    public var identityConflict:Int = 0;
    public var metadataConflict:Int = 0;
    public var contentIdConflict:Int = 0;
    public function new() {}
}


typedef TextureInfo = {key:String, width:Int, height:Int, estimatedBytes:Float};
typedef AudioInfo = {key:String, bytes:Float};
