package haxescope.resources;

import haxe.Json;

/** Immutable, opt-in combined report derived from one captured resource snapshot. **/
class ResourceReport
{
    public final snapshot:ResourceRegistrySnapshot;
    public final duplicates:ResourceDuplicateReport;

    public function new(snapshot:ResourceRegistrySnapshot)
    {
        if (snapshot == null) throw "ResourceReport: snapshot cannot be null";
        this.snapshot = snapshot;
        duplicates = ResourceDuplicateAnalyzer.analyzeSnapshot(snapshot);
    }

    /** Serializes only captured snapshot data; it never queries a live registry. **/
    public function toJson(pretty:Bool = false):String
    {
        var inventory = snapshot.inventory;
        var scopes = snapshot.scopeLifecycles;
        var scopesByEntry:Map<String, Array<ResourceScopeLifecycle>> = new Map();
        for (scope in scopes)
        {
            var id = entryId(scope.kind, scope.key);
            var grouped = scopesByEntry.get(id);
            if (grouped == null)
            {
                grouped = [];
                scopesByEntry.set(id, grouped);
            }
            grouped.push(scope);
        }

        var textures:Array<Dynamic> = [];
        var audio:Array<Dynamic> = [];
        for (item in inventory)
        {
            var row = resourceRow(item, scopesByEntry.get(entryId(item.kind, item.key)));
            if (item.kind == ResourceKind.Texture)
                textures.push(row);
            else
                audio.push(row);
        }

        var diagnosticData = diagnosticsData(snapshot.registrationDiagnostics);
        var duplicateData = duplicateFindingsData(duplicates.findings);
        var data:Dynamic = {
            textureCount: snapshot.textureCount,
            estimatedTextureBytes: snapshot.textureBytesAvailable ? finiteOrNull(snapshot.textureBytes) : null,
            textureBytesAvailable: snapshot.textureBytesAvailable,
            textures: textures,
            audioCount: snapshot.audioCount,
            audio: audio,
            estimatedAudioBytes: snapshot.audioBytesAvailable ? finiteOrNull(snapshot.audioBytes) : null,
            audioBytesAvailable: snapshot.audioBytesAvailable,
            decodedAudioBufferBytes: finiteOrNull(snapshot.decodedAudioBufferBytes),
            decodedAudioBufferBytesAvailable: Math.isFinite(snapshot.decodedAudioBufferBytes),
            callerReportedAudioBytes: finiteOrNull(snapshot.callerReportedAudioBytes),
            callerReportedAudioBytesAvailable: Math.isFinite(snapshot.callerReportedAudioBytes),
            unmeasuredAudio: snapshot.unmeasuredAudio,
            registrationDiagnostics: diagnosticData,
            duplicates: { findings: duplicateData }
        };
        return Json.stringify(data, null, pretty ? "  " : null);
    }

    private static function resourceRow(
        item:ResourceInfo,
        scopeEntries:Array<ResourceScopeLifecycle>
    ):Dynamic
    {
        var lifecycleScopes:Array<Dynamic> = [];
        if (scopeEntries != null)
            for (scope in scopeEntries)
                lifecycleScopes.push({
                    scope: scope.scope,
                    firstRegistered: finiteOrNull(scope.firstRegistered),
                    lastObserved: finiteOrNull(scope.lastObserved),
                    ageSeconds: finiteOrNull(scope.ageSeconds),
                    observationStatus: Std.string(scope.observationStatus),
                    consecutiveAbsentScans: scope.consecutiveAbsentScans
                });

        var lifecycle:Dynamic = {
            firstRegistered: finiteOrNull(item.firstRegistered),
            lastObserved: finiteOrNull(item.lastObserved),
            ageSeconds: finiteOrNull(item.ageSeconds),
            observationStatus: Std.string(item.observationStatus),
            consecutiveAbsentScans: item.consecutiveAbsentScans,
            observationScope: item.observationScope,
            scopes: lifecycleScopes
        };

        var contentId:Dynamic = item.contentId == null ? null : {
            namespace: item.contentId.namespace,
            value: item.contentId.value
        };

        if (item.kind == ResourceKind.Texture)
            return {
                kind: Std.string(item.kind),
                key: item.key,
                source: item.source,
                width: item.width,
                height: item.height,
                pixelFormat: item.pixelFormat == null ? null : Std.string(item.pixelFormat),
                estimatedPixelBytes: finiteOrNull(item.bytes),
                sizeBasis: Std.string(item.sizeBasis),
                mipmapCount: item.mipmapCount,
                gpuAllocatedBytes: finiteOrNull(item.gpuAllocatedBytes),
                contentId: contentId,
                lifecycle: lifecycle
            };

        var metadata = item.audioMetadata;
        return {
            kind: Std.string(item.kind),
            key: item.key,
            source: item.source,
            bytes: finiteOrNull(item.bytes),
            sizeBasis: Std.string(item.sizeBasis),
            sampleRateHz: metadata == null ? null : metadata.sampleRateHz,
            channelCount: metadata == null ? null : metadata.channelCount,
            bitsPerSample: metadata == null ? null : metadata.bitsPerSample,
            frameCount: metadata == null ? null : finiteOrNull(metadata.frameCount),
            durationSeconds: metadata == null ? null : finiteOrNull(metadata.durationSeconds),
            encoding: metadata == null ? null : metadata.encoding,
            metadataProvenance: metadata == null ? null : {
                sampleRateHz: Std.string(metadata.sampleRateProvenance),
                channelCount: Std.string(metadata.channelCountProvenance),
                bitsPerSample: Std.string(metadata.bitsPerSampleProvenance),
                frameCount: Std.string(metadata.frameCountProvenance),
                durationSeconds: Std.string(metadata.durationProvenance),
                encoding: Std.string(metadata.encodingProvenance)
            },
            contentId: contentId,
            lifecycle: lifecycle
        };
    }

    private static function diagnosticsData(d:ResourceRegistrationDiagnostics):Dynamic
    {
        var records:Array<Dynamic> = [];
        for (record in d.records)
            records.push({
                kind: Std.string(record.kind),
                attemptedKey: record.attemptedKey,
                retainedKey: record.retainedKey,
                matchedByIdentity: record.matchedByIdentity,
                matchedByKey: record.matchedByKey,
                identityConflict: record.identityConflict,
                contentIdConflict: record.contentIdConflict,
                retainedContentId: contentIdData(record.retainedContentId),
                attemptedContentId: contentIdData(record.attemptedContentId),
                metadataConflictFields: record.metadataConflictFields
            });
        return {
            identityDuplicateAttempts: d.identityDuplicateAttempts,
            keyDuplicateAttempts: d.keyDuplicateAttempts,
            identityConflictAttempts: d.identityConflictAttempts,
            metadataConflictAttempts: d.metadataConflictAttempts,
            contentIdConflictAttempts: d.contentIdConflictAttempts,
            detailedRecordsTruncated: d.detailedRecordsTruncated,
            records: records
        };
    }

    private static function duplicateFindingsData(findings:Array<ResourceDuplicateFinding>):Array<Dynamic>
    {
        var result:Array<Dynamic> = [];
        for (finding in findings)
        {
            var jsonFinding:Dynamic = {
                classification: Std.string(finding.classification),
                kind: Std.string(finding.kind),
                keys: finding.keys,
                matchedByIdentity: finding.matchedByIdentity,
                matchedByKey: finding.matchedByKey,
                identityConflict: finding.identityConflict,
                contentId: contentIdData(finding.contentId),
                evidence: finding.evidence
            };
            if (finding.retainedContentId != null && finding.attemptedContentId != null)
            {
                Reflect.setField(jsonFinding, "retainedContentId", contentIdData(finding.retainedContentId));
                Reflect.setField(jsonFinding, "attemptedContentId", contentIdData(finding.attemptedContentId));
            }
            result.push(jsonFinding);
        }
        return result;
    }

    private static function contentIdData(id:Null<ResourceContentId>):Dynamic
    {
        return id == null ? null : { namespace: id.namespace, value: id.value };
    }

    private static inline function entryId(kind:ResourceKind, key:String):String
    {
        return Std.string(kind) + ":" + key.length + ":" + key;
    }

    private static inline function finiteOrNull(value:Null<Float>):Null<Float>
    {
        return value == null || !Math.isFinite(value) ? null : value;
    }
}
