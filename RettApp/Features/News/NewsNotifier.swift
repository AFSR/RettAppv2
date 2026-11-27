import Foundation
import BackgroundTasks
import UserNotifications
import os.log

/// Prévenir d'une nouvelle actualité de l'AFSR.
///
/// ## Pourquoi en local, et non par push serveur
///
/// Un push demanderait à l'app d'envoyer son jeton d'appareil à l'AFSR : un
/// identifiant par famille, conservé sur un serveur de l'association. C'est un
/// type collecté de plus à déclarer dans le manifeste, et une promesse de la
/// politique de confidentialité à rouvrir dans les trois langues — pour
/// annoncer une lettre d'information.
///
/// L'app sait déjà lire la liste des actualités : elle la relit de temps en
/// temps et se prévient elle-même. **Rien de nouveau ne sort de l'appareil**,
/// c'est exactement la requête que l'onglet Actualités fait déjà.
///
/// ## Éteint par défaut
///
/// Comme Apple Santé, dont rien n'est lu sans qu'on le demande. Une app de
/// suivi de crises qui se met à sonner pour une actualité sans qu'on l'ait
/// voulu a perdu la confiance qu'elle met des mois à gagner.
///
/// ## Ce que ça ne garantit pas
///
/// iOS décide seul s'il réveille l'app, et il n'en promet rien : il espace les
/// réveils d'une app peu ouverte, et n'en accorde aucun si l'actualisation en
/// arrière-plan est coupée dans les réglages du système. Une actualité peut
/// donc n'être annoncée qu'à la prochaine ouverture, ou pas du tout. C'est le
/// prix de ne pas tenir un registre des appareils chez l'association.
enum NewsNotifier {

    /// Doit figurer dans `BGTaskSchedulerPermittedIdentifiers` de l'Info.plist,
    /// sinon `register` lève à l'enregistrement — au lancement, donc.
    static let identifiantTache = "fr.afsr.RettApp.news.refresh"

    private static let cleActive = "afsr.news.notifications.enabled"
    private static let cleDerniereVue = "afsr.news.lastSeenDate"
    private static let log = Logger(subsystem: "fr.afsr.RettApp", category: "NewsNotifier")

    // MARK: - Réglage

    static var estActive: Bool {
        get { UserDefaults.standard.bool(forKey: cleActive) }
        set {
            UserDefaults.standard.set(newValue, forKey: cleActive)
            if newValue {
                planifier()
            } else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifiantTache)
            }
        }
    }

    /// La date du plus récent article déjà vu ou déjà annoncé.
    ///
    /// Une date et non une liste d'identifiants : le site peut republier,
    /// renuméroter, purger. La date de parution, elle, ne bouge pas.
    ///
    /// Interne et non privée pour que les tests puissent poser le repère.
    /// « La première activation ne sonne pas » et « le repère ne recule
    /// jamais » sont deux règles qui se cassent sans bruit, et qu'on ne peut
    /// vérifier qu'en plaçant ce repère à la main.
    static var derniereVue: Date? {
        get {
            let t = UserDefaults.standard.double(forKey: cleDerniereVue)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set { UserDefaults.standard.set(newValue?.timeIntervalSince1970 ?? 0, forKey: cleDerniereVue) }
    }

    // MARK: - Tâche de fond

    /// À appeler dans `didFinishLaunching`, et seulement là : iOS exige que
    /// tous les gestionnaires soient enregistrés avant la fin du lancement.
    static func enregistrerLaTache() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifiantTache, using: nil) { tache in
            // Replanifiée AVANT le travail. Sans ça, l'app est réveillée une
            // fois, puis plus jamais — et le réglage paraîtrait cassé.
            planifier()
            let travail = Task {
                await verifier()
                tache.setTaskCompleted(success: true)
            }
            tache.expirationHandler = { travail.cancel() }
        }
    }

    static func planifier() {
        guard estActive else { return }
        let requete = BGAppRefreshTaskRequest(identifier: identifiantTache)
        // Quatre heures : les actualités de l'association ne sont pas un fil
        // continu, et demander plus souvent ferait seulement qu'iOS accorde
        // moins.
        requete.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        do {
            try BGTaskScheduler.shared.submit(requete)
        } catch {
            log.error("planification refusée — \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Vérification

    /// Relit la liste et annonce ce qui est paru depuis la dernière fois.
    static func verifier() async {
        guard estActive else { return }
        guard let articles = try? await NewsAPI.articles(limite: 10) else { return }

        let dates = articles.compactMap(\.date)
        guard let plusRecent = dates.max() else { return }

        guard let repere = derniereVue else {
            // Première activation : on note où on en est et on se tait. Sinon
            // allumer le réglage ferait sonner dix articles déjà lus.
            derniereVue = plusRecent
            return
        }

        let nouveaux = articles.filter { ($0.date ?? .distantPast) > repere }
        guard !nouveaux.isEmpty else { return }
        await annoncer(nouveaux)
        derniereVue = plusRecent
    }

    /// Appelée quand la famille a vu la liste : ce qui est à l'écran n'a plus
    /// à être annoncé. Sans ça, ouvrir l'app puis la fermer déclencherait une
    /// notification pour l'article qu'on vient de lire.
    static func marquerCommeVues(_ articles: [NewsArticle]) {
        guard let plusRecent = articles.compactMap(\.date).max() else { return }
        if let repere = derniereVue, repere >= plusRecent { return }
        derniereVue = plusRecent
    }

    private static func annoncer(_ articles: [NewsArticle]) async {
        let centre = UNUserNotificationCenter.current()
        let reglages = await centre.notificationSettings()
        guard reglages.authorizationStatus == .authorized
                || reglages.authorizationStatus == .provisional else {
            log.info("notification non autorisée — annonce abandonnée")
            return
        }

        let contenu = UNMutableNotificationContent()
        if let seul = articles.first, articles.count == 1 {
            contenu.title = "Nouvelle actualité de l'AFSR"
            contenu.body = seul.title
        } else {
            contenu.title = "\(articles.count) nouvelles actualités de l'AFSR"
            // Les titres plutôt qu'un décompte seul : « 3 nouvelles
            // actualités » ne dit pas s'il vaut la peine d'ouvrir maintenant.
            contenu.body = articles.prefix(3).map(\.title).joined(separator: " · ")
        }
        contenu.sound = .default

        // Déclencheur nul : immédiat. L'app est réveillée en arrière-plan,
        // c'est maintenant ou jamais.
        let requete = UNNotificationRequest(
            identifier: "afsr.news.\(UUID().uuidString)",
            content: contenu,
            trigger: nil
        )
        do {
            try await centre.add(requete)
        } catch {
            log.error("annonce non remise — \(error.localizedDescription, privacy: .public)")
        }
    }
}
