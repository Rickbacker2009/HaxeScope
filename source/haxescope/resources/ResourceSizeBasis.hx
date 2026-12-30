package haxescope.resources;

/** Describes how a resource byte count was obtained. **/
enum ResourceSizeBasis
{
    /** Estimated as width * height * bytesPerPixel; this is not GPU VRAM. **/
    TexturePixelEstimate;
    /** Estimated with bytesPerPixel explicitly supplied by the caller. **/
    CallerSuppliedPixelEstimate;
    /** Estimated with bytes per pixel established by the pixel format. **/
    PixelFormatEstimate;
    /** Byte length of a decoded audio buffer payload. **/
    DecodedAudioBuffer;
    /** Byte count supplied directly by a caller without decoded-buffer provenance. **/
    CallerReportedAudioBytes;
    /** The registration has no finite, nonnegative byte count. **/
    Unavailable;
}
