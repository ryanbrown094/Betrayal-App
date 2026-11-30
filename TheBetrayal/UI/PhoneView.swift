import SwiftUI
import UIKit

// A player's phone at a Table (phone() in src/modern-ui.js): joining, setting up, then the game.
struct TableView: View {
    @Bindable var session: Session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Backdrop()
            if session.isTV { TVView() } else { phone }
        }
        .environment(session)
        // before the game (a name, the host's set-up, a Table not open yet), the system's back button; in it, the top
        // bar's own (TopBar), and on the TV, nothing over the picture
        .toolbar(session.screen == .play || session.isTV ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(session.isTV)
        .onAppear { session.start(); Feedback.keepAwake(session.isTV); AppModel.shared.opened(session) } // (a player's: Session.heartbeat)
        .onDisappear { session.stop(); Feedback.keepAwake(false); AppModel.shared.closed(session) }
        .onChange(of: scenePhase) { _, p in
            session.background = p != .active
            if p == .active { session.stir(); Task { await session.poll() } }
            if !session.demo { Trail.shared.log(session.room, "vis", p == .active ? "foreground" : p == .background ? "background" : "inactive"); if p == .background { Trail.shared.flush(session.room) } }
        }
        .sheet(isPresented: $session.reporting) { ReportSheet(send: session.report) }
        .alert(session.ask?.title ?? "", isPresented: Binding(get: { session.ask != nil }, set: { if !$0 { session.ask = nil } }), presenting: session.ask) { a in
            AskButtons(ask: a)
        } message: { a in
            if let m = a.message { Text(m) }
        }
    }

    @ViewBuilder private var phone: some View {
        switch session.screen {
        case .join: ScrollView { JoinCard(back: { dismiss() }) }.scrollDismissesKeyboard(.interactively)
        case .create(let test): ScrollView { CreateCard(test: test) }.scrollDismissesKeyboard(.interactively)
        case .choose: ScrollView { ChooseCard() }
        case .wait: ScrollView { Notice(title: "Asking to come back in…", text: "The game has already started, so the host has to let you back in from their phone. Stay on this screen until they do. If you’re the host, anyone else at the Table can let you in once your old phone has been quiet for 30 seconds.") }
        case .nogame:
            ScrollView {
                Notice(title: session.classic ? "Not a Table for the app" : "Not open yet",
                       text: session.classic ? "Table \(session.room) is set up for a different kind of game, so it can’t be played in the app. Ask the host to start a new Table in the app instead." : "Table \(session.room) hasn’t been set up yet. The host needs to open it first. This screen lets you join as soon as they do.")
            }
            .task { while session.screen == .nogame && !Task.isCancelled { try? await Task.sleep(nanoseconds: 4_000_000_000); await recheck() } }
        case .play: PlayView().overlay { ShareGuard() }
        case .tv: PlayView()
        }
    }

    // a Table that wasn't set up yet may be by now
    private func recheck() async {
        if await API.mode(of: session.room) == .modern { session.screen = session.token == nil ? .join : .play }
    }
}

// A phone whose screen is being shown somewhere else (mirrored to a TV over AirPlay or a cable, or recorded) while the
// app isn't drawing a TV picture of its own there: the role and the choices on it would show too, so they're covered
// until the sharing stops, or the player says to show them anyway.
private struct ShareGuard: View {
    @State private var captured = false
    @State private var shown = false
    private let model = AppModel.shared
    var body: some View {
        ZStack {
            CaptureWatch(captured: $captured).frame(width: 0, height: 0)
            if captured && !shown && !model.externalConnected {
                ZStack {
                    Backdrop()
                    Column {
                        Brand()
                        VStack(spacing: 0) {
                            H2("Your screen is on show")
                            Sub("This phone’s screen is being mirrored to a TV or recorded. Your role and your choices would show up there too, so they’re hidden until it stops.")
                            Small("To stop it, open Control Centre and tap Screen Mirroring, or the record button. To show the game on a TV, use an iPad or a spare phone as the TV instead. Tap Set up a TV on the start screen.", center: true)
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        Button("Show my screen anyway") { shown = true }.btn(.dark, .sm)
                    }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: captured) { _, c in if !c { shown = false } }
    }
}

// whether this phone's screen is being captured (UITraitCollection.sceneCaptureState: AirPlay or cable mirroring,
// recording, iPhone Mirroring)
private struct CaptureWatch: UIViewRepresentable {
    @Binding var captured: Bool
    func makeUIView(context: Context) -> Watcher { let w = Watcher(); w.changed = { captured = $0 }; return w }
    func updateUIView(_ w: Watcher, context: Context) { w.changed = { captured = $0 } }

    final class Watcher: UIView {
        var changed: ((Bool) -> Void)?
        override init(frame: CGRect) {
            super.init(frame: frame)
            registerForTraitChanges([UITraitSceneCaptureState.self]) { (w: Watcher, _: UITraitCollection) in w.report() }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }
        func report() {
            let c = traitCollection.sceneCaptureState == .active
            DispatchQueue.main.async { [weak self] in self?.changed?(c) }
        }
    }
}

private struct AskButtons: View {
    let ask: Session.Ask
    @State private var typed = ""
    var body: some View {
        if ask.typed { TextField("SHOW THE ROLES", text: $typed).textInputAutocapitalization(.characters).autocorrectionDisabled() }
        // after the alert has gone, so a question can follow a question (the roles ask three times)
        Button(ask.yes, role: ask.typed ? .destructive : nil) {
            let a = ask, t = typed
            Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); a.then(t) }
        }
        Button("Cancel", role: .cancel) {}
    }
}

// the brand at the top of the screens before a game (.brand)
struct Brand: View {
    var mark: String? = nil // what kind of game, when it isn't an ordinary one (practice, a test game)
    var body: some View {
        VStack(spacing: 6) {
            Crest().frame(width: 64, height: 76).foregroundStyle(Theme.brass2)
            Text("The Betrayal").font(Theme.disp(40)).foregroundStyle(Theme.brass2)
            if let mark { Text(mark).font(Theme.sc(15)).tracking(1.8).foregroundStyle(Theme.tallow2) }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18).padding(.bottom, 22)
    }
}

struct Notice: View {
    let title: String
    let text: String
    var body: some View {
        Column {
            Brand()
            VStack(spacing: 0) { H2(title); Sub(text) }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }
}

// the phone's column: at most 520 wide, 16 from the edges (#app)
struct Column<Content: View>: View {
    @ViewBuilder let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading) // (a screen of short lines starts at the edge too, not centred)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
    }
}

// the toast under a form (.msg)
struct Msg: View {
    @Environment(Session.self) private var session
    var body: some View {
        Text(session.toast?.text ?? " ").font(Theme.ui(15)).foregroundStyle(session.toast?.error == true ? Theme.blood2 : Theme.tallow2)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading).padding(.top, 8)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// ---------------------------------------------------------------------------------------------------------------
// before the game: your name for this Table (joinScreen), the host's set-up (createScreen), player or TV (chooseScreen)
struct JoinCard: View {
    var back: () -> Void = {}
    @Environment(Session.self) private var session
    @State private var name = UserDefaults.standard.string(forKey: "bt-name") ?? ""
    var body: some View {
        Column {
            Brand()
            Card {
                H2("Join a game")
                Sub("Everyone plays on their own phone. Your role is secret, and it only ever shows on this phone.")
                VStack(alignment: .leading, spacing: 10) {
                    Para(Text("Table ") + b(session.room).font(Theme.ui(18, .bold)))
                    Label2("Your name")
                    Field(placeholder: "As the table knows you", text: $name, max: 14, submit: go)
                    Button("Join", action: go).btn(.fill, .big)
                    // the name is taken by a phone that has gone quiet: it may be this person's own (the lobby only)
                    if let r = session.reclaim {
                        Small("Someone called \(r) has already joined, on a phone that has gone quiet. If that was you on another phone, you can carry on as \(r) here.")
                        Button("It’s me: carry on as " + r) { Task { await session.join(name: name, mine: true) } }.btn(.dark)
                    }
                }
                Msg()
            }
        }
    }
    private func go() {
        UserDefaults.standard.set(name.trimmingCharacters(in: .whitespaces), forKey: "bt-name")
        Task { await session.join(name: name) }
    }
}

struct CreateCard: View {
    let test: Bool
    @Environment(Session.self) private var session
    @State private var name = UserDefaults.standard.string(forKey: "bt-name") ?? ""
    @State private var bots = 10
    var body: some View {
        Column {
            Brand(mark: session.practice ? "practice" : test ? "test game" : nil)
            Card {
                if session.returning {
                    H2("Welcome back")
                    Sub("Table \(session.room) is your game, so this phone can carry on as its host. If the game is still open on your old phone, close it there first. This phone takes over once the old one has been quiet for half a minute.")
                } else if session.practice {
                    H2("A practice game")
                    Sub("Table \(session.room). It’s just you and some bots. The bots take the Oath, play the Trials, vote and make every other choice themselves, so you can play a whole game on your own. Trials that need people in the same room are left out.")
                } else if test {
                    H2("A test game against bots")
                    Sub("Table \(session.room). You’re the host, and the bots take the Oath, vote and make every other choice themselves. In the Trials, everyone gets a random score. Every countdown lasts ten seconds at most.")
                } else {
                    H2("You’re the host")
                    Sub("Table \(session.room). You play too, with a secret role of your own. Your phone also starts each part of the evening when everyone is ready, and it can call a short break. The rest runs itself, and you never see anyone else’s role.")
                }
                if !session.returning {
                    Label2("Your name")
                    Field(placeholder: "", text: $name, max: 14, submit: go)
                }
                if test {
                    Spacer().frame(height: 10)
                    Label2("Players, you included")
                    Picker("Players, you included", selection: $bots) { ForEach(8...(session.practice ? 16 : 24), id: \.self) { Text("\($0)").tag($0) } }
                        .pickerStyle(.menu).tint(Theme.tallow)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.edge, lineWidth: 1))
                }
                Spacer().frame(height: 12)
                Button(session.returning ? "Carry on as host" : session.practice ? "Start the practice game" : test ? "Start the test game" : "Open the Table", action: go).btn(.fill, .big)
                Msg()
            }
        }
    }
    private func go() {
        if session.returning { Task { await session.comeBack() }; return }
        UserDefaults.standard.set(name.trimmingCharacters(in: .whitespaces), forKey: "bt-name")
        Task { await session.create(name: name, bots: test ? bots : nil) }
    }
}

struct ChooseCard: View {
    @Environment(Session.self) private var session
    var body: some View {
        Column {
            Brand()
            Card {
                H2("Table \(session.room)")
                Sub("Everyone at this Table plays on their own phone. You can join as a player, or use this screen as the TV for the room to watch.")
                VStack(spacing: 10) {
                    Button("Join as a player") { session.screen = session.token != nil ? .play : .join }.btn(.fill, .big)
                    Button("Use this screen as the TV") { session.screen = .tv; session.start() }.btn(.ghost)
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------
// the game on a phone (phone0): the top bar, the host's requests and the player's holdings, then the screen itself
struct PlayView: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @Environment(\.rendering) private var rendering
    @Environment(\.renderWidth) private var renderWidth
    @State private var width: CGFloat = 0
    @State private var sides = EdgeInsets()

    // the top bar floats over the screen as it scrolls, and the host's moves at its foot (on glass, from iOS 26); wide
    // (an iPad, the iPhone Duo open), the Table's sidebar sits beside it and holds them both
    var body: some View {
        if let v = session.view, let me = v.me {
            let w = rendering ? renderWidth : width
            let wide = !me.left && w >= Wide.from
            let rail = !wide && !rendering && !me.left ? SideRail.edge(sides) : nil
            ZStack {
                if rendering {
                    // drawn offscreen at a width (the App Store's iPhone Duo pictures): the sidebar too, if it's wide
                    HStack(alignment: .top, spacing: 0) {
                        if wide { TableSidebar(v: v, me: me).frame(width: Wide.sidebar(w)) }
                        page(v, me, wide: wide)
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        if wide { TableSidebar(v: v, me: me).frame(width: Wide.sidebar(width)) }
                        ScrollView { page(v, me, wide: wide) }
                            .scrollDismissesKeyboard(.interactively)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                if !me.left && !wide && rail == nil { TopBar(v: v, me: me).frame(maxWidth: 520).padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 6).frame(maxWidth: .infinity) }
                            }
                            .safeAreaInset(edge: .bottom, spacing: 0) {
                                VStack(spacing: 8) {
                                    if me.director && !wide && !me.left { HostQuick(v: v, bar: true) }
                                    AdStrip(v: v, me: me)
                                }
                            }
                    }
                }
                if !session.online {
                    VStack { Spacer(); Text("Reconnecting…").font(Theme.ui(14)).foregroundStyle(Color(hex: 0xF3B7C4)).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x2A1316))).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0x6A2733), lineWidth: 1)).padding(.bottom, 14) }
                }
                if let rail {
                    SideRail(v: v, me: me)
                        .frame(width: rail == .trailing ? sides.trailing : sides.leading)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: rail == .trailing ? .bottomTrailing : .bottomLeading)
                        .ignoresSafeArea(.container, edges: rail == .trailing ? .trailing : .leading)
                        .ignoresSafeArea(.keyboard) // (behind the keyboard while it's up, not pushed up into the time)
                }
                // the host's tools open over the pause (its Host tools button), and close back to it
                // and a player's role (with a Forsworn's chat) opens over it from its Your role button, and closes back to it
                if v.paused != nil && !(session.tools && me.director) && session.myRole == 0 { PauseBox(v: v, me: me) }
            }
            .modifier(WidthReader(width: $width))
            .modifier(SidesReader(sides: $sides))
        } else if session.isTV {
            TVView()
        } else {
            ScrollView {
                Column {
                    Brand()
                    Text("Connecting…").font(Theme.ui(18)).foregroundStyle(Theme.tallow2).frame(maxWidth: .infinity).padding(.bottom, 24)
                    Button("Back to the start") { dismiss() }.btn(.dark, .sm)
                }
            }
        }
    }

    private func page(_ v: Snapshot, _ me: Me, wide: Bool) -> some View {
        Column {
            if me.left {
                Brand()
                VStack(spacing: 0) { H2("You’ve left the game"); Sub("The host has taken you out of this game. Thanks for playing. Please keep what you know to yourself, so the game stays fair for everyone else.") }
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                if !rendering { Button("Back to the start") { dismiss() }.btn(.ghost) }
            } else {
                // drawn offscreen there's no scrolling for the bar to float over: it heads the page (wide, the sidebar has it)
                if rendering && !wide { TopBar(v: v, me: me).padding(.bottom, 18) }
                if let peek = session.peekList { PeekView(list: peek) }
                else if session.tools && me.director { ToolsView(v: v, me: me) }
                else if session.myRole > 0 && !["lobby", "oath", "roles"].contains(v.phase) { RoleView(v: v, me: me) }
                else { game(v, me, wide: wide) }
            }
        }
    }

    @ViewBuilder private func game(_ v: Snapshot, _ me: Me, wide: Bool) -> some View {
        ForEach(session.rejoin) { r in RejoinCard(r: r) }
        if session.hostGone { TakeOverCard(v: v) }
        if me.director && ["lobby", "oath", "roles", "day"].contains(v.phase) { AwayCard(v: v) }
        if me.director && v.phase != "end", let soon = session.closingSoon { Banner(.plain, soon) }
        if !me.alive && !["lobby", "oath", "roles", "end", "dawn", "reveal"].contains(v.phase) && v.trial?.key != "statue" {
            Banner(.ghost, icon: "ghost", "You’re a Ghost, so you’re out of the game. You can still watch and cheer. At the Reckoning you can say who you think should go, but it doesn’t count as a vote. You can play most Trials for the Ghosts’ own score.")
        }
        if !wide { Holdings(v: v, me: me) }
        if let t = session.toast { Banner(.plain, t.text) }
        PhaseView(v: v, me: me)
            .id(session.freshKey)
            .modifier(FadeIn(rise: reduceMotion ? 0 : 6))
        if me.director && rendering && !wide { HostQuick(v: v) }
    }
}

// Wide (an iPad, the iPhone Duo open): the Table beside the screen, on glass, and in it what the top bar holds on a
// phone (back, the player, the Purse, Your role, the host's Pause and Tools), as an iPad's sidebar holds its app's
// controls. Only what every phone may show: who's still in, this player's own holdings, and for the host their moves;
// Your role opens beside it, behind its veil, the same row on every phone.
struct TableSidebar: View {
    let v: Snapshot
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.rendering) private var rendering
    var body: some View {
        Group {
            if rendering { contents.frame(maxHeight: .infinity, alignment: .top) } else { ScrollView { contents }.scrollIndicators(.hidden) }
        }
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(10) // (as the start screen's sidebar, so it doesn't change width when a game starts)
    }

    private var contents: some View {
        let early = ["lobby", "oath", "roles"].contains(v.phase)
        return VStack(alignment: .leading, spacing: 0) {
                GlassGroup {
                    HStack(spacing: 8) { LeaveButton(v: v, me: me); WhoChip(v: v, me: me); Spacer(minLength: 0) }
                }
                .padding(.bottom, 18)
                Eyebrow(early ? "the table" : v.final ? "the final" : "round \(v.round)")
                Text(verbatim: "Table \(session.room)").font(Theme.book(26)).foregroundStyle(Theme.tallow).padding(.bottom, 4)
                if !early { Meter(pot: v.pot, cap: v.potCap, tiers: v.tiers, height: 20, font: 13) }
                VStack(spacing: 4) {
                    if Controls.role(v) { row("person.text.rectangle", "Your role", on: session.myRole > 0) { session.toggleRole() } }
                    if Controls.pause(v, me) { row("pause.fill", "Pause the game") { session.askPause() } }
                    if me.director { row("slider.horizontal.3", "Host tools", on: session.tools) { session.toggleTools() } }
                }
                .padding(.top, early ? 12 : 2).padding(.bottom, 12)
                Eyebrow("at the table · \(v.players.filter(\.alive).count) in").padding(.top, 4)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(v.players) { p in
                        HStack(spacing: 10) {
                            Seal(p).frame(width: 26, height: 26)
                            Text(p.name).font(Theme.ui(16, p.id == me.id ? .bold : .regular)).strikethrough(!p.alive).lineLimit(1)
                            if p.id == v.director?.id { Text("host").font(Theme.sc(13, bold: true)).foregroundStyle(Theme.brass2).fixedSize() }
                            if p.bot { Text("bot").font(Theme.ui(14)).foregroundStyle(Theme.tallow2).fixedSize() }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Theme.tallow)
                        .opacity(p.alive ? 1 : 0.45)
                        .frame(minHeight: 36)
                    }
                }
                .padding(.bottom, 14)
                Holdings(v: v, me: me)
                if me.director {
                    HostQuick(v: v, column: true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 16)
    }

    // a sidebar row, as the system draws them: an icon and a name, the one open lit
    private func row(_ icon: String, _ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.brass2).frame(width: 24)
                Text(title).font(Theme.ui(17, .bold)).foregroundStyle(Theme.tallow).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.brass.opacity(0.28) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct TopBar: View {
    let v: Snapshot
    let me: Me
    @Environment(Session.self) private var session
    // on one line if it all fits, then with shorter labels, then with the player as their seal alone (the host's bar
    // holds the most), then on two lines (larger text): each piece on glass of its own, floating over the screen
    var body: some View {
        GlassGroup {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { LeaveButton(v: v, me: me); WhoChip(v: v, me: me); Spacer(minLength: 8); right(short: false) }
                HStack(spacing: 8) { LeaveButton(v: v, me: me); WhoChip(v: v, me: me); Spacer(minLength: 8); right(short: true) }
                HStack(spacing: 8) { LeaveButton(v: v, me: me); WhoChip(v: v, me: me, seal: true); Spacer(minLength: 8); right(short: true) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) { LeaveButton(v: v, me: me); WhoChip(v: v, me: me); Spacer(minLength: 0) }
                    HStack { Spacer(minLength: 0); right(short: true) }
                }
            }
        }
    }

    // the Table's code (before the game) or the Purse, Your role (the same on every phone, from the first day), and the
    // host's Pause and Tools; short: the code alone, Role, Pause as bars, Tools as its icon
    private func right(short: Bool) -> some View {
        HStack(spacing: 10) {
            let early = ["lobby", "oath", "roles"].contains(v.phase)
            Text(verbatim: early ? (short ? session.room : "Table \(session.room)") : "Purse \(v.pot)")
                .font(Theme.sc(14)).tracking(0.5).monospacedDigit().foregroundStyle(Theme.brass2).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 40)
                .glass(in: Capsule())
            HStack(spacing: 8) {
                if Controls.role(v) {
                    Button(short ? "Role" : "Your role") { session.toggleRole() }.buttonStyle(GlassPill(on: session.myRole > 0)).accessibilityLabel("Your role")
                }
                if Controls.pause(v, me) {
                    Button { session.askPause() } label: { if short { PauseBars() } else { Text("Pause") } }
                        .buttonStyle(GlassPill()).accessibilityLabel("Pause the game")
                }
                if me.director {
                    Button { session.toggleTools() } label: {
                        if short { Image(systemName: session.tools ? "xmark" : "slider.horizontal.3").font(.system(size: 15, weight: .semibold)) }
                        else { Text(session.tools ? "Close" : "Tools") }
                    }
                    .buttonStyle(GlassPill(on: session.tools)).accessibilityLabel("Host tools")
                }
            }
        }
        .fixedSize()
    }
}

// what the top bar and the sidebar offer, and when
enum Controls {
    static func role(_ v: Snapshot) -> Bool { !["lobby", "oath", "roles", "end"].contains(v.phase) }
    static func pause(_ v: Snapshot, _ me: Me) -> Bool { me.director && v.paused == nil && !["lobby", "end"].contains(v.phase) }
}

extension Session {
    func toggleRole() { if myRole > 0 { myRole = 0 } else { myRole = 1; tools = false; peekList = nil } }
    func askPause() { confirm("Pause the game? Every clock stops, and nobody can answer anything until you tap Carry on.", yes: "Pause") { [weak self] in self?.act("pause") } }
    func toggleTools() { tools.toggle(); peekList = nil }
}

// back to the start screen, which offers the way back to this Table; mid-game, asked first
struct LeaveButton: View {
    let v: Snapshot
    let me: Me
    var tile = false
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Group {
            if tile {
                Button(action: leave) { RailLabel(icon: "chevron.left", text: "Back") }.buttonStyle(RailTile())
            } else {
                Button(action: leave) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.tallow2)
                        .frame(width: 40, height: 40).contentShape(Circle())
                }
                .buttonStyle(GlassCircle())
            }
        }
        .accessibilityLabel("Back to the start")
    }
    private func leave() {
        if ["lobby", "end"].contains(v.phase) || (!me.alive && !me.director) { dismiss(); return }
        session.confirm(me.director ? "Leave the game for now? Some steps wait for the host, so the game may stop until you’re back. Come back to it from the start screen."
                                    : "Leave the game for now? It carries on without you. You can come back to it from the start screen.", yes: "Leave") { dismiss() }
    }
}

// this phone's player: their seal, name, and "host"
struct WhoChip: View {
    let v: Snapshot
    let me: Me
    var seal = false // the seal alone, in a 40-point circle
    var body: some View {
        if seal {
            Seal(name: me.name, color: v.player(me.id).color).frame(width: 28, height: 28)
                .frame(width: 40, height: 40).glass(in: Circle())
                .accessibilityElement().accessibilityLabel(me.name + (me.director ? ", host" : ""))
        } else {
            chip
        }
    }
    private var chip: some View {
        HStack(spacing: 8) {
            Seal(name: me.name, color: v.player(me.id).color).frame(width: 28, height: 28)
            Text(me.name).font(Theme.ui(16)).foregroundStyle(Theme.tallow).lineLimit(1).truncationMode(.tail)
            if me.director { Text("host").font(Theme.sc(15, bold: true)).foregroundStyle(Theme.brass2).fixedSize() }
        }
        .padding(.leading, 6).padding(.trailing, 12).frame(minHeight: 40)
        .glass(in: Capsule())
    }
}

// The iPhone Duo closed keeps its status bar in a column down one side, free below the time: the top bar's controls go
// there, one under another and all the same size, and the screen gets the top bar's height back. Only where a side of
// the safe area is that wide (an iPhone is upright only, so no other phone has one).
struct SideRail: View {
    let v: Snapshot
    let me: Me
    @Environment(Session.self) private var session

    static func edge(_ i: EdgeInsets) -> HorizontalEdge? { i.trailing >= 40 ? .trailing : i.leading >= 40 ? .leading : nil }

    var body: some View {
        GlassGroup {
            VStack(spacing: 10) {
                LeaveButton(v: v, me: me, tile: true)
                VStack(spacing: 4) {
                    Seal(name: me.name, color: v.player(me.id).color).frame(width: 26, height: 26)
                    Text(me.name).font(Theme.ui(11, .bold, fixed: true)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                }
                .modifier(RailFace())
                .accessibilityElement(children: .combine)
                let early = ["lobby", "oath", "roles"].contains(v.phase)
                VStack(spacing: 3) {
                    Text(early ? "Table" : "Purse").font(Theme.sc(11, bold: true, fixed: true)).tracking(0.4).foregroundStyle(Theme.brass2)
                    Text(verbatim: early ? session.room : "\(v.pot)").font(Theme.ui(14, .bold, fixed: true)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 4)
                }
                .modifier(RailFace())
                .accessibilityElement(children: .combine)
                if Controls.role(v) {
                    Button { session.toggleRole() } label: { RailLabel(icon: "person.text.rectangle", text: "Role") }
                        .buttonStyle(RailTile(on: session.myRole > 0)).accessibilityLabel("Your role")
                }
                if Controls.pause(v, me) {
                    Button { session.askPause() } label: { RailLabel(icon: "pause.fill", text: "Pause") }
                        .buttonStyle(RailTile()).accessibilityLabel("Pause the game")
                }
                if me.director {
                    Button { session.toggleTools() } label: { RailLabel(icon: session.tools ? "xmark" : "slider.horizontal.3", text: session.tools ? "Close" : "Tools") }
                        .buttonStyle(RailTile(on: session.tools)).accessibilityLabel("Host tools")
                }
            }
        }
    }
}

// a tile of the side rail: 64 × 58 points on glass, brass-edged while what it opens is open
struct RailFace: ViewModifier {
    var on = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content.foregroundStyle(on ? Theme.brass2 : Theme.tallow)
            .frame(width: 64, height: 58)
            .contentShape(shape)
            .glass(in: shape)
            .overlay { if on { shape.strokeBorder(Theme.brass2.opacity(0.75), lineWidth: 1) } }
    }
}

struct RailTile: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(RailFace(on: on))
            .scaleEffect(configuration.isPressed ? 0.95 : 1).opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct RailLabel: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(height: 20)
            Text(text).font(Theme.ui(11, .bold, fixed: true)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

private struct PauseBars: View {
    var body: some View { HStack(spacing: 4) { RoundedRectangle(cornerRadius: 1).frame(width: 4, height: 14); RoundedRectangle(cornerRadius: 1).frame(width: 4, height: 14) } }
}

// .tbtn: the top bar's small ghost buttons
struct TopButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.ui(14, .bold)).foregroundStyle(Theme.tallow)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(minWidth: 44, minHeight: 34)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.edge, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

// what this player holds, as small folds (tap for the full wording); left off a Trial's result, which says so itself
struct Holdings: View {
    let v: Snapshot
    let me: Me
    var body: some View {
        let chips = list
        if !chips.isEmpty && !(v.phase == "trial" && v.trial?.stage == "done") {
            VStack(spacing: 0) {
                ForEach(chips) { c in Chip(kind: c.kind, icon: c.icon, title: c.title, why: c.why) }
            }
            .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0x3A3020)).frame(height: 1) }
            .padding(.bottom, 14)
        }
    }
    private struct Info: Identifiable { let kind: Banner.Kind; let icon: String; let title: String; let why: String; var id: String { title } }
    private var list: [Info] {
        var c: [Info] = []
        if me.shield { c.append(Info(kind: .sanct, icon: "shield", title: "Sanctuary tonight", why: "You hold Sanctuary, so the Forsworn can’t poison you tonight. Keep it to yourself.")) }
        if me.cast { c.append(Info(kind: .plain, icon: "scales", title: "The Casting Vote", why: "If a vote at the Reckoning ends in a tie, and you voted for one of the tied players, your vote decides who goes. It works once. Nobody will know it was you.")) }
        if me.crown && !["talk", "vote"].contains(v.phase) { c.append(Info(kind: .plain, icon: "crown", title: "The Crown", why: "Once, at a Reckoning, you can lay the Crown down. Then nobody can vote you out that time.")) }
        if let f = me.confess {
            c.append(Info(kind: .ghost, icon: "eye", title: f == "self" ? "The Confessor: nobody else" : "A Forsworn: " + f,
                          why: f == "self" ? "You won the Confessor’s prize, the name of a Forsworn still playing. There’s no other Forsworn left, so it’s just you." : "You won the Confessor’s prize. " + f + " is Forsworn, one of the secret traitors. Only you know."))
        }
        return c
    }
}

private struct Chip: View {
    let kind: Banner.Kind
    let icon: String
    let title: String
    let why: String
    @State private var open = false
    var body: some View {
        let fg = kind == .sanct ? Color(hex: 0xCFE9DE) : kind == .ghost ? Color(hex: 0xC4D2E4) : Theme.gold
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 8) { Icon(name: icon).frame(width: 16, height: 16); Text(title).font(Theme.ui(15)); Spacer() }
                    .foregroundStyle(fg).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { Text(why).font(Theme.ui(15)).foregroundStyle(Theme.tallow2).fixedSize(horizontal: false, vertical: true).padding(.leading, 24).padding(.bottom, 10) }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0x3A3020)).frame(height: 1) }
    }
}

struct RejoinCard: View {
    let r: Rejoin
    @Environment(Session.self) private var session
    var body: some View {
        Card(.hot) {
            Para(b(r.name) + Text(" is asking to come back into the game on a new phone. Only let them in if you’re sure it’s really them."))
            HStack(spacing: 10) {
                Button("Let them in") { session.letIn(r, true) }.btn(.fill, .sm)
                Button("No") { session.letIn(r, false) }.btn(.ghost, .sm)
            }
        }
    }
}

// the host's phone has been quiet for two minutes (flat, lost, gone home): anyone at the Table can take over, or the
// game would wait for ever on the one phone that moves it on
struct TakeOverCard: View {
    let v: Snapshot
    @Environment(Session.self) private var session
    var body: some View {
        let host = v.director?.name ?? "The host"
        Card(.hot) {
            Para(b(host) + Text("’s phone has gone quiet, and only the host’s phone can move the evening on. If they can’t come back, someone else can take over as host."))
            Button("Take over as host") {
                session.confirm("Take over as host? Your phone will get the buttons that move the evening on.", yes: "Take over") { session.act("takeover") }
            }.btn(.fill, .sm)
        }
    }
}

// the host's phone names anyone at the table whose phone has been quiet a minute (the server's away), before the game
// deals them in or waits on them: once it's going, every vote, night and question would wait for them to its clock
struct AwayCard: View {
    let v: Snapshot
    @Environment(Session.self) private var session
    var body: some View {
        let gone = v.players.filter { session.away.contains($0.id) && $0.alive }
        let lobby = v.phase == "lobby"
        let seen: String = gone.count > 1 ? " have phones that haven’t checked in for a minute. " : " has a phone that hasn’t checked in for a minute. "
        let advice: String = lobby ? "If they’ve gone, take them off the list of players. They can still join again later." : "If they’ve gone, take them out of the game. If you don’t, every vote and every night will wait for them until its clock runs out."
        if !gone.isEmpty {
            Card(.hot) {
                Para(b(Words.andList(gone.map(\.name))) + Text(seen + advice))
                Flow(spacing: 10) {
                    ForEach(gone) { p in
                        let label: String = (lobby ? "Take off " : "Take out ") + p.name
                        let ask: String = lobby ? "Take \(p.name) off the list? They can join again." : "Take \(p.name) out of the game? They can’t come back."
                        Button(label) { session.confirm(ask) { session.send(["a": "tool", "v": "remove", "who": p.id]) } }
                            .btn(.ghost, .sm, fit: true)
                    }
                }
            }
        }
    }
}

// Report a problem: in the host's Tools, and at the foot of the lobby and the end (reportLink)
struct ReportLink: View {
    @Environment(Session.self) private var session
    var body: some View {
        Button("Report a problem") { session.reporting = true }.btn(.ghost, .sm, fit: true)
            .frame(maxWidth: .infinity).padding(.top, 18)
    }
}

// what went wrong, with what this phone did lately (the server keeps the Table for its replay)
struct ReportSheet: View {
    let send: (String, String, String) async -> (id: String?, error: String?)
    @Environment(\.dismiss) private var dismiss
    @State private var what = ""
    @State private var expected = ""
    @State private var email = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var sent: String?

    var body: some View {
        ScrollView {
            Column {
                HStack { Spacer(); Button(sent == nil ? "Cancel" : "Close") { dismiss() }.glassButton() }
                if let id = sent {
                    H2("Thank you")
                    Sub(Text("Your report is in. Its reference is ") + b(id) + Text(", in case you write to us about it. If you left your email, we’ll reply within 24 hours."))
                    Button("Back to the game") { dismiss() }.btn(.fill, .big)
                } else {
                    H2("Report a problem")
                    Sub("Tell us what went wrong. We’ll get a record of what happened on this phone and in this game, so you don’t need to describe everything.")
                    Label2("What happened?")
                    Box(text: $what, lines: 4)
                    Label2("What did you expect to happen? (optional)").padding(.top, 12)
                    Box(text: $expected, lines: 2)
                    Label2("Your email, if you’d like a reply (optional)").padding(.top, 12)
                    TextField("", text: $email)
                        .font(Theme.ui(20)).foregroundStyle(Theme.tallow).tint(Theme.brass2)
                        .keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 14).frame(minHeight: 54)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.edge, lineWidth: 1))
                    Button(busy ? "Sending…" : "Send report", action: go).btn(.fill).disabled(busy).padding(.top, 16)
                    if let problem { Text(problem).font(Theme.ui(16)).foregroundStyle(Theme.blood2).padding(.top, 10) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func go() {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            let r = await send(what, expected, email)
            busy = false
            if let id = r.id { sent = id } else { problem = r.error }
        }
    }

    // a few lines of typing, drawn as the page's textarea.f
    private struct Box: View {
        @Binding var text: String
        let lines: Int
        var body: some View {
            TextField("", text: $text, axis: .vertical)
                .lineLimit(lines...max(lines, 8))
                .font(Theme.ui(18)).foregroundStyle(Theme.tallow).tint(Theme.brass2)
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.edge, lineWidth: 1))
        }
    }
}

// the host stopped the clocks: everything waits, and nothing can be answered, until they carry on
struct PauseBox: View {
    let v: Snapshot
    let me: Me?
    var tv = false
    var vh: CGFloat = 8
    @Environment(Session.self) private var session
    var body: some View {
        ZStack {
            Group {
                Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                Theme.soot.opacity(0.86)
            }
            .ignoresSafeArea()
            // the words inside the safe area (the iPhone Duo's cover keeps its status bar down one side), and scrolling
            // when they don't fit (a short screen, requests to come back in)
            ViewThatFits(in: .vertical) {
                words
                ScrollView { words }
            }
        }
    }

    private var words: some View {
            VStack(spacing: 0) {
                Text("The game is paused").font(Theme.book(tv ? 9 * vh : 34, fixed: tv)).foregroundStyle(Theme.tallow).padding(.vertical, 6)
                Text(me?.director == true ? "Every clock has stopped, and nobody can answer anything. Tap Carry on when everyone is ready." : "Every clock has stopped, and nothing can be answered for now. " + (v.director?.name ?? "The host") + " will carry on soon.")
                    .font(Theme.ui(tv ? 3.2 * vh : 18, fixed: tv)).foregroundStyle(Theme.tallow2).padding(.bottom, 12)
                if me?.director == true && !session.demo {
                    Button("Carry on") { session.act("pause", "off") }.btn(.fill, .big)
                    Spacer().frame(height: 10)
                    Button("Host tools") { session.tools = true }.btn(.ghost, .sm, fit: true)
                }
                // the same on every phone, so it gives nothing away: a Forsworn's chat is behind it, as at any other time
                if !tv && !session.demo && me != nil && Controls.role(v) {
                    Spacer().frame(height: 10)
                    Button("Your role") { session.toggleRole() }.btn(.ghost, .sm, fit: true)
                }
                // requests to come back in: the host's, and, once the host's phone has gone quiet, the host's own request
                // on everyone's (the server sends each phone only those it may answer)
                if !tv && !session.demo {
                    ForEach(session.rejoin) { r in RejoinCard(r: r) }.multilineTextAlignment(.leading).padding(.top, 18)
                    if session.hostGone, let v = session.view { TakeOverCard(v: v).multilineTextAlignment(.leading).padding(.top, 18) }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: tv ? vh * 140 : 420)
            .padding(24)
            .frame(maxWidth: .infinity)
    }
}

// the host's card: only the host's phone shows it (dirCard)
struct DirCard<Content: View>: View {
    @Environment(Session.self) private var session
    @ViewBuilder let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        if session.view?.me?.director == true { Card(.dir) { content } }
    }
}

// "Waiting for the host", with a line to think about (waitHost)
struct WaitHost: View {
    let v: Snapshot
    private static let lines = ["Watch who talks the most.", "Someone here swore the Oath and didn’t mean it.", "A quiet player is a careful player.", "Nobody here is as calm as they look.", "Who looked away just then?"]
    var body: some View {
        if v.me?.director != true {
            Waiting(who: v.director.map { $0.name + ", the host" } ?? "the host", line: WaitHost.lines[(v.round + v.phase.count) % WaitHost.lines.count])
        }
    }
}

struct Tally: View {
    let n: Int
    let of: Int
    let word: String
    var body: some View { Small("\(n) of \(of) \(word)").padding(.top, 10) }
}

// drawn to a picture (a Debug build's -render-all): no scrolling, the whole page at once
private struct RenderingKey: EnvironmentKey { static let defaultValue = false }
private struct RenderWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var rendering: Bool {
        get { self[RenderingKey.self] }
        set { self[RenderingKey.self] = newValue }
    }
    // the width a picture drawn offscreen is drawn at, for the layouts that change with it (the sidebar)
    var renderWidth: CGFloat {
        get { self[RenderWidthKey.self] }
        set { self[RenderWidthKey.self] = newValue }
    }
}
