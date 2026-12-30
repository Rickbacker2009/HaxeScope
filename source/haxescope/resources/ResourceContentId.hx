package haxescope.resources;

import StringTools;

/** Caller-attested, namespaced identifier for exact logical content. HaxeScope never hashes content. **/
class ResourceContentId
{
    public final namespace:String;
    public final value:String;

    public function new(namespace:String, value:String)
    {
        if (namespace == null || StringTools.trim(namespace).length == 0)
            throw "ResourceContentId: namespace must be non-empty";
        if (value == null || StringTools.trim(value).length == 0)
            throw "ResourceContentId: value must be non-empty";
        this.namespace = StringTools.trim(namespace);
        this.value = StringTools.trim(value);
    }
}
