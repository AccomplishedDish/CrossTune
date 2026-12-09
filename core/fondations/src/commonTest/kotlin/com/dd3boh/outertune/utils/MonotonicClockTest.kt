package com.dd3boh.outertune.utils

import kotlin.test.Test
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeSource

class MonotonicClockTest {
    @Test
    fun neverGoesBackwards() {
        var previous = MonotonicClock.elapsedNanos()
        repeat(1_000) {
            val now = MonotonicClock.elapsedNanos()
            assertTrue(now >= previous, "clock went back from $previous to $now")
            previous = now
        }
    }

    @Test
    fun advancesWhileTimePasses() {
        val start = MonotonicClock.elapsedMs()
        busyWait(20.milliseconds.inWholeNanoseconds)
        val elapsed = MonotonicClock.elapsedMs() - start
        assertTrue(elapsed >= 19, "only $elapsed ms measured over a 20 ms wait")
    }

    @Test
    fun agreesWithKotlinMonotonicTimeSource() {
        val mark = TimeSource.Monotonic.markNow()
        val start = MonotonicClock.elapsedNanos()
        busyWait(30.milliseconds.inWholeNanoseconds)
        val ours = (MonotonicClock.elapsedNanos() - start).toDouble() / 1_000_000
        val kotlins = mark.elapsedNow().inWholeMicroseconds.toDouble() / 1_000
        assertTrue(kotlin.math.abs(ours - kotlins) < 50, "ours: $ours ms, kotlin's: $kotlins ms")
    }

    private fun busyWait(nanos: Long) {
        val mark = TimeSource.Monotonic.markNow()
        while (mark.elapsedNow().inWholeNanoseconds < nanos) {
            // spin
        }
    }
}
