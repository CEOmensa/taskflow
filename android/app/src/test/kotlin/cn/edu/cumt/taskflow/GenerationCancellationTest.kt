package cn.edu.cumt.taskflow

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GenerationCancellationTest {
    @Test fun `stop while queued invalidates only the old request`() {
        val cancellation = GenerationCancellation()
        val old = cancellation.ticket()
        cancellation.stop { }
        var resetCalled = false
        assertFalse(cancellation.prepare(old) { resetCalled = true })
        assertFalse(resetCalled)
        val next = cancellation.ticket()
        assertTrue(cancellation.prepare(next) { resetCalled = true })
        assertTrue(resetCalled)
    }

    @Test fun `stop during native reset is delivered after reset`() {
        val cancellation = GenerationCancellation()
        val ticket = cancellation.ticket()
        val resetEntered = CountDownLatch(1)
        val finishReset = CountDownLatch(1)
        val finished = CountDownLatch(1)
        var nativeStopped = false
        val worker = Thread {
            cancellation.prepare(ticket) {
                resetEntered.countDown()
                check(finishReset.await(5, TimeUnit.SECONDS))
                nativeStopped = false
            }
        }
        worker.start()
        assertTrue(resetEntered.await(5, TimeUnit.SECONDS))
        val stopper = Thread {
            cancellation.stop { nativeStopped = true }
            finished.countDown()
        }
        stopper.start()
        finishReset.countDown()
        assertTrue(finished.await(5, TimeUnit.SECONDS))
        worker.join()
        stopper.join()
        assertTrue(nativeStopped)
        assertTrue(cancellation.isCancelled(ticket))
    }

    @Test fun `stop after preparation remains visible`() {
        val cancellation = GenerationCancellation()
        val ticket = cancellation.ticket()
        var nativeStopped = false
        assertTrue(cancellation.prepare(ticket) { nativeStopped = false })
        cancellation.stop { nativeStopped = true }
        assertTrue(nativeStopped)
        assertTrue(cancellation.isCancelled(ticket))
    }
}
