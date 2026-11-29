// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

package com.dd3boh.outertune.lyrics

import kotlinx.cinterop.BetaInteropApi
import platform.Foundation.NSString
import platform.Foundation.create
import platform.Foundation.decomposedStringWithCompatibilityMapping

/**
 * Sur iOS : la même décomposition (NFKD) par Foundation. `decomposedStringWithCompatibilityMapping`
 * est la propriété de NSString qui fait exactement ce que fait `Normalizer.Form.NFKD` en Java.
 */
@OptIn(BetaInteropApi::class)
internal actual fun decomposeCompatibility(s: String): String =
    NSString.create(string = s).decomposedStringWithCompatibilityMapping
