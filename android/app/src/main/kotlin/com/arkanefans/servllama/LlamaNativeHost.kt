package com.arkanefans.servllama

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.Keep
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** Registered once by AppHost, independent of Activity attachment/recreation. */
class LlamaNativeHost(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private val nativeDirectory = context.applicationInfo.nativeLibraryDir
    @Volatile private var initialized = false
    private var sink: EventChannel.EventSink? = null
    private var lastExit: Map<String, Any?>? = null
    private val logs = LlamaNativeLogBuffer()
    private val flushLogs = Runnable { flushNativeLogs() }
    private val controller = LlamaNativeRunController(object : LlamaNativeRunController.NativeApi {
        override fun prepare(id: Long): Boolean { ensureLoaded(); return nativePrepare(id) }
        override fun abandon(id: Long): Boolean = nativeAbandon(id)
        override fun currentRun(): Long = if (initialized) nativeCurrentRun() else 0
        override fun run(id: Long, args: Array<String>): Int = nativeRun(id, args, nativeDirectory)
        override fun stop(id: Long): Boolean = nativeStop(id)
        override fun probe(): String { ensureLoaded(); return nativeProbe(nativeDirectory) }
    }, onExited = { event -> main.post {
        main.removeCallbacks(flushLogs)
        flushNativeLogs()
        lastExit = event
        sink?.success(event)
    } })

    init {
        EventChannel(messenger, "$CHANNEL/events").setStreamHandler(this)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> controller.probe { output, error -> main.post {
                    if (error == null) result.success(output)
                    else result.error(error, "JNI device probe could not complete", null)
                } }
                "snapshot" -> controller.snapshot { state -> main.post { result.success(state) } }
                "start" -> {
                    val id = call.argument<Number>("runId")?.toLong() ?: 0
                    val backend = call.argument<String>("backend") ?: ""
                    val args = call.argument<List<String>>("args")?.toTypedArray() ?: emptyArray()
                    controller.start(id, backend, args) { state -> main.post { result.success(state) } }
                }
                "stop" -> {
                    val id = call.argument<Number>("runId")?.toLong() ?: 0
                    controller.stop(id) { state -> main.post { result.success(state) } }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Synchronized private fun ensureLoaded() {
        if (initialized) return
        System.loadLibrary("servllama_llama_jni")
        // Vendor clients are loaded by the native registry with the scoped
        // DSP search path already installed, in this classloader namespace.
        check(nativeInitialize(nativeDirectory) == 2) { "llama.cpp JNI ABI mismatch" }
        initialized = true
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        main.removeCallbacks(flushLogs)
        flushNativeLogs()
        // A very fast native failure may precede event-channel attachment.
        lastExit?.let { events.success(it) }
    }
    override fun onCancel(arguments: Any?) { sink = null }

    // Called by the native logger thread, retained by R8 for JNI lookup.
    @Keep private fun onNativeLog(id: Long, level: Int, bytes: ByteArray) {
        if (logs.add(id, level, String(bytes, Charsets.UTF_8))) {
            main.postDelayed(flushLogs, 16)
        }
    }

    private fun flushNativeLogs() {
        val events = sink ?: return
        for ((id, entries) in logs.drain().groupBy { it.runId }) {
            events.success(mapOf("state" to "logs", "runId" to id,
                "entries" to entries.map { mapOf("level" to it.level, "message" to it.message) }))
        }
    }

    private external fun nativeInitialize(directory: String): Int
    private external fun nativeCurrentRun(): Long
    private external fun nativePrepare(id: Long): Boolean
    private external fun nativeAbandon(id: Long): Boolean
    private external fun nativeRun(id: Long, args: Array<String>, directory: String): Int
    private external fun nativeStop(id: Long): Boolean
    private external fun nativeProbe(directory: String): String

    private companion object { const val CHANNEL = "com.arkanefans.servllama/llama_native" }
}
