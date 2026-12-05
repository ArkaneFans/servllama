package com.arkanefans.servllama

import org.junit.Assert.*
import org.junit.Test

class LlamaNativeLogBufferTest {
    @Test fun oneFlushPreservesOrderLevelsUnicodeAndRunIds() {
        val buffer = LlamaNativeLogBuffer()
        assertTrue(buffer.add(1, 1, "加载模型：🦙"))
        assertFalse(buffer.add(1, 3, "ggml-hexagon: kernel failed"))
        assertFalse(buffer.add(2, 0, "next run"))
        val entries = buffer.drain()
        assertEquals(listOf(1L, 1L, 2L), entries.map { it.runId })
        assertEquals(listOf(1, 3, 0), entries.map { it.level })
        assertEquals("加载模型：🦙", entries.first().message)
        assertTrue(buffer.drain().isEmpty())
        assertTrue(buffer.add(2, 1, "model ready"))
    }

    @Test fun entryLimitReportsOmittedLogsAndKeepsRecentDiagnostics() {
        val buffer = LlamaNativeLogBuffer(maxEntries = 2)
        buffer.add(1, 1, "old line")
        buffer.add(1, 1, "load tensors")
        buffer.add(1, 3, "kernel failed")
        val entries = buffer.drain()
        assertEquals(2, entries.first().level)
        assertTrue(entries.first().message.contains("omitted 1"))
        assertEquals(listOf("load tensors", "kernel failed"), entries.drop(1).map { it.message })
    }

    @Test fun characterLimitAlsoBoundsPendingTransportData() {
        val buffer = LlamaNativeLogBuffer(maxChars = 12)
        buffer.add(1, 1, "first line")
        buffer.add(1, 1, "second line")
        val entries = buffer.drain()
        assertEquals(2, entries.size)
        assertTrue(entries.first().message.contains("omitted 1"))
        assertEquals("second line", entries.last().message)
    }
}
