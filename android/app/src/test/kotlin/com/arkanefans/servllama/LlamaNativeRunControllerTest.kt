package com.arkanefans.servllama

import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class LlamaNativeRunControllerTest {
    private val executor = Executors.newSingleThreadExecutor()
    private val api = FakeApi()
    private val exited = CompletableFuture<Map<String, Any?>>()
    private val controller = LlamaNativeRunController(api, { exited.complete(it) }, 20, executor)

    @After fun cleanup() {
        api.release.countDown()
        api.entered.await(1, TimeUnit.SECONDS)
        if (api.id != 0L) stop(api.id)
        executor.shutdown()
        assertTrue(executor.awaitTermination(2, TimeUnit.SECONDS))
    }

    private fun start(id: Long = 1, backend: String = "hexagon"): Map<String, Any?> {
        val reply = CompletableFuture<Map<String, Any?>>()
        controller.start(id, backend, arrayOf("--model", "/model.gguf")) { reply.complete(it) }
        return reply.get(2, TimeUnit.SECONDS)
    }
    private fun stop(id: Long = 1): Map<String, Any?> {
        val reply = CompletableFuture<Map<String, Any?>>()
        controller.stop(id) { reply.complete(it) }
        return reply.get(2, TimeUnit.SECONDS)
    }

    @Test fun stopTimeoutRetainsTheRunUntilTheWorkerReturns() {
        assertEquals(true, start()["accepted"])
        assertTrue(api.entered.await(1, TimeUnit.SECONDS))
        val pending = stop()
        assertEquals(false, pending["stopped"])
        assertEquals(true, pending["hasResources"])
        assertEquals("native_stop_timeout", pending["error"])
        assertEquals(false, start(2)["accepted"])
        api.release.countDown()
        assertEquals(1L, exited.get(2, TimeUnit.SECONDS)["runId"])
        assertEquals(false, stop()["hasResources"])
    }

    @Test fun staleStopCannotStopTheCurrentRun() {
        start(2, "opencl")
        assertTrue(api.entered.await(1, TimeUnit.SECONDS))
        assertEquals("stale_native_run", stop(1)["error"])
        assertEquals(0, api.stops)
        api.release.countDown()
        exited.get(2, TimeUnit.SECONDS)
    }

    @Test fun prepareHappensBeforeTheWorkerCanEnter() {
        api.release.countDown()
        assertEquals(true, start()["accepted"])
        assertEquals(1, api.prepared)
        assertEquals(0, exited.get(2, TimeUnit.SECONDS)["exitCode"])
    }

    @Test fun rejectedCpuNeverCallsJni() {
        assertEquals(false, start(backend = "cpu")["accepted"])
        assertEquals(0, api.prepared)
    }

    @Test fun nativeLoadFailureDoesNotLeaveAnOwner() {
        api.failPrepare = true
        val failed = start()
        assertEquals("native_unavailable", failed["error"])
        assertEquals(false, failed["hasResources"])
    }

    @Test fun failedStopCanBeRetriedWithoutReleasingTheRun() {
        start()
        api.failStop = true
        val failed = stop()
        assertEquals(true, failed["hasResources"])
        assertEquals(false, failed["stopped"])
        api.failStop = false
        api.release.countDown()
        assertEquals(true, stop()["stopped"])
        exited.get(2, TimeUnit.SECONDS)
    }

    @Test fun probingIsRejectedWhileTheWorkerOwnsResources() {
        start()
        val reply = CompletableFuture<String?>()
        controller.probe { _, error -> reply.complete(error) }
        assertEquals("native_busy", reply.get(2, TimeUnit.SECONDS))
        assertEquals(0, api.probes)
        api.release.countDown()
        exited.get(2, TimeUnit.SECONDS)
    }

    private class FakeApi : LlamaNativeRunController.NativeApi {
        @Volatile var id = 0L
        @Volatile var stops = 0
        var prepared = 0
        var probes = 0
        var failPrepare = false
        var failStop = false
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        override fun prepare(id: Long): Boolean {
            if (failPrepare) throw UnsatisfiedLinkError()
            check(this.id == 0L)
            this.id = id
            prepared++
            return true
        }
        override fun currentRun(): Long = id
        override fun abandon(id: Long): Boolean = false
        override fun run(id: Long, args: Array<String>): Int {
            check(this.id == id)
            entered.countDown()
            release.await()
            this.id = 0
            return 0
        }
        override fun stop(id: Long): Boolean {
            if (failStop) throw IllegalStateException()
            stops++
            return this.id == id
        }
        override fun probe(): String { probes++; return "Available devices:\n  (none)\n" }
    }
}
