/// Made-up sessions for screenshots: run with --demo.
let demoSessions: [Session] = [
    ("Recipe app redesign", "Which colour theme should I use?", SessionState.needsInput),
    ("Fix checkout bug", "Running the payment tests now", .working),
    ("Travel planner API", "Adding flight search to the backend", .working),
    ("Portfolio website", "New homepage is live, all links work", .ready),
    ("Budget tracker", "Monthly report export is finished", .ready),
    ("Podcast transcriber", "Cleaned up 12 episodes", .ready),
].enumerated().map { i, s in
    Session(id: "demo-\(i)", pid: 0, title: s.0, folder: "demo", preview: s.1, state: s.2,
            updatedAt: 0, desktopID: nil, statusSince: 0)
}
