import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

// MARK: - Outils externes

enum Tools {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let searchPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

    static func find(_ name: String) -> URL? {
        searchPath.split(separator: ":")
            .map { URL(fileURLWithPath: "\($0)/\(name)") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Python de l'environnement uv de mlx-whisper (lu dans le shebang de mlx_whisper).
    static func whisperPython(_ mlxWhisper: URL) -> URL? {
        let fallback = URL(fileURLWithPath: "\(home)/.local/share/uv/tools/mlx-whisper/bin/python")
        let candidates = [
            (try? String(contentsOf: mlxWhisper, encoding: .utf8))
                .flatMap { $0.split(separator: "\n", maxSplits: 1).first }
                .flatMap { $0.hasPrefix("#!") ? URL(fileURLWithPath: String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces)) : nil },
            fallback,
        ]
        return candidates.compactMap { $0 }
            .first { $0.lastPathComponent.hasPrefix("python") && FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Script VAD embarqué dans l'app (Resources/vad.py).
    static let vadScript = Bundle.main.url(forResource: "vad", withExtension: "py")

    static let silero = "uv tool install mlx-whisper --with silero-vad"

    /// Durée en secondes via ffprobe (nil si indisponible).
    static func duration(of url: URL) async -> Double? {
        guard let ffprobe = find("ffprobe") else { return nil }
        return await Task.detached {
            let p = Process()
            p.executableURL = ffprobe
            p.arguments = ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", url.path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return Double(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}

// MARK: - Catalogue modèles / langues

enum ModelCatalog {
    static let defaultModel = "mlx-community/whisper-large-v3-mlx"
    static let suggested = [
        "mlx-community/whisper-large-v3-mlx",
        "mlx-community/whisper-large-v3-turbo",
        "mlx-community/whisper-medium-mlx",
        "mlx-community/whisper-small-mlx",
        "mlx-community/whisper-base-mlx",
    ]

    /// Modèles whisper MLX déjà présents dans le cache Hugging Face.
    static func cached() -> [String] {
        let hub = URL(fileURLWithPath: Tools.home).appendingPathComponent(".cache/huggingface/hub")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: hub.path)) ?? []
        return names
            .filter { $0.hasPrefix("models--mlx-community--") && $0.contains("whisper") }
            .map { "mlx-community/" + $0.dropFirst("models--mlx-community--".count) }
            .sorted()
    }

    static func all() -> [String] {
        var seen = Set<String>()
        return (suggested + cached()).filter { seen.insert($0).inserted }
    }
}

// MARK: - Langue de l'interface (anglais ou français selon le système)

enum UI {
    static let isFrench: Bool = {
        let lang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return lang.hasPrefix("fr")
    }()
    static let locale = Locale(identifier: isFrench ? "fr" : "en")
}

/// Texte de l'interface : anglais, français.
func L(_ en: String, _ fr: String) -> String { UI.isFrench ? fr : en }

enum Languages {
    static let codes = ["fr", "en", "es", "de", "it", "pt", "nl", "ar", "zh", "ja", "ru", "pl", "tr", "uk", "ko", "sv", "ca"]
    static func name(_ code: String) -> String {
        (UI.locale.localizedString(forLanguageCode: code) ?? code).capitalized(with: UI.locale)
    }
}

extension UTType {
    static let opus = UTType(filenameExtension: "opus") ?? .audio
    static let transcribable: [UTType] = [.audio, .audiovisualContent, .opus]
}

// MARK: - Job

enum JobStatus: Equatable {
    case pending, running, done, cancelled
    case failed(String)
}

@MainActor @Observable
final class Job: Identifiable {
    let id = UUID()
    let url: URL
    var status: JobStatus = .pending
    var text = ""
    var progress: Double = 0
    var duration: Double?
    var elapsed: TimeInterval?
    var savedURL: URL?

    init(url: URL) { self.url = url }
    var name: String { url.lastPathComponent }
    var txtURL: URL { url.deletingPathExtension().appendingPathExtension("txt") }
}

// MARK: - Lecture ligne à ligne d'un Pipe (\n et \r)

final class LineReader {
    private var buffer = Data()
    private let onLine: (String) -> Void
    init(_ onLine: @escaping (String) -> Void) { self.onLine = onLine }

    func feed(_ data: Data) {
        buffer.append(data)
        while let i = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...i)
            if !line.isEmpty { onLine(line) }
        }
    }

    func flush() {
        if !buffer.isEmpty { onLine(String(decoding: buffer, as: UTF8.self)) }
        buffer.removeAll()
    }
}

// MARK: - Modèle de l'app

struct Settings {
    var model: String
    var language: String   // "auto" = détection
    var conditionOnPrevious: Bool
    var vad: Bool
    var autoSave: Bool
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var jobs: [Job] = []
    var selection: Job.ID?
    var isRunning = false
    var statusLine = ""
    var dropTargeted = false

    private var process: Process?
    private var cancelRequested = false

    var selectedJob: Job? { jobs.first { $0.id == selection } ?? jobs.first }
    var hasPending: Bool { jobs.contains { $0.status != .done } }

    // Fichiers

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL && !jobs.contains(where: { $0.url == url }) {
            jobs.append(Job(url: url))
        }
        if selection == nil || !jobs.contains(where: { $0.id == selection }) {
            selection = jobs.last?.id
        } else if let last = urls.last, let job = jobs.first(where: { $0.url == last }) {
            selection = job.id
        }
    }

    func remove(_ ids: Set<Job.ID>) {
        jobs.removeAll { ids.contains($0.id) && $0.status != .running }
        if let s = selection, !jobs.contains(where: { $0.id == s }) { selection = jobs.first?.id }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = UTType.transcribable
        if panel.runModal() == .OK { add(panel.urls) }
    }

    // Sortie

    func copy(_ job: Job) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(job.text, forType: .string)
        statusLine = L("Text copied to clipboard", "Texte copié dans le presse-papier")
    }

    func save(_ job: Job) {
        do {
            try job.text.write(to: job.txtURL, atomically: true, encoding: .utf8)
            job.savedURL = job.txtURL
            statusLine = L("Saved: \(job.txtURL.lastPathComponent)", "Enregistré : \(job.txtURL.lastPathComponent)")
        } catch {
            statusLine = L("Save failed: \(error.localizedDescription)", "Échec de l'enregistrement : \(error.localizedDescription)")
        }
    }

    func saveAs(_ job: Job) {
        let panel = NSSavePanel()
        panel.directoryURL = job.url.deletingLastPathComponent()
        panel.nameFieldStringValue = job.txtURL.lastPathComponent
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try job.text.write(to: url, atomically: true, encoding: .utf8)
            job.savedURL = url
            statusLine = L("Saved: \(url.lastPathComponent)", "Enregistré : \(url.lastPathComponent)")
        } catch {
            statusLine = L("Save failed: \(error.localizedDescription)", "Échec de l'enregistrement : \(error.localizedDescription)")
        }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    // Transcription

    func start(_ settings: Settings) {
        guard !isRunning else { return }
        var queue = jobs.filter { $0.status != .done }
        if queue.isEmpty, let job = selectedJob { queue = [job] }   // « Retranscrire »
        guard !queue.isEmpty else { return }

        guard var exe = Tools.find("mlx_whisper") else {
            statusLine = L("mlx_whisper not found (uv tool install mlx-whisper)", "mlx_whisper introuvable (uv tool install mlx-whisper)")
            return
        }
        if settings.vad {
            guard let python = Tools.whisperPython(exe), Tools.vadScript != nil else {
                statusLine = L("Python for mlx-whisper not found, needed for silence removal",
                               "Python de mlx-whisper introuvable, nécessaire pour couper les silences")
                return
            }
            exe = python
        }
        isRunning = true
        cancelRequested = false
        Task {
            for (i, job) in queue.enumerated() {
                if cancelRequested { break }
                statusLine = queue.count > 1
                    ? L("Transcription \(i + 1)/\(queue.count) — loading model…", "Transcription \(i + 1)/\(queue.count) — chargement du modèle…")
                    : L("Loading model…", "Chargement du modèle…")
                await run(job, exe: exe, settings: settings)
            }
            isRunning = false
            process = nil
            if !cancelRequested, let last = queue.last, case .failed(let msg) = last.status {
                statusLine = L("Failed: \(msg)", "Échec : \(msg)")
            }
        }
    }

    func cancel() {
        cancelRequested = true
        process?.terminate()
    }

    private func run(_ job: Job, exe: URL, settings: Settings) async {
        selection = job.id
        job.status = .running
        job.text = ""
        job.progress = 0
        job.savedURL = nil
        job.elapsed = nil
        if job.duration == nil { job.duration = await Tools.duration(of: job.url) }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("murmure-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let outTxt = tmp.appendingPathComponent("out.txt")
        let condition = settings.conditionOnPrevious ? "True" : "False"
        let p = Process()
        p.executableURL = exe
        if settings.vad, let script = Tools.vadScript {
            // Silero VAD puis mlx-whisper, passage par passage (voir vad.py).
            p.arguments = [script.path, job.url.path, settings.model, settings.language, condition, outTxt.path]
        } else {
            var args = [
                job.url.path,
                "--model", settings.model,
                "--condition-on-previous-text", condition,
                "--output-format", "txt",
                "--output-dir", tmp.path,
                "--output-name", "out",
                "--verbose", "True",
            ]
            if settings.language != "auto" { args += ["--language", settings.language] }
            p.arguments = args
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Tools.searchPath
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env

        var segments: [String] = []
        var errLines: [String] = []

        let outReader = LineReader { line in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.handleStdout(line, job: job, segments: &segments) }
            }
        }
        let errReader = LineReader { line in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let l = line.trimmingCharacters(in: .whitespaces)
                    errLines.append(l)
                    if errLines.count > 30 { errLines.removeFirst() }
                    if job.text.isEmpty, l.contains("Fetching") || l.contains("Downloading") || l.contains("%|") {
                        self.statusLine = L("Preparing model… ", "Préparation du modèle… ") + String(l.prefix(80))
                    }
                }
            }
        }

        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { h in outReader.feed(h.availableData) }
        errPipe.fileHandleForReading.readabilityHandler = { h in errReader.feed(h.availableData) }

        let started = Date()
        process = p
        let code: Int32 = await withCheckedContinuation { cont in
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch {
                p.terminationHandler = nil
                cont.resume(returning: -1)
            }
        }

        // Vider ce qui reste dans les pipes, puis laisser passer les lignes en attente.
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        outReader.feed(outPipe.fileHandleForReading.readDataToEndOfFile())
        errReader.feed(errPipe.fileHandleForReading.readDataToEndOfFile())
        outReader.flush()
        errReader.flush()
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }

        job.elapsed = Date().timeIntervalSince(started)

        if cancelRequested {
            job.status = .cancelled
            statusLine = L("Transcription cancelled", "Transcription annulée")
            return
        }
        guard code == 0 else {
            var msg = errLines.last { $0.contains("Error") } ?? errLines.last ?? "code \(code)"
            if msg.contains("No module named 'silero_vad'") {
                msg = L("Silero VAD is not installed: \(Tools.silero)", "Silero VAD n'est pas installé : \(Tools.silero)")
            }
            job.status = .failed(msg)
            statusLine = L("Failed: \(msg)", "Échec : \(msg)")
            return
        }

        if let final = try? String(contentsOf: outTxt, encoding: .utf8) {
            let t = final.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { job.text = t }
        }
        job.progress = 1
        job.status = .done
        statusLine = job.text.isEmpty
            ? L("No speech detected", "Aucune parole détectée")
            : L("Done in \(Int(job.elapsed!.rounded())) s", "Terminé en \(Int(job.elapsed!.rounded())) s")
        if settings.autoSave { save(job) }
    }

    // "[00:01.000 --> 00:04.500]  texte"  (ou HH:MM:SS.mmm)
    private static let segmentRegex = try! NSRegularExpression(
        pattern: #"^\[[\d:.]+ --> ([\d:.]+)\]\s*(.*)$"#)

    private func handleStdout(_ line: String, job: Job, segments: inout [String]) {
        let ns = line as NSString
        if let m = Self.segmentRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let end = Self.seconds(ns.substring(with: m.range(at: 1)))
            let text = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                segments.append(text)
                job.text = segments.joined(separator: "\n")
            }
            if let d = job.duration, d > 0 { job.progress = min(end / d, 1) }
            statusLine = L("Transcribing…", "Transcription en cours…")
        } else if line.hasPrefix("Speech passages:"), job.text.isEmpty {
            let n = line.dropFirst("Speech passages:".count).trimmingCharacters(in: .whitespaces)
            statusLine = L("Speech passages: \(n) — loading model…", "Passages parlés : \(n) — chargement du modèle…")
        } else if line.hasPrefix("Detected language") {
            statusLine = line.replacingOccurrences(of: "Detected language:", with: L("Detected language:", "Langue détectée :"))
        }
    }

    private static func seconds(_ ts: String) -> Double {
        ts.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }
}
