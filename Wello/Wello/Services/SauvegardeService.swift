import Foundation
import SwiftData
import WelloKit

/// Passe de la base SwiftData au fichier de sauvegarde, et inversement. Format et validation :
/// `WelloKit.Sauvegarde`.
@MainActor
enum SauvegardeService {
    struct Bilan: Equatable {
        var prises = 0
        var jours = 0
    }

    /// Écrit la sauvegarde dans un fichier temporaire, effacé par `HydrationExporter.nettoyer()` une
    /// fois partagé.
    static func créer(dans ctx: ModelContext, coefficients: [String: Double],
                      transpiration: [MesureTranspiration] = [], journée: FenêtreÉveil? = nil,
                      urine: UrineStore? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Wello-sauvegarde-\(HydrationExporter.jourFichier()).json")
        try contenu(de: ctx, coefficients: coefficients, transpiration: transpiration, journée: journée, urine: urine).encoder()
            .write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func contenu(de ctx: ModelContext, coefficients: [String: Double],
                        transpiration: [MesureTranspiration] = [], journée: FenêtreÉveil? = nil,
                        urine: UrineStore? = nil) throws -> Sauvegarde {
        let prises = try ctx.fetch(FetchDescriptor<HydrationLog>(sortBy: [SortDescriptor(\.loggedAt)]))
        let jours = try ctx.fetch(FetchDescriptor<DailyGoal>(sortBy: [SortDescriptor(\.date)]))
        var profil = try ctx.fetch(FetchDescriptor<UserProfile>()).first.map(Sauvegarde.Profil.init)
        profil?.journée = journée?.minutes
        profil?.cibleUrine = urine?.cibleML
        return Sauvegarde(crééeLe: .now, profil: profil,
                          prises: prises.map(Sauvegarde.Prise.init), jours: jours.map(Sauvegarde.Jour.init),
                          coefficients: coefficients, transpiration: transpiration, urine: urine?.recueils)
    }

    /// Fusionne une sauvegarde dans la base : n'ajoute que ce qui manque, ne supprime rien. Les
    /// réglages du profil, eux, sont remplacés.
    static func fusionner(_ s: Sauvegarde, dans ctx: ModelContext, profil: UserProfile) throws -> Bilan {
        let cal = Calendar.current
        var bilan = Bilan()

        let présentes = try ctx.fetch(FetchDescriptor<HydrationLog>())
        for p in s.prisesManquantes(clésPrésentes: Set(présentes.map { Sauvegarde.Prise($0).clé })) {
            ctx.insert(HydrationLog(amountML: p.ml, loggedAt: p.date, source: p.source,
                                    healthKitUUID: p.santéImportée, drinkType: p.boisson,
                                    coefficient: p.coefficient, watchUUID: p.montre,
                                    healthSampleUUID: p.santéÉcrite))
            bilan.prises += 1
        }

        var joursConnus = Set(try ctx.fetch(FetchDescriptor<DailyGoal>()).map(\.date))
        for j in s.jours {
            // Fuseau différent entre les deux appareils : recalé sur le minuit d'ici. Midi évite de
            // tomber la veille.
            let date = cal.startOfDay(for: j.date.addingTimeInterval(43_200))
            guard joursConnus.insert(date).inserted else { continue }
            ctx.insert(DailyGoal(date: date, baseML: j.base, activityBonusML: j.activité,
                                 weatherBonusML: j.météo, altitudeBonusML: j.altitude,
                                 lifeStageBonusML: j.physiologie, renalBonusML: j.rénal,
                                 bodyBonusML: j.corpulence, manualAdjustmentML: j.ajustement, totalML: j.total))
            bilan.jours += 1
        }
        if let p = s.profil { profil.appliquer(p) }

        // Le consommé de chaque jour est dénormalisé : recalculé d'un bloc sur toutes les prises.
        var parJour: [Date: Int] = [:]
        for log in try ctx.fetch(FetchDescriptor<HydrationLog>()) {
            parJour[cal.startOfDay(for: log.loggedAt), default: 0] += log.effectiveML
        }
        for goal in try ctx.fetch(FetchDescriptor<DailyGoal>()) {
            goal.consumedML = clampedDayTotal(parJour[cal.startOfDay(for: goal.date)] ?? 0)
        }
        try ctx.save()
        return bilan
    }
}

private extension Sauvegarde.Prise {
    init(_ log: HydrationLog) {
        self.init(ml: log.amountML, date: log.loggedAt, source: log.source, boisson: log.drinkType,
                  coefficient: log.coefficient, santéImportée: log.healthKitUUID,
                  santéÉcrite: log.healthSampleUUID, montre: log.watchUUID)
    }
}

private extension Sauvegarde.Jour {
    init(_ g: DailyGoal) {
        self.init(date: g.date, base: g.baseML, activité: g.activityBonusML, météo: g.weatherBonusML,
                  altitude: g.altitudeBonusML, physiologie: g.lifeStageBonusML, rénal: g.renalBonusML,
                  corpulence: g.bodyBonusML, ajustement: g.manualAdjustmentML, total: g.totalML)
    }
}

private extension Sauvegarde.Profil {
    init(_ p: UserProfile) {
        self.init(rappels: p.remindersEnabled, sexe: p.sexeRaw, étatPhysio: p.etatPhysioRaw,
                  lithiase: p.renalLithiase, bonusRénal: p.renalBonusML, montantsRapides: p.quickAdds,
                  sensibilitéEffort: p.activitySensitivity, sensibilitéChaleur: p.weatherSensitivity,
                  ajustement: p.manualAdjustmentML, utilisePoids: p.usesBodyWeight, poidsKg: p.bodyWeightKg)
    }
}

private extension UserProfile {
    /// Valeurs déjà bornées par `Sauvegarde.décoder`.
    func appliquer(_ p: Sauvegarde.Profil) {
        remindersEnabled = p.rappels
        if let sexe = p.sexe { sexeRaw = sexe }   // jamais effacé : sans sexe, l'app revient à l'onboarding
        etatPhysioRaw = p.étatPhysio
        renalLithiase = p.lithiase
        renalBonusML = p.bonusRénal
        if p.montantsRapides.count == 3 {
            (quickAdd1, quickAdd2, quickAdd3) = (p.montantsRapides[0], p.montantsRapides[1], p.montantsRapides[2])
        }
        activitySensitivity = p.sensibilitéEffort
        weatherSensitivity = p.sensibilitéChaleur
        manualAdjustmentML = p.ajustement
        usesBodyWeight = p.utilisePoids
        bodyWeightKg = p.poidsKg
        updatedAt = .now
    }
}
