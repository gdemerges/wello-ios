import UIKit
import WelloKit

/// Met en page le rapport pour le médecin : A4, noir sur blanc, fait pour être imprimé.
enum RapportPDF {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let marge: CGFloat = 48
    private static let largeur = page.width - 2 * marge
    private static let bas = page.height - 78
    private static let violet = UIColor(red: 0.42, green: 0.30, blue: 0.68, alpha: 1)

    /// Fichier temporaire, effacé par `HydrationExporter.nettoyer()` une fois partagé.
    static func créer(_ r: RapportRénal, cibleML: Int, apportML: Int?) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Wello-rapport-\(HydrationExporter.jourFichier()).pdf")
        try données(r, cibleML: cibleML, apportML: apportML).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func données(_ r: RapportRénal, cibleML: Int, apportML: Int?) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0

            func nouvellePage() {
                ctx.beginPage()
                y = marge
                texte(String(localized: "Établi par Wello à partir de mesures faites et saisies par la personne. Wello n'est pas un dispositif médical."),
                      x: marge, y: page.height - 60, largeur: largeur, police: .systemFont(ofSize: 8.5), couleur: .darkGray)
            }
            func ligne(_ s: String, _ police: UIFont = .systemFont(ofSize: 11), _ couleur: UIColor = .black, après: CGFloat = 5) {
                y += texte(s, x: marge, y: y, largeur: largeur, police: police, couleur: couleur) + après
            }
            func titre(_ s: String) {
                y += 16
                if y > bas - 60 { nouvellePage() }
                ligne(s, .systemFont(ofSize: 14, weight: .semibold), violet, après: 8)
            }

            nouvellePage()
            ligne(String(localized: "Rapport d'hydratation"), .systemFont(ofSize: 22, weight: .bold))
            ligne(String(localized: "Prévention des calculs rénaux"), .systemFont(ofSize: 13), .darkGray)
            if let premier = r.jours.first, let dernier = r.jours.last {
                ligne(String(localized: "Du \(date(premier.date)) au \(date(dernier.date))"), .systemFont(ofSize: 11), .darkGray, après: 12)
            }
            // À remplir à la main : Wello ne connaît pas ce nom.
            ligne(String(localized: "Nom :") + " ______________________________")

            titre(String(localized: "Recueils d'urine de 24 h"))
            ligne(String(localized: "Cible : \(cibleML) ml par 24 h"))
            if r.recueils.isEmpty {
                ligne(String(localized: "Aucun recueil sur cette période."), .systemFont(ofSize: 11), .darkGray)
            } else {
                let colonnes: [CGFloat] = [0, 0.34, 0.58, 0.82].map { marge + $0 * largeur }
                func rangée(_ cellules: [String], _ police: UIFont, _ couleur: UIColor = .black) {
                    var hauteur: CGFloat = 0
                    for (i, s) in cellules.enumerated() {
                        let droite = i + 1 < colonnes.count ? colonnes[i + 1] : marge + largeur
                        hauteur = max(hauteur, texte(s, x: colonnes[i], y: y, largeur: droite - colonnes[i] - 6, police: police, couleur: couleur))
                    }
                    y += hauteur + 4
                    UIColor.lightGray.setFill()
                    ctx.fill(CGRect(x: marge, y: y, width: largeur, height: 0.5))
                    y += 4
                }
                // Répété en haut de chaque page : deux colonnes en ml ne se devinent pas.
                func enTête() {
                    rangée([String(localized: "Date"), String(localized: "Urine (24 h)"), String(localized: "Bu (24 h)"),
                            String(localized: "Passages")], .systemFont(ofSize: 10, weight: .semibold), .darkGray)
                }
                y += 4
                enTête()
                for u in r.recueils {
                    if y > bas - 20 { nouvellePage(); enTête() }
                    rangée([date(u.début), "\(u.volume24hML.formatted()) ml", "\(u.bu24hML.formatted()) ml", "\(u.passages.count)"], .systemFont(ofSize: 11))
                }
            }

            titre(String(localized: "Boissons"))
            if r.joursNotés == 0 {
                ligne(String(localized: "Aucune boisson notée sur cette période."), .systemFont(ofSize: 11), .darkGray)
            } else {
                ligne(String(localized: "Moyenne par jour noté : \(r.moyenneML) ml"))
                ligne(String(localized: "Jours notés : \(r.joursNotés) sur \(r.jours.count)"))
                ligne(String(localized: "Jours à l'objectif : \(r.joursAtteints)"))
                if let apportML { ligne(String(localized: "Apport rénal inclus dans l'objectif : +\(apportML) ml")) }
                if !r.parts.isEmpty {
                    ligne(r.parts.map { "\($0.famille.libellé) \(($0.pourcent.formatted(.percent)))" }.joined(separator: "  ·  "))
                }
                titre(String(localized: "Boisson par jour"))
                if y > bas - 150 { nouvellePage() }
                graphe(r, dans: CGRect(x: marge, y: y, width: largeur, height: 120), ctx)
            }
        }
    }

    /// Une barre par jour ; les jours sans rien de noté restent vides.
    private static func graphe(_ r: RapportRénal, dans cadre: CGRect, _ ctx: UIGraphicsPDFRendererContext) {
        let max = Swift.max(1000, ((r.jours.map { Swift.max($0.buML, $0.objectifML) }.max() ?? 0) + 999) / 1000 * 1000)
        let zone = CGRect(x: cadre.minX + 34, y: cadre.minY + 6, width: cadre.width - 34, height: cadre.height - 26)
        let police = UIFont.systemFont(ofSize: 8)
        for part in [0.0, 0.5, 1.0] {
            let y = zone.maxY - zone.height * part
            UIColor.lightGray.setFill()
            ctx.fill(CGRect(x: zone.minX, y: y, width: zone.width, height: 0.5))
            texte(Int(Double(max) * part).formatted(), x: cadre.minX, y: y - 5, largeur: 32, police: police, couleur: .darkGray)
        }
        let pas = zone.width / CGFloat(r.jours.count)
        for (i, j) in r.jours.enumerated() {
            let x = zone.minX + CGFloat(i) * pas
            let h = zone.height * CGFloat(j.buML) / CGFloat(max)
            violet.withAlphaComponent(0.75).setFill()
            ctx.fill(CGRect(x: x + pas * 0.15, y: zone.maxY - h, width: pas * 0.7, height: h))
            if j.objectifML > 0 {
                UIColor.black.setFill()
                ctx.fill(CGRect(x: x, y: zone.maxY - zone.height * CGFloat(j.objectifML) / CGFloat(max), width: pas, height: 0.8))
            }
        }
        if let premier = r.jours.first, let dernier = r.jours.last {
            texte(date(premier.date), x: zone.minX, y: zone.maxY + 4, largeur: 150, police: police, couleur: .darkGray)
            texte(date(dernier.date), x: zone.maxX - 150, y: zone.maxY + 4, largeur: 150, police: police, couleur: .darkGray, àDroite: true)
        }
        texte(String(localized: "Barres : bu, en ml. Trait : objectif du jour."), x: zone.minX, y: zone.maxY + 18, largeur: zone.width,
              police: police, couleur: .darkGray)
    }

    /// Rend la hauteur occupée.
    @discardableResult
    private static func texte(_ s: String, x: CGFloat, y: CGFloat, largeur: CGFloat, police: UIFont, couleur: UIColor,
                              àDroite: Bool = false) -> CGFloat {
        let paragraphe = NSMutableParagraphStyle()
        paragraphe.alignment = àDroite ? .right : .natural
        let t = NSAttributedString(string: s, attributes: [.font: police, .foregroundColor: couleur, .paragraphStyle: paragraphe])
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let h = ceil(t.boundingRect(with: CGSize(width: largeur, height: .greatestFiniteMagnitude), options: options, context: nil).height)
        t.draw(with: CGRect(x: x, y: y, width: largeur, height: h), options: options, context: nil)
        return h
    }

    private static func date(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .omitted) }
}
