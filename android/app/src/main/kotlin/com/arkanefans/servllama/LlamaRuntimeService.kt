package com.arkanefans.servllama

/** One probe or inference run per process; the client retires it after completion. */
class LlamaRuntimeService : NativeProcessService() {
    private val logs = LlamaNativeLogBuffer()
    private val flushLogs = Runnable { flushNativeLogs() }
    private val controller by lazy {
        LlamaNativeRunController(
            LlamaNativeRuntime(applicationInfo.nativeLibraryDir) { id, level, bytes ->
                if (logs.add(id, level, String(bytes, Charsets.UTF_8))) main.postDelayed(flushLogs, 16)
            },
            onExited = { event -> main.post {
                main.removeCallbacks(flushLogs)
                flushNativeLogs()
                emit(event)
            } },
            stopTimeoutMillis = 5_000,
        )
    }
    override fun handleRequest(method: String, arguments: Map<String, Any?>, reply: (Map<String, Any?>?, String?) -> Unit) {
        when (method) {
            "probe" -> controller.probe { output, error -> reply(output?.let { mapOf("output" to it) }, error) }
            "start" -> {
                val id = (arguments["runId"] as Number).toLong()
                val backend = arguments["backend"] as String
                @Suppress("UNCHECKED_CAST") val args = arguments["args"] as List<String>
                controller.start(id, backend, args.toTypedArray()) { reply(it, null) }
            }
            "stop" -> controller.stop((arguments["runId"] as Number).toLong()) { reply(it, null) }
            else -> reply(null, "unknown_native_request")
        }
    }
    private fun flushNativeLogs() {
        for ((id, entries) in logs.drain().groupBy { it.runId }) {
            emit(mapOf("state" to "logs", "runId" to id,
                "entries" to entries.map { mapOf("level" to it.level, "message" to it.message) }))
        }
    }
}
