package com.arkanefans.servllama

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.system.Os

/** A bound worker applies its environment before loading native code and owns no Flutter engine. */
abstract class NativeProcessService : Service() {
    protected val main = Handler(Looper.getMainLooper())
    private var client: Messenger? = null
    private var initialized = false
    private var ending = false
    private val parentDied = IBinder.DeathRecipient { main.post { terminate() } }
    private val messenger = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(message: Message) {
            if (message.what != NativeProcessWire.REQUEST) return
            // Handler messages are recycled after this method returns. Keep reply routing
            // independently of the Message while native work runs asynchronously.
            val requestId = message.arg1
            val responseTo = message.replyTo
            val reply: (Map<String, Any?>?, String?) -> Unit = { result, error -> main.post {
                val response = Message.obtain(null, NativeProcessWire.RESPONSE, requestId, 0).apply {
                    data = Bundle().apply {
                        if (result != null) putBundle("result", NativeProcessWire.encode(result))
                        if (error != null) putString("error", error)
                    }
                }
                try { responseTo.send(response) } catch (_: Exception) { terminate() }
            } }
            val args = message.data.getBundle("arguments")?.let(NativeProcessWire::decode) ?: emptyMap()
            try {
                when (val method = message.data.getString("method")) {
                    "initialize" -> {
                        check(!initialized)
                        client = responseTo
                        client!!.binder.linkToDeath(parentDied, 0)
                        @Suppress("UNCHECKED_CAST")
                        val environment = args["environment"] as? Map<String, String> ?: emptyMap()
                        for ((name, value) in environment) Os.setenv(name, value, true)
                        initialized = true
                        reply(mapOf("pid" to Process.myPid()), null)
                    }
                    "shutdown" -> terminate()
                    else -> { check(initialized); handleRequest(method ?: "", args, reply) }
                }
            } catch (_: Exception) { reply(null, "native_process_request_failed") }
        }
    })
    override fun onBind(intent: Intent): IBinder = messenger.binder
    override fun onUnbind(intent: Intent): Boolean { terminate(); return false }
    override fun onDestroy() { terminate(); super.onDestroy() }
    protected abstract fun handleRequest(method: String, arguments: Map<String, Any?>, reply: (Map<String, Any?>?, String?) -> Unit)
    protected fun emit(event: Map<String, Any?>) {
        try { client?.send(Message.obtain(null, NativeProcessWire.EVENT).apply { data = NativeProcessWire.encode(event) }) }
        catch (_: Exception) { terminate() }
    }
    private fun terminate() {
        if (ending) return
        ending = true
        try { client?.binder?.unlinkToDeath(parentDied, 0) } catch (_: Exception) { }
        stopSelf()
        Process.killProcess(Process.myPid())
    }
}
