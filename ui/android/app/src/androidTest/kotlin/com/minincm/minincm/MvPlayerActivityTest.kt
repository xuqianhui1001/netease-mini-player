package com.minincm.minincm

import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.media.session.MediaController
import android.media.session.MediaSession
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import androidx.annotation.OptIn
import androidx.lifecycle.Lifecycle
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import androidx.media3.ui.R as MediaR
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/** 真机离线验收。mv-red.mp4: ffmpeg color=red 320x180@5 + anullsrc, 30 秒 H.264/AAC 静音。 */
@OptIn(UnstableApi::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
@RunWith(AndroidJUnit4::class)
class MvPlayerActivityTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    private fun launch(fileName: String = "mv-red.mp4"): ActivityScenario<MvPlayerActivity> {
        val context = instrumentation.targetContext
        val file = context.cacheDir.resolve("mv-red.mp4")
        instrumentation.context.assets.open(file.name).use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        return ActivityScenario.launch(
            Intent(context, MvPlayerActivity::class.java)
                .putExtra(MvPlayerActivity.EXTRA_URL, context.cacheDir.resolve(fileName).toURI().toString())
                .putExtra(MvPlayerActivity.EXTRA_FAILURE, "MV failed")
                .putExtra(MvPlayerActivity.EXTRA_TITLE, "MV test"),
        )
    }

    private fun await(message: String, condition: () -> Boolean) {
        val end = SystemClock.elapsedRealtime() + 8000
        while (!condition()) {
            assertTrue(message, SystemClock.elapsedRealtime() < end)
            SystemClock.sleep(150)
        }
    }

    // 只查解码回调/Surface 像素测不出被窗口背景盖住的黑屏。检查最终合成的窗口，不存图。
    private fun assertRedFrame() {
        await("MV 没有在屏幕中央显示测试片的红色画面") {
            val screen = instrumentation.uiAutomation.takeScreenshot() ?: return@await false
            try {
                (3..7).any { column ->
                    val pixel = screen.getPixel(screen.width * column / 10, screen.height * 2 / 5)
                    Color.red(pixel) > 80 && Color.green(pixel) < 40 && Color.blue(pixel) < 40
                }
            } finally {
                screen.recycle()
            }
        }
    }

    private fun MvPlayerActivity.video(): PlayerView {
        val content = findViewById<ViewGroup>(android.R.id.content)
        return (content.getChildAt(0) as ViewGroup).getChildAt(0) as PlayerView
    }

    private fun ActivityScenario<MvPlayerActivity>.waitForPlayer(): Player {
        var player: Player? = null
        await("MV did not start") {
            onActivity { player = it.video().player?.takeIf { p -> p.isPlaying } }
            player != null
        }
        return checkNotNull(player)
    }

    private fun awaitMain(message: String, condition: () -> Boolean) {
        await(message) {
            var ok = false
            instrumentation.runOnMainSync { ok = condition() }
            ok
        }
    }

    @Test
    fun failedLoadCanRetryWithoutLeavingPlayer() {
        val dir = instrumentation.targetContext.cacheDir
        val missing = dir.resolve("mv-retry.mp4")
        missing.delete()
        launch(missing.name).use { scenario ->
            await("missing media should show an error instead of a black screen") {
                var shown = false
                scenario.onActivity {
                    val message = it.video().findViewById<android.widget.TextView>(MediaR.id.exo_error_message)
                    shown = message.isShown && message.text == "MV failed"
                }
                shown
            }
            dir.resolve("mv-red.mp4").copyTo(missing)
            onView(withId(MediaR.id.exo_play_pause)).perform(click())
            scenario.waitForPlayer()
            assertRedFrame()
        }
        missing.delete()
    }

    @Test
    fun showsVideoInCenter() {
        launch().use { assertRedFrame() }
    }

    @Test
    fun tapLetterboxSeekAndRotateBothWaysWhilePaused() {
        launch().use { scenario ->
            val player = scenario.waitForPlayer()
            scenario.onActivity { it.video().hideController() }
            await("controls never hid") {
                var hidden = false
                scenario.onActivity { hidden = !it.video().findViewById<View>(MediaR.id.exo_play_pause).isShown }
                hidden
            }
            // 竖屏上方黑边单击，不依赖设备的绝对坐标。
            scenario.onActivity {
                val view = it.video()
                val now = SystemClock.uptimeMillis()
                for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                    val event = MotionEvent.obtain(now, now, action, view.width * 0.25f, view.height * 0.15f, 0)
                    try {
                        view.dispatchTouchEvent(event)
                    } finally {
                        event.recycle()
                    }
                }
            }
            await("single tap did not show playback controls") {
                var shown = false
                scenario.onActivity { shown = it.video().isControllerFullyVisible }
                shown
            }
            onView(withId(MediaR.id.exo_play_pause)).perform(click())
            onView(withId(MediaR.id.exo_progress)).perform(click())
            awaitMain("tap did not seek to half of 30s clip") {
                !player.playWhenReady && player.currentPosition in 14000..16000
            }
            var initial = 0
            scenario.onActivity { initial = it.resources.configuration.orientation }
            repeat(2) { index ->
                onView(withId(MediaR.id.exo_fullscreen)).perform(click())
                await("fullscreen did not rotate (step $index)") {
                    var rotated = false
                    scenario.onActivity {
                        val orientation = it.resources.configuration.orientation
                        rotated = it.hasWindowFocus() && (orientation != initial) == (index == 0) &&
                            (it.video().width > it.video().height) == (orientation == Configuration.ORIENTATION_LANDSCAPE)
                    }
                    rotated
                }
                // 配置和测量先更新，EMUI 的旋转动画结束前第二次点按仍会被系统拦截。
                SystemClock.sleep(600)
                assertRedFrame()
                scenario.onActivity {
                    assertTrue(it.video().player === player)
                    assertTrue(!player.playWhenReady && player.currentPosition in 14000..16000)
                }
            }
            scenario.moveToState(Lifecycle.State.CREATED)
            awaitMain("paused video decoder still running") { !player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO) }
            scenario.moveToState(Lifecycle.State.RESUMED)
            assertRedFrame()
            scenario.onActivity {
                assertTrue(!it.video().player!!.playWhenReady && player.currentPosition in 14000..16000)
            }
        }
    }

    @Test
    fun backgroundKeepsPlayingWithMediaNotificationAndBackStops() {
        val notifications = instrumentation.targetContext.getSystemService(NotificationManager::class.java)
        fun mvNotification() = notifications.activeNotifications.firstOrNull {
            it.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() == "MV test"
        }
        launch().use { scenario ->
            val player = scenario.waitForPlayer()
            await("no foreground notification") {
                val flags = mvNotification()?.notification?.flags ?: 0
                flags and Notification.FLAG_FOREGROUND_SERVICE != 0
            }
            scenario.moveToState(Lifecycle.State.CREATED)
            var position = 0L
            instrumentation.runOnMainSync { position = player.currentPosition }
            awaitMain("background playback stalled") {
                player.isPlaying && player.currentPosition > position + 1200 &&
                    player.currentTracks.isTypeSelected(C.TRACK_TYPE_AUDIO) &&
                    !player.currentTracks.isTypeSelected(C.TRACK_TYPE_VIDEO)
            }
            val notification = checkNotNull(mvNotification()).notification
            @Suppress("DEPRECATION")
            val token = notification.extras.getParcelable<MediaSession.Token>(Notification.EXTRA_MEDIA_SESSION)
            val controls = MediaController(instrumentation.targetContext, checkNotNull(token)).transportControls
            controls.pause()
            awaitMain("notification did not pause MV") { !player.playWhenReady }
            controls.play()
            awaitMain("notification did not resume MV") { player.isPlaying }
            scenario.moveToState(Lifecycle.State.RESUMED)
            assertRedFrame()
            scenario.onActivity {
                assertTrue(it.video().player === player && player.currentPosition > position + 1200)
            }
        }
        await("notification survived exit") { mvNotification() == null }
    }

    @Test
    fun switchingBetweenSongAndMvNeverReplacesSongQueueOrMixesAudio() {
        val songs = PlaybackServiceTestSupport
        songs.bind()
        try {
            songs.onMain {
                PlaybackService.instance!!.configure(mapOf("audioFocus" to "alwaysPlay"))
            }
            launch().use { scenario ->
                val mv = scenario.waitForPlayer()
                songs.onMain {
                    val uri = songs.context.cacheDir.resolve("mv-red.mp4").toURI().toString()
                    val song = MediaItem.Builder().setUri(uri).setMediaId("song").build()
                    songs.session.player.apply {
                        setMediaItem(song)
                        prepare()
                        play()
                    }
                }
                awaitMain("song and MV both active") { songs.session.player.isPlaying && !mv.playWhenReady }
                scenario.onActivity { it.video().findViewById<View>(MediaR.id.exo_play_pause).performClick() }
                awaitMain("MV did not silence song") { mv.isPlaying && !songs.session.player.playWhenReady }
            }
            songs.onMain {
                assertTrue(!songs.session.player.playWhenReady)
                assertTrue(songs.session.player.currentMediaItem?.mediaId == "song")
            }
        } finally {
            songs.onMain {
                songs.session.player.clearMediaItems()
                PlaybackService.instance?.configure(mapOf("audioFocus" to "followSystem"))
            }
            songs.unbind()
        }
    }

    // 仅在无密码的专用测试机显式开启，常规 connectedDebugAndroidTest 不操作设备电源。
    @Test
    fun turnScreenOffWhilePlaying() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("mvScreenOff") == "1")
        fun shell(command: String) {
            val output = instrumentation.uiAutomation.executeShellCommand(command)
            ParcelFileDescriptor.AutoCloseInputStream(output).use { it.readBytes() }
        }
        val power = instrumentation.targetContext.getSystemService(PowerManager::class.java)
        launch().use { scenario ->
            val player = scenario.waitForPlayer()
            try {
                shell("input keyevent KEYCODE_SLEEP")
                await("screen did not turn off") { !power.isInteractive }
                var start = 0L
                instrumentation.runOnMainSync { start = player.currentPosition }
                awaitMain("screen off stopped MV") {
                    !power.isInteractive && player.isPlaying && player.currentPosition > start + 1700
                }
            } finally {
                shell("input keyevent KEYCODE_WAKEUP")
                shell("wm dismiss-keyguard")
            }
            await("MV window did not regain focus") {
                var focused = false
                scenario.onActivity { focused = it.hasWindowFocus() }
                focused
            }
            assertRedFrame()
        }
    }
}
