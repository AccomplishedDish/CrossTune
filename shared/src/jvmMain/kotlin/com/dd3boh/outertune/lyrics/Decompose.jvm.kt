// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

package com.dd3boh.outertune.lyrics

import java.text.Normalizer

/** Sur la JVM : `java.text.Normalizer`, comme InterTune. */
internal actual fun decomposeCompatibility(s: String): String = Normalizer.normalize(s, Normalizer.Form.NFKD)
