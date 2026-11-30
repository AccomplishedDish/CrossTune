// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.
//
// Fabrique le logo de l'écran de lancement à partir de l'icône de l'app : l'icône aux coins
// arrondis (comme sur l'écran d'accueil), en 120 points, aux trois échelles d'écran (@1x, @2x, @3x).
//
//     swift ios/scripts/make-launch-logo.swift \
//       ios/CrossTune/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
//       ios/CrossTune/Assets.xcassets/LaunchLogo.imageset
//
// L'écran de lancement (clé UILaunchScreen, project.yml) est une image fixe qu'iOS affiche avant
// que le code de l'app ne tourne : on ne peut pas le dessiner en SwiftUI.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let source = CGImageSourceCreateWithURL(
    URL(fileURLWithPath: arguments.first!) as CFURL, nil),
    let icone = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { fatalError("usage : make-launch-logo.swift <AppIcon.png> <dossier .imageset>") }
let dossier = URL(fileURLWithPath: arguments.last!)
try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)

let points = 120
let espace = CGColorSpace(name: CGColorSpace.sRGB)!
for echelle in 1...3 {
    let cote = points * echelle
    // Avec canal alpha cette fois : les coins arrondis sont transparents.
    let ctx = CGContext(
        data: nil, width: cote, height: cote, bitsPerComponent: 8, bytesPerRow: 0,
        space: espace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let cadre = CGRect(x: 0, y: 0, width: cote, height: cote)
    // Rayon des coins d'une icône iOS : environ 22,5 % du côté.
    let rayon = CGFloat(cote) * 0.225
    ctx.addPath(CGPath(roundedRect: cadre, cornerWidth: rayon, cornerHeight: rayon, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(icone, in: cadre)
    let nom = echelle == 1 ? "LaunchLogo.png" : "LaunchLogo@\(echelle)x.png"
    let destination = CGImageDestinationCreateWithURL(
        dossier.appending(path: nom) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination), "écriture impossible : \(nom)")
}

let contenu = """
    {
      "images" : [
        { "filename" : "LaunchLogo.png", "idiom" : "universal", "scale" : "1x" },
        { "filename" : "LaunchLogo@2x.png", "idiom" : "universal", "scale" : "2x" },
        { "filename" : "LaunchLogo@3x.png", "idiom" : "universal", "scale" : "3x" }
      ],
      "info" : { "author" : "xcode", "version" : 1 }
    }

    """
try contenu.write(to: dossier.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
print("Logo de lancement écrit : \(dossier.path)")
