import SwiftUI
import SwiftData
import UserNotifications
import HealthKit

struct SettingsView: View {
    /// Usage de cette session. En découverte, toutes les sections de suivi
    /// disparaissent : profil, rappels, partage, documents, données, rôle de
    /// l'appareil. Elles ne sont pas grisées, elles ne sont pas là.
    let usage: AppUsage

    @Environment(\.modelContext) private var modelContext
    @Environment(CloudKitSyncService.self) private var sync
    @Environment(UsageModeStore.self) private var usageStore
    @Query private var profiles: [ChildProfile]
    @Query(sort: \Medication.createdAt) private var medications: [Medication]
    @Query(sort: \SeizureEvent.startTime) private var seizures: [SeizureEvent]
    @Query(sort: \MedicationLog.scheduledTime) private var logs: [MedicationLog]

    @State private var notificationsEnabled: Bool = false
    @State private var healthKitStatus: HealthKitManager.SimpleAuthStatus = .notDetermined
    @State private var showChildEditor = false
    @State private var showMedicationPlan = false
    @State private var showEraseConfirm = false
    @State private var showDemoConfirm = false
    @State private var showPurgeDemoConfirm = false
    @State private var demoSummary: String?
    @State private var showRoleChangeConfirm = false
    @State private var pendingRole: DeviceRole?
    @State private var exportURL: URL?
    @State private var showShareSheet = false
    @State private var showStartSuiviConfirm = false
    @State private var notifsActualites: Bool = NewsNotifier.estActive

    init(usage: AppUsage = .suivi) {
        self.usage = usage
    }

    private var isSuivi: Bool { usage == .suivi }

    /// Allumer le réglage demande d'abord la permission système. Un refus le
    /// rééteint : laisser l'interrupteur allumé promettrait des notifications
    /// qu'iOS ne laissera jamais passer, et la famille attendrait pour rien.
    private func reglerNotifsActualites(_ active: Bool) async {
        if active {
            let centre = UNUserNotificationCenter.current()
            let accorde = (try? await centre.requestAuthorization(options: [.alert, .sound])) ?? false
            guard accorde else {
                notifsActualites = false
                NewsNotifier.estActive = false
                return
            }
        }
        NewsNotifier.estActive = active
    }

    var body: some View {
        // Organisation : ce que l'utilisateur consulte le plus souvent en
        // haut (profil, suivi, partage, documents), les actions techniques
        // (données, appareil) au milieu, l'aide et le soutien à l'AFSR au
        // pied de la liste. Chaque groupe fonctionnel = une section avec
        // un header + footer explicites — plus de bloc « surprise »
        // (l'Apple Santé conditionnel du root a disparu, il est intégré à
        // la sous-page Suivi & rappels).
        List {
            // ── 0. SOUTIEN AFSR (haut de page, appel visuel fort — pas de
            //    footer ici car le détail « loi 1901, don déductible… » est
            //    déjà présenté dans la page de don elle-même)
            supportSection

            // Une fois connecté, l'espace adhérent a son propre onglet : le
            // garder ici en ferait deux portes vers le même écran.
            if !MemberSession.shared.isSignedIn {
                memberAreaSection
            }

            if isSuivi {
                // ── 1. PROFIL
                childSection

                // ── 2. SUIVI & RAPPELS
                Section {
                    NavigationLink {
                        ConfigurationSubView()
                    } label: {
                        AFSRRowLabel(title: "Suivi & rappels", systemImage: "slider.horizontal.3", color: .afsrPurple)
                    }
                } header: {
                    Text("Suivi médical")
                } footer: {
                    Text("Plan médicamenteux, notifications de prises et intégration Apple Santé.")
                }

                // ── 3. PARTAGE ENTRE PARENTS
                sharingSection

                // ── 4. DOCUMENTS MÉDICAUX
                Section {
                    NavigationLink {
                        MedicalReportView()
                    } label: {
                        AFSRRowLabel(title: "Rapport pour le médecin (PDF)", systemImage: "doc.text.fill", color: Color(hex: "#1E88E5"))
                    }
                    NavigationLink {
                        FollowUpBookletView()
                    } label: {
                        AFSRRowLabel(title: "Cahier de suivi (école / centre)", systemImage: "book.closed.fill", color: Color(hex: "#00897B"))
                    }
                } header: {
                    Text("Documents à imprimer")
                } footer: {
                    Text("Deux PDF prêts à envoyer : bilan médical structuré et carnet de suivi pour l'équipe encadrante.")
                }

                // ── 5. MES DONNÉES (sous-page)
                Section {
                    NavigationLink {
                        DataSubView()
                    } label: {
                        AFSRRowLabel(title: "Mes données", systemImage: "internaldrive.fill", color: Color(hex: "#546E7A"))
                    }
                } header: {
                    Text("Données")
                } footer: {
                    Text("Import CSV, export complet, jeu de démonstration, effacement.")
                }

                // ── 6. CET APPAREIL (mode parent / enfant — déplacé bas car
                //    rarement modifié après le paramétrage initial)
                deviceRoleSection
            } else {
                startSuiviSection
            }

            // ── ACTUALITÉS (dans les deux usages : l'app s'ouvre à tous, et
            //    quelqu'un qui ne s'en sert que pour suivre l'association ne
            //    doit pas avoir à entrer dans « Suivi & rappels » pour régler
            //    ça — cette sous-page n'existe même pas en découverte.)
            Section {
                Toggle(isOn: Binding(
                    get: { notifsActualites },
                    set: { nouvelle in
                        notifsActualites = nouvelle
                        Task { await reglerNotifsActualites(nouvelle) }
                    }
                )) {
                    AFSRRowLabel(title: "Nouvelles actualités",
                                 systemImage: "newspaper.fill",
                                 color: .afsrPurple)
                }
            } header: {
                Text("Actualités")
            } footer: {
                Text("Votre téléphone regarde de temps en temps si l'AFSR a publié quelque chose, et vous prévient. Rien n'est envoyé à l'association : c'est le même appel que lorsque vous ouvrez l'onglet Actualités. iOS choisit seul la fréquence de ces vérifications, et peut n'en accorder aucune.")
            }

            // ── APPARENCE (dans les deux usages)
            Section {
                NavigationLink {
                    AppIconPickerView()
                } label: {
                    Label("Icône de l'app", systemImage: "app.badge")
                }
            } header: {
                Text("Apparence")
            }

            // ── 7. AIDE & LÉGAL
            Section {
                // Pas de Bilan en usage « découverte » : ce qui ne sert pas
                // n'apparaît pas.
                if isSuivi {
                    NavigationLink {
                        FactorsHelpView()
                    } label: {
                        AFSRRowLabel(title: "Comprendre les facteurs du Bilan", systemImage: "link", color: .afsrPurple)
                    }
                }
                NavigationLink {
                    MedicalDisclaimerSubView()
                } label: {
                    AFSRRowLabel(title: "Avertissement médical", systemImage: "exclamationmark.shield.fill", color: .afsrWarning)
                }
                NavigationLink {
                    AboutSubView()
                } label: {
                    AFSRRowLabel(title: "À propos et mentions légales", systemImage: "info.circle.fill", color: Color(hex: "#8E8E93"))
                }
            } header: {
                Text("Aide et informations")
            }

        }
        .afsrListBackground()
        .navigationTitle("Réglages")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshAuthorizations() }
        .confirmationDialog(
            "Créer un suivi ?",
            isPresented: $showStartSuiviConfirm,
            titleVisibility: .visible
        ) {
            Button("Créer un suivi") { usageStore.startSuivi() }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Vous allez configurer le profil de l'enfant suivi. L'application passera en mode complet.")
        }
        .sheet(isPresented: $showChildEditor) {
            if let profile = profiles.first {
                NavigationStack { ChildProfileEditor(profile: profile) }
            }
        }
        .sheet(isPresented: $showMedicationPlan) {
            NavigationStack { MedicationPlanView() }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportURL { ShareSheet(items: [url]) }
        }
        .confirmationDialog("Effacer toutes les données ?", isPresented: $showEraseConfirm) {
            Button("Effacer", role: .destructive) { eraseAll() }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Cette action supprimera le profil, les crises, les médicaments et les prises. Irréversible.")
        }
        .confirmationDialog("Générer des données de démonstration ?", isPresented: $showDemoConfirm) {
            Button("Générer") { runGenerateDemo() }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Crée 3 mois de crises synthétiques + 2 médicaments de démo + 14 jours de prises. Vos données réelles ne sont pas modifiées.")
        }
        .confirmationDialog("Supprimer les données de démonstration ?", isPresented: $showPurgeDemoConfirm) {
            Button("Supprimer", role: .destructive) { runPurgeDemo() }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Seules les entrées identifiées comme démo seront retirées. Vos données réelles sont conservées.")
        }
        .alert("Données de démonstration", isPresented: Binding(
            get: { demoSummary != nil },
            set: { if !$0 { demoSummary = nil } }
        ), presenting: demoSummary) { _ in
            Button("OK") { demoSummary = nil }
        } message: { msg in
            Text(msg)
        }
        .alert(
            "Basculer en mode \(pendingRole?.label.lowercased() ?? "")",
            isPresented: $showRoleChangeConfirm,
            presenting: pendingRole
        ) { newRole in
            Button("Confirmer le changement", role: .destructive) {
                DeviceRoleStore.shared.role = newRole
                pendingRole = nil
            }
            Button("Annuler", role: .cancel) { pendingRole = nil }
        } message: { newRole in
            Text(roleChangeWarning(target: newRole))
        }
    }

    // MARK: - Sections

    private var deviceRoleSection: some View {
        Section {
            HStack {
                AFSRRowLabel(title: "Cet iPhone est utilisé par", systemImage: "iphone", color: Color(hex: "#546E7A"))
                Spacer()
                Text(DeviceRoleStore.shared.role.label)
                    .foregroundStyle(.secondary)
            }
            Button {
                pendingRole = (DeviceRoleStore.shared.role == .parent) ? .child : .parent
                showRoleChangeConfirm = true
            } label: {
                AFSRRowLabel(
                    title: DeviceRoleStore.shared.role == .parent
                        ? "Basculer en mode enfant pour activer Apple Santé…"
                        : "Basculer en mode parent…",
                    systemImage: "arrow.triangle.2.circlepath",
                    color: .afsrPurpleAdaptive
                )
            }
        } header: {
            Text("Cet appareil")
        } footer: {
            // Footer explicite sur ce que chaque mode débloque, en
            // particulier l'intégration Apple Santé (HealthKit) qui n'est
            // utilisée que sur l'iPhone de l'enfant. Ce libellé permet à
            // un nouvel utilisateur (et au reviewer Apple) de comprendre
            // pourquoi l'entrée Apple Santé apparaît ou non dans Réglages.
            if DeviceRoleStore.shared.role == .parent {
                Text("Mode parent (par défaut). L'intégration Apple Santé (HealthKit) est inactive sur cet appareil — elle n'est utilisée que sur l'iPhone de l'enfant. Basculez en mode enfant pour activer la lecture Apple Santé sur cet iPhone.")
            } else {
                Text(DeviceRoleStore.shared.role.detailedLabel)
            }
        }
    }

    private var childSection: some View {
        Section("Profil") {
            if let profile = profiles.first {
                Button { showChildEditor = true } label: {
                    HStack(spacing: 14) {
                        AFSRAvatar(name: profile.firstName, size: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.firstName.isEmpty ? "Votre enfant" : profile.firstName)
                                .font(AFSRFont.headline(19))
                                .foregroundStyle(.primary)
                            HStack(spacing: 6) {
                                if let age = profile.ageYears {
                                    profileChip("\(age) ans", systemImage: "birthday.cake.fill")
                                }
                                if profile.hasEpilepsy {
                                    profileChip("Épilepsie", systemImage: "waveform.path.ecg")
                                }
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                }
                .accessibilityHint("Modifier le profil de l'enfant")
            }
        }
    }

    private func profileChip(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(AFSRFont.caption(12))
            .fontWeight(.semibold)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(.afsrPurpleAdaptive)
            .background(Color.afsrPurpleAdaptive.opacity(0.12), in: Capsule())
    }

    private var sharingSection: some View {
        Section {
            NavigationLink {
                ParentSharingView()
            } label: {
                // L'état se lit ICI, sans ouvrir la sous-page. Un parent
                // invité ouvrait un journal rempli d'entrées qu'il n'avait pas
                // écrites, et rien dans l'app ne lui disait d'où elles
                // venaient : le bandeau de synchronisation ne paraît qu'en cas
                // d'erreur ou d'attente, donc jamais quand tout va bien.
                AFSRRowLabel(title: "Partage entre parents",
                             systemImage: "person.2.fill",
                             color: Color(hex: "#3949AB"),
                             subtitle: etatDuPartage)
            }
        } header: {
            Text("Partage")
        } footer: {
            Text("Synchronisez le suivi avec un second parent via iCloud (CloudKit Sharing).")
        }
    }

    /// Ce que la ligne « Partage entre parents » annonce sans qu'on l'ouvre.
    ///
    /// `nil` quand rien n'est partagé : une ligne qui dirait « aucun partage »
    /// occuperait de la place pour ne rien apprendre.
    private var etatDuPartage: String? {
        switch sync.role {
        case .none:
            return nil
        case .owner:
            let acceptes = sync.participants.filter { !$0.isOwner && $0.acceptanceStatus == .accepted }.count
            if acceptes > 0 {
                return acceptes == 1 ? "Partagé avec 1 autre parent" : "Partagé avec \(acceptes) autres parents"
            }
            return "Invitation en attente d'acceptation"
        case .participant:
            if let nom = sync.ownerDisplayNameFromShare, !nom.isEmpty {
                return "Vous recevez le suivi noté par \(nom)"
            }
            return "Vous recevez le suivi noté par l'autre parent"
        }
    }

    /// Usage découverte : la seule porte vers l'app complète. Pas de bascule
    /// retour — on ne « redevient » pas découverte, on efface ses données.
    private var startSuiviSection: some View {
        Section {
            Button {
                showStartSuiviConfirm = true
            } label: {
                AFSRRowLabel(title: "Créer un suivi pour un enfant", systemImage: "plus", color: .afsrSuccess)
            }
        } header: {
            Text("Suivi médical")
        } footer: {
            Text("Ouvre l'application complète : journal quotidien, plan médicamenteux, bilan, documents pour le médecin et partage avec l'autre parent.")
        }
    }

    private var supportSection: some View {
        Section {
            NavigationLink {
                DonationView()
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.white.opacity(0.2), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Soutenir l'AFSR")
                            .font(AFSRFont.headline(17))
                        Text("Chaque don aide les familles et la recherche")
                            .font(AFSRFont.caption())
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .foregroundStyle(.white)
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(
                LinearGradient(
                    colors: [Color.afsrEmergency, Color(hex: "#FF6F61")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    /// Section à part, et non une ligne de plus sous « Soutenir l'AFSR » :
    /// celle-ci n'a volontairement pas de sous-texte, le détail étant déjà
    /// donné dans la page de don.
    ///
    /// Présente dans les deux usages — une famille qui suit un enfant est
    /// souvent adhérente elle aussi.
    private var memberAreaSection: some View {
        Section {
            NavigationLink {
                MemberAreaView()
            } label: {
                AFSRRowLabel(title: "Espace adhérent", systemImage: "person.text.rectangle.fill", color: .afsrPurpleLight)
            }
        } footer: {
            Text("Votre adhésion, vos dons et attestations fiscales, les publications réservées aux adhérents. Sans rapport avec vos données de suivi, qui restent sur cet appareil.")
        }
    }

    // MARK: - Helpers

    private func refreshAuthorizations() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        await MainActor.run {
            notificationsEnabled = (settings.authorizationStatus == .authorized
                                    || settings.authorizationStatus == .provisional)
            healthKitStatus = HealthKitManager.shared.authorizationStatus()
        }
    }

    private func sendTestNotification() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "RettApp"
        content.body = "Notification de test — tout fonctionne ✅"
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: "afsr.test.\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        )
        try? await center.add(req)
    }

    // MARK: - Export / Erase

    private func exportAllCSV() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rettapp-export-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let isoFormatter = ISO8601DateFormatter()

        var seizureLines = ["id,start,end,duration_seconds,type,trigger,trigger_notes,notes"]
        for e in seizures {
            seizureLines.append([
                e.id.uuidString,
                isoFormatter.string(from: e.startTime),
                isoFormatter.string(from: e.endTime),
                "\(e.durationSeconds)",
                e.seizureType.rawValue,
                e.trigger.rawValue,
                csvEscape(e.triggerNotes),
                csvEscape(e.notes)
            ].joined(separator: ","))
        }
        try? seizureLines.joined(separator: "\n").write(to: dir.appendingPathComponent("crises.csv"), atomically: true, encoding: .utf8)

        var medLines = ["id,name,dose,unit,hours,active"]
        for m in medications {
            medLines.append([
                m.id.uuidString,
                csvEscape(m.name),
                "\(m.doseAmount)",
                m.doseUnit.rawValue,
                m.intakes.map { $0.encode(defaultDose: m.doseAmount) }.joined(separator: "|"),
                m.isActive ? "1" : "0"
            ].joined(separator: ","))
        }
        try? medLines.joined(separator: "\n").write(to: dir.appendingPathComponent("medicaments.csv"), atomically: true, encoding: .utf8)

        var logLines = ["id,medication_id,name,scheduled,taken,taken_time,dose,unit"]
        for l in logs {
            logLines.append([
                l.id.uuidString,
                l.medicationId.uuidString,
                csvEscape(l.medicationName),
                isoFormatter.string(from: l.scheduledTime),
                l.taken ? "1" : "0",
                l.takenTime.map { isoFormatter.string(from: $0) } ?? "",
                "\(l.dose)",
                l.doseUnit.rawValue
            ].joined(separator: ","))
        }
        try? logLines.joined(separator: "\n").write(to: dir.appendingPathComponent("prises.csv"), atomically: true, encoding: .utf8)

        exportURL = dir
        showShareSheet = true
    }

    private func csvEscape(_ s: String) -> String {
        let needsQuotes = s.contains(",") || s.contains("\n") || s.contains("\"")
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return needsQuotes ? "\"\(escaped)\"" : escaped
    }

    private func runGenerateDemo() {
        let result = DemoDataGenerator.generate(in: modelContext)
        demoSummary = "\(result.seizuresCreated) crises · \(result.medicationsCreated) médicaments · \(result.logsCreated) prises générées."
    }

    private func runPurgeDemo() {
        let count = DemoDataGenerator.purgeDemoData(in: modelContext)
        demoSummary = "\(count) entrée(s) de démonstration supprimée(s)."
    }

    private func roleChangeWarning(target: DeviceRole) -> String {
        switch target {
        case .child:
            return "En basculant en mode enfant : les données Apple Santé locales (sommeil, hydratation, repas, rythme cardiaque, etc.) deviennent lisibles par RettApp. Cette installation se présentera comme l'iPhone de l'enfant aux autres parents qui rejoindront le partage. Ne basculez en mode enfant que sur l'iPhone effectivement utilisé par l'enfant."
        case .parent:
            return "En basculant en mode parent : RettApp arrêtera de lire les données Apple Santé de cet appareil et les retirera des graphiques. Le partage CloudKit avec d'autres parents reste actif. Effectuez ce changement uniquement si cet iPhone n'est plus utilisé par l'enfant."
        }
    }

    private func eraseAll() {
        // GARDE ANTI-BOUCLE : ne jamais effacer pendant qu'un partage est
        // actif (profil vide → onboarding → nouveau profil → dédupliqué et
        // supprimé par l'autre appareil → boucle). L'UI de DataSubView
        // affiche le message explicatif ; ici on refuse silencieusement.
        guard sync.role == .none else { return }
        // EFFACEMENT LOCAL UNIQUEMENT — volontairement via `save()` et PAS
        // `saveTouching()` : saveTouching enfilerait chaque suppression dans
        // le PendingWriteStore, qui la propagerait à CloudKit, qui
        // l'appliquerait chez L'AUTRE PARENT. « Effacer toutes les données »
        // sur un appareil ne doit JAMAIS détruire le suivi de toute la
        // famille. Les données restent dans iCloud et chez l'autre parent.
        let moods = (try? modelContext.fetch(FetchDescriptor<MoodEntry>())) ?? []
        let observations = (try? modelContext.fetch(FetchDescriptor<DailyObservation>())) ?? []
        let symptoms = (try? modelContext.fetch(FetchDescriptor<SymptomEvent>())) ?? []
        let revisions = (try? modelContext.fetch(FetchDescriptor<MedicationRevision>())) ?? []

        for e in seizures { modelContext.delete(e) }
        for l in logs { modelContext.delete(l) }
        for r in revisions { modelContext.delete(r) }
        for m in medications { modelContext.delete(m) }
        for mood in moods { modelContext.delete(mood) }
        for o in observations { modelContext.delete(o) }
        for s in symptoms { modelContext.delete(s) }
        for p in profiles { modelContext.delete(p) }
        try? modelContext.save()
        Task { await MedicationViewModel().cancelAllNotifications() }
    }
}

// MARK: - Child profile editor

struct ChildProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(CloudKitSyncService.self) private var sync
    @Bindable var profile: ChildProfile

    @State private var hasBirthDate: Bool = false
    @State private var birthDate: Date = Date()

    var body: some View {
        Form {
            Section {
                TextField("Prénom", text: $profile.firstName)
                    .textContentType(.givenName)
                TextField("Nom de famille (optionnel)", text: $profile.lastName)
                    .textContentType(.familyName)
            } header: {
                Text("Identité")
            } footer: {
                Text("Le nom de famille n'est utilisé que dans les documents imprimés (rapport médecin, cahier de suivi).")
            }
            Section {
                Picker("Sexe", selection: Binding(
                    get: { profile.sex },
                    set: { profile.sex = $0 }
                )) {
                    ForEach(ChildSex.allCases) { s in
                        Text(s.label).tag(s)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Sexe")
            } footer: {
                Text("Utilisé uniquement pour adapter les libellés affichés dans l'app (« née » / « né »).")
            }
            Section {
                Toggle("Date de naissance", isOn: $hasBirthDate)
                if hasBirthDate {
                    let dobLabel = profile.sex == .boy ? "Né le" : (profile.sex == .girl ? "Née le" : "Né(e) le")
                    DatePicker(dobLabel, selection: $birthDate, in: ...Date(), displayedComponents: .date)
                }
            }
            Section {
                Toggle(isOn: $profile.hasEpilepsy) {
                    Label("Épilepsie", systemImage: "waveform.path.ecg")
                }
            } footer: {
                Text("Désactiver masque l'onglet de suivi des crises.")
            }

            Section {
                NavigationLink {
                    MedicationPlanView()
                } label: {
                    Label("Plan médicamenteux", systemImage: "pills.fill")
                }
            } footer: {
                Text("Configure les médicaments réguliers de \(profile.firstName.isEmpty ? "votre enfant" : profile.firstName) : doses, horaires, jours actifs et rappels.")
            }
        }
        .navigationTitle("Profil de l'enfant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("OK") {
                    profile.birthDate = hasBirthDate ? birthDate : nil
                    // Sauvegarde EXPLICITE via saveTouching : sans elle,
                    // l'autosave SwiftData (un save() nu) persistait bien
                    // localement mais n'alimentait jamais le buffer de sync
                    // → les modifications du profil (prénom, épilepsie,
                    // date de naissance) n'atteignaient JAMAIS l'autre parent.
                    try? modelContext.saveTouching()
                    sync.scheduleSync(context: modelContext)
                    dismiss()
                }
            }
        }
        .onAppear {
            if let existing = profile.birthDate {
                hasBirthDate = true
                birthDate = existing
            }
        }
    }
}

#Preview("Usage suivi") {
    NavigationStack { SettingsView(usage: .suivi) }
        .modelContainer(PreviewData.container)
        .environment(CloudKitSyncService())
        .environment(UsageModeStore.shared)
}

#Preview("Usage découverte") {
    NavigationStack { SettingsView(usage: .decouverte) }
        .modelContainer(PreviewData.container)
        .environment(CloudKitSyncService())
        .environment(UsageModeStore.shared)
}
