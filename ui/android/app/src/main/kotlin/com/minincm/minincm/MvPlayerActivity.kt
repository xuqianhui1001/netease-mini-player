package com.minincm.minincm

import android.app.Activity
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.media.AudioManager
import android.os.Bundle
import android.os.IBinder
import android.util.Pair
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import java.util.UUID

/** 窗口只拥有画面和控件。Home/锁屏移除画面，不改变服务中的播放意图和进度。 */
@OptIn(UnstableApi::class)
class MvPlayerActivity : Activity() {
    private lateinit var video: PlayerView
    private lateinit var playbackId: String
    private var service: MvPlaybackService? = null
    private var bound = false
    private var visible = false
    private var surfaceReady = false
    private var positionMs = 0L
    private var playWhenReady = true

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (isFinishing || isDestroyed) return
            val owner = (binder as MvPlaybackService.LocalBinder).service
            service = owner
            val item = MediaItem.Builder()
                .setMediaId(playbackId)
                .setUri(intent.getStringExtra(EXTRA_URL)!!)
                .setMediaMetadata(MediaMetadata.Builder().setTitle(title).build())
                .build()
            val reopen = PendingIntent.getActivity(
                this@MvPlayerActivity, 0,
                Intent(intent).setFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            owner.open(item, reopen, positionMs, playWhenReady)
            syncVideo()
        }

        override fun onServiceDisconnected(name: ComponentName) {
            video.player = null
            service = null
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.getStringExtra(EXTRA_URL).isNullOrBlank()) {
            finish()
            return
        }
        title = intent.getStringExtra(EXTRA_TITLE) ?: "MV"
        playbackId = savedInstanceState?.getString(KEY_ID) ?: intent.getStringExtra(KEY_ID)
            ?: UUID.randomUUID().toString()
        intent.putExtra(KEY_ID, playbackId)
        positionMs = savedInstanceState?.getLong(KEY_POSITION) ?: 0L
        playWhenReady = savedInstanceState?.getBoolean(KEY_PLAY, true) ?: true
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        volumeControlStream = AudioManager.STREAM_MUSIC

        // 只有外层画黑边，不能给 SurfaceView 涂不透明背景。PlayerView 铺满可用区，
        // 画面等比居中，但黑边也能单击唤出控制器，时间条不跟着视频尺寸缩小。
        val container = FrameLayout(this).apply { setBackgroundResource(R.color.player_background) }
        val failure = intent.getStringExtra(EXTRA_FAILURE) ?: "MV"
        video = PlayerView(this).apply {
            setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
            setShowPreviousButton(false)
            setShowNextButton(false)
            setErrorMessageProvider { Pair.create(it.errorCode, failure) }
            setFullscreenButtonClickListener { landscape ->
                // setFullscreenButtonState 同样会触发此回调，传感器旋转时不能反过来锁方向。
                if (landscape != isLandscape()) {
                    requestedOrientation = if (landscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                    else ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                }
            }
            setFullscreenButtonState(isLandscape())
        }
        // 暂停时，播放器只输出一帧；别让它在窗口重新可见、Surface 还没建好时被消耗。
        (video.videoSurfaceView as SurfaceView).holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) {
                surfaceReady = true
                syncVideo()
            }

            override fun surfaceDestroyed(holder: SurfaceHolder) {
                surfaceReady = false
                syncVideo()
            }

            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
        })
        container.addView(video)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        setContentView(container)
        WindowCompat.getInsetsController(window, container).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
        ViewCompat.setOnApplyWindowInsetsListener(container) { _, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or
                    WindowInsetsCompat.Type.mandatorySystemGestures(),
            )
            // 部分手势导航机型（如 EMUI 10）底部报告 0，右下角仍由系统手势占用。
            val bottom = maxOf(bars.bottom, (24 * resources.displayMetrics.density).toInt())
            container.setPadding(bars.left, bars.top, bars.right, bottom)
            WindowInsetsCompat.CONSUMED
        }
        ViewCompat.requestApplyInsets(container)
        val bind = Intent(this, MvPlaybackService::class.java).setAction(MvPlaybackService.BIND_PLAYER)
        bound = bindService(bind, connection, Context.BIND_AUTO_CREATE)
        if (!bound) {
            Toast.makeText(this, failure, Toast.LENGTH_LONG).show()
            finish()
        }
    }

    private fun isLandscape() = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (::video.isInitialized) video.setFullscreenButtonState(isLandscape())
    }

    private fun syncVideo() {
        val owner = service ?: return
        val show = visible && surfaceReady
        video.player = if (show) owner.player else null
        owner.showVideo(playbackId, show)
    }

    override fun onStart() {
        super.onStart()
        visible = true
        syncVideo()
    }

    override fun onStop() {
        visible = false
        syncVideo()
        super.onStop()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (!::playbackId.isInitialized) return
        val player = service?.player
        outState.putString(KEY_ID, playbackId)
        outState.putLong(KEY_POSITION, player?.currentPosition ?: positionMs)
        val resume = player?.let { it.playWhenReady && it.playbackState != Player.STATE_ENDED }
        outState.putBoolean(KEY_PLAY, resume ?: playWhenReady)
    }

    override fun onDestroy() {
        if (isFinishing) service?.close(playbackId)
        if (bound) unbindService(connection)
        service = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "mv_url"
        const val EXTRA_TITLE = "mv_title"
        const val EXTRA_FAILURE = "mv_failure"
        private const val KEY_ID = "mv_id"
        private const val KEY_POSITION = "mv_position"
        private const val KEY_PLAY = "mv_play"
    }
}
