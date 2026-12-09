package com.dd3boh.outertune.utils

import platform.posix.CLOCK_UPTIME_RAW
import platform.posix.clock_gettime_nsec_np

// CLOCK_UPTIME_RAW: monotonic, nanosecond resolution, stops while the device sleeps
// (same behaviour as System.nanoTime() on Android).
internal actual fun monotonicNanos(): Long = clock_gettime_nsec_np(CLOCK_UPTIME_RAW.toUInt()).toLong()
