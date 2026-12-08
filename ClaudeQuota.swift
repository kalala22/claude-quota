// Claude Quota — app de barre des menus (macOS 13+)
// Affiche l'usage de ton abonnement Claude : session 5 h, semaine, et répartition par usage.
// Compilée par install.sh. Aucune dépendance.

import SwiftUI
import AppKit

// MARK: - Réglages

let SEUIL_ALERTE: Double = 80          // % à partir duquel une alerte est envoyée
let INTERVALLE: TimeInterval = 5 * 60  // rafraîchissement automatique
let ATTENTE_MAX: TimeInterval = 15 * 60 // délai maximal entre deux essais après une erreur
let ACCENT = Color(red: 0.85, green: 0.47, blue: 0.34)

// MARK: - Données de l'API

struct Fenetre: Decodable {
    let utilization: Double?
    let resets_at: String?
}
struct Ligne: Decodable, Identifiable {
    let key: String
    let display_name: String
    let percent: Double?
    var id: String { key }
}
struct Repartition: Decodable { let rows: [Ligne]? }
struct Usage: Decodable {
    let five_hour: Fenetre?
    let seven_day: Fenetre?
    let seven_day_breakdown: Repartition?
}

enum ErreurQuota: Error {
    case pasConnecte, sessionExpiree, serveur(Int), reseau
    case tropDeRequetes(TimeInterval?)   // 429 : le serveur demande de patienter
    var message: String {
        switch self {
        case .tropDeRequetes: return "Le serveur limite les requêtes pour l'instant."
        case .pasConnecte:    return "Connexion introuvable. Lance « claude » puis /login dans le Terminal."
        case .sessionExpiree: return "Session expirée. Lance « claude » une fois dans le Terminal."
        case .serveur(let c): return "Erreur du serveur (\(c)). Nouvel essai bientôt."
        case .reseau:         return "Pas de connexion Internet ?"
        }
    }
}

func lireToken() throws -> String {
    // Jeton OAuth enregistré par Claude Code dans le Trousseau macOS
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
    let sortie = Pipe()
    p.standardOutput = sortie
    p.standardError = Pipe()
    try p.run()
    let data = sortie.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0,
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let oauth = json["claudeAiOauth"] as? [String: Any],
          let token = oauth["accessToken"] as? String
    else { throw ErreurQuota.pasConnecte }
    return token
}

func recupererUsage() async throws -> (Usage, Data) {
    // Pour tester l'affichage d'erreur : CLAUDE_QUOTA_SIMULER=429
    if ProcessInfo.processInfo.environment["CLAUDE_QUOTA_SIMULER"] == "429" {
        throw ErreurQuota.tropDeRequetes(nil)
    }
    let token = try await Task.detached { try lireToken() }.value
    var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
    req.timeoutInterval = 15
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    let (data, rep): (Data, URLResponse)
    do { (data, rep) = try await URLSession.shared.data(for: req) } catch { throw ErreurQuota.reseau }
    let code = (rep as? HTTPURLResponse)?.statusCode ?? 0
    if code == 401 || code == 403 { throw ErreurQuota.sessionExpiree }
    if code == 429 {
        let attente = (rep as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        throw ErreurQuota.tropDeRequetes(attente)
    }
    guard code == 200 else { throw ErreurQuota.serveur(code) }
    return (try JSONDecoder().decode(Usage.self, from: data), data)
}

// Dernière réponse valide, gardée sur disque pour l'afficher même après une erreur ou un redémarrage
let CACHE = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("com.chk.claude-quota/usage.json")

func lireCache() -> (Usage, Date)? {
    guard let data = try? Data(contentsOf: CACHE),
          let u = try? JSONDecoder().decode(Usage.self, from: data),
          let date = (try? FileManager.default.attributesOfItem(atPath: CACHE.path))?[.modificationDate] as? Date
    else { return nil }
    return (u, date)
}

func ecrireCache(_ data: Data) {
    try? FileManager.default.createDirectory(at: CACHE.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: CACHE, options: .atomic)
}

// MARK: - Dates

func lireDate(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var d = f.date(from: s)
    if d == nil {
        // Repli : on retire les fractions de seconde
        let sansFraction = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        f.formatOptions = [.withInternetDateTime]
        d = f.date(from: sansFraction)
    }
    // Arrondi à la minute la plus proche
    return d.map { Date(timeIntervalSince1970: ($0.timeIntervalSince1970 / 60).rounded() * 60) }
}

func formatHeure(_ d: Date, avecJour: Bool) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "fr_FR")
    f.dateFormat = avecJour ? "EEEE HH'h'mm" : "HH'h'mm"
    return f.string(from: d)
}

func compteARebours(_ d: Date, maintenant: Date = Date()) -> String {
    let s = max(0, Int(d.timeIntervalSince(maintenant)))
    let j = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if j > 0 { return "dans \(j) j \(h) h" }
    if h > 0 { return "dans \(h) h \(String(format: "%02d", m))" }
    return "dans \(m) min"
}

func couleur(_ pct: Double) -> Color {
    if pct >= SEUIL_ALERTE { return Color(red: 0.86, green: 0.27, blue: 0.27) }
    if pct >= 60 { return Color(red: 0.93, green: 0.62, blue: 0.22) }
    return ACCENT
}

// MARK: - État

@MainActor
final class Quota: ObservableObject {
    @Published var usage: Usage?
    @Published var erreur: String?
    @Published var majLe: Date?
    @Published var chargement = false
    @Published var prochainEssai: Date?   // renseigné quand on attend après une erreur
    private var alerte5 = false, alerte7 = false
    private var demarre = false
    private var echecs = 0
    private var planif: Task<Void, Never>?

    var pct5: Double { usage?.five_hour?.utilization ?? 0 }
    var pct7: Double { usage?.seven_day?.utilization ?? 0 }
    /// Le bouton ↻ est bloqué tant que le serveur nous demande d'attendre
    var bloque: Bool { chargement || (prochainEssai.map { $0 > Date() } ?? false) && limite }
    private var limite = false

    init() {
        if let (u, date) = lireCache() { usage = u; majLe = date }
    }

    func demarrer() {
        guard !demarre else { return }
        demarre = true
        Task { await rafraichir() }
    }

    private func planifier(dans delai: TimeInterval) {
        planif?.cancel()
        planif = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delai * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.rafraichir()
        }
    }

    func rafraichir() async {
        guard !chargement else { return }
        chargement = true
        defer { chargement = false }
        do {
            let (u, data) = try await recupererUsage()
            usage = u
            ecrireCache(data)
            erreur = nil
            majLe = Date()
            echecs = 0
            limite = false
            prochainEssai = nil
            verifierAlertes()
            planifier(dans: INTERVALLE)
        } catch {
            echecs += 1
            // Attente croissante : 1, 2, 4, 8 min… plafonnée à 15 min
            var delai = min(ATTENTE_MAX, 60 * pow(2, Double(echecs - 1)))
            if case ErreurQuota.tropDeRequetes(let demande) = error {
                limite = true
                if let demande { delai = max(delai, min(demande, 3600)) }
            } else {
                limite = false
            }
            erreur = (error as? ErreurQuota)?.message ?? "Réponse inattendue du serveur."
            prochainEssai = Date().addingTimeInterval(delai)
            planifier(dans: delai)
        }
    }

    private func verifierAlertes() {
        if pct5 >= SEUIL_ALERTE, !alerte5 {
            alerte5 = true
            notifier("Session 5 h : \(Int(pct5.rounded())) % utilisés")
        } else if pct5 < SEUIL_ALERTE { alerte5 = false }
        if pct7 >= SEUIL_ALERTE, !alerte7 {
            alerte7 = true
            notifier("Semaine : \(Int(pct7.rounded())) % utilisés")
        } else if pct7 < SEUIL_ALERTE { alerte7 = false }
    }

    private func notifier(_ texte: String) {
        let script = "display notification \"\(texte)\" with title \"⚠️ Quota Claude presque atteint\" sound name \"Sosumi\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        try? p.run()
    }
}

// MARK: - Vues

struct Anneau: View {
    let pct: Double
    var vide = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 9)
            Circle()
                .trim(from: 0, to: vide ? 0 : min(1, max(0.005, pct / 100)))
                .stroke(
                    AngularGradient(colors: [couleur(pct).opacity(0.65), couleur(pct)],
                                    center: .center, startAngle: .degrees(0),
                                    endAngle: .degrees(360 * max(0.01, pct / 100))),
                    style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: pct)
            VStack(spacing: -2) {
                Text(vide ? "–" : "\(Int(pct.rounded()))")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("%").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 92, height: 92)
    }
}

struct Carte: View {
    let titre: String
    let pct: Double
    var vide = false
    let reset: Date?
    let avecJour: Bool
    var body: some View {
        VStack(spacing: 10) {
            Text(titre.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Anneau(pct: pct, vide: vide)
            VStack(spacing: 2) {
                if let reset {
                    Text("Reset " + compteARebours(reset))
                        .font(.system(size: 11.5, weight: .medium))
                    Text(formatHeure(reset, avecJour: avecJour))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("—").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.045)))
    }
}

struct BarreUsage: View {
    let ligne: Ligne
    var body: some View {
        let p = ligne.percent ?? 0
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(ligne.display_name).font(.system(size: 12))
                Spacer()
                Text("\(Int(p.rounded())) %")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(ACCENT.opacity(p > 0 ? 0.9 : 0))
                        .frame(width: max(p > 0 ? 4 : 0, g.size.width * p / 100))
                }
            }
            .frame(height: 5)
        }
        .opacity(p > 0 ? 1 : 0.5)
    }
}

struct BoutonPied: View {
    let titre: String
    let icone: String
    let action: () -> Void
    @State private var survol = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(titre)
                Image(systemName: icone).font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(survol ? 0.1 : 0.05)))
        }
        .buttonStyle(.plain)
        .onHover { survol = $0 }
    }
}

struct Panneau: View {
    @ObservedObject var q: Quota
    var instantane = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // En-tête
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(ACCENT)
                    Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Quota Claude").font(.system(size: 14, weight: .semibold))
                    Text(resume).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await q.rafraichir() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(q.chargement ? 360 : 0))
                        .animation(q.chargement ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                                   value: q.chargement)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(q.bloque)
                .opacity(q.bloque && !q.chargement ? 0.4 : 1)
                .help(q.bloque && !q.chargement ? "Le serveur demande de patienter" : "Actualiser")
            }

            if let e = q.erreur {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        Text(detailErreur).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.1)))
            }

            // Anneaux
            HStack(spacing: 10) {
                Carte(titre: "Session 5 h", pct: q.pct5, vide: q.usage == nil,
                      reset: lireDate(q.usage?.five_hour?.resets_at), avecJour: false)
                Carte(titre: "Semaine", pct: q.pct7, vide: q.usage == nil,
                      reset: lireDate(q.usage?.seven_day?.resets_at), avecJour: true)
            }

            // Répartition
            if let lignes = q.usage?.seven_day_breakdown?.rows, !lignes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("RÉPARTITION DE LA SEMAINE")
                        .font(.system(size: 10, weight: .semibold)).tracking(0.8)
                        .foregroundStyle(.secondary)
                    ForEach(lignes) { BarreUsage(ligne: $0) }
                }
            }

            Divider()

            // Pied
            HStack {
                Text(q.majLe.map { "Mis à jour à " + formatHeure($0, avecJour: false) }
                     ?? (q.erreur == nil ? "Chargement…" : "Pas encore de données"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                BoutonPied(titre: "Détails", icone: "arrow.up.right") {
                    NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
                }
                BoutonPied(titre: "Quitter", icone: "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    var detailErreur: String {
        var t = q.prochainEssai.map { "Nouvel essai à " + formatHeure($0, avecJour: false) + "." } ?? ""
        if let m = q.majLe, q.usage != nil {
            t += " Chiffres de " + formatHeure(m, avecJour: false) + " affichés."
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    var resume: String {
        if q.usage == nil { return q.erreur == nil ? "Chargement…" : "Indisponible" }
        let reste = 100 - Int(max(q.pct5, q.pct7).rounded())
        return "Il te reste \(reste) %"
    }
}

struct Etiquette: View {
    @ObservedObject var q: Quota
    var body: some View {
        let pct = q.pct5
        HStack(spacing: 3) {
            Image(systemName: q.usage == nil ? "gauge.with.dots.needle.0percent"
                  : max(pct, q.pct7) >= SEUIL_ALERTE ? "exclamationmark.triangle.fill"
                  : "gauge.with.dots.needle.33percent")
            Text(q.usage == nil ? "–" : "\(Int(pct.rounded())) %").monospacedDigit()
        }
    }
}

// MARK: - App

@main
struct ClaudeQuotaApp: App {
    @StateObject private var q = Quota()

    init() {
        // Mode test : ClaudeQuota --snapshot fichier.png  → rend le panneau en image et quitte
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let chemin = args[i + 1]
            Task { @MainActor in
                let q = Quota()
                await q.rafraichir()
                let vue = Panneau(q: q, instantane: true)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, args.contains("--dark") ? .dark : .light)
                let r = ImageRenderer(content: vue)
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: chemin))
                }
                exit(0)
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            Panneau(q: q)
        } label: {
            Etiquette(q: q)
                .task { q.demarrer() }
        }
        .menuBarExtraStyle(.window)
    }
}
