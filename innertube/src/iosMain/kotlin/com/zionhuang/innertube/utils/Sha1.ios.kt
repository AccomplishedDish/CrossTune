// CrossTune : SHA-1 sur iOS par CommonCrypto (la bibliothèque d'Apple), sur le modèle
// d'innertubex (nativeMain/…/utils/Sha1.native.kt).
package com.zionhuang.innertube.utils

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.reinterpret
import kotlinx.cinterop.usePinned
import platform.CoreCrypto.CC_SHA1
import platform.CoreCrypto.CC_SHA1_DIGEST_LENGTH

@OptIn(ExperimentalForeignApi::class)
actual fun sha1(str: String): String {
    val input = str.encodeToByteArray()
    val digest = ByteArray(CC_SHA1_DIGEST_LENGTH)
    // usePinned empêche le ramasse-miettes de déplacer le tableau pendant que C le lit.
    digest.usePinned { pinnedDigest ->
        if (input.isEmpty()) {
            CC_SHA1(null, 0u, pinnedDigest.addressOf(0).reinterpret())
        } else {
            input.usePinned { pinnedInput ->
                CC_SHA1(pinnedInput.addressOf(0), input.size.toUInt(), pinnedDigest.addressOf(0).reinterpret())
            }
        }
    }
    return digest.toHex()
}
