// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.
//
// Dessine l'icône provisoire de CrossTune (1024 × 1024) : deux ondes sonores qui se croisent sur
// un dégradé, d'où le nom « Cross » + « Tune ». Dessin original, sans lien avec l'icône d'InterTune.
//
//     swift ios/scripts/make-icon.swift ios/CrossTune/Assets.xcassets/AppIcon.appiconset/AppIcon.png

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let taille = 1024
let sortie = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

// Image sans canal alpha (« noneSkipLast ») : iOS refuse une icône d'app transparente.
let espace = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: taille, height: taille, bitsPerComponent: 8, bytesPerRow: 0,
    space: espace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let t = CGFloat(taille)

// Fond : dégradé diagonal indigo → sarcelle. iOS arrondit lui-même les coins de l'icône.
let degrade = CGGradient(
    colorsSpace: espace,
    colors: [
        CGColor(red: 0.16, green: 0.12, blue: 0.42, alpha: 1),
        CGColor(red: 0.05, green: 0.55, blue: 0.60, alpha: 1),
    ] as CFArray,
    locations: [0, 1])!
ctx.drawLinearGradient(degrade, start: CGPoint(x: 0, y: t), end: CGPoint(x: t, y: 0), options: [])

/// Une onde sinusoïdale qui va de gauche à droite en montant (pente > 0) ou en descendant.
func onde(pente: CGFloat, phase: CGFloat) -> CGPath {
    let chemin = CGMutablePath()
    let marge = t * 0.14
    for i in 0...400 {
        let x = marge + (t - 2 * marge) * CGFloat(i) / 400
        let u = (x - t / 2) / t
        // L'amplitude diminue vers les bords : les deux ondes se croisent nettement au centre.
        let amplitude = t * 0.07 * (1 - abs(u) * 1.2)
        let y = t / 2 + pente * u * t * 0.6 + amplitude * sin(u * 7 * .pi + phase)
        if i == 0 { chemin.move(to: CGPoint(x: x, y: y)) } else { chemin.addLine(to: CGPoint(x: x, y: y)) }
    }
    return chemin
}

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(t * 0.055)

ctx.setStrokeColor(CGColor(red: 1.0, green: 0.48, blue: 0.40, alpha: 1)) // corail
ctx.addPath(onde(pente: -1, phase: .pi))
ctx.strokePath()

ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)) // blanc, par-dessus
ctx.addPath(onde(pente: 1, phase: 0))
ctx.strokePath()

// Point central : le « croisement ».
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
let r = t * 0.045
ctx.fillEllipse(in: CGRect(x: t / 2 - r, y: t / 2 - r, width: 2 * r, height: 2 * r))

let destination = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: sortie) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination), "écriture impossible : \(sortie)")
print("Icône écrite : \(sortie)")
