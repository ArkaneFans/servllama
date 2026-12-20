package com.arkanefans.servllama

/** A transport owns one Android process. Closed means Binder death was confirmed. */
internal interface NativeProcessTransport {
    interface Listener {
        fun ready()
        fun event(value: Map<String, Any?>)
        fun closed(error: String?)
    }
    fun open(environment: Map<String, String>, listener: Listener)
    fun request(method: String, arguments: Map<String, Any?>, reply: (Map<String, Any?>?, String?) -> Unit)
    fun close()
}

/** Main-thread lifecycle for a disposable native worker. No model or engine policy lives here. */
internal class NativeProcessController(
    private val create: () -> NativeProcessTransport,
    private val onEvent: (Map<String, Any?>) -> Unit,
) {
    private class Session(val process: NativeProcessTransport, val id: Long?, val backend: String) {
        var ready = false
        var stopping = false
        var stopSent = false
        var closing = false
        var exit: Map<String, Any?>? = null
        var startReply: ((Map<String, Any?>) -> Unit)? = null
        var probeReply: ((String?, String?) -> Unit)? = null
        var probeResult: Map<String, Any?>? = null
        var error: String? = null
        val stopReplies = mutableListOf<(Map<String, Any?>) -> Unit>()
    }
    private var active: Session? = null
    private val queuedProbes = java.util.ArrayDeque<() -> Unit>()

    fun snapshot(): Map<String, Any?> = mapOf(
        "hasResources" to (active?.id != null), "runId" to active?.id,
    )

    fun probe(environment: Map<String, String>, reply: (String?, String?) -> Unit) {
        if (active != null) {
            if (active?.id == null) queuedProbes.addLast { probe(environment, reply) }
            else reply(null, "process_busy")
            return
        }
        val session = Session(create(), null, "")
        session.probeReply = reply
        open(session, environment) {
            session.process.request("probe", emptyMap()) { result, error ->
                if (active !== session) return@request
                session.probeResult = result
                session.error = error
                close(session)
            }
        }
    }

    fun start(id: Long, backend: String, args: List<String>, environment: Map<String, String>, reply: (Map<String, Any?>) -> Unit) {
        if (active != null) { reply(snapshot() + mapOf("accepted" to false, "error" to "process_busy")); return }
        val session = Session(create(), id, backend)
        session.startReply = reply
        open(session, environment) {
            if (session.stopping) { close(session); return@open }
            session.process.request("start", mapOf("runId" to id, "backend" to backend, "args" to args)) { result, error ->
                if (active !== session) return@request
                if (error != null || result?.get("accepted") != true) {
                    session.error = error ?: result?.get("error") as? String ?: "native_start_failed"
                    close(session)
                } else {
                    val respond = session.startReply
                    session.startReply = null
                    respond?.invoke(snapshot() + ("accepted" to true))
                    if (session.stopping) stopReady(session)
                }
            }
        }
    }

    fun stop(id: Long, reply: (Map<String, Any?>) -> Unit) {
        val session = active
        if (session?.id == null) { reply(snapshot() + ("stopped" to true)); return }
        if (session.id != id) {
            reply(snapshot() + mapOf("stopped" to false, "error" to "stale_native_run")); return
        }
        session.stopReplies.add(reply)
        if (session.stopping || session.closing) return
        session.stopping = true
        if (session.ready) stopReady(session)
    }

    private fun stopReady(session: Session) {
        if (session.closing || session.stopSent) return
        session.stopSent = true
        session.process.request("stop", mapOf("runId" to session.id)) { _, _ ->
            if (active === session) close(session)
        }
    }

    private fun open(session: Session, environment: Map<String, String>, task: () -> Unit) {
        active = session
        session.process.open(environment.toMap(), object : NativeProcessTransport.Listener {
            override fun ready() {
                if (active !== session) return
                session.ready = true
                if (session.closing || session.stopping) close(session) else task()
            }
            override fun event(value: Map<String, Any?>) {
                if (active !== session || value["runId"] != session.id) return
                if (value["state"] == "exited") { session.exit = value; close(session) }
                else onEvent(value)
            }
            override fun closed(error: String?) {
                if (active !== session) return
                active = null
                val released = mapOf<String, Any?>("hasResources" to false, "runId" to null)
                val startReply = session.startReply
                session.startReply = null
                startReply?.invoke(released + mapOf("accepted" to false, "error" to (session.error ?: error ?: "native_cancelled")))
                if (session.id == null) {
                    session.probeReply?.invoke(session.probeResult?.get("output") as? String, session.error ?: error)
                } else {
                    onEvent(session.exit ?: mapOf("state" to "exited", "runId" to session.id,
                        "backend" to session.backend, "exitCode" to if (session.stopping) 130 else 70))
                }
                for (respond in session.stopReplies) respond(released + ("stopped" to true))
                if (active == null && queuedProbes.isNotEmpty()) queuedProbes.removeFirst().invoke()
            }
        })
    }

    private fun close(session: Session) {
        if (session.closing) return
        session.closing = true
        session.process.close()
    }
}
