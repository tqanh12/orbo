package app.orbo.android

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Settings > Player "Stereo downmix" (APP_SPEC 6.13, same setting as iOS `downmixStereo`): 5.1 / 7.1 PCM mixed down to 2 channels
 *  (Dolby coefficients: centre and surrounds -3 dB, LFE dropped) and passthrough off so the decoder output is mixed instead of sent raw to the receiver. */
@UnstableApi
class StereoDownmix : BaseAudioProcessor() {
    override fun onConfigure(f: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (f.channelCount <= 2 || (f.encoding != C.ENCODING_PCM_16BIT && f.encoding != C.ENCODING_PCM_FLOAT)) return AudioProcessor.AudioFormat.NOT_SET
        return AudioProcessor.AudioFormat(f.sampleRate, 2, f.encoding)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val ch = inputAudioFormat.channelCount
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val bytes = if (float) 4 else 2
        val src = inputBuffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val frames = (inputBuffer.limit() - inputBuffer.position()) / (ch * bytes)
        val out = replaceOutputBuffer(frames * 2 * bytes).order(ByteOrder.LITTLE_ENDIAN)
        val s = FloatArray(ch)
        var pos = inputBuffer.position()
        repeat(frames) {
            for (c in 0 until ch) { s[c] = if (float) src.getFloat(pos) else src.getShort(pos) / 32768f; pos += bytes }
            // Android channel order: FL FR FC LFE BL BR (5.1), then SL SR (7.1)
            val c = if (ch > 2) s[2] * 0.707f else 0f
            var l = s[0] + c + (if (ch > 4) s[4] * 0.707f else 0f) + (if (ch > 6) s[6] * 0.707f else 0f)
            var r = s[1] + c + (if (ch > 5) s[5] * 0.707f else 0f) + (if (ch > 7) s[7] * 0.707f else 0f)
            l = (l * 0.8f).coerceIn(-1f, 1f); r = (r * 0.8f).coerceIn(-1f, 1f)
            if (float) { out.putFloat(l); out.putFloat(r) } else { out.putShort((l * 32767f).toInt().toShort()); out.putShort((r * 32767f).toInt().toShort()) }
        }
        inputBuffer.position(inputBuffer.limit())
        out.flip()
    }

    companion object {
        /** The renderers factory of the internal player: the plain one, or (setting on) one whose audio sink downmixes and never passes through. */
        fun factory(ctx: Context, noPassthrough: Boolean = false): DefaultRenderersFactory =
            if (noPassthrough) PcmFactory(ctx) else if (!Flavor.tv && App.prefs.getBoolean("downmixStereo", false)) DownmixFactory(ctx) else DefaultRenderersFactory(ctx)
    }
}

@UnstableApi
private class DownmixFactory(ctx: Context) : DefaultRenderersFactory(ctx) {
    override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
        DefaultAudioSink.Builder(context)
            .setEnableFloatOutput(enableFloatOutput)
            .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
            .setAudioCapabilities(AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES)
            .setAudioProcessors(arrayOf<AudioProcessor>(StereoDownmix()))
            .build()
}

/** After an internal player error (APP_SPEC 6.11): every audio track is decoded on the device, all channels kept. */
@UnstableApi
private class PcmFactory(ctx: Context) : DefaultRenderersFactory(ctx) {
    override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
        DefaultAudioSink.Builder(context)
            .setEnableFloatOutput(enableFloatOutput)
            .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
            .setAudioCapabilities(AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES)
            .build()
}
