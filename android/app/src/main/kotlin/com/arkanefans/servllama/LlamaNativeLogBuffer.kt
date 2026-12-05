package com.arkanefans.servllama

import java.util.ArrayDeque

internal data class LlamaNativeLogEntry(val runId: Long, val level: Int, val message: String)

/** Bounded transport buffer; the app's existing logger owns history/persistence. */
internal class LlamaNativeLogBuffer(
    private val maxEntries: Int = 256,
    private val maxChars: Int = 64 * 1024,
) {
    private val pending = ArrayDeque<LlamaNativeLogEntry>()
    private var chars = 0
    private var scheduled = false
    private var dropped = 0
    private var latestRunId = 0L

    /** Returns true only when the host needs to schedule a main-thread flush. */
    @Synchronized fun add(runId: Long, level: Int, message: String): Boolean {
        val bounded = message.take(maxChars)
        while (pending.isNotEmpty() && (pending.size >= maxEntries || chars + bounded.length > maxChars)) {
            chars -= pending.removeFirst().message.length
            dropped++
        }
        pending.addLast(LlamaNativeLogEntry(runId, level, bounded))
        chars += bounded.length
        latestRunId = runId
        if (scheduled) return false
        scheduled = true
        return true
    }

    @Synchronized fun drain(): List<LlamaNativeLogEntry> {
        val entries = mutableListOf<LlamaNativeLogEntry>()
        if (dropped > 0) entries.add(LlamaNativeLogEntry(latestRunId, 2,
            "llama.cpp log buffer: omitted $dropped older lines"))
        entries.addAll(pending)
        pending.clear()
        chars = 0
        dropped = 0
        scheduled = false
        return entries
    }
}
