import SwiftUI
import AppKit
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Where things live

enum Paths {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SongFinder", isDirectory: true)
    static let uv = support.appendingPathComponent("uv")
    static let venv = support.appendingPathComponent("venv")
    static let python = venv.appendingPathComponent("bin/python")
    static let ready = support.appendingPathComponent("ready-1")
    static var engine: URL { Bundle.main.url(forResource: "engine", withExtension: "py")! }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = venv.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        env["UV_CACHE_DIR"] = support.appendingPathComponent("cache").path
        env["UV_PYTHON_INSTALL_DIR"] = support.appendingPathComponent("python").path
        env["UV_NO_CONFIG"] = "1"
        env["VIRTUAL_ENV"] = nil
        env["PYTHONUTF8"] = "1"
        return env
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// MARK: - Running helper programs

/// Runs a program, passing each line of stdout to `onLine`. Returns the exit code and stderr.
/// Stays on the main actor because `onLine` changes what the window shows; the waiting itself doesn't block it.
@MainActor
func run(_ program: URL, _ arguments: [String], started: ((Process) -> Void)? = nil,
         onLine: (String) -> Void = { _ in }) async throws -> (Int32, String) {
    let process = Process(), out = Pipe(), err = Pipe()
    process.executableURL = program
    process.arguments = arguments
    process.environment = Paths.environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = out
    process.standardError = err
    let (exited, exit) = AsyncStream<Void>.makeStream()
    process.terminationHandler = { _ in exit.finish() }
    try process.run()
    started?(process)
    let errorHandle = err.fileHandleForReading
    let errors = Task.detached { String(decoding: errorHandle.readDataToEndOfFile(), as: UTF8.self) }
    for try await line in out.fileHandleForReading.bytes.lines { onLine(line) }
    let errorText = await errors.value
    for await _ in exited {}
    return (process.terminationStatus, errorText)
}

// MARK: - Model

struct Song: Identifiable {
    let id: String
    let title, artist: String
    let url, cover: URL?
    let at: Int
    var parts: Int
}

@MainActor final class Model: ObservableObject {
    enum Screen { case setup, installing, main }

    @Published var screen: Screen = FileManager.default.fileExists(atPath: Paths.ready.path) ? .main : .setup
    @Published var step = ""
    @Published var stepNumber = 0.0
    @Published var link = ""
    @Published var findAll = false
    @Published var busy = false
    @Published var updating = false
    @Published var updateNote = ""
    @Published var status = ""
    @Published var progress: Double?
    @Published var failed = false
    @Published var searched = false
    @Published var source = ""
    @Published var credit = ""
    @Published var songs: [Song] = []
    @Published var message = ""
    private var process: Process?
    private var stopped = false

    // MARK: Setup

    func install() {
        screen = .installing
        message = ""
        Task {
            do {
                try FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
                show(1, "Downloading the installer…")
                try await fetchUV()
                show(2, "Installing Python…")
                try await uv(["venv", "--clear", "--managed-python", "--python", "3.12", Paths.venv.path])
                show(3, "Installing the download and music tools…")
                try await installPackages()
                show(4, "Checking that it all works…")
                let (code, text) = try await run(Paths.python, ["-I", "-c",
                    "import shazamio, yt_dlp, imageio_ffmpeg, subprocess; subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-version'], check=True)"])
                guard code == 0 else { throw Failure(lastLine(text)) }
                try Data().write(to: Paths.ready)
                screen = .main
            } catch {
                message = "Setup didn't finish: \(error.localizedDescription)"
                screen = .setup
            }
        }
    }

    /// Sites change often; a newer yt-dlp is the usual cure for broken links.
    func update() {
        updating = true
        Task {
            do {
                try await installPackages(upgrade: true)
                updateNote = "The tools are up to date."
            } catch { updateNote = "The update didn't work: \(error.localizedDescription)" }
            updating = false
        }
    }

    private func show(_ number: Double, _ text: String) { stepNumber = number; step = text }

    private func fetchUV() async throws {
        #if arch(arm64)
        let arch = "aarch64", expected = "9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1"
        #else
        let arch = "x86_64", expected = "07fdb9ee2c47f75a690aa112499a47795d16f4d4c6003e1fb039d129a7f75f45"
        #endif
        let url = URL(string: "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-\(arch)-apple-darwin.tar.gz")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The installer couldn't be downloaded.") }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == expected else { throw Failure("The downloaded installer didn't match its checksum.") }
        let archive = Paths.support.appendingPathComponent("uv.tar.gz")
        try data.write(to: archive)
        defer { try? FileManager.default.removeItem(at: archive) }
        let (code, text) = try await run(URL(fileURLWithPath: "/usr/bin/tar"),
            ["-xzf", archive.path, "-C", Paths.support.path, "--strip-components", "1"])
        guard code == 0 else { throw Failure(lastLine(text)) }
    }

    private func installPackages(upgrade: Bool = false) async throws {
        try await uv(["pip", "install", "--python", Paths.python.path] + (upgrade ? ["--upgrade"] : [])
            + ["yt-dlp[default]", "deno", "imageio-ffmpeg", "shazamio==0.9.0"])
    }

    private func uv(_ arguments: [String]) async throws {
        let (code, text) = try await run(Paths.uv, arguments)
        guard code == 0 else { throw Failure(lastLine(text)) }
    }

    private func lastLine(_ text: String) -> String {
        text.split(separator: "\n").last.map(String.init) ?? "Unknown problem."
    }

    // MARK: Finding

    func findLink() {
        var text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        find(text)
    }

    func open(_ url: URL) {
        if url.isFileURL { find(url.path) } else { link = url.absoluteString; findLink() }
    }

    func find(_ input: String) {
        guard !busy, !updating, screen == .main else { return }
        busy = true; stopped = false
        songs = []; message = ""; credit = ""; progress = nil; failed = false; searched = true
        status = "Starting…"
        source = input.hasPrefix("/") ? (input as NSString).lastPathComponent : ""
        Task {
            var finished = false
            do {
                let (_, text) = try await run(Paths.python, ["-I", Paths.engine.path, input] + (findAll ? ["--all"] : []),
                    started: { self.process = $0 },
                    onLine: { if self.handle($0) { finished = true } })
                if !finished && !stopped { failed = true; message = "Something went wrong. \(lastLine(text))" }
            } catch { failed = true; message = error.localizedDescription }
            if stopped { message = "Stopped." }
            busy = false; process = nil; status = ""
        }
    }

    func clear() {
        link = ""; source = ""; credit = ""; message = ""; songs = []; failed = false; searched = false
    }

    func stop() { stopped = true; process?.terminate() }

    /// Returns true when the engine reported its final result.
    private func handle(_ line: String) -> Bool {
        guard let item = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = item["type"] as? String else { return false }
        func text(_ key: String) -> String { item[key] as? String ?? "" }
        func number(_ key: String) -> Int { item[key] as? Int ?? 0 }
        switch type {
        case "status": status = text("text")
        case "source": source = text("title")
        case "credit": credit = [text("title"), text("artist")].filter { !$0.isEmpty }.joined(separator: " by ")
        case "progress": progress = Double(number("done")) / Double(max(1, number("total")))
        case "match":
            if let i = songs.firstIndex(where: { $0.id == text("key") }) { songs[i].parts = number("parts") }
            else {
                songs.append(Song(id: text("key"), title: text("title"), artist: text("artist"),
                                  url: URL(string: text("url")), cover: URL(string: text("cover")),
                                  at: number("at"), parts: number("parts")))
            }
        case "error": failed = true; message = text("text"); return true
        case "done":
            if item["busy"] as? Bool == true {
                failed = true
                message = songs.isEmpty
                    ? "Shazam is refusing more searches for now. Try again in a few minutes."
                    : "Shazam refused more searches, so only \(number("checked")) of \(number("total")) parts were checked."
            } else if number("found") == 0 {
                message = number("unanswered") > 0
                    ? "No song found, but Shazam didn't answer every time. Try again in a minute."
                    : "No song found. It may be too quiet, covered by talking, or not in Shazam."
            }
            return true
        default: break
        }
        return false
    }
}

// MARK: - Views

struct ContentView: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Group {
            if model.screen == .main { FinderView() } else { SetupView() }
        }
        .frame(minWidth: 540, minHeight: 540)
    }
}

struct SetupView: View {
    @EnvironmentObject var model: Model
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 110, height: 110)
            Text("Song Finder").font(.largeTitle.bold())
            Text("Find the music in any video.\nFirst, the app needs to install a few free tools. This happens once.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if model.screen == .installing {
                ProgressView(value: model.stepNumber, total: 5).frame(width: 300)
                Text(model.step).font(.callout)
            } else {
                Button("Install") { model.install() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            if !model.message.isEmpty {
                Text(model.message).foregroundStyle(.red).multilineTextAlignment(.center).textSelection(.enabled)
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FinderView: View {
    @EnvironmentObject var model: Model
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            CardSection(title: "Find a song") { SearchCard(hovering: hovering) }
            CardSection(title: "Result") { ResultCard() }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !model.busy, !model.updating else { return false }
            model.open(url)
            return true
        } isTargeted: { hovering = $0 }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.update() } label: {
                    if model.updating { ProgressView().controlSize(.small) }
                    else { Label("Update tools", systemImage: "arrow.triangle.2.circlepath") }
                }
                .disabled(model.busy || model.updating)
                .help("Update tools. Try this if links stop working.")
            }
        }
        .alert("Update tools", isPresented: Binding(get: { !model.updateNote.isEmpty },
                                                    set: { if !$0 { model.updateNote = "" } })) {
            Button("OK") {}
        } message: { Text(model.updateNote) }
    }
}

/// A small heading with a rounded card under it.
struct CardSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            content
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.4)))
        }
    }
}

struct SearchCard: View {
    @EnvironmentObject var model: Model
    @State private var choosing = false
    let hovering: Bool
    private var locked: Bool { model.busy || model.updating }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Paste a YouTube, TikTok or other link", text: $model.link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.findLink() }
                    .disabled(locked)
                Button("Find song") { model.findLink() }
                    .buttonStyle(.borderedProminent)
                    .disabled(locked || model.link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .controlSize(.large)
            HStack(spacing: 10) {
                VStack { Divider() }
                Text("or").font(.callout).foregroundStyle(.secondary)
                VStack { Divider() }
            }
            Button { choosing = true } label: {
                Label(hovering ? "Let go to find the song" : "Drop a video or audio file, or click to choose",
                      systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .background(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(hovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                              style: StrokeStyle(lineWidth: 1.5, dash: [6])))
            .disabled(locked)
            HStack {
                Text("Look for")
                Picker("Look for", selection: $model.findAll) {
                    Text("Main song").tag(false)
                    Text("Every song").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(locked)
                Spacer()
                Text(model.findAll ? "Slower, best for long videos" : "Stops at the first sure match")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audiovisualContent, .audio, .movie]) {
            if case .success(let url) = $0 { model.open(url) }
        }
    }
}

struct ResultCard: View {
    @EnvironmentObject var model: Model

    var body: some View {
        if model.searched {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Label(model.source.isEmpty ? "Your link" : model.source, systemImage: "play.rectangle")
                        .lineLimit(1).truncationMode(.middle).help(model.source)
                    Spacer()
                    if model.busy { Button("Stop") { model.stop() } }
                    else { Button("Clear") { model.clear() } }
                }
                if model.busy {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.status).font(.callout).foregroundStyle(.secondary)
                        // Two separate bars: macOS keeps the "waiting" animation if one bar switches over.
                        if let progress = model.progress { ProgressView(value: progress) }
                        else { ProgressView().progressViewStyle(.linear) }
                    }
                }
                if !model.songs.isEmpty {
                    Divider()
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(model.songs) { song in
                                if song.id != model.songs.first?.id { Divider() }
                                SongRow(song: song)
                            }
                        }
                    }
                }
                if !model.message.isEmpty {
                    Label(model.message, systemImage: model.failed ? "exclamationmark.triangle" : "info.circle")
                        .foregroundStyle(model.failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .textSelection(.enabled)
                }
                if !model.credit.isEmpty {
                    Text("Credited on the page: \(model.credit)")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note").font(.largeTitle)
                Text("The song will show up here")
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 130)
        }
    }
}

struct SongRow: View {
    let song: Song
    @State private var copied = false
    private var name: String { "\(song.title) \(song.artist)" }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            AsyncImage(url: song.cover) { $0.resizable().scaledToFill() } placeholder: {
                Image(systemName: "music.note").font(.title)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
            }
            .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title).font(.title3.bold()).lineLimit(2).textSelection(.enabled)
                Text(song.artist).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                Text("Heard around \(song.at / 60):\(String(format: "%02d", song.at % 60))")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    open("Spotify", URL(string: "https://open.spotify.com/search")!.appendingPathComponent(name))
                    open("YouTube", youtube)
                    if let url = song.url { open("Shazam", url) }
                    Button(copied ? "Copied" : "Copy name", action: copy)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
    }

    private func open(_ title: String, _ url: URL) -> some View {
        Button(title) { NSWorkspace.shared.open(url) }.help("Open in \(title)")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(song.title) – \(song.artist)", forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    private var youtube: URL {
        var parts = URLComponents(string: "https://www.youtube.com/results")!
        parts.queryItems = [URLQueryItem(name: "search_query", value: name)]
        return parts.url!
    }
}

// MARK: - App

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    var model: Model?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model?.stop() }
}

@main struct SongFinderApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var model = Model()
    var body: some Scene {
        Window("Song Finder", id: "main") {
            ContentView().environmentObject(model).onAppear { delegate.model = model }
        }
        .defaultSize(width: 600, height: 600)
    }
}
