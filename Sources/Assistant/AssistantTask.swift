import AppKit
import Foundation
import SwiftUI

/// Gives a task to Claude from the app.
/// The app starts Claude Code (the claude command) with the MCP server of the app. Claude Code uses the subscription of the user.
/// All changes of one task are one undo step "Clauden muutokset".
@Observable
final class AssistantTask {
    enum Phase: Equatable { case idle, running, done(String), failed(String) }
    /// Can the app use Claude Code: is the command there, and is the user logged in?
    nonisolated enum Readiness: Equatable, Sendable { case checking, missing, loggedOut, loggingIn, ready }

    var phase = Phase.idle
    var readiness = Readiness.checking
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private let store: Store

    init(store: Store) { self.store = store }

    var running: Bool { phase == .running }

    /// The default task after an import.
    static func importTask(newGroups: [String], joins: [String: String]) -> String {
        var t = "Uudet kuvat tuotiin juuri. Järjestä ne."
        if !newGroups.isEmpty { t += "\nUudet ryhmät (avaimet): " + newGroups.joined(separator: ", ") + "." }
        if !joins.isEmpty {
            t += "\nNämä uudet kuvat menivät olemassa oleviin albumeihin (kuva → albumin avain): "
                + joins.sorted { $0.key < $1.key }.map { "\($0.key) → \($0.value)" }.joined(separator: ", ") + "."
        }
        t += """

        Katso kuvat. Anna uusille ryhmille kuvaavat nimet. Yhdistä ryhmät, jotka ovat samasta tapahtumasta, myös vanhoihin albumeihin. \
        Siirrä väärään albumiin menneet kuvat oikeaan paikkaan tai irtokuviin. Älä muuta vanhoja albumeja muuten.
        """
        return t
    }

    /// Finds out if Claude Code is there and if the user is logged in.
    /// "claude auth status" gives JSON with "loggedIn" and exits with 1 when the user is not logged in.
    func check() {
        guard readiness != .loggingIn else { return }
        Task { @MainActor in readiness = await Self.readiness() }
    }

    @concurrent nonisolated static func readiness() async -> Readiness {
        guard let claude = findClaude() else { return .missing }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        p.arguments = ["auth", "status", "--json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return .missing }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return json?["loggedIn"] as? Bool == true ? .ready : .loggedOut
    }

    /// Starts the login of Claude Code in a Terminal window. The login opens a page in the browser.
    /// The app then asks the status again every 2 seconds, for at most 5 minutes.
    func logIn() {
        guard let claude = Self.findClaude() else { readiness = .missing; return }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("claude-kirjautuminen.command")
        let text = "#!/bin/zsh\necho 'Kirjaudu Claudeen selaimessa. Voit sulkea tämän ikkunan, kun kirjautuminen on valmis.'\n'\(claude)' auth login --claudeai\n"
        do {
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch { return }
        NSWorkspace.shared.open(script)
        readiness = .loggingIn
        Task { @MainActor in
            for _ in 0..<150 {
                try? await Task.sleep(for: .seconds(2))
                if await Self.readiness() == .ready { readiness = .ready; return }
            }
            readiness = .loggedOut
        }
    }

    /// Starts a task. The answer of Claude shows when the task ends.
    func start(_ text: String) {
        guard !running else { return }
        guard let claude = Self.findClaude() else {
            phase = .failed("Claude Codea ei löytynyt. Asenna se ja kirjaudu sisään komennolla claude.")
            return
        }
        let config: [String: Any] = ["mcpServers": ["kuvalajittelija": ["command": Bundle.main.executablePath ?? "", "args": ["--mcp"]]]]
        guard let json = try? JSONSerialization.data(withJSONObject: config), let configText = String(data: json, encoding: .utf8) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        // Claude gets only the tools of the app: no built-in tools, no other MCP servers, no skills.
        // A tool that is not allowed is refused without a question. The session is not saved.
        p.arguments = ["-p", text, "--mcp-config", configText, "--strict-mcp-config", "--tools", "",
                       "--allowedTools", "mcp__kuvalajittelija", "--permission-mode", "dontAsk",
                       "--disable-slash-commands", "--no-session-persistence", "--output-format", "json"]
        p.currentDirectoryURL = store.project.folder
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        process = p
        phase = .running
        store.beginTask()
        p.terminationHandler = { proc in
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let status = proc.terminationStatus, reason = proc.terminationReason
            Task { @MainActor in self.finish(o, e, status: status, cancelled: reason == .uncaughtSignal) }
        }
        do { try p.run() } catch {
            finish(Data(), error.localizedDescription, status: 1, cancelled: false)
        }
    }

    /// Stops the task. The changes until now stay, as one undo step.
    func cancel() { process?.terminate() }

    private func finish(_ out: Data, _ err: String, status: Int32, cancelled: Bool) {
        process = nil
        store.endTask(name: "Clauden muutokset")
        let result = (try? JSONSerialization.jsonObject(with: out)) as? [String: Any]
        let text = result?["result"] as? String ?? ""
        // An old login gives an error. Ask the status again, so that the sheet shows the login button.
        if status != 0 { check() }
        if cancelled { phase = .failed("Tehtävä keskeytettiin. Tehdyt muutokset voi perua komennolla Kumoa (⌘Z).") }
        else if status != 0 || result?["is_error"] as? Bool == true { phase = .failed(text.isEmpty ? err.trimmingCharacters(in: .whitespacesAndNewlines) : text) }
        else { phase = .done(text) }
    }

    /// Finds the claude command. The app gets no PATH of the shell, so ask the login shell and look in the usual places.
    nonisolated static func findClaude() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let usual = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        if let found = usual.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return found }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let out = Pipe()
        p.standardOutput = out
        try? p.run()
        p.waitUntilExit()
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }
}

/// The sheet where the user writes a task for Claude and sees the answer.
struct AssistantSheet: View {
    let task: AssistantTask
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Anna Claudelle tehtävä").font(.headline)
            Text("Claude katsoo kuvat ja muuttaa lajittelua. Kaikki tehtävän muutokset voi perua yhdellä komennolla Kumoa (⌘Z).")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            switch task.readiness {
            case .checking:
                HStack { ProgressView().controlSize(.small); Text("Tarkistetaan Claude Codea…") }
            case .missing:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Claude Code ei ole asennettu tähän Maciin.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Asenna se ja avaa sitten tämä ikkuna uudelleen.")
                    Link("Claude Coden asennusohje", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
                }
            case .loggedOut:
                HStack {
                    Label("Kirjaudu Claudeen, jotta Claude voi tehdä tehtäviä.", systemImage: "person.crop.circle.badge.exclamationmark")
                    Spacer()
                    Button("Kirjaudu Claudeen") { task.logIn() }
                }
            case .loggingIn:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Kirjaudu selaimessa. Tämä ikkuna huomaa kirjautumisen itse.")
                    Spacer()
                    Button("Kirjaudu uudelleen") { task.logIn() }
                }
            case .ready:
                EmptyView()
            }
            TextEditor(text: $text)
                .font(.body)
                .frame(minHeight: 120)
                .disabled(task.running)
            switch task.phase {
            case .idle: EmptyView()
            case .running:
                HStack { ProgressView().controlSize(.small); Text("Claude työskentelee…") }
            case .done(let answer):
                ScrollView { Text(answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 200)
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if task.running {
                    Button("Keskeytä") { task.cancel() }
                } else {
                    Button("Sulje", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Aloita") { task.start(text) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || task.readiness != .ready)
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(task.running)
        .onAppear { task.check() }
    }
}
