package com.zionhuang.innertube

// CrossTune : la partie commune d'IpFamily.kt (InterTune). Ce qui touche aux adresses réelles
// (InetAddress, le Dns d'OkHttp) est resté dans jvmMain/…/IpFamily.kt.

/**
 * The two ways a request can reach YouTube.
 *
 * YouTube judges an address, and it can judge the two families of one connection differently: on
 * one French ISP's dual-stack line every /player request over IPv6 got "Sign in to confirm you're
 * not a bot" while the identical request over IPv4 was answered with 23 formats. Android connects
 * over IPv6 first wherever it can, so the app was refused while the line itself was fine.
 */
enum class IpFamily {
    V4, V6;

    val other: IpFamily get() = if (this == V4) V6 else V4

    val label: String get() = if (this == V4) "IPv4" else "IPv6"

    companion object
}

/**
 * Which addresses a connection may use, and in what order.
 *
 * [only] leaves the other family out altogether. That is for asking a second time over the other
 * family on purpose: falling back to the family that has just refused would only repeat the
 * refusal, at the cost of another request to an address YouTube is already wary of.
 */
data class AddressPolicy(val first: IpFamily, val only: Boolean = false)
