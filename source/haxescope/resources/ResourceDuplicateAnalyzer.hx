package haxescope.resources;

import haxe.Json;

/** Pure analyzer over immutable inventory and registration-diagnostic snapshots. **/
class ResourceDuplicateAnalyzer
{
    public static function analyze(
        inventory:Array<ResourceInfo>,
        diagnostics:ResourceRegistrationDiagnostics
    ):ResourceDuplicateReport
    {
        if (inventory == null) throw "ResourceDuplicateAnalyzer: inventory cannot be null";
        if (diagnostics == null) throw "ResourceDuplicateAnalyzer: diagnostics cannot be null";

        return analyzeData(inventory, diagnostics, false);
    }

    /** Analyzes only values held by a previously captured registry snapshot. **/
    public static function analyzeSnapshot(snapshot:ResourceRegistrySnapshot):ResourceDuplicateReport
    {
        if (snapshot == null) throw "ResourceDuplicateAnalyzer: snapshot cannot be null";
        // The snapshot getter supplies an owned defensive copy, which the shared
        // implementation can sort directly without making a second inventory copy.
        return analyzeData(snapshot.inventory, snapshot.registrationDiagnostics, true);
    }

    private static function analyzeData(
        inventory:Array<ResourceInfo>,
        diagnostics:ResourceRegistrationDiagnostics,
        inventoryIsOwned:Bool
    ):ResourceDuplicateReport
    {

        var findings:Array<ResourceDuplicateFinding> = [];
        for (record in diagnostics.records)
        {
var collisionFields = record.matchedByKey
    && (record.identityConflict || record.metadataConflictFields.length > 0 || record.contentIdConflict)
    ? uniqueSortedFields(record.metadataConflictFields, record.contentIdConflict)
    : record.metadataConflictFields;

findings.push(new ResourceDuplicateFinding(ResourceDuplicateClassification.RegistrationDuplicate,
    record.kind, [record.attemptedKey, record.retainedKey == null ? record.attemptedKey : record.retainedKey],
    record.matchedByIdentity, record.matchedByKey, record.identityConflict,
    record.retainedContentId == null ? record.attemptedContentId : record.retainedContentId,
    record.metadataConflictFields, record.contentIdConflict ? record.retainedContentId : null,
    record.contentIdConflict ? record.attemptedContentId : null));

if (record.matchedByKey && (record.identityConflict || record.metadataConflictFields.length > 0 || record.contentIdConflict))
{
    findings.push(new ResourceDuplicateFinding(ResourceDuplicateClassification.KeyCollision,
        record.kind, [record.retainedKey == null ? record.attemptedKey : record.retainedKey, record.attemptedKey],
        record.matchedByIdentity, record.matchedByKey, record.identityConflict,
        record.retainedContentId == null ? record.attemptedContentId : record.retainedContentId,
        collisionFields,
        record.contentIdConflict ? record.retainedContentId : null,
        record.contentIdConflict ? record.attemptedContentId : null));
}
        }

        var ordered = inventoryIsOwned ? inventory : inventory.copy();
        ordered.sort(compareInfo);
        addContentGroups(ordered, findings);
        addTextureSimilarityGroups(ordered, findings);
        addAudioSimilarityGroups(ordered, findings);
        return new ResourceDuplicateReport(diagnostics, findings);
    }

    private static function addContentGroups(items:Array<ResourceInfo>, out:Array<ResourceDuplicateFinding>):Void
    {
        var groups:Map<String, Array<ResourceInfo>> = new Map();
        for (item in items)
        {
            if (item.contentId == null || item.contentId.namespace.length == 0 || item.contentId.value.length == 0)
                continue;
            var id = Std.string(item.kind) + "|" + item.contentId.namespace.length + ":" + item.contentId.namespace
                + "|" + item.contentId.value.length + ":" + item.contentId.value;
            var group = groups.get(id);
            if (group == null) { group = []; groups.set(id, group); }
            group.push(item);
        }
        var groupKeys:Array<String> = [];
        for (key in groups.keys()) groupKeys.push(key);
        groupKeys.sort(Reflect.compare);
        for (groupKey in groupKeys)
        {
            var group = groups.get(groupKey);
            if (group.length < 2) continue;
            var distinctKeys:Map<String, Bool> = new Map();
            var keys:Array<String> = [];
            for (item in group)
                if (!distinctKeys.exists(item.key))
                {
                    distinctKeys.set(item.key, true);
                    keys.push(item.key);
                }
            if (keys.length < 2) continue;
            var first = group[0];
            out.push(new ResourceDuplicateFinding(ResourceDuplicateClassification.ContentDuplicate,
                first.kind, keys, false, false, false, first.contentId, ["callerContentId"]));
        }
    }

    private static function addTextureSimilarityGroups(items:Array<ResourceInfo>, out:Array<ResourceDuplicateFinding>):Void
    {
        var groups:Map<String, Array<ResourceInfo>> = new Map();
        for (item in items)
        {
            if (item.kind != ResourceKind.Texture || item.width == null || item.height == null
                || item.width <= 0 || item.height <= 0) continue;
            // Dimensions are a similarity signal only. Missing pixel format is not an equality signal.
            var signature = item.width + "x" + item.height;
            var group = groups.get(signature);
            if (group == null) { group = []; groups.set(signature, group); }
            group.push(item);
        }
        emitSimilarities(groups, ResourceKind.Texture, ["width", "height"], out);
    }

    private static function addAudioSimilarityGroups(items:Array<ResourceInfo>, out:Array<ResourceDuplicateFinding>):Void
    {
        var groups:Map<String, Array<ResourceInfo>> = new Map();
        for (item in items)
        {
            if (item.kind != ResourceKind.Audio || item.audioMetadata == null) continue;
            var a = item.audioMetadata;
            var fields:Array<String> = [];
            var values:Array<String> = [];
            if (a.sampleRateHz != null) { fields.push("sampleRateHz"); values.push(Std.string(a.sampleRateHz)); }
            if (a.channelCount != null) { fields.push("channelCount"); values.push(Std.string(a.channelCount)); }
            if (a.bitsPerSample != null) { fields.push("bitsPerSample"); values.push(Std.string(a.bitsPerSample)); }
            if (a.frameCount != null) { fields.push("frameCount"); values.push(Std.string(a.frameCount)); }
            if (a.durationSeconds != null) { fields.push("durationSeconds"); values.push(Std.string(a.durationSeconds)); }
            if (a.encoding != null) { fields.push("encoding"); values.push(a.encoding); }
            if (fields.length < 2) continue;
            var signature = Json.stringify([fields, values]);
            var group = groups.get(signature);
            if (group == null) { group = []; groups.set(signature, group); }
            group.push(item);
        }
        var signatures:Array<String> = [];
        for (signature in groups.keys()) signatures.push(signature);
        signatures.sort(Reflect.compare);
        for (signature in signatures)
        {
            var group = groups.get(signature);
            var keys = distinctKeys(group);
            if (keys.length < 2) continue;
            var a = group[0].audioMetadata;
            var evidence:Array<String> = [];
            if (a.sampleRateHz != null) evidence.push("sampleRateHz");
            if (a.channelCount != null) evidence.push("channelCount");
            if (a.bitsPerSample != null) evidence.push("bitsPerSample");
            if (a.frameCount != null) evidence.push("frameCount");
            if (a.durationSeconds != null) evidence.push("durationSeconds");
            if (a.encoding != null) evidence.push("encoding");
            out.push(new ResourceDuplicateFinding(ResourceDuplicateClassification.SimilarityGroup,
                ResourceKind.Audio, keys, false, false, false, null, evidence));
        }
    }

    private static function emitSimilarities(
        groups:Map<String, Array<ResourceInfo>>,
        kind:ResourceKind,
        evidence:Array<String>,
        out:Array<ResourceDuplicateFinding>
    ):Void
    {
        var signatures:Array<String> = [];
        for (signature in groups.keys()) signatures.push(signature);
        signatures.sort(Reflect.compare);
        for (signature in signatures)
        {
            var group = groups.get(signature);
            var keys = distinctKeys(group);
            if (keys.length < 2) continue;
            out.push(new ResourceDuplicateFinding(ResourceDuplicateClassification.SimilarityGroup,
                kind, keys, false, false, false, null, evidence));
        }
    }

    private static function distinctKeys(group:Array<ResourceInfo>):Array<String>
    {
        var seen:Map<String, Bool> = new Map();
        var keys:Array<String> = [];
        for (item in group)
            if (!seen.exists(item.key))
            {
                seen.set(item.key, true);
                keys.push(item.key);
            }
        return keys;
    }

    private static function uniqueSortedFields(fields:Array<String>, includeContentId:Bool):Array<String>
    {
        var seen:Map<String, Bool> = new Map();
        var result:Array<String> = [];
        for (field in fields)
            if (!seen.exists(field))
            {
                seen.set(field, true);
                result.push(field);
            }
        if (includeContentId && !seen.exists("contentId"))
            result.push("contentId");
        result.sort(Reflect.compare);
        return result;
    }

    private static function compareInfo(a:ResourceInfo, b:ResourceInfo):Int
    {
        var kind = Reflect.compare(Std.string(a.kind), Std.string(b.kind));
        return kind != 0 ? kind : Reflect.compare(a.key, b.key);
    }
}
