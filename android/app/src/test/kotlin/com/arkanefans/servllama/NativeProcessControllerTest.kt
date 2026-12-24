package com.arkanefans.servllama

import org.junit.Assert.*
import org.junit.Test

class NativeProcessControllerTest {
    private val processes = mutableListOf<FakeProcess>()
    private val events = mutableListOf<Map<String, Any?>>()
    private val controller = NativeProcessController({ FakeProcess().also(processes::add) }, events::add)
    private fun start(id: Long = 1, mode: String = "balanced"): MutableList<Map<String, Any?>> {
        val replies = mutableListOf<Map<String, Any?>>()
        controller.start(id, "hexagon", listOf("--model", "model.gguf"), mapOf("GGML_HEXAGON_POWER_MODE" to mode), replies::add)
        return replies
    }
    private fun ready(process: FakeProcess = processes.last()) {
        process.listener.ready()
        process.respond("start", mapOf("accepted" to true))
    }

    @Test fun probeCompletesAfterDeathAndNextProbeGetsANewEnvironment() {
        var output: String? = null
        controller.probe(mapOf("MODE" to "one")) { result, error -> assertNull(error); output = result }
        val first = processes.single()
        first.listener.ready()
        first.respond("probe", mapOf("output" to "HTP0"))
        assertTrue(first.closing)
        assertNull(output)
        first.die()
        assertEquals("HTP0", output)
        controller.probe(mapOf("MODE" to "two")) { _, _ -> }
        assertEquals(2, processes.size)
        assertEquals(mapOf("MODE" to "two"), processes.last().environment)
    }

    @Test fun nativeReturnDoesNotReleaseResourcesUntilTheProcessIsDead() {
        val reply = start()
        ready()
        assertEquals(true, reply.single()["accepted"])
        val first = processes.single()
        first.listener.event(mapOf("state" to "logs", "runId" to 1L, "entries" to emptyList<String>()))
        first.listener.event(mapOf("state" to "exited", "runId" to 1L, "exitCode" to 0))
        assertEquals(true, controller.snapshot()["hasResources"])
        assertEquals(false, start(2).single()["accepted"])
        assertEquals(1, processes.size)
        assertEquals("logs", events.single()["state"])
        first.die()
        assertEquals(false, controller.snapshot()["hasResources"])
        assertEquals(0, events.last()["exitCode"])
        start(2, "power_saver")
        assertEquals(mapOf("GGML_HEXAGON_POWER_MODE" to "power_saver"), processes.last().environment)
        first.listener.event(mapOf("state" to "exited", "runId" to 1L))
        assertEquals(2L, controller.snapshot()["runId"])
    }

    @Test fun stoppingDuringBindingNeverStartsNativeCode() {
        val reply = start()
        var stopped: Map<String, Any?>? = null
        controller.stop(1) { stopped = it }
        assertNull(stopped)
        val process = processes.single()
        process.listener.ready()
        assertTrue(process.requests.isEmpty())
        assertTrue(process.closing)
        process.die()
        assertEquals(false, reply.single()["accepted"])
        assertEquals(true, stopped!!["stopped"])
        assertEquals(130, events.single()["exitCode"])
    }

    @Test fun aStalledNativeStopRetiresTheProcessBeforeReportingSuccess() {
        start(); ready()
        val process = processes.single()
        var stopped: Map<String, Any?>? = null
        controller.stop(1) { stopped = it }
        process.respond("stop", null, "process_request_timeout")
        assertTrue(process.closing)
        assertNull(stopped)
        assertEquals(true, controller.snapshot()["hasResources"])
        process.die()
        assertEquals(true, stopped!!["stopped"])
        assertEquals(false, stopped!!["hasResources"])
    }

    @Test fun aCrashReleasesItsOwnerWithoutReplayingTheRun() {
        start(); ready()
        processes.single().die("process_died")
        assertEquals(false, controller.snapshot()["hasResources"])
        assertEquals(70, events.single()["exitCode"])
        assertEquals(1, processes.size)
    }

    @Test fun stoppingBeforeTheStartReplySendsOnlyOneStopRequest() {
        start()
        val process = processes.single()
        process.listener.ready()
        var stopped: Map<String, Any?>? = null
        controller.stop(1) { stopped = it }
        process.respond("start", mapOf("accepted" to true))
        assertEquals(1, process.methods.count { it == "stop" })
        process.respond("stop", mapOf("stopped" to false, "error" to "native_stop_timeout"))
        assertNull(stopped)
        process.die()
        assertEquals(true, stopped!!["stopped"])
    }

    @Test fun staleStopsCannotCloseTheCurrentProcess() {
        start(2); ready()
        var stopped: Map<String, Any?>? = null
        controller.stop(1) { stopped = it }
        assertEquals(false, stopped!!["stopped"])
        assertFalse(processes.single().closing)
        assertEquals(2L, controller.snapshot()["runId"])
    }

    @Test fun overlappingProbesAreSerializedWithFreshProcesses() {
        val outputs = mutableListOf<String?>()
        controller.probe(mapOf("MODE" to "one")) { value, _ -> outputs.add(value) }
        controller.probe(mapOf("MODE" to "two")) { value, _ -> outputs.add(value) }
        assertEquals(1, processes.size)
        processes.first().listener.ready()
        processes.first().respond("probe", mapOf("output" to "one"))
        processes.first().die()
        assertEquals(2, processes.size)
        processes.last().listener.ready()
        processes.last().respond("probe", mapOf("output" to "two"))
        processes.last().die()
        assertEquals(listOf("one", "two"), outputs)
    }

    private class FakeProcess : NativeProcessTransport {
        lateinit var listener: NativeProcessTransport.Listener
        var environment: Map<String, String> = emptyMap()
        var closing = false
        val requests = mutableMapOf<String, (Map<String, Any?>?, String?) -> Unit>()
        val methods = mutableListOf<String>()
        override fun open(environment: Map<String, String>, listener: NativeProcessTransport.Listener) {
            this.environment = environment; this.listener = listener
        }
        override fun request(method: String, arguments: Map<String, Any?>, reply: (Map<String, Any?>?, String?) -> Unit) { methods.add(method); requests[method] = reply }
        override fun close() { closing = true }
        fun respond(method: String, result: Map<String, Any?>?, error: String? = null) { requests.remove(method)?.invoke(result, error) }
        fun die(error: String? = null) { listener.closed(error) }
    }
}
