package com.example.power_button_plugin

import android.Manifest
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Plugin Beacon :
 * - EventChannel volume → déclenchement SOS (Volume Haut + Bas)
 * - MethodChannel beacon/sim_info → SIM, SMS, Android ID
 *
 * Protection anti faux-positifs : aucun SOS pendant un appel ni pendant
 * [POST_CALL_COOLDOWN_MS] après la fin d'un appel.
 */
class PowerButtonPlugin : FlutterPlugin, EventChannel.StreamHandler,
    MethodChannel.MethodCallHandler {

  companion object {
    /** Délai pendant lequel le SOS Volume reste bloqué après un appel. */
    private const val POST_CALL_COOLDOWN_MS = 8_000L

    // Constantes stream (évite les symboles dépréciés / retirés selon le SDK).
    private const val STREAM_VOICE_CALL = AudioManager.STREAM_VOICE_CALL
    private const val STREAM_BLUETOOTH_SCO = 6
    private const val STREAM_DTMF = AudioManager.STREAM_DTMF
  }

  private lateinit var eventChannel: EventChannel
  private lateinit var methodChannel: MethodChannel
  private var eventSink: EventChannel.EventSink? = null
  private var applicationContext: Context? = null

  private var lastVolumeChangeTime = 0L
  private var lastDirection = 0
  private var lastCallEndedAt = 0L
  private var isInCall = false
  private var triggerCooldownUntil = 0L
  private var volumeReceiverRegistered = false
  private var phoneReceiverRegistered = false

  private val volumeReceiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action != "android.media.VOLUME_CHANGED_ACTION") return

      val audioManager =
        context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
      val now = System.currentTimeMillis()

      refreshCallStateFromAudio(audioManager, now)

      // 1) Pendant un appel → ignorer + reset du geste.
      if (isInCall || isAudioInCallMode(audioManager)) {
        markInCall(now)
        resetVolumeGesture()
        android.util.Log.d("BeaconVolume", "Ignoré : appel en cours")
        return
      }

      // 2) Juste après un appel → ignorer (ajustements volume système).
      if (now - lastCallEndedAt < POST_CALL_COOLDOWN_MS) {
        resetVolumeGesture()
        android.util.Log.d(
          "BeaconVolume",
          "Ignoré : cooldown post-appel (${now - lastCallEndedAt}ms)",
        )
        return
      }

      // 3) Streams vocaux → jamais un geste SOS utilisateur.
      val streamType = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", -1)
      if (isVoiceRelatedStream(streamType)) {
        resetVolumeGesture()
        android.util.Log.d("BeaconVolume", "Ignoré : stream vocal ($streamType)")
        return
      }

      if (now < triggerCooldownUntil) return

      val volume = intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_VALUE", -1)
      val prevVolume =
        intent.getIntExtra("android.media.EXTRA_PREV_VOLUME_STREAM_VALUE", -1)

      val direction = when {
        volume > prevVolume -> 1
        volume < prevVolume -> -1
        else -> 0
      }
      if (direction == 0) return

      android.util.Log.d(
        "BeaconVolume",
        "volume change dir=$direction prev=$prevVolume now=$volume lastDir=$lastDirection",
      )

      // Volume Haut puis Bas (ou l'inverse) en moins de 1,5 s.
      if (lastDirection != 0 && lastDirection != direction && lastVolumeChangeTime > 0) {
        val timeDiff = now - lastVolumeChangeTime
        if (timeDiff in 1..1500) {
          refreshCallStateFromAudio(audioManager, now)
          if (isInCall || now - lastCallEndedAt < POST_CALL_COOLDOWN_MS) {
            resetVolumeGesture()
            android.util.Log.d("BeaconVolume", "Trigger annulé : appel/cooldown")
            return
          }

          lastDirection = 0
          lastVolumeChangeTime = 0L
          triggerCooldownUntil = now + 3000
          android.util.Log.i("BeaconVolume", "SOS trigger (${timeDiff}ms)")
          Handler(Looper.getMainLooper()).post {
            eventSink?.success("sos_trigger")
          }
          return
        }
      }

      lastDirection = direction
      lastVolumeChangeTime = now
    }
  }

  private val phoneStateReceiver = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
      if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return

      val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
      val now = System.currentTimeMillis()

      when (state) {
        TelephonyManager.EXTRA_STATE_RINGING,
        TelephonyManager.EXTRA_STATE_OFFHOOK,
        -> {
          markInCall(now)
          resetVolumeGesture()
        }
        TelephonyManager.EXTRA_STATE_IDLE -> {
          if (isInCall) {
            markCallEnded(now)
          }
        }
      }
    }
  }

  private fun resetVolumeGesture() {
    lastDirection = 0
    lastVolumeChangeTime = 0L
  }

  private fun markInCall(now: Long) {
    if (!isInCall) {
      android.util.Log.i("BeaconVolume", "Entrée en appel — SOS Volume bloqué")
    }
    isInCall = true
    lastCallEndedAt = now
  }

  private fun markCallEnded(now: Long) {
    if (isInCall) {
      android.util.Log.i(
        "BeaconVolume",
        "Fin d'appel — cooldown ${POST_CALL_COOLDOWN_MS}ms",
      )
    }
    isInCall = false
    lastCallEndedAt = now
    resetVolumeGesture()
  }

  private fun isAudioInCallMode(audioManager: AudioManager): Boolean {
    return audioManager.mode == AudioManager.MODE_IN_CALL ||
      audioManager.mode == AudioManager.MODE_IN_COMMUNICATION ||
      audioManager.mode == AudioManager.MODE_RINGTONE
  }

  private fun refreshCallStateFromAudio(audioManager: AudioManager, now: Long) {
    if (isAudioInCallMode(audioManager)) {
      markInCall(now)
    } else if (isInCall && now - lastCallEndedAt > POST_CALL_COOLDOWN_MS) {
      // Filet si le broadcast téléphone a été manqué.
      markCallEnded(now)
    }
  }

  private fun isVoiceRelatedStream(streamType: Int): Boolean {
    return streamType == STREAM_VOICE_CALL ||
      streamType == STREAM_BLUETOOTH_SCO ||
      streamType == STREAM_DTMF
  }

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    applicationContext = binding.applicationContext

    eventChannel = EventChannel(binding.binaryMessenger, "power_button_plugin/events")
    eventChannel.setStreamHandler(this)

    methodChannel = MethodChannel(binding.binaryMessenger, "beacon/sim_info")
    methodChannel.setMethodCallHandler(this)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    eventChannel.setStreamHandler(null)
    methodChannel.setMethodCallHandler(null)
    unregisterVolumeReceiver()
    unregisterPhoneStateReceiver()
    applicationContext = null
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    eventSink = events
    registerVolumeReceiver()
    registerPhoneStateReceiver()
  }

  override fun onCancel(arguments: Any?) {
    eventSink = null
    unregisterVolumeReceiver()
    unregisterPhoneStateReceiver()
  }

  private fun registerVolumeReceiver() {
    val context = applicationContext ?: return
    if (volumeReceiverRegistered) return
    val filter = IntentFilter("android.media.VOLUME_CHANGED_ACTION")
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      context.registerReceiver(volumeReceiver, filter, Context.RECEIVER_EXPORTED)
    } else {
      @Suppress("UnspecifiedRegisterReceiverFlag")
      context.registerReceiver(volumeReceiver, filter)
    }
    volumeReceiverRegistered = true
    android.util.Log.i("BeaconVolume", "Volume receiver registered")
  }

  private fun unregisterVolumeReceiver() {
    val context = applicationContext ?: return
    if (!volumeReceiverRegistered) return
    try {
      context.unregisterReceiver(volumeReceiver)
    } catch (_: Exception) {
    }
    volumeReceiverRegistered = false
  }

  private fun registerPhoneStateReceiver() {
    val context = applicationContext ?: return
    if (phoneReceiverRegistered) return

    try {
      val filter = IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED)
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        context.registerReceiver(phoneStateReceiver, filter, Context.RECEIVER_EXPORTED)
      } else {
        @Suppress("UnspecifiedRegisterReceiverFlag")
        context.registerReceiver(phoneStateReceiver, filter)
      }
      phoneReceiverRegistered = true
      android.util.Log.i("BeaconVolume", "Phone state receiver registered")
    } catch (e: Exception) {
      android.util.Log.w(
        "BeaconVolume",
        "Phone state receiver non enregistré (${e.message}) — fallback AudioManager",
      )
    }
  }

  private fun unregisterPhoneStateReceiver() {
    val context = applicationContext ?: return
    if (!phoneReceiverRegistered) return
    try {
      context.unregisterReceiver(phoneStateReceiver)
    } catch (_: Exception) {
    }
    phoneReceiverRegistered = false
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getSubscriptions" -> {
        try {
          result.success(getSubscriptions())
        } catch (e: Exception) {
          result.error("SIM_ERROR", e.message, null)
        }
      }

      "sendSms" -> {
        val to = call.argument<String>("to")
        val message = call.argument<String>("message")
        val subscriptionId = call.argument<Int>("subscriptionId")
        if (to.isNullOrBlank() || message.isNullOrBlank()) {
          result.error("INVALID_ARGS", "to and message are required", null)
          return
        }
        try {
          sendSms(to, message, subscriptionId)
          result.success(true)
        } catch (e: Exception) {
          result.error("SMS_ERROR", e.message, null)
        }
      }

      "getAndroidId" -> {
        val context = applicationContext
        if (context == null) {
          result.error("NO_CONTEXT", "Application context unavailable", null)
          return
        }
        val id = Settings.Secure.getString(
          context.contentResolver,
          Settings.Secure.ANDROID_ID,
        )
        result.success(id)
      }

      else -> result.notImplemented()
    }
  }

  @SuppressLint("MissingPermission")
  private fun getSubscriptions(): List<Map<String, Any?>> {
    val context = applicationContext
      ?: throw IllegalStateException("Application context unavailable")

    if (!hasPhonePermission(context)) {
      throw SecurityException("READ_PHONE_STATE permission not granted")
    }

    val subscriptionManager =
      context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as SubscriptionManager

    val infos = try {
      subscriptionManager.activeSubscriptionInfoList
    } catch (e: SecurityException) {
      throw e
    } ?: emptyList()

    return infos.map { info ->
      mapOf(
        "slotIndex" to info.simSlotIndex,
        "subscriptionId" to info.subscriptionId,
        "carrierName" to (info.carrierName?.toString() ?: ""),
        "number" to (info.number ?: ""),
        "displayName" to (info.displayName?.toString() ?: ""),
      )
    }
  }

  private fun hasPhonePermission(context: Context): Boolean {
    return ContextCompat.checkSelfPermission(
      context,
      Manifest.permission.READ_PHONE_STATE,
    ) == PackageManager.PERMISSION_GRANTED
  }

  @Suppress("DEPRECATION")
  private fun sendSms(to: String, message: String, subscriptionId: Int?) {
    val context = applicationContext
      ?: throw IllegalStateException("Application context unavailable")

    if (ContextCompat.checkSelfPermission(context, Manifest.permission.SEND_SMS)
      != PackageManager.PERMISSION_GRANTED
    ) {
      throw SecurityException("SEND_SMS permission not granted")
    }

    val smsManager = resolveSmsManager(subscriptionId)
    val parts = smsManager.divideMessage(message)
    if (parts != null && parts.size > 1) {
      smsManager.sendMultipartTextMessage(to, null, parts, null, null)
    } else {
      smsManager.sendTextMessage(to, null, message, null, null)
    }
  }

  @Suppress("DEPRECATION")
  private fun resolveSmsManager(subscriptionId: Int?): SmsManager {
    val context = applicationContext
      ?: throw IllegalStateException("Application context unavailable")
    val subId = subscriptionId ?: -1

    return if (subId >= 0) {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        context.getSystemService(SmsManager::class.java)
          .createForSubscriptionId(subId)
      } else {
        SmsManager.getSmsManagerForSubscriptionId(subId)
      }
    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      context.getSystemService(SmsManager::class.java)
    } else {
      SmsManager.getDefault()
    }
  }
}
