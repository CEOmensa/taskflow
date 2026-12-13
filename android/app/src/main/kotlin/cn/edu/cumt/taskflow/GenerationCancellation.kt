package cn.edu.cumt.taskflow

/** Protects cancellation across queued work and the native reset/start boundary. */
internal class GenerationCancellation {
    private val lock = Any()
    private var epoch = 0L

    fun ticket(): Long = synchronized(lock) { epoch }

    fun prepare(ticket: Long, resetNative: () -> Unit): Boolean = synchronized(lock) {
        if (ticket != epoch) return@synchronized false
        resetNative()
        true
    }

    fun isCancelled(ticket: Long): Boolean = synchronized(lock) { ticket != epoch }

    fun stop(stopNative: () -> Unit) = synchronized(lock) {
        epoch++
        stopNative()
    }
}
