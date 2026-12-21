@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package app.orbo.android

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.SurfaceView
import androidx.media3.common.*
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer

/**
 * libVLC as the second TV engine (APP_SPEC 16.12), like Stremio's "VLC". It is a media3 [Player], so the player screen (controls, subtitle /
 * audio panels, next episode, skip intro, progress) is exactly the one ExoPlayer uses; only the decoding differs.
 * Used when ExoPlayer shows no picture (some boxes, e.g. Xiaomi TV Box 3S) or when Settings > Playback > Player is "VLC".
 */
object TvVlc {
    fun mode() = App.prefs.getString("tvPlayer", "auto") ?: "auto"
    fun create(ctx: Context): Player = VlcPlayer(ctx)
    fun info(p: Player): String? = (p as? VlcPlayer)?.info()
}

internal class VlcPlayer(ctx: Context) : SimpleBasePlayer(Looper.getMainLooper()) {
    private val lib = LibVLC(ctx, arrayListOf("--network-caching=4000", "--audio-time-stretch").apply { if (App.prefs.getBoolean("tvVlcSoft", false)) add("--avcodec-hw=none") })
    private val mp = MediaPlayer(lib)
    private val h = Handler(Looper.getMainLooper())
    private var item: MediaItem? = null
    private var startMs = 0L
    private var pwr = false
    private var st = Player.STATE_IDLE
    private var lenMs = 0L
    private var speed = 1f
    private var tracks = Tracks.EMPTY
    private var params = TrackSelectionParameters.DEFAULT_WITHOUT_CONTEXT
    private var error: PlaybackException? = null
    private var released = false
    private val audioIds = HashMap<TrackGroup, Int>()
    private val textIds = HashMap<TrackGroup, Int>()
    private var view: SurfaceView? = null
    private var lastPos = 0L
    private var vouts = -1
    private var lastEv = 0
    /** One line for the yellow debug text: tells whether libVLC created a video output and which audio track it plays. */
    fun info(): String = if (released) "released" else runCatching { "vout=$vouts views=${mp.vlcVout.areViewsAttached()} v=${mp.videoTracksCount} a=${mp.audioTracksCount} aSel=${mp.audioTrack} vol=${mp.volume} ev=$lastEv" }.getOrDefault("?")
    /** Position that never touches libVLC after release (the screen reads it while it closes / swaps engines). */
    private fun pos(): Long = if (released) lastPos else runCatching { mp.time.coerceAtLeast(0).also { lastPos = it } }.getOrDefault(lastPos)

    init {
        mp.setEventListener { e -> val vc = e.voutCount; h.post { if (!released) { if (e.type == MediaPlayer.Event.Vout) vouts = vc; lastEv = e.type; onEvent(e.type) } } }
    }

    private fun onEvent(type: Int) {
        when (type) {
            MediaPlayer.Event.Playing -> { st = Player.STATE_READY; error = null; runCatching { mp.volume = 100; if (mp.audioTrack < 0) mp.audioTracks?.firstOrNull { it.id >= 0 }?.let { mp.audioTrack = it.id } }; lenMs = runCatching { mp.length.coerceAtLeast(0) }.getOrDefault(lenMs); refreshTracks() }
            MediaPlayer.Event.Buffering -> if (st != Player.STATE_IDLE && st != Player.STATE_ENDED) { /* the percentage is not needed: Playing / Paused set READY */ }
            MediaPlayer.Event.Paused -> if (st == Player.STATE_BUFFERING) st = Player.STATE_READY
            MediaPlayer.Event.LengthChanged -> lenMs = runCatching { mp.length.coerceAtLeast(0) }.getOrDefault(lenMs)
            MediaPlayer.Event.ESAdded, MediaPlayer.Event.ESSelected -> refreshTracks()
            MediaPlayer.Event.EndReached -> st = Player.STATE_ENDED
            MediaPlayer.Event.EncounteredError -> error = PlaybackException("libVLC error", null, PlaybackException.ERROR_CODE_UNSPECIFIED)
            else -> return
        }
        invalidateState()
    }

    private fun refreshTracks() {
        if (released) return
        runCatching { buildTracks() }
    }

    private fun buildTracks() {
        audioIds.clear(); textIds.clear()
        val groups = ArrayList<Tracks.Group>()
        if (mp.videoTracksCount > 0) { val vt = runCatching { mp.currentVideoTrack }.getOrNull()
            groups += Tracks.Group(TrackGroup("v", Format.Builder().setSampleMimeType(MimeTypes.VIDEO_H264).setCodecs(vt?.codec).setWidth(vt?.width ?: -1).setHeight(vt?.height ?: -1).build()), false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(true)) }
        mp.audioTracks?.filter { it.id >= 0 }?.forEach { t ->
            val g = TrackGroup("a${t.id}", Format.Builder().setId("a${t.id}").setSampleMimeType(MimeTypes.AUDIO_AC3).setLabel(t.name).build())
            audioIds[g] = t.id; groups += Tracks.Group(g, false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(t.id == mp.audioTrack))
        }
        mp.spuTracks?.filter { it.id >= 0 }?.forEach { t ->
            val g = TrackGroup("t${t.id}", Format.Builder().setId("t${t.id}").setSampleMimeType(MimeTypes.APPLICATION_SUBRIP).setLabel(t.name).build())
            textIds[g] = t.id; groups += Tracks.Group(g, false, intArrayOf(C.FORMAT_HANDLED), booleanArrayOf(t.id == mp.spuTrack))
        }
        tracks = Tracks(groups)
    }

    override fun getState(): State {
        val cmds = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE, Player.COMMAND_PREPARE, Player.COMMAND_STOP, Player.COMMAND_RELEASE, Player.COMMAND_SET_MEDIA_ITEM,
            Player.COMMAND_CHANGE_MEDIA_ITEMS, Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, Player.COMMAND_GET_CURRENT_MEDIA_ITEM, Player.COMMAND_GET_TIMELINE,
            Player.COMMAND_GET_TRACKS, Player.COMMAND_SET_TRACK_SELECTION_PARAMETERS, Player.COMMAND_SET_VIDEO_SURFACE, Player.COMMAND_SET_SPEED_AND_PITCH).build()
        val b = State.Builder().setAvailableCommands(cmds).setPlayWhenReady(pwr, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackState(st).setPlaybackParameters(PlaybackParameters(speed)).setTrackSelectionParameters(params)
        error?.let { b.setPlayerError(it) }
        item?.let { mi ->
            b.setPlaylist(listOf(MediaItemData.Builder("vlc").setMediaItem(mi).setTracks(tracks).setIsSeekable(true)
                .setDurationUs(if (lenMs > 0) lenMs * 1000 else C.TIME_UNSET).build()))
            b.setCurrentMediaItemIndex(0)
            b.setContentPositionMs(PositionSupplier { if (st == Player.STATE_IDLE) startMs else pos() })
        }
        return b.build()
    }

    override fun handleSetMediaItems(mediaItems: List<MediaItem>, startIndex: Int, startPositionMs: Long): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        item = mediaItems.firstOrNull(); startMs = if (startPositionMs == C.TIME_UNSET) 0 else startPositionMs; lenMs = 0; tracks = Tracks.EMPTY; error = null
        return Futures.immediateVoidFuture()
    }

    override fun handlePrepare(): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        val mi = item ?: return Futures.immediateVoidFuture()
        st = Player.STATE_BUFFERING; error = null
        val m = Media(lib, Uri.parse(mi.localConfiguration?.uri?.toString() ?: ""))
        m.addOption(":http-user-agent=Orbo/1.0"); m.addOption(":network-caching=4000")
        if (startMs > 5000) m.addOption(":start-time=${startMs / 1000}")
        mp.media = m; m.release()
        mp.rate = speed
        if (pwr) mp.play()
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        pwr = playWhenReady
        if (st != Player.STATE_IDLE) { if (pwr) mp.play() else mp.pause() }
        return Futures.immediateVoidFuture()
    }

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        if (st == Player.STATE_IDLE) startMs = positionMs else { mp.time = positionMs.coerceAtLeast(0); if (st == Player.STATE_ENDED) { st = Player.STATE_READY; if (pwr) mp.play() } }
        return Futures.immediateVoidFuture()
    }

    override fun handleStop(): ListenableFuture<*> { if (!released) runCatching { mp.stop() }; st = Player.STATE_IDLE; return Futures.immediateVoidFuture() }

    override fun handleRelease(): ListenableFuture<*> {
        pos(); released = true
        runCatching { mp.setEventListener(null); mp.stop(); mp.vlcVout.detachViews(); mp.release(); lib.release() }
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        speed = playbackParameters.speed; mp.rate = speed; return Futures.immediateVoidFuture()
    }

    override fun handleSetTrackSelectionParameters(trackSelectionParameters: TrackSelectionParameters): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        params = trackSelectionParameters
        val ov = trackSelectionParameters.overrides
        ov.keys.firstOrNull { it in audioIds }?.let { mp.audioTrack = audioIds[it]!! }
        val tg = ov.keys.firstOrNull { it in textIds }
        if (tg != null && !trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)) mp.spuTrack = textIds[tg]!!
        else if (trackSelectionParameters.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)) mp.spuTrack = -1
        h.postDelayed({ if (!released) { refreshTracks(); invalidateState() } }, 300)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetVideoOutput(videoOutput: Any): ListenableFuture<*> {
        if (released) return Futures.immediateVoidFuture()
        val sv = videoOutput as? SurfaceView ?: return Futures.immediateVoidFuture()
        view = sv
        val vout = mp.vlcVout
        if (vout.areViewsAttached()) vout.detachViews()
        vout.setVideoView(sv); vout.attachViews()
        if (sv.width > 0) vout.setWindowSize(sv.width, sv.height)
        sv.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ -> if (!released && v.width > 0) runCatching { mp.vlcVout.setWindowSize(v.width, v.height) } }
        mp.videoScale = MediaPlayer.ScaleType.SURFACE_BEST_FIT
        return Futures.immediateVoidFuture()
    }

    override fun handleClearVideoOutput(videoOutput: Any?): ListenableFuture<*> {
        if (!released) runCatching { if (mp.vlcVout.areViewsAttached()) mp.vlcVout.detachViews() }; view = null
        return Futures.immediateVoidFuture()
    }
}
