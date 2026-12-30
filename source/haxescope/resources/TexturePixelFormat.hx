package haxescope.resources;

/** Pixel layout reported by Lime image buffers. This does not describe GPU storage. **/
enum TexturePixelFormat
{
    RGBA32;
    BGRA32;
    ARGB32;
    RGB24;
    RGB565;
    Alpha8;
    Other;
    Unavailable;
}
