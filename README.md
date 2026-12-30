# HaxeScope

Lightweight, framework-independent memory and runtime profiling for Haxe.
Tested with Haxe 4.2.5 and hxcpp 4.3.2.

## Install

### Published package

Once HaxeScope is published to Haxelib:

    haxelib install haxescope

### Local development

To use a local checkout:

    haxelib dev haxescope <path-to-HaxeScope>

For Lime/OpenFL projects, add the following to `Project.xml`:

    <haxelib name="haxescope" />

## Core

Create one `Timeline` for the monitoring session and call `update()` once per
frame. The configured interval controls the sampling cadence.

```haxe
var timeline = new haxescope.core.Timeline(600, 0.5); // 600 samples, every 0.5 s
timeline.update();                                    // call every frame
var peak = timeline.statistics.processRam.getMax();   // bytes, null if unavailable
haxescope.reports.MemoryReport.saveJson(timeline, "memory.json");
haxescope.reports.MemoryReport.saveCsv(timeline, "memory.csv");
```

Statistics summarize the samples collected so far. A metric that is unavailable
on the current platform or runtime returns `null`; it is not represented as zero.

`MemoryProfiler` keeps working as before. `ObjectTracker` and `AllocationTracker`
(package `haxescope.tracking`) count only what you instrument.

## Snapshot comparison

Capture two snapshots from the same timeline and compare them:

```haxe
var before = timeline.snapshot();
// ... collect more samples ...
var after = timeline.snapshot();
var comparison = haxescope.core.SnapshotComparison.compare(before, after);
var processRamChange = comparison.processRam.absoluteBytes; // Null<Float>, bytes
```

`absoluteBytes` represents the absolute change between the two snapshots,
not the total process memory usage.

Unavailable metrics produce null absolute and percentage differences. A zero
baseline has a valid absolute difference and a null percentage. Elapsed time is
available only for finite, nondecreasing timestamps from the same Timeline
session.

All computed comparison fields must be finite or null. Original snapshot
references preserve their source values unchanged, including invalid timestamps.

## Export formats

`MemoryReport` generates JSON and CSV reports on demand. Report generation
is not intended to run every frame.

### Resource reports

Resource reports provide independent JSON exports and do not modify
the existing `MemoryReport` JSON or CSV formats.

#### ResourceReport

`ResourceReport` is constructed from a captured `ResourceRegistrySnapshot`.
It derives duplicate findings from that snapshot and serializes only
captured data.

Its JSON output includes:

- Texture and audio inventory entries.
- Resource size estimates and availability indicators.
- Resource lifecycle information, including per-scope observations.
- Registration diagnostics and duplicate findings.

Unavailable or non-finite numeric values are represented as `null`
where applicable.

#### ResourceDuplicateReport

`ResourceDuplicateReport` provides an independent JSON representation
of registration diagnostics and duplicate findings.

Its findings are defensively copied and sorted deterministically.
The JSON output includes diagnostic counters, truncation status,
duplicate classifications, resource keys, matching information,
content identifiers, and evidence.

Both reports support optional pretty-printed JSON output through
their `toJson(pretty)` methods.

### CSV

CSV contains one row per stored Timeline sample, with the following columns
in this exact order:

    time_s,process_ram,private_bytes,heap_used,heap_reserved,heap_current

Unavailable metric values are represented by empty cells, not zero.

### JSON

JSON includes session duration, sample counts, and statistical summaries
for the available Timeline metrics. Each metric summary contains
`current`, `min`, `peak`, `average`, and `delta`.

Unavailable values are represented by `null`.

`sessionSeconds` is read from the Timeline when the report is generated,
so it can change between exports during an active session.

When a `ResourceRegistry` is supplied, the JSON report also includes
resource totals, texture and audio inventory entries, and lifecycle
metadata. Resource rows preserve inventory registration order.

## Overlay (OpenFL)

```haxe
var overlay = new haxescope.ui.ProfilerOverlay();
overlay.y = 30;
addChild(overlay); // e.g. in Main
```

Add the overlay from an OpenFL display container, such as your main application
class. The overlay is positioned relative to its parent.

## Textures and audio

HaxeScope can collect resource metadata from Lime, OpenFL, and Flixel caches,
and can also track resources registered by your own code.

```haxe
var resources = new haxescope.resources.ResourceRegistry();
haxescope.adapters.OpenFLResources.observe(resources);  // complete OpenFL asset-cache observation
// A separate call tracks the Flixel cache in its own scope:
haxescope.adapters.FlixelResources.observe(resources);
// Your own maps: OpenFLResources.addBitmapData(...) / addSound(...)
var inventory = resources.getInventory(); // on-demand defensive metadata snapshot
```

### Inventory and lifecycle observation

Call `resources.clear()` before starting a fresh non-lifecycle inventory. Repeated scoped
`observe()` passes intentionally retain entries so they can report cache absences.
Inventory entries contain keys and metadata only; they do not retain resource objects.
Lifecycle timestamps are HaxeScope observation times from an optional injected monotonic
clock; without one, timestamps and age are null. `registry.observe("openfl", callback)`
declares a complete observation of one cache scope. Its callback must return `true` only after
the entire scope was scanned; exceptions or a `false` result preserve positive observations
but do not mark entries absent. The first completed absence is `NotObserved`; later
consecutive completed absences are `PotentiallyStale`. A reappearance resets that scope's
absence count. Scopes are tracked independently, and a failed or partial callback never
marks entries absent. Use `getScopeLifecycles(kind, key)` to inspect each scope for one entry;
JSON resource rows include the same sorted summaries in `lifecycle.scopes`. The legacy
`ResourceInfo` lifecycle fields project one scope: an observed scope is kept visible when a
different scope is absent, and otherwise the latest completed absence is shown. The clock must
return finite, nondecreasing values; equal values are valid, while invalid or backward readings
throw before the related operation changes registry state. `clear()` resets inventory and scope
history but preserves the registry's clock baseline; use a new registry if a new clock epoch is
needed. `ageSeconds` is the age at the latest lifecycle update, not a continuously advancing value.

### Adapter collection and identity deduplication

For Lime, OpenFL, and Flixel caches, the adapters provide `observe(registry)` helpers that
declare their corresponding scope. Their existing `collect(registry)` helpers remain available
for collection without lifecycle absence tracking. A default-constructed registry has no clock;
pass a caller-provided monotonic clock to `new ResourceRegistry(clock)` to obtain timestamps.
Each `observe()` call is also one identity-deduplication session, matching `collect()` semantics.
To deduplicate shared identities across several adapters in one pass, call their `collect()`
methods inside one `registry.observe("combined", callback)` and return `true` after all caches
have been scanned; that combined pass is tracked as one scope. The registry retains resource
identities only until the pass ends, then releases those temporary references.

### Removal and resource-size semantics

`removeTexture()` and `removeAudio()` remove metadata and totals from this registry only. They
return `false` for unknown stored keys and reject removal of a present entry during an active
identity session. End the session first; identities remain deduplicated for the full session.
Cache absence, registry removal, framework disposal, and actual memory release are separate
facts: HaxeScope does not own resources and does not claim that an absent or removed entry
was disposed or freed. Adapter collection is explicit and does not inspect active playback.
Texture bytes are pixel-size estimates and do not measure GPU VRAM. `addAudio()` records
caller-reported bytes; adapter buffer byte lengths are registered as decoded audio buffer
bytes. Both contribute to the compatible `audioBytes` aggregate, while inventory entries
keep their separate size basis and the JSON report separates those totals. Unavailable
audio sizes are represented by a null inventory byte count. When deduplication keeps an
entry, its source label is from the first successful registration.

### Duplicate registration diagnostics

Duplicate diagnostics are available explicitly through
`registry.getRegistrationDiagnostics()` and analysis is separate from accounting:

```haxe
ResourceDuplicateAnalyzer.analyze(
    registry.getInventory(),
    registry.getRegistrationDiagnostics()
);
```

Registration diagnostics count key and session-identity suppression attempts and keep a bounded
detail list (default capacity 256; configure the optional trailing registry constructor argument).
They retain keys and immutable metadata only, never resource objects. Removing an entry clears
its current diagnostic counters and detail records; `clear()` resets all diagnostics. The
truncation flag remains set until `clear()` if detail records were omitted. Diagnostic counters
saturate at the maximum non-negative Haxe `Int` value and never wrap; aggregate counters use the
same saturation rule. Unlinked alias tombstones are retained in first-seen order up to 256 keys
between collection sessions; active-session alias history is exact and is retired at session end.
When an older tombstone is evicted, its diagnostic counts are folded into fixed-size aggregate
counters, so totals remain intact while that key becomes reusable. Removing a retained unlinked
alias clears its per-key history and tombstone, while still returning `false` when no inventory
entry was removed. Counts already folded into retired aggregates remain cumulative until `clear()`.

### Content IDs and duplicate reports

Callers may attach a `ResourceContentId(namespace, value)` to a texture or audio registration.
The identifier is caller-attested and exact: HaxeScope does not hash resources. Matching IDs
in the same resource kind and namespace produce confirmed content-duplicate findings. Different
namespaces never match, and missing IDs cannot establish content equality. A confirmed finding
also requires at least two distinct registry keys; repeated inventory rows with the same key do
not establish duplication. Conflicting IDs for one deduplicated key are reported as registration
metadata conflicts. Similarity findings use only established metadata and are kept separate from
content duplicates; matching dimensions, formats, byte counts, or audio profiles alone never
confirm identical content. Duplicate reports serialize independently with
`ResourceDuplicateReport.toJson()` and do not alter `MemoryReport`'s existing JSON output.
When a content-ID conflict is present, the opt-in report includes both the retained and attempted
caller-attested identifiers, including their namespaces; neither is a HaxeScope-computed hash.

### Decoded audio metadata

Decoded audio entries may also include sample rate, channel count, and bits per sample
copied from the decoded Lime buffer. Frame count and duration are derived only when the
decoded byte length and those values establish a whole frame count and valid timing.
Metadata fields include per-field provenance; unavailable values serialize as null. Encoding
is left unavailable unless an adapter can establish it, and the current adapters do not.
Metadata created manually defaults to `CallerSupplied` provenance.

Decoded CPU buffer bytes are not compressed source size, active playback buffers, framework
wrapper overhead, or audio-device memory. The registry does not inspect active playback.

### Texture metadata and estimates

Texture inventory entries expose dimensions, an optional Lime CPU pixel-buffer format,
and an estimated pixel-storage byte count. Lime's `RGBA32`, `BGRA32`, and `ARGB32`
formats establish four bytes per pixel. OpenFL and Flixel use that backing Lime format
when available. An unknown format is `Unavailable` or `Other`; it does not imply four
bytes per pixel. With no format metadata, the legacy `addTexture()` argument remains a
caller-supplied `bytesPerPixel` estimate, labeled `CallerSuppliedPixelEstimate`.
Mipmap counts and GPU allocated bytes are null because these adapters do not establish
those values. Estimates do not measure GPU texture allocation or VRAM. If a valid
estimate would overflow the aggregate, `textureBytesAvailable` becomes false until
`clear()` and JSON writes `estimatedTextureBytes: null`; it does not saturate the total.

## Platform support

| Metric | Windows | Linux | Other C++ | Non-C++ |
|---|---|---|---|---|
| Process RAM | yes | yes | unavailable | unavailable |
| Private Bytes | yes | unavailable | unavailable | unavailable |
| Haxe heap | yes | yes | yes | unavailable |

Implement `MemoryProvider` to add a platform and pass it to `Timeline`.

## Limits

- Peaks are the highest **sampled** values; short spikes between samples are missed.
- Private Bytes is Windows committed private process memory. It is unavailable on other targets.
- Heap "used" is the hxcpp value from the last collection; "current" includes garbage.
- Texture sizes are estimates, not GPU memory. Audio byte totals preserve both caller-reported
  and decoded buffer values; decoded CPU payload bytes do not measure playback or device memory.
  If adding a valid audio size overflows the aggregate, that aggregate stays unavailable after
  entries are removed; `clear()` is the operation that restores aggregate availability. Individual
  retained entries and the decoded/caller-reported breakdowns continue to reflect registrations.
- `AllocationTracker` and `ObjectTracker` accumulate byte values with `Float` arithmetic.
  Finite totals are not guaranteed to be exact integer-byte counts at arbitrary magnitudes:
  a small increment can be lost when added to a sufficiently large total. `ObjectTracker`
  live-byte totals can also reflect accumulated floating-point rounding after releases.

## Tests

    haxe -cp source -cp tests -main CoreTest -cpp build/core
    build\core\CoreTest.exe
    haxe -cp source -cp tests -main CoreTest --interp
