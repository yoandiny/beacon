package com.example.power_button_plugin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel

/** PowerButtonPlugin */
class PowerButtonPlugin: FlutterPlugin, EventChannel.StreamHandler {
  private lateinit var eventChannel: EventChannel
  private var eventSink: EventChannel.EventSink? = null
  private var applicationContext: Context? = null

  private var lastVolumeChangeTime = 0L
  private var lastDirection = 0
  private var lastCallModeTime = 0L
  private var lastStreamType = -1

  private val volumeReceiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action == "android.media.VOLUME_CHANGED_ACTION") {
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
        val now = System.currentTimeMillis()
        
        if (audioManager.mode == android.media.AudioManager.MODE_IN_CALL || audioManager.mode == android.media.AudioManager.MODE_IN_COMMUNICATION) {
            lastCallModeTime = now
            lastVolumeChangeTime = 0L
            return
        }
        
        // Cooldown de 2 secondes après un appel pour éviter les déclenchements par le système
        if (now - lastCallModeTime < 2000) {
            lastVolumeChangeTime = 0L
            return
        }

        val volume = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_VALUE", -1)
        val prevVolume = intent.getIntExtra("android.media.EXTRA_PREV_VOLUME_STREAM_VALUE", -1)
        val streamType = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", -1)
        
        val direction = if (volume > prevVolume) 1 else if (volume < prevVolume) -1 else 0
        
        if (lastVolumeChangeTime > 0) {
          val timeDiff = now - lastVolumeChangeTime
          
          // Si le changement concerne un stream différent, on réinitialise.
          if (streamType != lastStreamType) {
              lastStreamType = streamType
              lastDirection = direction
              lastVolumeChangeTime = now
              return
          }
          
          // Cas 1 : Pression dans deux directions opposées rapidement (Haut puis Bas)
          val isOpposite = direction != 0 && lastDirection != 0 && direction != lastDirection
          
          // Cas 2 : Deux événements très très rapprochés (< 250ms) MAIS de directions différentes
          val isSimultaneous = timeDiff < 250 && direction != lastDirection
          
          if ((isOpposite && timeDiff < 1000) || isSimultaneous) {
            lastVolumeChangeTime = 0L
            lastDirection = 0
            lastStreamType = -1
            Handler(Looper.getMainLooper()).post {
              eventSink?.success("sos_trigger")
            }
            return
          }
        }

        lastStreamType = streamType
        lastDirection = direction
        lastVolumeChangeTime = now
      }
    }
  }

  override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    eventChannel = EventChannel(flutterPluginBinding.binaryMessenger, "power_button_plugin/events")
    eventChannel.setStreamHandler(this)
    applicationContext = flutterPluginBinding.applicationContext
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    eventChannel.setStreamHandler(null)
    applicationContext = null
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    eventSink = events
    val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
    applicationContext?.registerReceiver(volumeReceiver, filter)
  }

  override fun onCancel(arguments: Any?) {
    eventSink = null
    try {
        applicationContext?.unregisterReceiver(volumeReceiver)
    } catch (e: Exception) {}
  }
}
