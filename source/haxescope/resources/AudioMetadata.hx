package haxescope.resources;

/** Immutable audio metadata copied from or derived from decoded buffer primitives. **/
class AudioMetadata
{
	public final sampleRateHz:Null<Int>;
	public final channelCount:Null<Int>;
	public final bitsPerSample:Null<Int>;
	public final frameCount:Null<Float>;
	public final durationSeconds:Null<Float>;
	public final encoding:Null<String>;

	public final sampleRateProvenance:AudioMetadataProvenance;
	public final channelCountProvenance:AudioMetadataProvenance;
	public final bitsPerSampleProvenance:AudioMetadataProvenance;
	public final frameCountProvenance:AudioMetadataProvenance;
	public final durationProvenance:AudioMetadataProvenance;
	public final encodingProvenance:AudioMetadataProvenance;

	/** Copies primitive decoded-buffer fields and derives frames and duration when consistent. **/
	public static function fromDecodedBuffer(
		byteLength:Null<Float>,
		sampleRateHz:Null<Int>,
		channelCount:Null<Int>,
		bitsPerSample:Null<Int>
	):AudioMetadata
	{
		var rate = positiveInt(sampleRateHz) ? sampleRateHz : null;
		var channels = positiveInt(channelCount) ? channelCount : null;
		var bits = positiveInt(bitsPerSample) ? bitsPerSample : null;
		var frames:Null<Float> = null;

		if (byteLength != null && finite(byteLength) && byteLength >= 0 && byteLength == Math.floor(byteLength)
			&& byteLength <= 2147483647.0 && channels != null && bits != null)
		{
			var byteLengthInt = Std.int(byteLength);
			if (byteLengthInt == 0)
				frames = 0;
			else
			{
				var numerator = haxe.Int64.ofInt(byteLengthInt) * 8;
				var denominator = haxe.Int64.ofInt(channels) * haxe.Int64.ofInt(bits);
				if (numerator % denominator == 0)
				{
					var channelValue:Float = channels;
					var bitValue:Float = bits;
					frames = (byteLength * 8.0) / (channelValue * bitValue);
				}
			}
		}

		var duration:Null<Float> = null;
		if (frames != null && rate != null)
		{
			var candidate = frames / rate;
			if (finite(candidate) && candidate >= 0)
				duration = candidate;
		}

		return new AudioMetadata(rate, channels, bits, frames, duration, null,
			rate == null ? AudioMetadataProvenance.Unavailable : AudioMetadataProvenance.DirectlyCopied,
			channels == null ? AudioMetadataProvenance.Unavailable : AudioMetadataProvenance.DirectlyCopied,
			bits == null ? AudioMetadataProvenance.Unavailable : AudioMetadataProvenance.DirectlyCopied,
			frames == null ? AudioMetadataProvenance.Unavailable : AudioMetadataProvenance.DerivedFromDecodedBuffer,
			duration == null ? AudioMetadataProvenance.Unavailable : AudioMetadataProvenance.DerivedFromDecodedBuffer,
			AudioMetadataProvenance.Unavailable);
	}

	/** Creates caller-supplied metadata; invalid values are normalized to unavailable. **/
	public function new(
		sampleRateHz:Null<Int>,
		channelCount:Null<Int>,
		bitsPerSample:Null<Int>,
		frameCount:Null<Float>,
		durationSeconds:Null<Float>,
		encoding:Null<String>,
		?sampleRateProvenance:AudioMetadataProvenance,
		?channelCountProvenance:AudioMetadataProvenance,
		?bitsPerSampleProvenance:AudioMetadataProvenance,
		?frameCountProvenance:AudioMetadataProvenance,
		?durationProvenance:AudioMetadataProvenance,
		?encodingProvenance:AudioMetadataProvenance
	)
	{
		this.sampleRateHz = positiveInt(sampleRateHz) && sampleRateProvenance != AudioMetadataProvenance.Unavailable
			? sampleRateHz : null;
		this.channelCount = positiveInt(channelCount) && channelCountProvenance != AudioMetadataProvenance.Unavailable
			? channelCount : null;
		this.bitsPerSample = positiveInt(bitsPerSample) && bitsPerSampleProvenance != AudioMetadataProvenance.Unavailable
			? bitsPerSample : null;
		this.frameCount = frameCount != null && finite(frameCount) && frameCount >= 0
			&& frameCount == Math.floor(frameCount) && frameCountProvenance != AudioMetadataProvenance.Unavailable ? frameCount : null;
		this.durationSeconds = durationSeconds != null && finite(durationSeconds) && durationSeconds >= 0
			&& durationProvenance != AudioMetadataProvenance.Unavailable ? durationSeconds : null;
		this.encoding = encoding == null || StringTools.trim(encoding) == ""
			|| encodingProvenance == AudioMetadataProvenance.Unavailable ? null : encoding;
		this.sampleRateProvenance = this.sampleRateHz == null ? AudioMetadataProvenance.Unavailable
			: (sampleRateProvenance == null ? AudioMetadataProvenance.CallerSupplied : sampleRateProvenance);
		this.channelCountProvenance = this.channelCount == null ? AudioMetadataProvenance.Unavailable
			: (channelCountProvenance == null ? AudioMetadataProvenance.CallerSupplied : channelCountProvenance);
		this.bitsPerSampleProvenance = this.bitsPerSample == null ? AudioMetadataProvenance.Unavailable
			: (bitsPerSampleProvenance == null ? AudioMetadataProvenance.CallerSupplied : bitsPerSampleProvenance);
		this.frameCountProvenance = this.frameCount == null ? AudioMetadataProvenance.Unavailable
			: (frameCountProvenance == null ? AudioMetadataProvenance.CallerSupplied : frameCountProvenance);
		this.durationProvenance = this.durationSeconds == null ? AudioMetadataProvenance.Unavailable
			: (durationProvenance == null ? AudioMetadataProvenance.CallerSupplied : durationProvenance);
		this.encodingProvenance = this.encoding == null ? AudioMetadataProvenance.Unavailable
			: (encodingProvenance == null ? AudioMetadataProvenance.CallerSupplied : encodingProvenance);
	}

	private static inline function positiveInt(value:Null<Int>):Bool
	{
		return value != null && value > 0;
	}

	private static inline function finite(value:Float):Bool
	{
		return !Math.isNaN(value) && value != Math.POSITIVE_INFINITY && value != Math.NEGATIVE_INFINITY;
	}
}
