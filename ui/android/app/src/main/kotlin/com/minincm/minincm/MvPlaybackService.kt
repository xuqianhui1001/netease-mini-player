package com.minincm.minincm

import android.app.PendingIntent
import android.content.Intent
import android.media.AudioManager
import android.os.Binder
import android.os.IBinder
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.audio.AudioFocusRequestCompat
import androidx.media3.common.audio.AudioManagerCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/** 一次性 MV 直链独占一个 session，不修改歌曲的队列、缓存、通知或播放顺序。 */
@OptIn(UnstableApi::class)
class MvPlaybackService : MediaSessionService() {
    private lateinit var session: MediaSession
    private lateinit var exo: ExoPlayer
    internal val player: Player get() = exo
    private val attributes = AudioAttributes.Builder()
        .setUsage(C.USAGE_MEDIA)
        .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
        .build()
    private val audio by lazy { getSystemService(AudioManager::class.java) }
    private var focusRequest: AudioFocusRequestCompat? = null
    private var pausedByFocus = false

    internal inner class LocalBinder : Binder() {
        val service get() = this@MvPlaybackService
    }

    override fun onBind(intent: Intent?): IBinder? {
        val binder = super.onBind(intent)
        return if (intent?.action == BIND_PLAYER) LocalBinder() else binder
    }

    override fun onCreate() {
        super.onCreate()
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(PlaybackService.resolvedUserAgent())
            .setDefaultRequestProperties(mapOf("Referer" to "https://music.163.com/"))
        exo = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(this, http)))
            .setRenderersFactory(DefaultRenderersFactory(this).setEnableDecoderFallback(true))
            .setAudioAttributes(attributes, false)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
        exo.addListener(object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) {
                if (!events.containsAny(Player.EVENT_PLAY_WHEN_READY_CHANGED, Player.EVENT_PLAYBACK_STATE_CHANGED)) {
                    return
                }
                when {
                    player.playbackState == Player.STATE_ENDED || player.playbackState == Player.STATE_IDLE -> {
                        abandonFocus()
                        player.pause()
                    }
                    !player.playWhenReady -> if (!pausedByFocus) abandonFocus()
                    events.contains(Player.EVENT_PLAY_WHEN_READY_CHANGED) -> {
                        pausedByFocus = false
                        if (requestFocus()) PlaybackService.instance?.pauseImmediately() else player.pause()
                    }
                }
            }
        })
        // 不能与歌曲使用默认的通知 ID / Session ID，否则暂停或退出 MV 会覆盖歌曲通知。
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this).setNotificationId(MV_NOTIFICATION).build(),
        )
        session = MediaSession.Builder(this, exo).setId("mv").build()
        addSession(session)
        PlaybackService.onSongPlay = {
            abandonFocus()
            exo.pause()
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession = session

    internal fun open(item: MediaItem, reopen: PendingIntent, positionMs: Long, play: Boolean) {
        session.setSessionActivity(reopen)
        // 窗口重建或从通知回到同一 MV：服务里的进度和手动暂停状态优先于窗口快照。
        if (exo.currentMediaItem?.mediaId == item.mediaId) return
        exo.setMediaItem(item, positionMs)
        exo.prepare()
        exo.playWhenReady = play
    }

    // 后台只解码音频。回到前台重新选中视频轨，暂停时也会向新 Surface 输出当前位置的帧。
    internal fun showVideo(id: String, show: Boolean) {
        if (exo.currentMediaItem?.mediaId != id) return
        exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, !show)
            .build()
    }

    internal fun close(id: String) {
        if (exo.currentMediaItem?.mediaId != id) return
        abandonFocus()
        exo.clearMediaItems()
        pauseAllPlayersAndStopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        pauseAllPlayersAndStopSelf()
    }

    override fun onDestroy() {
        PlaybackService.onSongPlay = null
        abandonFocus()
        session.release()
        exo.release()
        super.onDestroy()
    }

    // 焦点跟播放走，不跟窗口走。暂停后再次按播放（含通知栏）也要重新申请。
    private fun requestFocus(): Boolean {
        if (focusRequest != null || !AudioFocusPolicy.mvRequestsFocus(PlaybackService.configuredAudioFocusMode)) {
            return true
        }
        val request = AudioFocusRequestCompat.Builder(AudioManagerCompat.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes)
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener(::onFocusChanged)
            .build()
        if (AudioManagerCompat.requestAudioFocus(audio, request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            return false
        }
        focusRequest = request
        return true
    }

    private fun abandonFocus() {
        pausedByFocus = false
        val request = focusRequest ?: return
        focusRequest = null
        AudioManagerCompat.abandonAudioFocusRequest(audio, request)
    }

    private fun onFocusChanged(change: Int) {
        if (focusRequest == null) return
        when (MvAudioFocusPolicy.actionFor(change, pausedByFocus)) {
            MvAudioFocusPolicy.Action.PAUSE -> {
                pausedByFocus = change != AudioManager.AUDIOFOCUS_LOSS &&
                    AudioFocusPolicy.mvResumesOnGain(PlaybackService.configuredAudioFocusMode) &&
                    (exo.playWhenReady || pausedByFocus)
                if (!pausedByFocus) abandonFocus()
                exo.pause()
            }
            MvAudioFocusPolicy.Action.RESUME -> exo.play()
            MvAudioFocusPolicy.Action.NONE -> Unit
        }
    }

    companion object {
        internal const val BIND_PLAYER = "com.minincm.minincm.BIND_MV"
        private const val MV_NOTIFICATION = 1002
    }
}
