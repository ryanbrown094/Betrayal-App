import SwiftUI

// The host's tools: for when something goes wrong. Each asks first; the roles ask three times, and everyone is told at
// the end that the host looked (toolScreen() and peekScreen() in src/modern-ui.js).
struct ToolsView: View {
    let v: Snapshot
    let me: Me
    @Environment(Session.self) private var session
    @State private var sound = Sound.shared.enabled && !Sound.shared.muted

    private struct Tool: Identifiable { let label: String; let v: String; let why: String; var id: String { v + label } }
    fileprivate static let asks = ["endTrial": "End this Trial now? The questions that have finished still count.", "closeVote": "Close the vote now? Anyone who hasn’t voted yet won’t get a vote.",
                                   "dawnNow": "End the night now? If the Forsworn haven’t finished choosing, the game decides for them.", "deal": "Give out the roles now? Anyone who hasn’t answered the Oath counts as “either way”.",
                                   "skipStep": "Skip this step? The game moves on to the next one.",
                                   "end": "End the game now? Everyone’s role is shown, and it’s scored as it stands. If any Forsworn are still in, they win."]

    private var tools: [Tool] {
        var l: [Tool] = []
        let t = v.trial, it = t?.item
        if v.phase == "oath" { l.append(Tool(label: "Give out the roles now", v: "deal", why: "Anyone who hasn’t answered the Oath yet counts as “either way”.")) }
        if v.phase == "roles" { l.append(Tool(label: "Begin the game", v: "begin", why: "Starts the game as if everyone had tapped “Got it” on their role.")) }
        if v.phase == "day" && me.canSkip { l.append(Tool(label: "Skip “" + (v.next ?? "") + "”", v: "skipStep", why: "Leaves it out and moves on to the next step.")) }
        if t?.stage == "intro" { l.append(Tool(label: "Start the Trial now", v: "skip", why: "Skips the rest of the introduction and starts the first question.")) }
        if let it, it.isOpenish { l.append(Tool(label: "Close this question now", v: "skip", why: "Stops this question’s clock now. Any answers already sent still count.")) }
        if let t, t.stage != "done" { l.append(Tool(label: "End this Trial now", v: "endTrial", why: "The questions that have finished count. The one still open doesn’t.")) }
        if v.phase == "talk" { l.append(Tool(label: "Open the vote now", v: "voteNow", why: "Ends the debate early and opens the vote on every phone.")) }
        if v.phase == "vote" { l.append(Tool(label: "Close the vote now", v: "closeVote", why: "Counts the votes now. Anyone who hasn’t voted misses out.")) }
        if v.phase == "night" { l.append(Tool(label: "End the night now", v: "dawnNow", why: "Moves straight to dawn. If the Forsworn haven’t finished choosing, the game decides for them.")) }
        let clockRuns = (it.map { ["open", "study", "prep"].contains($0.stage) && $0.end != nil && $0.k != "snap" } ?? false) || ["talk", "vote", "night", "honour"].contains(v.phase)
            || (v.phase == "dawn" && v.dawn?.lastEnd != nil) || (v.phase == "trust" && v.trust?.result == nil)
        if clockRuns { l.append(Tool(label: "Add a minute", v: "more", why: "Adds a minute to the clock that’s running now.")) }
        if !["lobby", "end"].contains(v.phase) { l.append(Tool(label: "End the game now", v: "end", why: "Everyone’s role is shown, and the game is scored as it stands. If any Forsworn are still in, they win.")) }
        return l
    }

    var body: some View {
        let others = v.players.filter { $0.id != me.id }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(session.rejoin) { r in RejoinCard(r: r) }
            H2("Host tools")
            Sub("Use these if something goes wrong. None of them shows you anyone’s role, except the very last one.")
            if let c = session.closing, !v.practice { Small(c).padding(.bottom, 8) }
            let list = tools
            if list.isEmpty { Small("There’s nothing to fix right now.") }
            ForEach(list) { tool in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.label).font(Theme.ui(18, .bold)).foregroundStyle(Theme.tallow)
                        Text(tool.why).font(Theme.ui(15)).foregroundStyle(Theme.tallow2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Do it") { run(tool.v, who: nil) }.btn(.dark, .sm, fit: true)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule2).frame(height: 1) }
            }
            More("Take someone out of the game") {
                Small("Use this if someone is ill or has to go home. They leave the game for good, and nobody is told their role.")
                PickGrid(list: others) { p in run("remove", who: p) }
            }
            // never a bot (the server refuses): so not at a practice game
            let people = others.filter { !$0.bot }
            if !people.isEmpty {
                More("Make someone else the host") {
                    Small("Their phone gets the host’s buttons and these tools, and yours loses them. You both keep playing as before.")
                    PickGrid(list: people) { p in run("host", who: p) }
                }
            }
            More("Report a problem") {
                Small("Tell us what went wrong. We get a record of what happened on this phone and in this game.")
                Button("Report a problem") { session.reporting = true }.btn(.dark, .sm, fit: true)
            }
            More("Music on this phone") {
                Small("If there’s no TV, this phone can play the music and sounds.")
                Button(!Sound.shared.enabled || !Sound.shared.follows(session) ? "Play music here" : Sound.shared.muted ? "Sound on" : "Sound off") {
                    if Sound.shared.follows(session) { Sound.shared.toggleMute() } else { Sound.shared.enable(for: session) }
                    sound.toggle()
                }
                .btn(.dark, .sm, fit: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Small(Text("The last resort.").font(Theme.ui(15, .bold)).foregroundColor(Theme.blood2) + Text(" Use this only if the game can’t carry on any other way. For example, a phone died and nobody remembers who was Forsworn."))
                Button("Show me the roles…", action: peek).btn(.ghost, .sm, fit: true)
            }
            .padding(.top, 16).padding(.bottom, 4)
            .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0x6A2733)).frame(height: 1) }
            .padding(.top, 18)
        }
    }

    private func run(_ tool: String, who: Player?) {
        let go = {
            session.tools = false
            var req: [String: Any] = ["a": "tool", "v": tool]
            if let who { req["who"] = who.id }
            session.send(req)
        }
        let name = who?.name ?? ""
        let removeAsk: String = v.phase == "lobby" ? "Take \(name) off the list? They can join again." : "Take \(name) out of the game? They can’t come back."
        let q: String? = tool == "remove" ? removeAsk : tool == "host" ? "Make \(name) the host? Your phone loses these controls." : ToolsView.asks[tool]
        if let q { session.confirm(q, then: go) } else { go() }
    }

    private func peek() {
        session.confirm("Show you every player’s role? This spoils the game for you, and should only be used if the game can’t carry on otherwise.", yes: "Carry on") {
            session.confirm("Everyone will be told at the end of the game that the host looked at the roles. Carry on?", yes: "Carry on") {
                session.ask = Session.Ask(title: "Last check", message: "Type SHOW THE ROLES to see them.", yes: "Show me", typed: true) { typed in
                    session.send(["a": "tool", "v": "roles", "sure": typed.trimmingCharacters(in: .whitespaces).uppercased()])
                }
            }
        }
    }
}

// The host's moves for this moment, under their own screen; the rest wait in Tools (quick() in src/modern-ui.js)
struct HostQuick: View {
    let v: Snapshot
    var bar = false    // floating on glass at the foot of the host's screen
    var column = false // in the Table's sidebar (wide), one under another
    @Environment(Session.self) private var session

    private struct Move: Identifiable { let label: String; let tool: String; let kind: Btn.Kind; var id: String { tool } }
    private var moves: [Move] {
        var l: [Move] = []
        if let it = v.trial?.item, ["open", "study", "prep"].contains(it.stage), it.k != "snap" { l.append(Move(label: "Close this question", tool: "skip", kind: .dark)) }
        if v.phase == "talk" { l += [Move(label: "Open the vote now", tool: "voteNow", kind: .fill), Move(label: "+1 minute", tool: "more", kind: .dark)] }
        if v.phase == "vote" { l += [Move(label: "Close the vote", tool: "closeVote", kind: .dark), Move(label: "+1 minute", tool: "more", kind: .dark)] }
        if v.phase == "night" { l.append(Move(label: "End the night", tool: "dawnNow", kind: .dark)) }
        return l
    }

    var body: some View {
        let l = moves
        if v.paused == nil && !l.isEmpty {
            if bar {
                // side by side if they fit, else one under another (larger text), never off the screen
                GlassGroup {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { glassMoves(l) }
                        VStack(spacing: 8) { glassMoves(l) }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 2)
            } else if column {
                Eyebrow("your moves").padding(.top, 4)
                VStack(spacing: 8) {
                    ForEach(l) { m in Button(m.label) { run(m.tool) }.btn(m.kind, .sm) }
                }
            } else {
                DirCard {
                    HStack(spacing: 10) {
                        ForEach(l) { m in Button(m.label) { run(m.tool) }.btn(m.kind, .sm) }
                    }
                }
            }
        }
    }

    private func glassMoves(_ l: [Move]) -> some View {
        ForEach(l) { m in Button(m.label) { run(m.tool) }.glassButton(prominent: m.kind == .fill).controlSize(.large) }
    }

    private func run(_ tool: String) {
        let go = { session.send(["a": "tool", "v": tool]) }
        if let q = ToolsView.asks[tool] { session.confirm(q, then: go) } else { go() }
    }
}

struct PeekView: View {
    let list: [Peek]
    @Environment(Session.self) private var session
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            H2("Everyone’s role")
            Sub("Put this away as soon as you can. Everyone will be told at the end that you looked.")
            VStack(spacing: 0) {
                ForEach(list) { p in
                    HStack {
                        Text(p.name + (p.alive ? "" : " (out)")).font(Theme.ui(18)).foregroundStyle(Theme.tallow)
                        Spacer()
                        points(p.role == "f" ? "Forsworn" : "Loyal", color: p.role == "f" ? Theme.blood2 : Theme.loyal)
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule2).frame(height: 1) }
                }
            }
            Spacer().frame(height: 14)
            Button("Hide them") { session.peekList = nil; session.tools = false }.btn(.fill, .big)
        }
    }
}
