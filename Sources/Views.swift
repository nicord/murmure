import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var app: AppModel

    @AppStorage("model") private var model = ModelCatalog.defaultModel
    @AppStorage("language") private var language = UI.isFrench ? "fr" : "auto"
    @AppStorage("conditionOnPrevious") private var conditionOnPrevious = false
    @AppStorage("vad") private var vad = false
    @AppStorage("autoSave") private var autoSave = false

    private var settings: Settings {
        Settings(model: effectiveModel, language: language, conditionOnPrevious: conditionOnPrevious, vad: vad, autoSave: autoSave)
    }

    private var effectiveModel: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? ModelCatalog.defaultModel : m
    }

    private func askModelName(current: String) -> String? {
        let alert = NSAlert()
        alert.messageText = L("Other model", "Autre modèle")
        alert.informativeText = L("Hugging Face repo or local folder of a Whisper MLX model.", "Dépôt Hugging Face ou dossier local d'un modèle Whisper MLX.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.stringValue = current
        field.placeholderString = "mlx-community/whisper-…"
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: L("Cancel", "Annuler"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsBar
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            if app.jobs.isEmpty {
                dropZone
            } else {
                HSplitView {
                    fileList.frame(minWidth: 200, idealWidth: 250, maxWidth: 380)
                    transcriptPane.frame(minWidth: 380)
                }
            }
            Divider()
            bottomBar
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(minWidth: 760, minHeight: 480)
        .onChange(of: app.jobs.count) { old, new in
            if new > old, !app.isRunning, UserDefaults.standard.bool(forKey: "autoStartOnOpen") {
                app.start(settings)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            app.add(urls)
            return true
        } isTargeted: { app.dropTargeted = $0 }
        .overlay {
            if app.dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Réglages

    private var settingsBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Text(L("Model", "Modèle")).fixedSize()
                Menu {
                    let cached = Set(ModelCatalog.cached())
                    ForEach(ModelCatalog.all(), id: \.self) { m in
                        Button {
                            model = m
                        } label: {
                            Text((m == effectiveModel ? "✓ " : "    ") + m + (cached.contains(m) ? L("  (downloaded)", "  (téléchargé)") : ""))
                        }
                    }
                    Divider()
                    Button(L("Other model…", "Autre modèle…")) {
                        if let m = askModelName(current: effectiveModel) { model = m }
                    }
                    Button(L("Reset to default", "Réinitialiser")) { model = ModelCatalog.defaultModel }
                } label: {
                    Text(effectiveModel.replacingOccurrences(of: "mlx-community/", with: ""))
                }
                .help(effectiveModel)
                .fixedSize()
            }

            Picker(L("Language", "Langue"), selection: $language) {
                Text(L("Auto-detect", "Détection auto")).tag("auto")
                Divider()
                ForEach(Languages.codes, id: \.self) { Text(Languages.name($0)).tag($0) }
            }
            .fixedSize()

            Toggle(L("Chain context", "Contexte enchaîné"), isOn: $conditionOnPrevious)
                .fixedSize()
                .help(L("Feed the previously transcribed text to Whisper for the next 30-second window (--condition-on-previous-text). More consistent names and punctuation, but Whisper can get stuck repeating the same sentence. Off by default.",
                        "Donne à Whisper le texte déjà transcrit pour la fenêtre de 30 s suivante (--condition-on-previous-text). Noms et ponctuation plus cohérents, mais Whisper peut se mettre à répéter la même phrase en boucle. Désactivé par défaut."))
            Toggle(L("Skip silences (VAD)", "Couper les silences (VAD)"), isOn: $vad)
                .fixedSize()
                .help(L("Detect speech with Silero VAD and transcribe only the spoken passages, like faster-whisper's vad_filter. Avoids text invented during long silences. Requires: \(Tools.silero)",
                        "Détecte la voix avec Silero VAD et ne transcrit que les passages parlés, comme vad_filter dans faster-whisper. Évite le texte inventé pendant les longs silences. Nécessite : \(Tools.silero)"))
            Toggle(L("Save .txt when done", "Enregistrer le .txt à la fin"), isOn: $autoSave)
                .fixedSize()
                .help(L("Automatically write the transcript as a .txt file next to the audio file once it is done.",
                        "Écrit automatiquement la transcription dans un .txt à côté du fichier audio dès qu'elle est terminée."))
            Spacer(minLength: 0)
        }
        .disabled(app.isRunning)
    }

    // MARK: Zone vide

    private var dropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
            Text(L("Drop an audio file here", "Dépose un fichier audio ici"))
                .font(.title3)
            Text(L(".opus (WhatsApp), .m4a, .mp3, .wav, video…", ".opus (WhatsApp), .m4a, .mp3, .wav, vidéo…"))
                .foregroundStyle(.secondary)
            Button(L("Choose files…", "Choisir des fichiers…")) { app.openPanel() }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Liste des fichiers

    private var fileList: some View {
        VStack(spacing: 0) {
            List(selection: $app.selection) {
                ForEach(app.jobs) { job in
                    JobRow(job: job).tag(job.id)
                }
            }
            .contextMenu(forSelectionType: Job.ID.self) { ids in
                if let id = ids.first, let job = app.jobs.first(where: { $0.id == id }) {
                    Button(L("Show in Finder", "Afficher dans le Finder")) { app.reveal(job.url) }
                }
                Button(L("Remove from list", "Retirer de la liste")) { app.remove(ids) }
            }
            Divider()
            HStack(spacing: 2) {
                Button { app.openPanel() } label: { Image(systemName: "plus") }
                Button {
                    if let id = app.selection { app.remove([id]) }
                } label: { Image(systemName: "minus") }
                    .disabled(app.selection == nil || app.selectedJob?.status == .running)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
    }

    // MARK: Texte

    @ViewBuilder
    private var transcriptPane: some View {
        if let job = app.selectedJob {
            TranscriptView(job: job)
        } else {
            Color.clear
        }
    }

    // MARK: Barre du bas

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if app.isRunning, let job = app.selectedJob {
                if job.duration != nil {
                    ProgressView(value: job.progress).frame(width: 160)
                    Text("\(Int(job.progress * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Text(app.statusLine)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.secondary)
            Spacer()

            let job = app.selectedJob
            let hasText = !(job?.text.isEmpty ?? true)
            let canExport = hasText && job?.status != .running

            Button {
                if let job { app.copy(job) }
            } label: { Label(L("Copy", "Copier"), systemImage: "doc.on.doc") }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!canExport)

            Menu {
                Button(L("Save As…", "Enregistrer sous…")) { if let job { app.saveAs(job) } }
                if let saved = job?.savedURL {
                    Button(L("Show in Finder", "Afficher dans le Finder")) { app.reveal(saved) }
                }
            } label: {
                Label(job?.savedURL != nil ? L("Saved ✓", "Enregistré ✓") : L("Save .txt", "Enregistrer .txt"), systemImage: "square.and.arrow.down")
            } primaryAction: {
                if let job { app.save(job) }
            }
            .fixedSize()
            .keyboardShortcut("s")
            .disabled(!canExport)

            if app.isRunning {
                Button(role: .cancel) { app.cancel() } label: { Label(L("Cancel", "Annuler"), systemImage: "stop.fill") }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button {
                    app.start(settings)
                } label: {
                    Label(app.hasPending ? L("Transcribe", "Transcrire") : L("Transcribe again", "Retranscrire"), systemImage: "play.fill")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(app.jobs.isEmpty)
            }
        }
        .controlSize(.large)
    }
}

// MARK: -

struct JobRow: View {
    let job: Job

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.name).lineLimit(1).truncationMode(.middle)
                if job.status == .running {
                    ProgressView(value: job.progress).controlSize(.small)
                } else if let sub = subtitle {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var icon: some View {
        switch job.status {
        case .pending: Image(systemName: "waveform").foregroundStyle(.secondary)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.orange)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private var subtitle: String? {
        switch job.status {
        case .pending: return job.duration.map(formatDuration)
        case .done: return job.savedURL != nil ? L("Saved", "Enregistré") : job.elapsed.map { L("Transcribed in \(Int($0.rounded())) s", "Transcrit en \(Int($0.rounded())) s") }
        case .cancelled: return L("Cancelled", "Annulé")
        case .failed(let m): return m
        case .running: return nil
        }
    }
}

struct TranscriptView: View {
    @Bindable var job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(job.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let d = job.duration {
                    Text(formatDuration(d)).monospacedDigit().foregroundStyle(.secondary)
                }
                if !job.text.isEmpty {
                    Text(L("· \(job.text.split { $0.isWhitespace }.count) words", "· \(job.text.split { $0.isWhitespace }.count) mots")).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Divider()

            if job.status == .running || job.text.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(job.text.isEmpty ? placeholder : job.text)
                                .font(.system(size: 14))
                                .foregroundStyle(job.text.isEmpty ? .secondary : .primary)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                            Color.clear.frame(height: 1).id("bottom")
                        }
                    }
                    .onChange(of: job.text) {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            } else {
                // Éditable une fois terminé, pour corriger avant de copier.
                TextEditor(text: $job.text)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(9)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var placeholder: String {
        switch job.status {
        case .running: return L("Waiting for the first segments…", "En attente des premiers segments…")
        case .failed(let m): return L("Failed: \(m)", "Échec : \(m)")
        case .cancelled: return L("Cancelled.", "Annulé.")
        default: return L("Click “Transcribe” (↩︎) to start.", "Clique sur « Transcrire » (↩︎) pour démarrer.")
        }
    }
}

func formatDuration(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600
        ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
        : String(format: "%d:%02d", t / 60, t % 60)
}
