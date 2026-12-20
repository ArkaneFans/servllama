package com.arkanefans.servllama

import androidx.annotation.Keep

/** JNI is loaded only in the disposable service process. */
@Keep
internal class LlamaNativeRuntime(private val directory: String, private val log: (Long, Int, ByteArray) -> Unit) : LlamaNativeRunController.NativeApi {
    private var initialized = false
    @Synchronized private fun ensureLoaded() {
        if (initialized) return
        System.loadLibrary("servllama_llama_jni")
        check(nativeInitialize(directory) == 2) { "llama.cpp JNI ABI mismatch" }
        initialized = true
    }
    override fun prepare(id: Long): Boolean { ensureLoaded(); return nativePrepare(id) }
    override fun abandon(id: Long): Boolean = nativeAbandon(id)
    override fun currentRun(): Long = if (initialized) nativeCurrentRun() else 0
    override fun run(id: Long, args: Array<String>): Int = nativeRun(id, args, directory)
    override fun stop(id: Long): Boolean = nativeStop(id)
    override fun probe(): String { ensureLoaded(); return nativeProbe(directory) }
    @Keep private fun onNativeLog(id: Long, level: Int, bytes: ByteArray) = log(id, level, bytes)
    private external fun nativeInitialize(directory: String): Int
    private external fun nativeCurrentRun(): Long
    private external fun nativePrepare(id: Long): Boolean
    private external fun nativeAbandon(id: Long): Boolean
    private external fun nativeRun(id: Long, args: Array<String>, directory: String): Int
    private external fun nativeStop(id: Long): Boolean
    private external fun nativeProbe(directory: String): String
}
