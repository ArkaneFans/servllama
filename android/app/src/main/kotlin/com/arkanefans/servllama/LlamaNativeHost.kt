package com.arkanefans.servllama

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/** App-lifetime Flutter proxy; native code and registries belong to :llama. */
class LlamaNativeHost(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private var sink: EventChannel.EventSink? = null
    private var lastExit: Map<String, Any?>? = null
    private val pendingLogs = LlamaNativeLogBuffer()
    private val controller = NativeProcessController(
        create = { NativeProcessClient(context, LlamaRuntimeService::class.java) },
        onEvent = { event ->
            if (event["state"] == "exited") lastExit = event
            if (sink == null && event["state"] == "logs") {
                for (entry in event["entries"] as List<*>) {
                    val line = entry as Map<*, *>
                    pendingLogs.add((event["runId"] as Number).toLong(), (line["level"] as Number).toInt(), line["message"] as String)
                }
            } else sink?.success(event)
        },
    )
    init {
        EventChannel(messenger, "$CHANNEL/events").setStreamHandler(this)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> controller.probe(call.argument<Map<String, String>>("environment") ?: emptyMap()) { output, error ->
                    if (error == null) result.success(output) else result.error(error, "JNI device probe could not complete", null)
                }
                "snapshot" -> result.success(controller.snapshot())
                "start" -> controller.start(
                    call.argument<Number>("runId")?.toLong() ?: 0,
                    call.argument<String>("backend") ?: "",
                    call.argument<List<String>>("args") ?: emptyList(),
                    call.argument<Map<String, String>>("environment") ?: emptyMap(),
                ) { result.success(it) }
                "stop" -> controller.stop(call.argument<Number>("runId")?.toLong() ?: 0) { result.success(it) }
                else -> result.notImplemented()
            }
        }
    }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        for ((id, lines) in pendingLogs.drain().groupBy { it.runId }) {
            events.success(mapOf("state" to "logs", "runId" to id,
                "entries" to lines.map { mapOf("level" to it.level, "message" to it.message) }))
        }
        lastExit?.let(events::success)
    }
    override fun onCancel(arguments: Any?) { sink = null }
    private companion object { const val CHANNEL = "com.arkanefans.servllama/llama_native" }
}
