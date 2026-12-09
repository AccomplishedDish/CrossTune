package com.dd3boh.outertune.utils

/**
 * Nanoseconds from an arbitrary fixed origin, never going backwards while the process runs.
 * Only differences between two readings mean anything.
 */
internal expect fun monotonicNanos(): Long

/** A clock for measuring durations, unaffected by changes to the wall clock. */
object MonotonicClock {
    fun elapsedNanos(): Long = monotonicNanos()

    fun elapsedMs(): Long = monotonicNanos() / 1_000_000
}
