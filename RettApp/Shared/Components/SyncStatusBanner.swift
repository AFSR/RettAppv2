import SwiftUI
import SwiftData

/// Bandeau global, pour les ennuis de synchronisation **qui durent**.
///
/// Il lisait `pendingWriteCount > 0` et `syncState == .error`, c'est-à-dire
/// l'état instantané : il s'allumait en orange dès qu'une crise était notée,
/// le temps que le cycle différé parte, et en rouge au moindre trou de
/// réseau. Il était donc là en permanence, et une alerte permanente n'alerte
/// plus de rien — pire, elle inquiétait des familles dont tout fonctionnait.
///
/// La décision de parler ou de se taire n'appartient plus à la vue : elle est
/// prise par `CloudKitSyncService.alerteSync`, qui attend que l'attente ou la
/// série d'échecs dépasse son délai de grâce. La vue se contente de la mettre
/// en forme.
///
/// L'utilisateur peut taper « Réessayer » pour forcer un cycle immédiat.
struct SyncStatusBanner: View {
    @Environment(CloudKitSyncService.self) private var sync
    @Environment(\.modelContext) private var modelContext

    /// Re-observé à chaque changement d'état de sync pour rafraîchir le
    /// compteur d'écritures en attente.
    @State private var isRetrying: Bool = false

    var body: some View {
        if let state = currentState {
            HStack(spacing: 12) {
                Image(systemName: state.icon)
                    .font(.title3)
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(state.detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button {
                    Task {
                        isRetrying = true
                        await sync.syncNow(context: modelContext)
                        isRetrying = false
                    }
                } label: {
                    if isRetrying {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                            .frame(width: 60)
                    } else {
                        Text("Réessayer")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.22)))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRetrying)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                LinearGradient(
                    colors: state.gradientColors,
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .combine)
        }
    }

    private var currentState: BannerState? {
        switch sync.alerteSync {
        case nil:
            return nil

        case .ecrituresBloquees(let nombre, let depuis):
            return BannerState(
                icon: "arrow.triangle.2.circlepath.icloud",
                title: nombre == 1 ? "1 modification pas encore partie" : "\(nombre) modifications pas encore parties",
                // La durée plutôt qu'une promesse : « elles partiront dès que
                // la connexion sera stable » se répétait identique au bout
                // d'une heure, sans jamais dire que ça n'arrivait pas.
                detail: "En attente depuis \(Self.duree(depuis)). Elles ne sont que sur cet appareil.",
                gradientColors: [Color(uiColor: .systemOrange), Color(uiColor: .systemOrange).opacity(0.85)]
            )

        case .synchroEnPanne(let message):
            return BannerState(
                icon: "exclamationmark.triangle.fill",
                title: "Synchro iCloud en échec",
                detail: message,
                gradientColors: [Color(uiColor: .systemRed), Color(uiColor: .systemRed).opacity(0.8)]
            )
        }
    }

    /// « 5 minutes », « 2 heures » — l'unité suffit, la précision n'apprend rien.
    private static func duree(_ depuis: Date) -> String {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.allowedUnits = [.day, .hour, .minute]
        f.maximumUnitCount = 1
        f.calendar?.locale = Locale(identifier: "fr_FR")
        return f.string(from: depuis, to: Date()) ?? "un moment"
    }

    private struct BannerState {
        let icon: String
        let title: String
        let detail: String
        let gradientColors: [Color]
    }
}
