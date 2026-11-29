// CrossTune : SHA-1 sur la JVM, comme InterTune (utils/Utils.kt). Voir Utils.kt pour l'expect.
package com.zionhuang.innertube.utils

import java.security.MessageDigest

actual fun sha1(str: String): String = MessageDigest.getInstance("SHA-1").digest(str.toByteArray()).toHex()
