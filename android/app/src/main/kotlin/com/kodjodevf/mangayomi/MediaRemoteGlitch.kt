package com.kodjodevf.mangayomi

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object MediaRemoteGlitch {
    private var session: MediaSession? = null
    private var noisy: BroadcastReceiver? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        close(app)
        val channel = MethodChannel(messenger, "glitch/media_remote")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val active = session ?: open(app, channel)
                    val playing = call.argument<Boolean>("playing") == true
                    active.setMetadata(MediaMetadata.Builder()
                        .putString(MediaMetadata.METADATA_KEY_TITLE, call.argument<String>("title"))
                        .putString(MediaMetadata.METADATA_KEY_ARTIST, call.argument<String>("series"))
                        .build())
                    active.setPlaybackState(PlaybackState.Builder()
                        .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE)
                        .setState(if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                            PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f)
                        .build())
                    result.success(null)
                }
                "clear" -> {
                    close(app)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun close(app: Context) {
        session?.release()
        session = null
        noisy?.let(app::unregisterReceiver)
        noisy = null
    }

    private fun open(app: Context, channel: MethodChannel): MediaSession {
        val opened = MediaSession(app, "glitch_player")
        opened.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = channel.invokeMethod("play", null)
            override fun onPause() = channel.invokeMethod("pause", null)
        })
        opened.isActive = true
        session = opened
        noisy = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = channel.invokeMethod("pause", null)
        }
        ContextCompat.registerReceiver(app, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
        return opened
    }
}
