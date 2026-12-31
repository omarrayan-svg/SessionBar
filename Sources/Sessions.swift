import AppKit
import Darwin

enum SessionState: Int, CaseIterable {
    case needsInput = 0, working, ready

    var label: String {
        switch self {
        case .needsInput: return "Needs You"
        case .working: return "Working"
        case .ready: return "Ready"
        }
    }
    var symbol: String {
        switch self {
        case .needsInput: return "exclamationmark.circle.fill"
        case .working: return "ellipsis.circle"
        case .ready: return "checkmark.circle.fill"
        }
    }
    var color: NSColor {
        switch self {
        case .needsInput: return .systemOrange
        case .working: return .systemBlue
        case .ready: return .systemGreen
        }
    }
}

struct Session: Equatable {
    let id: String
    let pid: pid_t
    let title: String
    let folder: String
    let preview: String
    let state: SessionState
    let updatedAt: Double
    /// Set for sessions that live in the Claude desktop app ("local_<uuid>").
    let desktopID: String?
    let statusSince: Double

    /// Changes when the session starts, finishes or blocks, which is when a cleared card returns.
    var stamp: String { "\(state.rawValue)-\(Int(statusSince))" }
}

/// Reads the files Claude Code keeps on this Mac. Read-only; nothing leaves the machine.
final class SessionReader {
    private let fm = FileManager.default
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private lazy var sessionsDir = home.appendingPathComponent(".claude/sessions")
    private lazy var projectsDir = home.appendingPathComponent(".claude/projects")
    private lazy var desktopDir = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")

    private struct Cached<T> { let modified: Date; let value: T }
    private struct DesktopInfo { var title: String?; var summary: String?; var needsAction: String? }
    private struct TranscriptInfo { var lastPrompt: String?; var lastReply: String? }

    private var paths: [String: URL] = [:]
    private var desktopCache: [URL: Cached<DesktopInfo>] = [:]
    private var transcriptCache: [URL: Cached<TranscriptInfo>] = [:]

    func read() -> [Session] {
        let files = (try? fm.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap(session(from:))
            .sorted { ($0.state.rawValue, -$0.updatedAt) < ($1.state.rawValue, -$1.updatedAt) }
    }

    private func session(from file: URL) -> Session? {
        guard let d = json(file),
              let pid = (d["pid"] as? NSNumber)?.int32Value,
              let id = d["sessionId"] as? String,
              isAlive(pid, recordedStart: (d["startedAt"] as? NSNumber)?.doubleValue) else { return nil }

        let cwd = d["cwd"] as? String ?? ""
        let folder = cwd.contains("/scratch-workspaces/") ? "No folder" : (cwd as NSString).lastPathComponent
        let desktopID = (d["hostSessionId"] as? String).flatMap(validDesktopID)
        let desktop = desktopID.flatMap(desktopInfo) ?? DesktopInfo()
        let transcript = transcriptInfo(id) ?? TranscriptInfo()

        // The record says "busy" or "idle"; any other value means it is blocked on the user.
        let status = d["status"] as? String ?? "idle"
        let state: SessionState
        var preview: String?
        switch status {
        case "busy":
            state = .working
            preview = transcript.lastReply ?? transcript.lastPrompt
        case "idle":
            // A finished turn can still have ended with a question for the user.
            state = desktop.needsAction == nil ? .ready : .needsInput
            preview = desktop.needsAction ?? desktop.summary ?? transcript.lastReply
        default:
            state = .needsInput
            preview = (d["waitingFor"] as? String).map { "Waiting: " + $0 } ?? transcript.lastReply
        }

        return Session(
            id: id, pid: pid,
            title: clean(desktop.title ?? d["name"] as? String) ?? folder,
            folder: folder,
            preview: clean(preview) ?? state.label,
            state: state,
            updatedAt: (d["updatedAt"] as? NSNumber)?.doubleValue ?? 0,
            desktopID: desktopID,
            statusSince: (d["statusUpdatedAt"] as? NSNumber)?.doubleValue ?? 0)
    }

    private func desktopInfo(_ id: String) -> DesktopInfo? {
        guard let url = locate("\(id).json", under: desktopDir, depth: 2) else { return nil }
        return cached(url, in: &desktopCache) {
            guard let d = json(url) else { return DesktopInfo() }
            let post = d["postTurnSummary"] as? [String: Any]
            return DesktopInfo(
                title: clean(d["title"] as? String),
                summary: clean(post?["status_detail"] as? String)
                    ?? clean((d["turnWrapUp"] as? [String: Any])?["description"] as? String),
                needsAction: clean(post?["needs_action"] as? String))
        }
    }

    private func transcriptInfo(_ id: String) -> TranscriptInfo? {
        guard let url = locate("\(id).jsonl", under: projectsDir, depth: 1) else { return nil }
        return cached(url, in: &transcriptCache) {
            var info = TranscriptInfo()
            for line in tail(url, bytes: 1024 * 1024).split(separator: UInt8(ascii: "\n")).reversed() {
                if info.lastPrompt != nil && info.lastReply != nil { break }
                guard let d = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
                switch d["type"] as? String {
                case "last-prompt" where info.lastPrompt == nil:
                    if let p = clean(d["lastPrompt"] as? String), !p.hasPrefix("<") { info.lastPrompt = p }
                case "assistant" where info.lastReply == nil && d["isSidechain"] as? Bool != true:
                    let blocks = (d["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                    info.lastReply = clean(blocks.last { $0["type"] as? String == "text" }?["text"] as? String)
                default: break
                }
            }
            return info
        }
    }

    // MARK: Helpers

    private func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func cached<T>(_ url: URL, in cache: inout [URL: Cached<T>], load: () -> T) -> T? {
        guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            paths[url.lastPathComponent] = nil
            return nil
        }
        if let hit = cache[url], hit.modified == modified { return hit.value }
        let value = load()
        cache[url] = Cached(modified: modified, value: value)
        return value
    }

    private func locate(_ name: String, under root: URL, depth: Int) -> URL? {
        if let known = paths[name] { return known }
        var dirs = [root]
        for _ in 0..<depth {
            dirs = dirs.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        }
        let found = dirs.map { $0.appendingPathComponent(name) }.first { fm.fileExists(atPath: $0.path) }
        paths[name] = found
        return found
    }

    private func tail(_ url: URL, bytes: UInt64) -> Data {
        guard let h = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        return (try? h.readToEnd()) ?? Data()
    }

    private func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let flat = text.prefix(400).components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return flat.isEmpty ? nil : flat
    }

    private func validDesktopID(_ id: String) -> String? {
        id.range(of: "^local_[0-9A-Fa-f-]{36}$", options: .regularExpression) != nil ? id : nil
    }

    /// False for exited processes, and for a pid that something newer has since reused.
    private func isAlive(_ pid: pid_t, recordedStart: Double?) -> Bool {
        guard let info = processInfo(pid) else { return false }
        guard let recordedStart else { return true }
        return Double(info.kp_proc.p_starttime.tv_sec) <= recordedStart / 1000 + 5
    }
}

func processInfo(_ pid: pid_t) -> kinfo_proc? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    return sysctl(&mib, 4, &info, &size, nil, 0) == 0 && size > 0 ? info : nil
}

/// Desktop sessions open by link; terminal and editor sessions bring their host app forward.
@discardableResult
func openSession(_ s: Session) -> Bool {
    if let id = s.desktopID, let url = URL(string: "claude://claude.ai/epitaxy/\(id)") {
        return NSWorkspace.shared.open(url)
    }
    var pid = s.pid
    while pid > 1, let info = processInfo(pid) {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app.activate(options: [.activateAllWindows])
        }
        pid = info.kp_eproc.e_ppid
    }
    return false
}
