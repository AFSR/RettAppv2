import Foundation
import Observation

@Observable
final class NewsViewModel {
    var articles: [NewsArticle] = []
    var isLoading: Bool = false
    var errorMessage: String?

    /// Dernier chargement **réussi**. Un échec ne l'avance pas, sinon une
    /// panne de réseau de dix secondes gèlerait la liste pour un quart d'heure.
    private(set) var dernierChargement: Date?

    /// Un quart d'heure. Les actualités de l'association ne sont pas un fil
    /// continu, et la requête est petite : ce délai ne sert qu'à éviter de
    /// relire à chaque aller-retour entre deux onglets.
    static let fraicheur: TimeInterval = 15 * 60

    /// Recharge si la liste a vieilli — ou si elle n'a jamais été chargée.
    ///
    /// C'est ce que la vue appelle, et non `refresh()`. Elle gardait
    /// auparavant `if viewModel.articles.isEmpty`, ce qui voulait dire : une
    /// fois la liste obtenue, plus jamais. Le `@State` du view model vit aussi
    /// longtemps que l'onglet, donc aussi longtemps que l'application en
    /// mémoire — et iOS garde une app suspendue pendant des jours. Une famille
    /// qui ne force jamais la fermeture et ne tire pas la liste vers le bas
    /// voyait les mêmes actualités toute la semaine.
    func refreshIfStale() async {
        if let dernier = dernierChargement,
           Date().timeIntervalSince(dernier) < Self.fraicheur {
            return
        }
        await refresh()
    }

    func refresh() async {
        await MainActor.run {
            self.isLoading = true
            self.errorMessage = nil
        }
        do {
            let fresh = try await NewsAPI.articles()
            await MainActor.run {
                self.articles = fresh
                self.dernierChargement = Date()
                self.isLoading = false
            }
        } catch {
            await MainActor.run {
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.isLoading = false
            }
        }
    }
}

/// L'appel réseau des actualités, sorti du view model.
///
/// Il y était enfermé, donc hors d'atteinte de la vérification de fond, qui
/// n'a pas de vue. Le recopier aurait créé deux chemins à maintenir, et une
/// divergence silencieuse le jour où le site change de tri ou de collection —
/// la liste resterait juste à l'écran et fausse en notification.
enum NewsAPI {

    /// Une session à part, avec son propre cache : la vérification de fond
    /// dispose de quelques secondes seulement, et doit pouvoir répondre
    /// « rien de neuf » sans retélécharger ce qu'elle a déjà vu.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 10 * 1024 * 1024,
                                   diskCapacity: 50 * 1024 * 1024,
                                   directory: nil)
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static func articles(limite: Int = 20) async throws -> [NewsArticle] {
        let path = "collections/\(APIConfig.newsCollection)/entries"
        var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "sort", value: "-date"),
            URLQueryItem(name: "limit", value: String(limite))
        ]
        guard let url = components?.url else { throw APIError.invalidURL }

        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !APIConfig.apiKey.isEmpty {
            req.setValue("Bearer \(APIConfig.apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else { throw APIError.noData }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.badStatus(http.statusCode)
        }

        do {
            let envelope = try JSONDecoder().decode(StatamicEnvelope<[NewsArticle]>.self, from: data)
            return envelope.data
        } catch {
            throw APIError.decoding(error)
        }
    }
}
