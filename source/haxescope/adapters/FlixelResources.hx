package haxescope.adapters;

#if flixel
import flixel.FlxG;
import haxescope.resources.ResourceRegistry;

/** Reads the graphics cached by HaxeFlixel. Audio is covered by the OpenFL adapter. **/
class FlixelResources
{
    /** Performs a declared Flixel graphic cache observation pass for lifecycle reporting. **/
    public static function observe(registry:ResourceRegistry):Void
    {
        registry.observe("flixel", r ->
        {
            collect(r);
            return true;
        });
    }

    @:access(flixel.system.frontEnds.BitmapFrontEnd._cache)
    public static function collect(registry:ResourceRegistry):Void
    {
        for (key => graphic in FlxG.bitmap._cache)
            if (graphic != null)
                OpenFLResources.addBitmapData(registry, key, graphic.bitmap, "flixel");
    }
}
#end
