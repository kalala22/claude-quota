// Claude Quota — app de barre des menus (macOS 13+)
// Affiche l'usage de ton abonnement Claude : session 5 h, semaine, et répartition par usage.
// Compilée par install.sh. Aucune dépendance.

import SwiftUI
import AppKit

// MARK: - Réglages

let SEUIL_ALERTE: Double = 80          // seuil d'alerte par défaut (modifiable dans Réglages)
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

// MARK: - Réglages (enregistrés dans les préférences de l'app)

enum Cle {
    static let seuils = "seuils"            // ex. "50,80,95"
    static let recharge = "alerteRecharge"  // Bool
    static let affichage = "affichage"      // session | semaine | deux | reset
    static let derniereRecharge = "derniereRechargeNotifiee"
}

let SEUILS_PROPOSES = [50, 70, 80, 90, 95]

func seuilsActifs() -> [Int] {
    let brut = UserDefaults.standard.string(forKey: Cle.seuils) ?? "\(Int(SEUIL_ALERTE))"
    return brut.split(separator: ",").compactMap { Int($0) }.sorted()
}

func alerteRechargeActive() -> Bool {
    UserDefaults.standard.object(forKey: Cle.recharge) as? Bool ?? true
}

// Lancement à l'ouverture de session (LaunchAgent écrit par install.sh)
let LABEL = "com.chk.claude-quota"
let PLIST_DEMARRAGE = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/LaunchAgents/\(LABEL).plist")

func demarrageActif() -> Bool { FileManager.default.fileExists(atPath: PLIST_DEMARRAGE.path) }

func reglerDemarrage(_ actif: Bool) {
    if actif {
        guard let exe = Bundle.main.executablePath else { return }
        let contenu: [String: Any] = [
            "Label": LABEL,
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: contenu, format: .xml, options: 0) {
            try? FileManager.default.createDirectory(at: PLIST_DEMARRAGE.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: PLIST_DEMARRAGE, options: .atomic)
        }
    } else {
        try? FileManager.default.removeItem(at: PLIST_DEMARRAGE)
    }
}

// MARK: - Historique (pour estimer le rythme)

struct Echantillon: Codable {
    let date: Date
    let pct5: Double
    let pct7: Double
}

let HISTORIQUE = CACHE.deletingLastPathComponent().appendingPathComponent("historique.json")

func lireHistorique() -> [Echantillon] {
    guard let data = try? Data(contentsOf: HISTORIQUE) else { return [] }
    return (try? JSONDecoder().decode([Echantillon].self, from: data)) ?? []
}

func ecrireHistorique(_ h: [Echantillon]) {
    if let data = try? JSONEncoder().encode(h) { try? data.write(to: HISTORIQUE, options: .atomic) }
}

// MARK: - Prévision

struct Prevision {
    let texte: String
    let icone: String
    let teinte: Color
}

let VERT = Color(red: 0.30, green: 0.69, blue: 0.45)
let ORANGE = Color(red: 0.93, green: 0.62, blue: 0.22)
let ROUGE = Color(red: 0.86, green: 0.27, blue: 0.27)

/// Estime où en sera l'usage au moment du reset, au rythme actuel.
/// - recents : échantillons récents de la même fenêtre (utilisés en priorité s'ils couvrent ≥ 20 min)
func prevoir(pct: Double, reset: Date?, duree: TimeInterval, recents: [(Date, Double)],
             avecJour: Bool, maintenant: Date = Date()) -> Prevision? {
    guard let reset, reset > maintenant else { return nil }
    if pct >= 100 {
        return Prevision(texte: "Limite atteinte. Recharge " + compteARebours(reset, maintenant: maintenant) + ".",
                         icone: "xmark.octagon.fill", teinte: ROUGE)
    }
    let debut = reset.addingTimeInterval(-duree)
    let ecoule = maintenant.timeIntervalSince(debut)
    guard ecoule > 10 * 60 else { return nil }   // trop tôt pour estimer

    // Rythme en % par seconde
    var rythme = pct / ecoule
    if let premier = recents.first, let dernier = recents.last,
       dernier.0.timeIntervalSince(premier.0) >= 20 * 60, dernier.1 >= premier.1 {
        rythme = (dernier.1 - premier.1) / dernier.0.timeIntervalSince(premier.0)
    }

    let restant = reset.timeIntervalSince(maintenant)
    let projete = pct + rythme * restant
    if rythme <= 0 || projete < 100 {
        let fin = Int(min(99, projete).rounded())
        return Prevision(texte: "Tu tiendras jusqu'au reset (≈ \(fin) % à la fin).",
                         icone: "checkmark.circle.fill", teinte: VERT)
    }
    let t100 = maintenant.addingTimeInterval((100 - pct) / rythme)
    let proche = t100.timeIntervalSince(maintenant) < 3600
    return Prevision(texte: "À ce rythme : 100 % vers " + formatHeure(t100, avecJour: avecJour && !memeJour(t100, maintenant)) + ".",
                     icone: "exclamationmark.triangle.fill", teinte: proche ? ROUGE : ORANGE)
}

func memeJour(_ a: Date, _ b: Date) -> Bool { Calendar.current.isDate(a, inSameDayAs: b) }

// MARK: - État

@MainActor
final class Quota: ObservableObject {
    @Published var usage: Usage?
    @Published var erreur: String?
    @Published var majLe: Date?
    @Published var chargement = false
    @Published var prochainEssai: Date?   // renseigné quand on attend après une erreur
    @Published var maintenant = Date()    // avance chaque minute (comptes à rebours)
    private var historique: [Echantillon] = []
    private var deja5: Set<Int> = [], deja7: Set<Int> = []
    private var demarre = false
    private var echecs = 0
    private var limite = false
    private var planif: Task<Void, Never>?
    private var horloge: Timer?

    var pct5: Double { usage?.five_hour?.utilization ?? 0 }
    var pct7: Double { usage?.seven_day?.utilization ?? 0 }
    var reset5: Date? { lireDate(usage?.five_hour?.resets_at) }
    var reset7: Date? { lireDate(usage?.seven_day?.resets_at) }
    /// Le bouton ↻ est bloqué tant que le serveur nous demande d'attendre
    var bloque: Bool { chargement || (limite && (prochainEssai.map { $0 > Date() } ?? false)) }

    var prevision5: Prevision? {
        let debut = max(Date().addingTimeInterval(-90 * 60), (reset5 ?? .distantPast).addingTimeInterval(-5 * 3600))
        let recents = historique.filter { $0.date >= debut }.map { ($0.date, $0.pct5) }
        return prevoir(pct: pct5, reset: reset5, duree: 5 * 3600, recents: recents, avecJour: false, maintenant: maintenant)
    }
    var prevision7: Prevision? {
        prevoir(pct: pct7, reset: reset7, duree: 7 * 86400, recents: [], avecJour: true, maintenant: maintenant)
    }

    init() {
        if let (u, date) = lireCache() { usage = u; majLe = date }
        historique = lireHistorique()
    }

    func demarrer() {
        guard !demarre else { return }
        demarre = true
        horloge = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in self.maintenant = Date() }
        }
        Task { await rafraichir() }
    }

    private func planifier(dans delai: TimeInterval) {
        planif?.cancel()
        planif = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, delai) * 1_000_000_000))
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
            let ancien = usage
            usage = u
            ecrireCache(data)
            erreur = nil
            majLe = Date()
            maintenant = Date()
            echecs = 0
            limite = false
            prochainEssai = nil
            enregistrer()
            verifierRecharge(ancien: ancien)
            verifierSeuils(pct: pct5, deja: &deja5, nom: "Session 5 h")
            verifierSeuils(pct: pct7, deja: &deja7, nom: "Semaine")
            // Prochain passage : dans 5 min, ou juste après le reset de la session s'il arrive avant
            var delai = INTERVALLE
            if let r = reset5, r > Date() { delai = min(delai, r.timeIntervalSinceNow + 20) }
            planifier(dans: delai)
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

    private func enregistrer() {
        historique.append(Echantillon(date: Date(), pct5: pct5, pct7: pct7))
        let limiteAge = Date().addingTimeInterval(-8 * 86400)
        historique.removeAll { $0.date < limiteAge }
        ecrireHistorique(historique)
    }

    /// Prévient une fois chaque fois qu'un seuil est franchi ; le seuil se réarme quand on repasse dessous.
    private func verifierSeuils(pct: Double, deja: inout Set<Int>, nom: String) {
        deja = deja.filter { Double($0) <= pct }
        let franchis = seuilsActifs().filter { Double($0) <= pct && !deja.contains($0) }
        if !franchis.isEmpty {
            let titre = pct >= 80 ? "⚠️ Quota Claude presque atteint" : "Quota Claude"
            notifier(titre: titre, texte: "\(nom) : \(Int(pct.rounded())) % utilisés", son: "Sosumi")
        }
        deja.formUnion(franchis)
    }

    /// Prévient quand la session 5 h repart à zéro, si on avait franchi un seuil avant.
    private func verifierRecharge(ancien: Usage?) {
        guard alerteRechargeActive(),
              let ancienReset = lireDate(ancien?.five_hour?.resets_at),
              let ancienPct = ancien?.five_hour?.utilization,
              Date() >= ancienReset,
              Date().timeIntervalSince(ancienReset) < 3600,              // pas pour une vieille recharge
              ancienPct >= Double(seuilsActifs().first ?? 50),
              pct5 < ancienPct
        else { return }
        let cle = ancien?.five_hour?.resets_at ?? ""
        guard UserDefaults.standard.string(forKey: Cle.derniereRecharge) != cle else { return }
        UserDefaults.standard.set(cle, forKey: Cle.derniereRecharge)
        notifier(titre: "🔋 Session Claude rechargée",
                 texte: "Ta session 5 h est de nouveau disponible. Tu peux reprendre !", son: "Glass")
    }

    private func notifier(titre: String, texte: String, son: String) {
        func echapper(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        let script = "display notification \"\(echapper(texte))\" with title \"\(echapper(titre))\" sound name \"\(son)\""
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
    let maintenant: Date
    var body: some View {
        VStack(spacing: 10) {
            Text(titre.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Anneau(pct: pct, vide: vide)
            VStack(spacing: 2) {
                if let reset {
                    Text("Reset " + compteARebours(reset, maintenant: maintenant))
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

struct LignePrevision: View {
    let nom: String
    let p: Prevision
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: p.icone).font(.system(size: 11)).foregroundStyle(p.teinte)
            (Text(nom + " · ").fontWeight(.semibold) + Text(p.texte))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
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

struct BoutonRond: View {
    let icone: String
    var tourne = false
    var aide = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icone)
                .font(.system(size: 12, weight: .semibold))
                .rotationEffect(.degrees(tourne ? 360 : 0))
                .animation(tourne ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                           value: tourne)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help(aide)
    }
}

func titreSection(_ t: String) -> some View {
    Text(t.uppercased())
        .font(.system(size: 10, weight: .semibold)).tracking(0.8)
        .foregroundStyle(.secondary)
}

// Interrupteur dessiné à la main (même rendu partout)
struct Interrupteur: View {
    @Binding var actif: Bool
    var body: some View {
        ZStack(alignment: actif ? .trailing : .leading) {
            Capsule().fill(actif ? ACCENT : Color.primary.opacity(0.15))
            Circle().fill(.white).shadow(color: .black.opacity(0.15), radius: 1, y: 0.5).padding(2)
        }
        .frame(width: 32, height: 18)
        .animation(.easeOut(duration: 0.15), value: actif)
        .onTapGesture { actif.toggle() }
    }
}

struct LigneReglage<Controle: View>: View {
    let titre: String
    let detail: String
    @ViewBuilder let controle: Controle
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titre).font(.system(size: 12.5, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            controle
        }
    }
}

struct Pastille: View {
    let texte: String
    let choisi: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(texte)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(choisi ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(choisi ? ACCENT : Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }
}

struct VueReglages: View {
    @AppStorage(Cle.seuils) private var seuils = "\(Int(SEUIL_ALERTE))"
    @AppStorage(Cle.recharge) private var recharge = true
    @AppStorage(Cle.affichage) private var affichage = "session"
    @State private var demarrage = demarrageActif()

    private var choisis: Set<Int> { Set(seuils.split(separator: ",").compactMap { Int($0) }) }

    private func basculer(_ s: Int) {
        var c = choisis
        if c.contains(s) { c.remove(s) } else { c.insert(s) }
        seuils = c.sorted().map(String.init).joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                titreSection("Alertes")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Seuils").font(.system(size: 12.5, weight: .medium))
                    Text("Une notification quand la session ou la semaine franchit un seuil.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(SEUILS_PROPOSES, id: \.self) { s in
                            Pastille(texte: "\(s) %", choisi: choisis.contains(s)) { basculer(s) }
                        }
                    }
                    .padding(.top, 2)
                }
                LigneReglage(titre: "Session rechargée",
                             detail: "Prévient quand la session repart à zéro, si tu avais franchi un seuil.") {
                    Interrupteur(actif: $recharge)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                titreSection("Barre des menus")
                HStack(spacing: 6) {
                    Pastille(texte: "Session", choisi: affichage == "session") { affichage = "session" }
                    Pastille(texte: "Semaine", choisi: affichage == "semaine") { affichage = "semaine" }
                    Pastille(texte: "Les deux", choisi: affichage == "deux") { affichage = "deux" }
                    Pastille(texte: "Reset", choisi: affichage == "reset") { affichage = "reset" }
                }
                Text(exempleAffichage).font(.system(size: 11)).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                titreSection("Démarrage")
                LigneReglage(titre: "Lancer à l'ouverture de session",
                             detail: "Claude Quota démarre tout seul quand tu allumes ton Mac.") {
                    Interrupteur(actif: Binding(get: { demarrage },
                                                set: { demarrage = $0; reglerDemarrage($0) }))
                }
            }
        }
    }

    var exempleAffichage: String {
        switch affichage {
        case "semaine": return "Affiche le % de la semaine."
        case "deux":    return "Affiche session · semaine, par exemple « 12 · 5 % »."
        case "reset":   return "Affiche le temps avant le reset de la session."
        default:        return "Affiche le % de la session 5 h."
        }
    }
}

enum Page { case quota, reglages }

struct Panneau: View {
    @ObservedObject var q: Quota
    @State var page: Page = .quota

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            entete
            if page == .reglages {
                VueReglages()
            } else {
                contenuQuota
            }
            Divider()
            pied
        }
        .padding(16)
        .frame(width: 320)
    }

    var entete: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(ACCENT)
                Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(page == .reglages ? "Réglages" : "Quota Claude").font(.system(size: 14, weight: .semibold))
                Text(page == .reglages ? "Claude Quota" : resume).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if page == .quota {
                BoutonRond(icone: "arrow.clockwise", tourne: q.chargement,
                           aide: q.bloque && !q.chargement ? "Le serveur demande de patienter" : "Actualiser") {
                    Task { await q.rafraichir() }
                }
                .disabled(q.bloque)
                .opacity(q.bloque && !q.chargement ? 0.4 : 1)
            }
            BoutonRond(icone: page == .reglages ? "xmark" : "gearshape",
                       aide: page == .reglages ? "Fermer les réglages" : "Réglages") {
                page = page == .reglages ? .quota : .reglages
            }
        }
    }

    @ViewBuilder var contenuQuota: some View {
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
                  reset: q.reset5, avecJour: false, maintenant: q.maintenant)
            Carte(titre: "Semaine", pct: q.pct7, vide: q.usage == nil,
                  reset: q.reset7, avecJour: true, maintenant: q.maintenant)
        }

        // Prévision
        if q.prevision5 != nil || q.prevision7 != nil {
            VStack(alignment: .leading, spacing: 8) {
                titreSection("Prévision")
                if let p = q.prevision5 { LignePrevision(nom: "Session", p: p) }
                if let p = q.prevision7 { LignePrevision(nom: "Semaine", p: p) }
            }
        }

        // Répartition
        if let lignes = q.usage?.seven_day_breakdown?.rows, !lignes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                titreSection("Répartition de la semaine")
                ForEach(lignes) { BarreUsage(ligne: $0) }
            }
        }
    }

    var pied: some View {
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
    @AppStorage(Cle.affichage) private var affichage = "session"

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icone)
            Text(texte).monospacedDigit()
        }
    }

    var icone: String {
        if q.usage == nil { return "gauge.with.dots.needle.0percent" }
        if max(q.pct5, q.pct7) >= 80 { return "exclamationmark.triangle.fill" }
        if affichage == "reset" { return "timer" }
        return "gauge.with.dots.needle.33percent"
    }

    var texte: String {
        guard q.usage != nil else { return "–" }
        let p5 = Int(q.pct5.rounded()), p7 = Int(q.pct7.rounded())
        switch affichage {
        case "semaine": return "\(p7) %"
        case "deux":    return "\(p5) · \(p7) %"
        case "reset":
            guard let r = q.reset5, r > q.maintenant else { return "\(p5) %" }
            return compteARebours(r, maintenant: q.maintenant).replacingOccurrences(of: "dans ", with: "")
        default:        return "\(p5) %"
        }
    }
}

// MARK: - App

@main
struct ClaudeQuotaApp: App {
    @StateObject private var q = Quota()

    init() {
        // Mode test : ClaudeQuota --snapshot fichier.png [--dark] [--reglages] [--cache]
        //   rend le panneau en image puis quitte. --cache : sans appel réseau (dernières données).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let chemin = args[i + 1]
            Task { @MainActor in
                let q = Quota()
                if !args.contains("--cache") { await q.rafraichir() }
                let vue = Panneau(q: q, page: args.contains("--reglages") ? .reglages : .quota)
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
