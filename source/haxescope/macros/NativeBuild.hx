package haxescope.macros;

#if macro
import haxe.io.Path;
import haxe.macro.Context;
import haxe.macro.Expr;
import sys.FileSystem;
#end

/** Adds the native sources to the hxcpp build using an absolute path, so any output folder works. **/
class NativeBuild
{
    #if macro
    public static function processMemory():Array<Field>
    {
        if (Context.defined("cpp"))
        {
            var here = FileSystem.fullPath(Context.resolvePath("haxescope/macros/NativeBuild.hx"));
            var cpp = Path.normalize(Path.directory(here) + "/../native/ProcessMemory.cpp");
            var xml = '<files id="haxe"><file name="$cpp" /></files>'
                + '<target id="haxe"><lib name="Psapi.lib" if="windows" /></target>';

            Context.getLocalClass().get().meta.add(":buildXml", [macro $v{xml}], Context.currentPos());
        }

        return null;
    }
    #end
}
