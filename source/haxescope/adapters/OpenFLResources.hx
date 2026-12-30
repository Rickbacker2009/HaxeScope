package haxescope.adapters;

#if openfl
import haxescope.resources.ResourceRegistry;
import openfl.display.BitmapData;
import openfl.media.Sound;

/**
    Reads OpenFL's default asset cache. Resources your game keeps in its own maps
    are not visible there: register them with `addBitmapData` and `addSound`.
**/
class OpenFLResources
{
    /** Performs a declared OpenFL cache observation pass for lifecycle reporting. **/
    public static function observe(registry:ResourceRegistry):Void
    {
        var cache = Std.downcast(openfl.utils.Assets.cache, openfl.utils.AssetCache);
        registry.observe("openfl", r ->
        {
            if (cache == null)
                return false;
            collect(r);
            return true;
        });
    }

    public static function collect(registry:ResourceRegistry):Void
    {
        var cache = Std.downcast(openfl.utils.Assets.cache, openfl.utils.AssetCache);
        if (cache == null)
            return;

        for (key => bitmap in cache.bitmapData)
            addBitmapData(registry, key, bitmap, "openfl");
        for (key => sound in cache.sound)
            addSound(registry, key, sound, "openfl");
    }

    public static function addBitmapData(registry:ResourceRegistry, key:String, bitmap:BitmapData, ?source:String):Void
    {
        if (bitmap == null)
            return;

        // The Lime image is shared by wrappers, so it is the best identity.
        var identity:{} = bitmap.image != null ? bitmap.image : bitmap;
        if (bitmap.image != null)
            registry.addTexture(key, bitmap.width, bitmap.height, identity, 4, source == null ? "openfl" : source,
                LimeResources.pixelFormat(bitmap.image));
        else
            registry.addTexture(key, bitmap.width, bitmap.height, identity, 4, source == null ? "openfl" : source);
    }

    @:access(openfl.media.Sound.__buffer)
    public static function addSound(registry:ResourceRegistry, key:String, sound:Sound, ?source:String):Void
    {
        if (sound == null)
            return;

        var buffer = sound.__buffer;
        if (buffer == null)
            registry.addDecodedAudioBuffer(key, -1, sound, source == null ? "openfl" : source);
        else
        {
            var byteLength:Float = buffer.data != null ? buffer.data.byteLength : -1;
            var metadata = haxescope.resources.AudioMetadata.fromDecodedBuffer(byteLength,
                buffer.sampleRate, buffer.channels, buffer.bitsPerSample);
            registry.addDecodedAudioBufferWithMetadata(key, byteLength, metadata, buffer,
                source == null ? "openfl" : source);
        }
    }
}
#end
