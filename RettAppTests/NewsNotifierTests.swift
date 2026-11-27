import XCTest
@testable import RettApp

/// Le repère qui décide si une actualité a déjà été annoncée.
///
/// Deux règles s'y cassent sans bruit, et aucune ne se voit avant qu'une
/// famille ne le signale : allumer le réglage ferait sonner dix articles déjà
/// lus, ou ouvrir l'onglet puis fermer l'app annoncerait l'article qu'on vient
/// de lire.
///
/// La vérification complète demande un appel réseau et n'est donc pas testée
/// ici : seule la logique du repère l'est.
final class NewsNotifierTests: XCTestCase {

    private var repereInitial: Date?

    override func setUp() {
        super.setUp()
        repereInitial = NewsNotifier.derniereVue
    }

    override func tearDown() {
        NewsNotifier.derniereVue = repereInitial
        super.tearDown()
    }

    private func article(_ jours: Int) -> NewsArticle {
        NewsArticle(
            id: "a\(jours)",
            title: "Article \(jours)",
            date: Date().addingTimeInterval(TimeInterval(-jours) * 86_400),
            content: ""
        )
    }

    func test_voirLaListePoseLeRepereSurLArticleLePlusRecent() {
        NewsNotifier.derniereVue = nil
        let articles = [article(5), article(1), article(3)]

        NewsNotifier.marquerCommeVues(articles)

        XCTAssertEqual(NewsNotifier.derniereVue, articles[1].date,
                       "Le repère se pose sur la parution la plus récente, pas sur le premier de la liste.")
    }

    /// Le cas qui compte : revenir sur une liste plus ancienne — un cache, une
    /// réponse tronquée — ne doit pas faire reculer le repère, sans quoi tout
    /// ce qui avait déjà été annoncé le serait une seconde fois.
    func test_leRepereNeReculeJamais() {
        let recent = article(1)
        NewsNotifier.marquerCommeVues([recent])

        NewsNotifier.marquerCommeVues([article(10), article(20)])

        XCTAssertEqual(NewsNotifier.derniereVue, recent.date)
    }

    func test_uneListeSansDateNeTouchePasAuRepere() {
        let recent = article(2)
        NewsNotifier.marquerCommeVues([recent])

        NewsNotifier.marquerCommeVues([
            NewsArticle(id: "sans-date", title: "Sans date", content: "")
        ])

        XCTAssertEqual(NewsNotifier.derniereVue, recent.date,
                       "Un article non daté n'apprend rien : il ne doit ni avancer ni effacer le repère.")
    }

    func test_uneListeVideNeTouchePasAuRepere() {
        let recent = article(2)
        NewsNotifier.marquerCommeVues([recent])

        NewsNotifier.marquerCommeVues([])

        XCTAssertEqual(NewsNotifier.derniereVue, recent.date)
    }
}
