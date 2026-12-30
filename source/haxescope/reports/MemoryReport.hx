package haxescope.reports;

import haxescope.core.Timeline;
import haxescope.resources.ResourceInfo;
import haxescope.resources.ResourceKind;
import haxescope.resources.ResourceRegistry;
import haxescope.resources.ResourceScopeLifecycle;
import haxescope.stats.MetricStats;

/** Builds JSON and CSV from a timeline. Meant to be called on demand, not per frame. **/
class MemoryReport
{
    /** Unavailable values are written as null. All sizes are bytes. **/
    public static function toJson(timeline:Timeline, ?resources:ResourceRegistry, ?space:String = "  "):String
    {
        var stats = timeline.statistics;
        var data:Dynamic = {
            sessionSeconds: timeline.getElapsed(),
            totalSamples: stats.sampleCount,
            storedSamples: timeline.getCount(),
            processRam: summary(stats.processRam),
            privateBytes: summary(stats.privateBytes),
            heapUsed: summary(stats.heapUsed),
            heapReserved: summary(stats.heapReserved),
            heapCurrent: summary(stats.heapCurrent),
            sampleInterval: summary(stats.interval)
        };

        if (resources != null)
        {
            // Capture inventory and all lifecycle summaries once. Report generation remains
            // explicitly on-demand and preserves inventory registration order.
            var inventory = resources.getInventory();
            var lifecycles = resources.getAllScopeLifecycles();
            var lifecycleByEntry = lifecycleLookup(lifecycles);
            var textures:Array<Dynamic> = [];
            var audio:Array<Dynamic> = [];
            for (item in inventory)
            {
                var entryLifecycles = lifecycleByEntry.get(resourceEntryId(item.kind, item.key));
                if (item.kind == ResourceKind.Texture)
                    textures.push(textureRow(item, entryLifecycles));
                else
                    audio.push(audioRow(item, entryLifecycles));
            }

            data.resources = {
                textureCount: resources.getTextureCount(),
                estimatedTextureBytes: resources.textureBytesAvailable ? resources.textureBytes : null,
                textureBytesAvailable: resources.textureBytesAvailable,
                textures: textures,
                audioCount: resources.getAudioCount(),
                audio: audio,
                estimatedAudioBytes: resources.audioBytes,
                unmeasuredAudio: resources.unmeasuredAudio,
                decodedAudioBufferBytes: resources.decodedAudioBufferBytes,
                callerReportedAudioBytes: resources.callerReportedAudioBytes,
                textureBytesBasis: "estimated pixel storage; caller-supplied bytesPerPixel or established 32-bit format; not GPU VRAM",
                audioBytesBasis: "decodedAudioBufferBytes and callerReportedAudioBytes are separate; estimatedAudioBytes retains its legacy aggregate meaning"
            };
        }

        return haxe.Json.stringify(data, null, space);
    }

    /** One row per stored sample. Unavailable values are empty cells. **/
    public static function toCsv(timeline:Timeline):String
    {
        var out = new StringBuf();
        out.add("time_s,process_ram,private_bytes,heap_used,heap_reserved,heap_current\n");

        for (i in 0...timeline.getCount())
        {
            out.add(timeline.getTime(i));
            addCell(out, timeline.getProcessRam(i));
            addCell(out, timeline.getPrivateBytes(i));
            addCell(out, timeline.getHeapUsed(i));
            addCell(out, timeline.getHeapReserved(i));
            addCell(out, timeline.getHeapCurrent(i));
            out.add("\n");
        }

        return out.toString();
    }

    #if sys
    public static function saveJson(timeline:Timeline, path:String, ?resources:ResourceRegistry):Void
    {
        sys.io.File.saveContent(path, toJson(timeline, resources));
    }

    public static function saveCsv(timeline:Timeline, path:String):Void
    {
        sys.io.File.saveContent(path, toCsv(timeline));
    }
    #end

    private static function addCell(out:StringBuf, value:Float):Void
    {
        out.add(",");
        if (value >= 0)
            out.add(value);
    }

    private static function summary(stats:MetricStats):Dynamic
    {
        return {
            current: stats.getLast(),
            min: stats.getMin(),
            peak: stats.getMax(),
            average: stats.getAverage(),
            delta: stats.getDelta()
        };
    }

    private static function lifecycleLookup(lifecycles:Array<ResourceScopeLifecycle>):Map<String, Array<ResourceScopeLifecycle>>
    {
        var result:Map<String, Array<ResourceScopeLifecycle>> = new Map();
        for (summary in lifecycles)
        {
            var id = resourceEntryId(summary.kind, summary.key);
            var entries = result.get(id);
            if (entries == null)
            {
                entries = [];
                result.set(id, entries);
            }
            entries.push(summary);
        }
        return result;
    }

    private static function textureRow(item:ResourceInfo, scopes:Null<Array<ResourceScopeLifecycle>>):Dynamic
    {
        return {
            key: item.key,
            source: item.source,
            width: item.width,
            height: item.height,
            pixelFormat: item.pixelFormat == null ? null : Std.string(item.pixelFormat),
            estimatedPixelBytes: item.bytes,
            sizeBasis: Std.string(item.sizeBasis),
            mipmapCount: item.mipmapCount,
            gpuAllocatedBytes: item.gpuAllocatedBytes,
            lifecycle: lifecycleRow(item, scopes)
        };
    }

    private static function audioRow(item:ResourceInfo, scopes:Null<Array<ResourceScopeLifecycle>>):Dynamic
    {
        var metadata = item.audioMetadata;
        return {
            key: item.key,
            source: item.source,
            bytes: item.bytes,
            sizeBasis: Std.string(item.sizeBasis),
            sampleRateHz: metadata == null ? null : metadata.sampleRateHz,
            channelCount: metadata == null ? null : metadata.channelCount,
            bitsPerSample: metadata == null ? null : metadata.bitsPerSample,
            frameCount: metadata == null ? null : metadata.frameCount,
            durationSeconds: metadata == null ? null : metadata.durationSeconds,
            encoding: metadata == null ? null : metadata.encoding,
            lifecycle: lifecycleRow(item, scopes),
            metadataProvenance: metadata == null ? null : {
                sampleRateHz: Std.string(metadata.sampleRateProvenance),
                channelCount: Std.string(metadata.channelCountProvenance),
                bitsPerSample: Std.string(metadata.bitsPerSampleProvenance),
                frameCount: Std.string(metadata.frameCountProvenance),
                durationSeconds: Std.string(metadata.durationProvenance),
                encoding: Std.string(metadata.encodingProvenance)
            }
        };
    }

    private static function lifecycleRow(
        item:ResourceInfo,
        scopeLifecycles:Null<Array<ResourceScopeLifecycle>>
    ):Dynamic
    {
        var scopes:Array<Dynamic> = [];
        if (scopeLifecycles != null)
            for (scope in scopeLifecycles)
                scopes.push({
                    scope: scope.scope,
                    firstRegistered: scope.firstRegistered,
                    lastObserved: scope.lastObserved,
                    ageSeconds: scope.ageSeconds,
                    observationStatus: Std.string(scope.observationStatus),
                    consecutiveAbsentScans: scope.consecutiveAbsentScans
                });
        return {
            firstRegistered: item.firstRegistered,
            lastObserved: item.lastObserved,
            ageSeconds: item.ageSeconds,
            observationStatus: Std.string(item.observationStatus),
            consecutiveAbsentScans: item.consecutiveAbsentScans,
            observationScope: item.observationScope,
            scopes: scopes
        };
    }

    private static inline function resourceEntryId(kind:ResourceKind, key:String):String
        return (kind == ResourceKind.Texture ? "t:" : "a:") + key;
}
