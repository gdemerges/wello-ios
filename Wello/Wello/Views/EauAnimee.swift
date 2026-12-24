import SwiftUI
import UIKit

/// L'eau de la jauge : deux vagues décorrélées et leur ligne de surface (ménisque), découpées en cercle.
///
/// Le mouvement est confié à Core Animation : chaque onde est dessinée une fois, puis glisse d'une
/// longueur d'onde en boucle dans le serveur de rendu. L'app ne travaille donc pas tant que rien ne
/// change ; redessinée par SwiftUI à chaque image, l'eau occupait à elle seule le processeur en continu.
struct EauAnimée: UIViewRepresentable {
    /// Niveau, 0…1.
    let progress: Double
    /// Célébration de l'objectif, 0…1 : la surface gonfle et le ménisque s'illumine.
    let fête: Double
    /// Onde immobile mais toujours dessinée.
    let figée: Bool
    /// Niveau changé sans ressort, surface sans gonflement.
    let mouvementRéduit: Bool

    func makeUIView(context: Context) -> EauView { EauView() }

    func updateUIView(_ vue: EauView, context: Context) {
        vue.actualiser(progress: progress, fête: fête, figée: figée, mouvementRéduit: mouvementRéduit,
                       couleurs: [UIColor(WelloTheme.waterTop).cgColor, UIColor(WelloTheme.waterBottom).cgColor])
    }
}

final class EauView: UIView {
    /// Une onde : `fréquence` crêtes sur la largeur, défilant d'une longueur d'onde par `période`.
    private struct Onde {
        let amplitude: CGFloat
        let gonflement: CGFloat
        let fréquence: CGFloat
        let phase: CGFloat
        let période: CFTimeInterval
    }

    private static let avant = Onde(amplitude: 8, gonflement: 8, fréquence: 1, phase: 0, période: 2.4)
    private static let arrière = Onde(amplitude: 5, gonflement: 4.8, fréquence: 1.6, phase: .pi, période: 3)

    private let eauArrière = CAGradientLayer()
    private let eauAvant = CAGradientLayer()
    private let masqueArrière = CAShapeLayer()
    private let masqueAvant = CAShapeLayer()
    private let ménisque = CAShapeLayer()
    private var ondes: [(calque: CAShapeLayer, onde: Onde)] {
        [(masqueArrière, Self.arrière), (masqueAvant, Self.avant), (ménisque, Self.avant)]
    }

    private var progress: Double = 0
    private var fête: Double = 0
    private var figée = true
    private var mouvementRéduit = false
    private var tailleDessinée: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.masksToBounds = true
        eauArrière.opacity = 0.5
        eauArrière.mask = masqueArrière
        eauAvant.opacity = 0.95
        eauAvant.mask = masqueAvant
        ménisque.fillColor = nil
        ménisque.strokeColor = UIColor.white.cgColor
        ménisque.lineWidth = 1.5
        [eauArrière, eauAvant, ménisque].forEach(layer.addSublayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    func actualiser(progress: Double, fête: Double, figée: Bool, mouvementRéduit: Bool, couleurs: [CGColor]) {
        let niveauChangé = progress != self.progress
        let anciennefête = self.fête
        let défilementChangé = figée != self.figée
        self.progress = progress
        self.fête = fête
        self.figée = figée
        self.mouvementRéduit = mouvementRéduit
        sansAnimation {
            eauArrière.colors = couleurs
            eauAvant.colors = couleurs
        }
        // Avant la première mise en page, `layoutSubviews` dessinera tout d'un coup.
        guard tailleDessinée != .zero else { return }
        if niveauChangé { placerNiveau(animé: !mouvementRéduit) }
        if fête != anciennefête { dessinerSurface(montée: fête > anciennefête, animé: true) }
        if défilementChangé { défiler() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != tailleDessinée, !bounds.isEmpty else { return }
        tailleDessinée = bounds.size
        sansAnimation {
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
            eauArrière.frame = bounds
            eauAvant.frame = bounds
        }
        dessinerSurface(montée: false, animé: false)
        placerNiveau(animé: false)
        défiler()
    }

    /// Le tracé a son origine à la surface : changer de niveau ne fait que le déplacer.
    private func placerNiveau(animé: Bool) {
        let y = bounds.height * (1 - progress)
        for (calque, _) in ondes {
            let départ = calque.presentation()?.position.y ?? calque.position.y
            sansAnimation { calque.position = CGPoint(x: 0, y: y) }
            guard animé else { calque.removeAnimation(forKey: "niveau"); continue }
            let ressort = CASpringAnimation(perceptualDuration: 0.8, bounce: 0.18)
            ressort.keyPath = "position.y"
            ressort.fromValue = départ
            ressort.toValue = y
            ressort.duration = ressort.settlingDuration
            calque.add(ressort, forKey: "niveau")
        }
    }

    private func dessinerSurface(montée: Bool, animé: Bool) {
        let gonflement = mouvementRéduit ? 0 : fête
        for (calque, onde) in ondes {
            appliquer(tracé(onde, amplitude: onde.amplitude + onde.gonflement * gonflement, plein: calque !== ménisque),
                      à: "path", de: calque, montée: montée, animé: animé && !mouvementRéduit)
        }
        appliquer(Float(0.45 + fête * 0.5), à: "opacity", de: ménisque, montée: montée, animé: animé)
    }

    private func appliquer(_ valeur: Any, à clé: String, de calque: CALayer, montée: Bool, animé: Bool) {
        let départ = (calque.presentation() ?? calque).value(forKeyPath: clé)
        sansAnimation { calque.setValue(valeur, forKeyPath: clé) }
        guard animé else { calque.removeAnimation(forKey: clé); return }
        let animation: CABasicAnimation
        if montée, !mouvementRéduit {
            let ressort = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.5)
            ressort.duration = ressort.settlingDuration
            animation = ressort
        } else {
            animation = CABasicAnimation()
            animation.duration = montée ? 0.3 : (mouvementRéduit ? 0.4 : 1)
            animation.timingFunction = CAMediaTimingFunction(name: montée ? .easeInEaseOut : .easeOut)
        }
        animation.keyPath = clé
        animation.fromValue = départ
        animation.toValue = valeur
        calque.add(animation, forKey: clé)
    }

    /// Une longueur d'onde de plus que la largeur, pour boucler sans raccord visible.
    private func tracé(_ onde: Onde, amplitude: CGFloat, plein: Bool) -> CGPath {
        let largeur = bounds.width
        let fin = largeur * (1 + 1 / onde.fréquence)
        let chemin = CGMutablePath()
        var x: CGFloat = 0
        while x < fin + 2 {
            let point = CGPoint(x: x, y: amplitude * sin(x / largeur * 2 * .pi * onde.fréquence + onde.phase))
            if x == 0 { chemin.move(to: point) } else { chemin.addLine(to: point) }
            x += 2
        }
        if plein {
            // Marge pour le rebond du ressort, qui soulève brièvement le fond.
            chemin.addLine(to: CGPoint(x: x, y: bounds.height * 2))
            chemin.addLine(to: CGPoint(x: 0, y: bounds.height * 2))
            chemin.closeSubpath()
        }
        return chemin
    }

    private func défiler() {
        for (calque, onde) in ondes {
            calque.removeAnimation(forKey: "défilement")
            guard !figée else { continue }
            let glissement = CABasicAnimation(keyPath: "transform.translation.x")
            glissement.fromValue = 0
            glissement.toValue = -bounds.width / onde.fréquence
            glissement.duration = onde.période
            glissement.repeatCount = .infinity
            // 30 images/s suffisent à une onde lente, y compris sur un écran à 120 Hz.
            glissement.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            // Sinon retirée au passage en arrière-plan, et l'eau reste immobile au retour.
            glissement.isRemovedOnCompletion = false
            calque.add(glissement, forKey: "défilement")
        }
    }

    private func sansAnimation(_ changements: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changements()
        CATransaction.commit()
    }
}
