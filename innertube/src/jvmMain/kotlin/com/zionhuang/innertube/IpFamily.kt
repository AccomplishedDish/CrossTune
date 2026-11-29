package com.zionhuang.innertube

import okhttp3.Dns
import okhttp3.OkHttpClient
import java.net.Inet6Address
import java.net.InetAddress
import java.net.UnknownHostException

// CrossTune : IpFamily et AddressPolicy sont dans commonMain/…/AddressPolicy.kt ; restent ici,
// en extensions, les parties qui lisent une InetAddress.

fun IpFamily.Companion.of(address: InetAddress): IpFamily = if (address is Inet6Address) IpFamily.V6 else IpFamily.V4

/**
 * The families take turns, the preferred one first. Not all of one and then the other: with
 * OkHttp's race off (see [keepToFamily]) each address gets the whole connect timeout, and
 * music.youtube.com has a dozen IPv4 addresses, so on a line whose IPv4 drops every packet the
 * request ran out of time before IPv6 was ever tried. Taking turns costs one connect timeout
 * per new connection there, and a healthy line still connects over the preferred family.
 */
fun AddressPolicy.order(addresses: List<InetAddress>): List<InetAddress> {
    val (preferred, rest) = addresses.partition { IpFamily.of(it) == first }
    if (only) return preferred
    return buildList {
        for (i in 0 until maxOf(preferred.size, rest.size)) {
            preferred.getOrNull(i)?.let(::add)
            rest.getOrNull(i)?.let(::add)
        }
    }
}

/** The system's answer, reordered (or narrowed) by [policy]. */
class FamilyDns(
    private val policy: AddressPolicy,
    private val system: Dns = Dns.SYSTEM,
) : Dns {
    override fun lookup(hostname: String): List<InetAddress> {
        val ordered = policy.order(system.lookup(hostname))
        if (ordered.isEmpty()) throw UnknownHostException("$hostname has no ${policy.first.label} address")
        return ordered
    }
}

/**
 * OkHttp settings that make a client keep to [policy].
 *
 * The order alone is not enough. OkHttp 5 races connections by default ("fast fallback"), and
 * before racing it reorders the addresses so that an IPv6 one goes first, whatever order the Dns
 * gave. IPv6 then wins whenever it connects within 250 ms, which on a healthy line is always. With
 * the race off, the addresses are tried one after another in the order given, so a family that
 * cannot connect at all (no route, an IPv6-only network) still falls through to the next.
 */
fun keepToFamily(policy: AddressPolicy, system: Dns = Dns.SYSTEM): OkHttpClient.Builder.() -> Unit = {
    dns(FamilyDns(policy, system))
    fastFallback(false)
}
