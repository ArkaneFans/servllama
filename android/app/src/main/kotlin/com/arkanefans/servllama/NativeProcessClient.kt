package com.arkanefans.servllama

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process

/** Messenger RPC and Binder lifetime for a single private app process. */
internal class NativeProcessClient(
    context: Context,
    private val service: Class<out android.app.Service>,
    private val requestTimeoutMillis: Long = 15_000,
) : NativeProcessTransport, ServiceConnection {
    private val context = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val receiver = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(message: Message) {
            val data = message.data
            if (message.what == NativeProcessWire.EVENT) { listener?.event(NativeProcessWire.decode(data)); return }
            val reply = pending.remove(message.arg1) ?: return
            reply.invoke(data.getBundle("result")?.let(NativeProcessWire::decode), data.getString("error"))
        }
    })
    private val pending = mutableMapOf<Int, (Map<String, Any?>?, String?) -> Unit>()
    private var listener: NativeProcessTransport.Listener? = null
    private var remote: Messenger? = null
    private var binder: IBinder? = null
    private var bound = false
    private var closing = false
    private var finished = false
    private var pid = 0
    private var nextId = 0
    private var environment: Map<String, String> = emptyMap()
    private val died = IBinder.DeathRecipient { main.post { finish(if (closing) null else "process_died") } }

    override fun open(environment: Map<String, String>, listener: NativeProcessTransport.Listener) {
        this.environment = environment
        this.listener = listener
        try {
            bound = context.bindService(Intent(context, service), this, Context.BIND_AUTO_CREATE)
            if (!bound) finish("process_bind_failed")
        } catch (_: Exception) { finish("process_bind_failed") }
        main.postDelayed({ if (!finished && remote == null) { close(); finish("process_bind_timeout") } }, requestTimeoutMillis)
    }

    override fun onServiceConnected(name: ComponentName, service: IBinder) {
        if (finished || !bound) { unbind(); return }
        binder = service
        remote = Messenger(service)
        try { service.linkToDeath(died, 0) } catch (_: Exception) { finish("process_died"); return }
        if (closing) { shutdown(); return }
        request("initialize", mapOf("environment" to environment)) { result, error ->
            if (finished) return@request
            pid = (result?.get("pid") as? Number)?.toInt() ?: 0
            if (error != null) close() else if (closing) shutdown() else listener?.ready()
        }
    }
    override fun onServiceDisconnected(name: ComponentName) { finish(if (closing) null else "process_died") }
    override fun onBindingDied(name: ComponentName) { finish("process_binding_died") }
    override fun onNullBinding(name: ComponentName) { finish("process_bind_failed") }

    override fun request(method: String, arguments: Map<String, Any?>, reply: (Map<String, Any?>?, String?) -> Unit) {
        val messenger = remote
        if (finished || messenger == null) { reply(null, "process_unavailable"); return }
        val id = ++nextId
        pending[id] = reply
        val message = Message.obtain(null, NativeProcessWire.REQUEST, id, 0).apply {
            replyTo = receiver
            data = Bundle().apply { putString("method", method); putBundle("arguments", NativeProcessWire.encode(arguments)) }
        }
        try { messenger.send(message) } catch (_: Exception) {
            pending.remove(id)?.invoke(null, "process_request_failed")
            close()
        }
        main.postDelayed({ pending.remove(id)?.invoke(null, "process_request_timeout") }, requestTimeoutMillis)
    }

    override fun close() {
        if (finished || closing) return
        closing = true
        if (remote != null) shutdown() else if (!bound) finish(null)
    }
    private fun shutdown() {
        request("shutdown", emptyMap()) { _, _ -> }
        // Remove BIND_AUTO_CREATE before exiting, so Android cannot restart the
        // worker for this connection. The independent death link still owns cleanup.
        unbind()
        // The service exits itself. A stalled main thread can also be ended by its same-UID owner.
        main.postDelayed({
            if (!finished && binder?.isBinderAlive == true && pid > 0 && pid != Process.myPid()) Process.killProcess(pid)
        }, 2_000)
    }
    private fun finish(error: String?) {
        if (finished) return
        finished = true
        try { binder?.unlinkToDeath(died, 0) } catch (_: Exception) { }
        unbind()
        remote = null
        val waiting = pending.values.toList()
        pending.clear()
        listener?.closed(error)
        for (reply in waiting) reply(null, error ?: "process_closed")
    }
    private fun unbind() {
        if (!bound) return
        bound = false
        try { context.unbindService(this) } catch (_: IllegalArgumentException) { }
    }
}

internal object NativeProcessWire {
    const val REQUEST = 1
    const val RESPONSE = 2
    const val EVENT = 3
    fun encode(values: Map<String, Any?>): Bundle = Bundle().apply {
        for ((key, value) in values) when (value) {
            null -> putString(key, null)
            is String -> putString(key, value)
            is Boolean -> putBoolean(key, value)
            is Int -> putInt(key, value)
            is Long -> putLong(key, value)
            is Map<*, *> -> {
                @Suppress("UNCHECKED_CAST")
                putBundle(key, encode(value as Map<String, Any?>))
            }
            is List<*> -> if (value.all { it is String }) {
                @Suppress("UNCHECKED_CAST")
                putStringArrayList(key, ArrayList(value as List<String>))
            } else {
                @Suppress("UNCHECKED_CAST")
                putParcelableArrayList(key, ArrayList(value.map { encode(it as Map<String, Any?>) }))
            }
            else -> error("Unsupported native process message")
        }
    }
    @Suppress("DEPRECATION")
    fun decode(bundle: Bundle): Map<String, Any?> = bundle.keySet().associateWith { key ->
        when (val value = bundle.get(key)) {
            is Bundle -> decode(value)
            is ArrayList<*> -> value.map { if (it is Bundle) decode(it) else it }
            else -> value
        }
    }
}
