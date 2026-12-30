package haxescope.adapters;

#if lime
import haxescope.resources.ResourceRegistry;
import lime.graphics.Image;
import lime.media.AudioBuffer;

/** Reads images and audio buffers held by Lime's default asset cache. **/
class LimeResources
{
    /** Performs a declared Lime cache observation pass for lifecycle reporting. **/
    public static function observe(registry:ResourceRegistry):Void
    {
        var cache = Std.downcast(lime.utils.Assets.cache, lime.utils.AssetCache);
        registry.observe("lime", r ->
        {
            if (cache == null)
                return false;
            collect(r);
            return true;
        });
    }

    public static function collect(registry:ResourceRegistry):Void
    {
        var cache = Std.downcast(lime.utils.Assets.cache, lime.utils.AssetCache);
        if (cache == null)
            return;

        for (key => image in cache.image)
            addImage(registry, key, image);
        for (key => buffer in cache.audio)
            addAudioBuffer(registry, key, buffer);
    }

    public static function addImage(registry:ResourceRegistry, key:String, image:Image):Void
    {
        if (image != null)
            registry.addTexture(key, image.width, image.height, image, 4, "lime", pixelFormat(image));
    }

    public static function pixelFormat(image:Image):haxescope.resources.TexturePixelFormat
    {
        if (image.buffer == null)
            return haxescope.resources.TexturePixelFormat.Unavailable;
        return switch (image.buffer.format)
        {
            case lime.graphics.PixelFormat.RGBA32: haxescope.resources.TexturePixelFormat.RGBA32;
            case lime.graphics.PixelFormat.BGRA32: haxescope.resources.TexturePixelFormat.BGRA32;
            case lime.graphics.PixelFormat.ARGB32: haxescope.resources.TexturePixelFormat.ARGB32;
            default: haxescope.resources.TexturePixelFormat.Other;
        }
    }

    /** Buffers without decoded data (streaming) are reported as unmeasured. **/
    public static function addAudioBuffer(registry:ResourceRegistry, key:String, buffer:AudioBuffer):Void
    {
        if (buffer != null)
        {
            var byteLength:Float = buffer.data != null ? buffer.data.byteLength : -1;
            var metadata = haxescope.resources.AudioMetadata.fromDecodedBuffer(byteLength,
                buffer.sampleRate, buffer.channels, buffer.bitsPerSample);
            registry.addDecodedAudioBufferWithMetadata(key, byteLength, metadata, buffer, "lime");
        }
    }
}
#end
