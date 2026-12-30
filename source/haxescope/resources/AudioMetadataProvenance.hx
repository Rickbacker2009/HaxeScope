package haxescope.resources;

/** Describes whether an audio metadata value was copied, derived, or unavailable. **/
enum AudioMetadataProvenance
{
	Unavailable;
	CallerSupplied;
	DirectlyCopied;
	DerivedFromDecodedBuffer;
}
