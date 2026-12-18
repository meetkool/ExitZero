package com.example.my_first_app

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Extends AudioServiceActivity rather than FlutterActivity so the playback
 * service and the UI share one Flutter engine. Without that the notification's
 * buttons would reach a second, headless copy of the app and the card would
 * never hear about them.
 */
class MainActivity : AudioServiceActivity() {

    private val channelName = "exitzero/camera_capability"

    private var dualCamera: DualCamera? = null
    private val media by lazy { DeviceMedia(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val dual = DualCamera(applicationContext, flutterEngine.renderer)
        dualCamera = dual

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "concurrentSupport" -> result.success(concurrentSupport())

                    "dualStart" -> dual.start { info, error ->
                        // Camera2 answers on a background thread; platform
                        // channel replies have to go back on the main one.
                        runOnUiThread {
                            if (error != null) {
                                result.error("dual_failed", error, null)
                            } else {
                                result.success(info)
                            }
                        }
                    }

                    "dualStop" -> {
                        dual.stop()
                        result.success(true)
                    }

                    "dualRunning" -> result.success(dual.isRunning())

                    "recordStart" -> {
                        // The same rotation numbers that stand the preview
                        // upright stand the recording upright, so they come
                        // from the manifest rather than being guessed here.
                        dual.recorder.backRotation =
                            call.argument<Int>("backRotation") ?: 0
                        dual.recorder.frontRotation =
                            call.argument<Int>("frontRotation") ?: 0
                        dual.recorder.mirrorFront =
                            call.argument<Boolean>("mirrorFront") ?: false

                        if (!dual.canRecord()) {
                            result.error(
                                "record_unavailable",
                                "This device would not give the recorder a " +
                                    "second camera stream.",
                                null,
                            )
                        } else {
                            val error = dual.recorder.start(
                                call.argument<Boolean>("audio") ?: true,
                            )
                            if (error != null) {
                                result.error("record_failed", error, null)
                            } else {
                                result.success(true)
                            }
                        }
                    }

                    "recordStop" -> dual.recorder.stop { info ->
                        // The recorder answers on its GL thread.
                        runOnUiThread { result.success(info) }
                    }

                    "recordState" -> result.success(
                        mapOf(
                            "recording" to dual.recorder.isRecording(),
                            "canRecord" to dual.canRecord(),
                            "elapsedMs" to dual.recorder.elapsedMillis(),
                        ),
                    )

                    "homeWidgetRefresh" -> {
                        // Dart has written new numbers; ask every placed
                        // instance to redraw from them.
                        HomeScreenWidget.refreshAll(applicationContext)
                        result.success(true)
                    }

                    "nextAlarm" -> result.success(media.nextAlarm())

                    "audioTracks" -> result.success(
                        media.audioTracks(call.argument<Int>("limit") ?: 300),
                    )

                    "audioArt" -> result.success(
                        media.audioArt(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("uri") ?: "",
                        ),
                    )

                    "saveAudio" -> result.success(
                        media.saveAudio(
                            call.argument<String>("fileName") ?: "track.mp3",
                            call.argument<ByteArray>("bytes") ?: ByteArray(0),
                            call.argument<String>("title") ?: "",
                            call.argument<String>("artist") ?: "",
                            call.argument<String>("album") ?: "",
                        ),
                    )

                    else -> result.notImplemented()
                }
            }
    }

    override fun onPause() {
        // Two open cameras is a lot to hold. Hand them back when the app is
        // not in front; Android would take them anyway.
        dualCamera?.stop()
        super.onPause()
    }

    override fun onDestroy() {
        dualCamera?.stop()
        dualCamera = null
        super.onDestroy()
    }

    /**
     * Whether this device can stream a front and a back lens at the same time.
     *
     * Flutter's camera plugin only ever opens one camera, and simultaneous
     * front+back is an optional Camera2 feature added in Android 11 that many
     * devices simply do not have. Rather than guess, ask the platform:
     * getConcurrentCameraIds() returns the combinations the hardware can
     * actually run together, and a pair only counts here if one of its
     * cameras faces forward and another faces back.
     */
    private fun concurrentSupport(): Map<String, Any> {
        val out = HashMap<String, Any>()
        out["sdkInt"] = Build.VERSION.SDK_INT
        out["release"] = Build.VERSION.RELEASE ?: ""
        out["device"] = "${Build.MANUFACTURER} ${Build.MODEL}"

        val manager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        if (manager == null) {
            out["supported"] = false
            out["reason"] = "No camera service on this device."
            return out
        }

        // Which way each camera id points, so a combination can be judged.
        val facing = HashMap<String, String>()
        try {
            for (id in manager.cameraIdList) {
                val characteristics = manager.getCameraCharacteristics(id)
                facing[id] = when (characteristics.get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_BACK -> "back"
                    CameraCharacteristics.LENS_FACING_EXTERNAL -> "external"
                    else -> "unknown"
                }
            }
        } catch (e: Exception) {
            out["reason"] = "Could not read camera list: ${e.message}"
        }
        out["cameras"] = facing

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            out["supported"] = false
            out["reason"] =
                "Needs Android 11 or newer. This is Android ${Build.VERSION.RELEASE}."
            return out
        }

        return try {
            // Set<Set<String>> of id combinations that can run concurrently.
            val combinations = manager.concurrentCameraIds.map { it.toList().sorted() }
            out["pairs"] = combinations

            val frontAndBack = combinations.any { combo ->
                combo.any { facing[it] == "front" } && combo.any { facing[it] == "back" }
            }
            out["supported"] = frontAndBack

            if (!frontAndBack) {
                out["reason"] = if (combinations.isEmpty()) {
                    "This device reports no concurrent camera combinations at all."
                } else {
                    "It can run some cameras together, but no combination pairs a " +
                        "front lens with a back one."
                }
            }
            out
        } catch (e: Exception) {
            out["supported"] = false
            out["reason"] = "Query failed: ${e.message}"
            out
        }
    }
}
