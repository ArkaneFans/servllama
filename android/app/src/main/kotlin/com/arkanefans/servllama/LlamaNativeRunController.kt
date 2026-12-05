package com.arkanefans.servllama

import java.util.concurrent.Executors
import java.util.concurrent.ExecutorService

/** Platform transport only. Flutter's EngineRuntimeProvider chooses and owns
 * the single LLM; this controller serializes JNI operations and joins its worker. */
internal class LlamaNativeRunController(
    private val api: NativeApi,
    private val onExited: (Map<String, Any?>) -> Unit,
    private val stopTimeoutMillis: Long = 30_000,
    private val control: ExecutorService = Executors.newSingleThreadExecutor { task ->
        Thread(task, "servllama-jni-control")
    },
) {
    interface NativeApi {
        fun prepare(id: Long): Boolean
        fun abandon(id: Long): Boolean
        fun currentRun(): Long
        fun run(id: Long, args: Array<String>): Int
        fun stop(id: Long): Boolean
        fun probe(): String
    }

    private class Run(val id: Long, val backend: String) {
        var thread: Thread? = null
        @Volatile var confirmed = false
        @Volatile var exitCode = 70
    }

    private var active: Run? = null

    private fun snapshotNow(): Map<String, Any?> = mapOf(
        "hasResources" to (active != null), "runId" to active?.id,
    )

    fun snapshot(reply: (Map<String, Any?>) -> Unit) = control.execute { reply(snapshotNow()) }

    fun probe(reply: (String?, String?) -> Unit) = control.execute {
        if (active != null) reply(null, "native_busy")
        else try { reply(api.probe(), null) }
        catch (_: Throwable) { reply(null, "native_probe_failed") }
    }

    fun start(id: Long, backend: String, args: Array<String>, reply: (Map<String, Any?>) -> Unit) = control.execute {
        fun rejected(code: String) = reply(snapshotNow() + mapOf("accepted" to false, "error" to code))
        if (id <= 0 || backend !in setOf("opencl", "hexagon")) {
            rejected("invalid_native_start")
        } else if (active != null) {
            rejected("native_busy")
        } else {
            try {
                if (!api.prepare(id)) {
                    val nativeId = api.currentRun()
                    if (nativeId != 0L) active = Run(nativeId, backend)
                    rejected("native_busy")
                    return@execute
                }
            } catch (_: Throwable) {
                rejected("native_unavailable")
                return@execute
            }
            val run = Run(id, backend)
            active = run
            val thread = Thread({
                try {
                    run.exitCode = api.run(id, args)
                    run.confirmed = true
                } catch (_: Throwable) {
                    // JNI conversion can fail before entering the prepared run.
                    run.confirmed = try { api.abandon(id) || api.currentRun() == 0L }
                    catch (_: Throwable) { false }
                } finally {
                    control.execute {
                        run.thread?.join()
                        if (run.confirmed) complete(run)
                    }
                }
            }, "servllama-$backend-$id")
            run.thread = thread
            try {
                thread.start()
                reply(snapshotNow() + ("accepted" to true))
            } catch (_: Throwable) {
                run.confirmed = try { api.abandon(id) || api.currentRun() == 0L }
                catch (_: Throwable) { false }
                if (run.confirmed) complete(run)
                rejected("native_thread_failed")
            }
        }
    }

    fun stop(id: Long, reply: (Map<String, Any?>) -> Unit) = control.execute {
        val run = active
        if (run == null) {
            reply(snapshotNow() + ("stopped" to true))
        } else if (run.id != id) {
            reply(snapshotNow() + mapOf("stopped" to false, "error" to "stale_native_run"))
        } else {
            try {
                api.stop(id)
                run.thread?.join(stopTimeoutMillis)
                if (run.thread?.isAlive != true && (run.confirmed || api.abandon(id) || api.currentRun() == 0L)) {
                    complete(run)
                    reply(snapshotNow() + ("stopped" to true))
                } else {
                    reply(snapshotNow() + mapOf("stopped" to false, "error" to "native_stop_timeout"))
                }
            } catch (_: Throwable) {
                // Keep the run until a confirmed native return or an explicit retry.
                reply(snapshotNow() + mapOf("stopped" to false, "error" to "native_stop_failed"))
            }
        }
    }

    private fun complete(run: Run) {
        if (active !== run) return
        active = null
        onExited(mapOf("state" to "exited", "runId" to run.id,
            "backend" to run.backend, "exitCode" to run.exitCode))
    }
}
