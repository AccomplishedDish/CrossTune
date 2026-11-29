#!/bin/sh
# Phase de build Xcode « Compiler le code Kotlin » (voir ios/project.yml).
#
# Lancée par Xcode avant la compilation du Swift, elle demande à Gradle de produire Shared.framework
# pour exactement ce que Xcode est en train de compiler : la configuration ($CONFIGURATION, Debug ou
# Release), le SDK ($SDK_NAME, simulateur ou iPhone) et l'architecture ($ARCHS). Gradle lit ces
# variables d'environnement, fournies par Xcode, et dépose le framework dans
# shared/build/xcode-frameworks/$CONFIGURATION/$SDK_NAME/.
#
# Pourquoi embedAndSignAppleFrameworkForXcode plutôt que assembleSharedXCFramework ?
# - Une seule tranche est compilée (celle de la destination), au lieu des deux tranches en Debug ET
#   en Release : bien plus rapide à chaque build.
# - C'est l'intégration officielle de Kotlin pour Xcode : le framework est toujours celui de la
#   configuration en cours, jamais un vieux .xcframework oublié.
# - Gradle ne recompile que si le code Kotlin a changé : quelques secondes quand tout est à jour.
set -eu

# Xcode ne lit pas ~/.zshrc : le JDK du terminal peut lui être inconnu. Si JAVA_HOME n'est pas
# défini, on demande à macOS un JDK 21 (celui des modules), ou à défaut le JDK par défaut.
if [ -z "${JAVA_HOME:-}" ]; then
    JAVA_HOME="$(/usr/libexec/java_home -v 21 2>/dev/null || /usr/libexec/java_home)"
    export JAVA_HOME
fi

cd "$SRCROOT/.."
./gradlew :shared:embedAndSignAppleFrameworkForXcode
