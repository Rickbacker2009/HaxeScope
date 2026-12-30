package haxescope.resources;

import haxe.Json;

/** Immutable duplicate-analysis report with defensive-copy finding access. **/
class ResourceDuplicateReport
{
    public final registrationDiagnostics:ResourceRegistrationDiagnostics;
    private final reportFindings:Array<ResourceDuplicateFinding>;

    public var findings(get, never):Array<ResourceDuplicateFinding>;
    private function get_findings():Array<ResourceDuplicateFinding> return reportFindings.copy();

    public function new(diagnostics:ResourceRegistrationDiagnostics, findings:Array<ResourceDuplicateFinding>)
    {
        registrationDiagnostics = diagnostics;
        reportFindings = findings.copy();
        reportFindings.sort(compareFindings);
    }

    /** Independent opt-in serialization; MemoryReport's existing JSON remains unchanged. **/
    public function toJson(pretty:Bool = false):String
    {
        var jsonFindings:Array<Dynamic> = [];
        for (finding in reportFindings)
        {
            var id:Dynamic = finding.contentId == null ? null : {
                namespace: finding.contentId.namespace,
                value: finding.contentId.value
            };
            var jsonFinding:Dynamic = {
                classification: Std.string(finding.classification),
                kind: Std.string(finding.kind),
                keys: finding.keys,
                matchedByIdentity: finding.matchedByIdentity,
                matchedByKey: finding.matchedByKey,
                identityConflict: finding.identityConflict,
                contentId: id,
                evidence: finding.evidence
            };
            if (finding.retainedContentId != null && finding.attemptedContentId != null)
            {
                Reflect.setField(jsonFinding, "retainedContentId", {
                    namespace: finding.retainedContentId.namespace,
                    value: finding.retainedContentId.value
                });
                Reflect.setField(jsonFinding, "attemptedContentId", {
                    namespace: finding.attemptedContentId.namespace,
                    value: finding.attemptedContentId.value
                });
            }
            jsonFindings.push(jsonFinding);
        }
        var d = registrationDiagnostics;
        return Json.stringify({
            registrationDiagnostics: {
                identityDuplicateAttempts: d.identityDuplicateAttempts,
                keyDuplicateAttempts: d.keyDuplicateAttempts,
                identityConflictAttempts: d.identityConflictAttempts,
                metadataConflictAttempts: d.metadataConflictAttempts,
                contentIdConflictAttempts: d.contentIdConflictAttempts,
                detailedRecordsTruncated: d.detailedRecordsTruncated
            },
            findings: jsonFindings
        }, null, pretty ? "  " : null);
    }

    private static function compareFindings(a:ResourceDuplicateFinding, b:ResourceDuplicateFinding):Int
    {
        var byClass = Reflect.compare(Std.string(a.classification), Std.string(b.classification));
        if (byClass != 0) return byClass;
        var byKind = Reflect.compare(Std.string(a.kind), Std.string(b.kind));
        if (byKind != 0) return byKind;
        // The report is allowed to compare immutable backing arrays directly.
        // Public getters remain defensive, but sorting does not copy these arrays
        // once per comparator invocation.
        var ak = a.findingKeys;
        var bk = b.findingKeys;
        var count = ak.length < bk.length ? ak.length : bk.length;
        for (i in 0...count)
        {
            var order = Reflect.compare(ak[i], bk[i]);
            if (order != 0) return order;
        }
        var byLength = Reflect.compare(ak.length, bk.length);
        if (byLength != 0) return byLength;
        var byIdentity = Reflect.compare(a.matchedByIdentity ? 1 : 0, b.matchedByIdentity ? 1 : 0);
        if (byIdentity != 0) return byIdentity;
        var byKey = Reflect.compare(a.matchedByKey ? 1 : 0, b.matchedByKey ? 1 : 0);
        if (byKey != 0) return byKey;
        var byConflict = Reflect.compare(a.identityConflict ? 1 : 0, b.identityConflict ? 1 : 0);
        if (byConflict != 0) return byConflict;
        var byContentId = compareContentId(a.contentId, b.contentId);
        if (byContentId != 0) return byContentId;
        var byRetainedId = compareContentId(a.retainedContentId, b.retainedContentId);
        if (byRetainedId != 0) return byRetainedId;
        var byAttemptedId = compareContentId(a.attemptedContentId, b.attemptedContentId);
        if (byAttemptedId != 0) return byAttemptedId;
        var ae = a.evidenceFields;
        var be = b.evidenceFields;
        var evidenceCount = ae.length < be.length ? ae.length : be.length;
        for (i in 0...evidenceCount)
        {
            var evidenceOrder = Reflect.compare(ae[i], be[i]);
            if (evidenceOrder != 0) return evidenceOrder;
        }
        return Reflect.compare(ae.length, be.length);
    }

    private static function compareContentId(a:Null<ResourceContentId>, b:Null<ResourceContentId>):Int
    {
        if (a == null) return b == null ? 0 : -1;
        if (b == null) return 1;
        var namespace = Reflect.compare(a.namespace, b.namespace);
        return namespace != 0 ? namespace : Reflect.compare(a.value, b.value);
    }
}
