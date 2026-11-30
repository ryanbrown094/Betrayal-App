import SwiftUI
import StoreKit

// What the start screen opens: a Table, and how (as a player, as a player joining with the name saved on this phone,
// as the host setting it up, as the host back on a new phone, or as the TV)
struct Target: Hashable {
    enum Start: Hashable { case play, named, create, back, bots, practice, tv }
    let room: String
    var start: Start = .play
    var pass: String? = nil
}

// The start screen's own screens, before a Table
enum Route: Hashable { case join, host, passes, tv, table(Target) }

// Apple's rating prompt: back on the start screen after a phone has seen a game through to its results, at most every
// two months (and Apple shows it no more than three times a year, whatever is asked)
enum Review {
    private static let finishedKey = "bt-finished", askedKey = "bt-review-asked"
    static func finished(_ room: String) {
        let d = UserDefaults.standard, seen = d.stringArray(forKey: finishedKey) ?? []
        if !seen.contains(room) { d.set(Array((seen + [room]).suffix(20)), forKey: finishedKey) }
    }
    static var due: Bool {
        let d = UserDefaults.standard
        return !(d.stringArray(forKey: finishedKey) ?? []).isEmpty && Date().timeIntervalSince1970 - d.double(forKey: askedKey) > 60 * 86400
    }
    static func asked() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: askedKey)
        UserDefaults.standard.removeObject(forKey: finishedKey) // the next ask waits for another finished game
    }
}

// The start screen: two choices, join a Table or host one, and the rest underneath (practice, the passes, how to play,
// the questions, setting up a TV). Joining takes a Table's code (typed, scanned or from a link) and a name; hosting opens
// a Table, free or with a pass. The same calls as the website's home page (site/index.html: open, go, subChoice); buying is the App Store's
// (Model/Shop.swift).
struct HomeView: View {
    @Environment(\.requestReview) private var requestReview
    @State private var path: [Route] = []
    @State private var scanning = false
    @State private var page: Page?
    @State private var intro: Intro?
    @AppStorage("bt-intro") private var introSeen = false
    private var shop: Shop { Shop.shared }
    private let model = AppModel.shared
    @State private var tableCode = ""
    @State private var playerName = UserDefaults.standard.string(forKey: "bt-name") ?? ""
    @State private var bookingCode = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var question: Question?
    @State private var recent = Recent.room
    @State private var width: CGFloat = 0
    @State private var pane: Route? // wide: what shows beside the sidebar (nothing chosen: the welcome)
    @Environment(\.openURL) private var openURL

    // the premise, before this phone's first game (then: the Table it was about to open), or from How to play
    struct Intro: Identifiable {
        let id = UUID()
        var then: (() -> Void)? = nil
    }

    enum Question {
        case regular(room: String, pass: String) // a pass whose last game is still open
        case test(room: String, pass: String)    // the master code's test Table
        case usePass(pass: String, host: Bool, until: Date?) // starting a game with a pass on the phone (a Night Pass's end, once begun)
        var title: String {
            switch self {
            case .regular: return "You have a game open"
            case .test: return "A test Table"
            case .usePass: return "Make tonight ad-free?"
            }
        }
        var message: String {
            switch self {
            case .regular: return "Do you want to carry on with it, or start a new one? Starting a new game closes the one that’s open."
            case .test: return "Play Modern with real phones, or against bots that play by themselves."
            case .usePass(_, let host, let until):
                if host { return "Your Host Pass makes this game ad-free for everyone, with every Trial." }
                if let until { return "Your Night Pass makes this game ad-free for everyone, with every Trial. Its 24 hours last until " + until.formatted(date: .omitted, time: .shortened) + "." }
                return "Your Night Pass makes tonight ad-free for everyone, with every Trial. If you use it, its 24 hours start now."
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            home
                .navigationDestination(for: Route.self) { r in
                    switch r {
                    case .join: screen { joinScreen }
                    case .host: screen { hostScreen }
                    case .passes: screen { passesScreen }
                    case .tv: screen { tvScreen }
                    case .table(let t): TableView(session: AppModel.shared.session(for: t))
                    }
                }
        }
        .onChange(of: path) { _, now in if now.isEmpty { recent = Recent.room } }
        .onAppear {
            shop.start(); follow(model.link); Task { await shop.refresh() }
            Updates.shared.check()
            Ads.shared.checkChoices()
            #if DEBUG
            if let r = Demo.screen, path.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { show(r) } } // beside the sidebar when wide
            #endif
        }
        .onChange(of: model.link) { _, room in follow(room) }
        .sheet(isPresented: $scanning) { ScanSheet { room in tableCode = room; joinTable() } }
        .sheet(item: $page) { p in PageView(page: p) { page = nil } }
        .sheet(item: Binding(get: { shop.bought }, set: { shop.bought = $0 })) { b in BoughtSheet(bought: b, open: openCode) }
        .fullScreenCover(item: $intro) { i in
            IntroView(ready: i.then == nil ? "Done" : "Let’s play") {
                introSeen = true
                intro = nil
                i.then?()
            }
        }
        .alert("Your pass", isPresented: Binding(get: { shop.problem != nil }, set: { if !$0 { shop.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(shop.problem ?? "") }
        .confirmationDialog(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible, presenting: question) { q in
            switch q {
            case .regular(let room, let pass):
                Button("Carry on") { Task { await go(room: room, pass: pass, test: false) } }
                Button("Start a new game", role: .destructive) { Task { await open(pass: pass, fresh: true) } }
            case .usePass(let pass, let host, _):
                Button(host ? "Use my Host Pass" : "Use my Night Pass") { Task { await open(pass: pass, fresh: false) } }
                Button("Start a free game instead") { Task { await open(pass: nil, fresh: false) } }
            case .test(let room, let pass):
                Button("Play Modern") { enter(Target(room: room, start: .create, pass: pass)) }
                Button("Play against bots") { enter(Target(room: room, start: .bots, pass: pass)) }
            }
        } message: { q in Text(q.message) }
        .alert("That didn’t work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    // a phone's height of start screen, or more if the words are large; wide (an iPad, the iPhone Duo open), the menu in
    // a sidebar and what it opens beside it
    private var home: some View {
        GeometryReader { g in
            if g.size.width >= Wide.from { wideHome(g.size) } else {
                ScrollView {
                    Column {
                        header(crest: g.size.height >= 700)
                        UpdateCard()
                        if let recent { tonight(recent) }
                        VStack(spacing: 12) {
                            Button("Join a game") { show(.join) }.btn(.fill, .big)
                            Button("Host a game") { show(.host) }.btn(.ghost, .big)
                        }
                        .padding(.bottom, 26)
                        menu(short: g.size.height < 700)
                        footer
                    }
                    .frame(minHeight: g.size.height)
                }
            }
        }
        .modifier(WidthReader(width: $width))
        .background(Backdrop())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: path.isEmpty) { _, home in // back on the start screen from a Table
            guard home, Review.due else { return }
            Task { try? await Task.sleep(for: .seconds(1.5)); Review.asked(); requestReview() } // once it has settled
        }
    }

    // joining, hosting, the passes and the TV: beside the sidebar when wide, else a page of their own
    private func show(_ r: Route) {
        if width >= Wide.from { withAnimation(.easeOut(duration: 0.2)) { pane = r } } else { path.append(r) }
    }

    private func wideHome(_ size: CGSize) -> some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Crest().frame(width: 44, height: 52).foregroundStyle(Theme.brass2)
                        Text("The Betrayal").font(Theme.disp(34)).foregroundStyle(Theme.brass2)
                    }
                    .padding(.bottom, 18)
                    UpdateCard()
                    if let recent { tonight(recent) }
                    VStack(spacing: 4) {
                        side("handshake", "Join a game", on: pane == .join) { show(.join) }
                        side("table", "Host a game", on: pane == .host) { show(.host) }
                        side("raven", busy ? "Opening…" : "Practice against bots") { if !busy { Task { await practise() } } }
                        side("key", "Your passes", on: pane == .passes) { show(.passes) }
                        side("eye", "Set up a TV", on: pane == .tv) { show(.tv) }
                        side("scroll", "How to play") { intro = Intro() }
                        side("candle", "FAQs") { page = .faq }
                    }
                    footer.padding(.top, 14)
                }
                .padding(.horizontal, 14).padding(.vertical, 20)
            }
            .scrollIndicators(.hidden)
            .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(10)
            .frame(width: Wide.sidebar(size.width))

            ScrollView {
                Column {
                    switch pane {
                    case .some(.join): Live { joinScreen }
                    case .some(.host): Live { hostScreen }
                    case .some(.passes): Live { passesScreen }
                    case .some(.tv): Live { tvScreen }
                    default:
                        header(crest: true)
                        VStack(spacing: 12) {
                            Button("Join a game") { show(.join) }.btn(.fill, .big)
                            Button("Host a game") { show(.host) }.btn(.ghost, .big)
                        }
                    }
                }
                .padding(.top, 24)
                .frame(minHeight: size.height - 60, alignment: pane == nil ? .center : .top)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // a sidebar row: the one showing beside it on a glass-lit band
    private func side(_ icon: String, _ title: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Icon(name: icon).frame(width: 22, height: 22).foregroundStyle(Theme.brass2)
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

    // joining, hosting and the passes: a page each, with the system's back button
    private func screen<C: View>(@ViewBuilder _ content: @escaping () -> C) -> some View {
        ScrollView { Column { Live(content: content) } }
            .scrollDismissesKeyboard(.interactively)
            .background(Backdrop())
            .toolbar(.visible, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
    }

    // a short phone (an iPhone SE) leaves the crest out, so the choices fit without scrolling
    private func header(crest: Bool) -> some View {
        VStack(spacing: 8) {
            if crest { Crest().frame(width: 76, height: 88).foregroundStyle(Theme.brass2) }
            Text("The Betrayal").font(Theme.disp(48)).foregroundStyle(Theme.brass2)
            Text("Everyone swore an oath. Not everyone meant it.").font(Theme.bookItalic(20)).foregroundStyle(Theme.tallow).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12).padding(.bottom, 28)
    }

    private func tonight(_ room: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow("tonight")
                Text("Table \(room)").font(Theme.book(22)).foregroundStyle(Theme.tallow)
            }
            Spacer(minLength: 0)
            Button("Back to the game") { enter(Target(room: room)) }.btn(.on, .sm, fit: true)
        }
        .padding(.vertical, 10).padding(.horizontal, 14)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.brass, lineWidth: 1))
        .padding(.bottom, 18)
    }

    // (a short phone's rows are a little lower, so the start screen still fits without scrolling)
    private func menu(short: Bool) -> some View {
        VStack(spacing: 0) {
            row("raven", busy ? "Opening…" : "Practice against bots", short: short) { if !busy { Task { await practise() } } }
            row("key", "Your passes", short: short) { show(.passes) }
            row("eye", "Set up a TV", short: short) { show(.tv) }
            row("scroll", "How to play", short: short) { intro = Intro() }
            row("candle", "FAQs", short: short) { page = .faq }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    private func row(_ icon: String, _ title: String, short: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Icon(name: icon).frame(width: 24, height: 24).foregroundStyle(Theme.brass2)
                Text(title).font(Theme.ui(18, .bold)).foregroundStyle(Theme.tallow)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.tallow2)
            }
            .frame(minHeight: short ? 42 : 50)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        Flow(spacing: 20, lineSpacing: 0, center: true) {
            link("Terms") { page = .terms }
            link("Privacy") { page = .privacy }
            link("Contact us") { openURL(URL(string: "mailto:" + Page.contact)!) }
            link("Report an ad") { openURL(Page.reportAd) }
            if Ads.shared.choicesNeeded { link("Ad choices") { Ads.shared.showChoices() } }
        }
        .padding(.top, 10)
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.ui(15)).foregroundStyle(Theme.tallow2).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // the Table's code and this player's name, together: one screen, then the Table
    private var joinScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            H1("Join a game")
            Sub("Type the Table code. It’s the six letters and numbers on the host’s phone or the TV. Or scan the QR code instead.")
            // each label just above its own field
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Label2("Table code")
                    Field(placeholder: "ABC123", text: $tableCode, code: true, submit: joinTable)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Label2("Your name")
                    Field(placeholder: "As the table knows you", text: $playerName, max: 14, submit: joinTable)
                }
                Button("Join", action: joinTable).btn(.fill, .big).padding(.top, 4)
                    .disabled(!Codes.isRoom(tableCode) || playerName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Scan a QR code") { scanning = true }.btn(.ghost)
            }
            Button("Setting up a TV instead?") { show(.tv) }.btn(.dark, .sm).padding(.top, 24)
        }
    }

    // an iPad or a spare phone as the TV, or the host's phone over AirPlay
    private var tvScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            H1("Set up a TV")
            Sub("A TV is optional, but it turns the game into a show. It shows the whole room who’s playing, the Trials, the votes and the reveals, with music. It never shows anyone’s secret role.")
            Label2("This screen as the TV")
            Small("Use an iPad or a spare phone. Connect it to the TV with a cable or AirPlay, or just stand it where everyone can see it. Then type the Table code from the host’s phone.")
            VStack(spacing: 10) {
                Field(placeholder: "ABC123", text: $tableCode, code: true, submit: watchTable)
                Button("Use this screen as the TV", action: watchTable).btn(.fill, .big).disabled(!Codes.isRoom(tableCode))
            }
            Label2("Or use the host’s phone").padding(.top, 26)
            Small("The host can AirPlay their phone to the TV. Open Control Centre and tap Screen Mirroring. While the game is open, the TV shows the game, not what’s on the host’s phone, so their role stays secret.")
        }
    }

    private var hostScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            H1("Host a game")
            Sub("This starts a new game, called a Table. You play too, with a secret role like everyone else. Your phone also has the buttons that move the game on. Everyone else joins on their own phone with the Table code. You need at least 8 players, and 8 to 16 is best. Once you start the game, the Table stays open for 48 hours.")
            Label2("Your name")
            Field(placeholder: "As the table knows you", text: $playerName, max: 14, submit: startGame)
            Spacer().frame(height: 10)
            Button(busy ? "Opening…" : shop.usable.isEmpty ? "Start a free game" : "Start a game", action: startGame).btn(.fill, .big)
                .disabled(busy || playerName.trimmingCharacters(in: .whitespaces).isEmpty)
            Small("A free game shows a banner ad at the bottom of each phone’s screen. Each phone also shows a short full-screen ad when the debate before each vote starts, at night once that player has chosen, and at the end. There are never ads during a Trial or a vote. A free game plays 8 of the 15 Trials. A pass takes the ads away for everyone at your Table and adds every Trial.").padding(.top, 10)
            YourCodes(open: openCode)
            Button(shop.codes.isEmpty ? "Make it ad-free with a pass" : "Buy or restore a pass") { show(.passes) }.btn(.ghost)
        }
    }

    private var passesScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            H1("Your passes")
            if shop.codes.isEmpty { Sub("You don’t have any passes on this phone yet. When you buy one, it appears here.") }
            YourCodes(open: openCode)
            BookCard(open: openCode, show: { page = $0 })
        }
    }

    // into a Table: the first time on this phone, the premise first (not for a TV, which plays no part)
    private func enter(_ t: Target) {
        if introSeen || t.start == .tv { path.append(.table(t)) }
        else { intro = Intro(then: { path.append(.table(t)) }) }
    }

    // a Table from a link (thebetrayal://join/CODE: the TV's QR code, read by the phone's own camera)
    private func follow(_ room: String?) {
        guard let room else { return }
        model.link = nil
        path = []
        tableCode = room
        joinTable()
    }

    // one person and the bots (the server's practice games)
    private func practise() async {
        busy = true
        defer { busy = false }
        do {
            let t = try await API.open(pass: nil, fresh: false, practice: true)
            enter(Target(room: t.room, start: .practice))
        } catch { problem = error.localizedDescription }
    }

    private func openCode(_ pass: String) {
        bookingCode = pass
        hostTable()
    }

    // with a name, straight in; without one (a scanned code, a link), the Table asks for it
    private func joinTable() {
        guard Codes.isRoom(tableCode) else { return }
        let room = tableCode, name = playerName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { UserDefaults.standard.set(name, forKey: "bt-name") }
        Task {
            if await API.mode(of: room) == .classic { problem = "This Table can’t be played in the app. Ask the host to start a new Table in the app."; return }
            enter(Target(room: room, start: name.isEmpty ? .play : .named))
        }
    }

    private func watchTable() {
        guard Codes.isRoom(tableCode) else { return }
        enter(Target(room: tableCode, start: .tv))
    }

    private func hostTable() {
        let pass = bookingCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pass.count >= 4, !busy else { return }
        Task { await open(pass: pass, fresh: false) }
    }

    // with a pass on the phone, the host is asked whether to use it tonight
    private func startGame() {
        let name = playerName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !busy else { return }
        UserDefaults.standard.set(name, forKey: "bt-name")
        if let p = shop.usable.first {
            let st = shop.status[p.pass]
            question = .usePass(pass: p.pass, host: p.sub == true, until: st?.state == "active" ? st?.until : nil)
        }
        else { Task { await open(pass: nil, fresh: false) } }
    }

    // a pass's code, or none for a free game
    private func open(pass: String?, fresh: Bool) async {
        busy = true
        defer { busy = false }
        do {
            let t = try await API.open(pass: pass, fresh: fresh)
            if let pass {
                if !t.test { shop.remember(pass) }
                if t.again { question = .regular(room: t.room, pass: pass); return }
            }
            await go(room: t.room, pass: pass, test: t.test)
            Task { await shop.refresh() }
        } catch { problem = error.localizedDescription }
    }

    // a Table plays Modern or Classic, chosen once; the app plays Modern, so a new Table is set up as Modern. The host's
    // own game with no place saved on this phone (a new phone): the pass takes back the host's seat
    private func go(room: String, pass: String?, test: Bool) async {
        switch await API.mode(of: room) {
        case .modern:
            if let pass, !test, UserDefaults.standard.string(forKey: Session.tokKey(room)) == nil { enter(Target(room: room, start: .back, pass: pass)) }
            else { enter(Target(room: room)) }
        case .classic: problem = "This Table can’t be played in the app. Ask the host to start a new Table in the app."
        case .unset: if test, let pass { question = .test(room: room, pass: pass) } else { enter(Target(room: room, start: .create, pass: pass)) }
        }
    }
}

// a pushed screen's words, drawn in a body of their own so that what they read from the shop (an @Observable) keeps them
// up to date
private struct Live<Content: View>: View {
    let content: () -> Content
    var body: some View { content() }
}

// The premise in five screens: before this phone's first game, and from How to play
struct IntroView: View {
    let ready: String // the last screen's button
    let done: () -> Void
    @State private var at: Int
    @State private var rules = false

    init(start: Int = 0, ready: String, done: @escaping () -> Void) {
        self.ready = ready
        self.done = done
        _at = State(initialValue: start)
    }

    private struct Step { let seals: [(BigSeal.Kind, String)]; let eyebrow: String; let title: String; let text: String }
    private static let steps = [
        Step(seals: [(.forsworn, "blade"), (.loyal, "candle")], eyebrow: "the oath", title: "Everyone swears an oath. Not everyone means it.",
             text: "A few of you are secretly **Forsworn**, the traitors, and they know who each other are. Everyone else is **Loyal**, and doesn’t know who anyone is. Your phone shows you your role. Keep it to yourself."),
        Step(seals: [(.loyal, "chalice")], eyebrow: "by day", title: "Play for the Purse",
             text: "Each round starts with a Trial, a party game on your phones, like a quiz, a guessing game or charades. Trials fill the **Purse**, a prize pot you all share. The winner usually gets **Sanctuary**, which keeps them safe from poison that night. The Forsworn play along, but quietly try to spoil things."),
        Step(seals: [(.steel, "scales")], eyebrow: "the reckoning", title: "Argue, accuse, vote",
             text: "At the **Reckoning**, you all argue for a few minutes about who might be Forsworn. Then everyone votes in secret. The player with the most votes is exiled. That means they’re out, and everyone sees if they were Forsworn or Loyal."),
        Step(seals: [(.forsworn, "moon")], eyebrow: "by night", title: "The Forsworn choose",
             text: "At night, the Forsworn secretly choose someone to poison, and that player is out. Everyone else taps a name too, so nobody can tell who’s choosing. Players who are out stay at the party as **Ghosts**, and keep watching."),
        Step(seals: [(.loyal, "crown")], eyebrow: "the end", title: "Who takes the Purse?",
             text: "The Loyal win if every Forsworn is gone by the end, and they share the Purse they built. If even one Forsworn is left, the Forsworn win and take what the Purse fell short of its target. Don’t worry about remembering it all. Your phone tells you what to do, and when."),
    ]

    var body: some View {
        let last = IntroView.steps.count - 1
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(ready == "Done" ? "Close" : "Skip", action: done).glassButton()
                    .opacity(ready != "Done" && at == last ? 0 : 1).disabled(ready != "Done" && at == last) // (the last page has Let’s play)
            }
            // (not a paged TabView: on an iPad it left the page blank)
            // each page the size of the space left between Skip and the dots (not the scroll view's, which takes its
            // height from them: the column would outgrow the screen)
            GeometryReader { g in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(IntroView.steps.indices, id: \.self) { i in step(IntroView.steps[i]).frame(width: g.size.width, height: g.size.height).id(i) }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: Binding(get: { at }, set: { if let i = $0 { at = i } }))
                    .onAppear { if at > 0 { proxy.scrollTo(at) } }
                }
            }
            HStack(spacing: 8) {
                ForEach(IntroView.steps.indices, id: \.self) { i in Circle().fill(i == at ? Theme.brass2 : Theme.edge).frame(width: 8, height: 8) }
            }
            .padding(.vertical, 18)
            .accessibilityHidden(true)
            Button(at < last ? "Next" : ready) { if at < last { withAnimation { at += 1 } } else { done() } }.btn(.fill, .big)
            Button("Read the full rules") { rules = true }.btn(.ghost, .sm).padding(.top, 10)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(Backdrop())
        .sheet(isPresented: $rules) { PageView(page: .rules) { rules = false } }
    }

    private func step(_ s: Step) -> some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        ForEach(s.seals.indices, id: \.self) { i in BigSeal(kind: s.seals[i].0, icon: s.seals[i].1).frame(width: 128, height: 128) }
                    }
                    .padding(.bottom, 24)
                    Eyebrow(s.eyebrow)
                    Text(s.title).font(Theme.book(32)).foregroundStyle(Theme.tallow)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
                    rich(s.text, size: 19).font(Theme.ui(19)).foregroundStyle(Theme.tallow2).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                // the seals and heading at the same height on every page, so they don't jump as you swipe
                .padding(.top, max(12, g.size.height * 0.1))
                .frame(maxWidth: .infinity, minHeight: g.size.height, alignment: .top)
            }
        }
    }
}

// a pass's code: OATH-XXXX-XXXX, typed any way
struct BookingField: View {
    @Binding var text: String
    let submit: () -> Void
    var body: some View {
        TextField("", text: $text, prompt: Text("OATH-XXXX-XXXX").foregroundColor(Theme.tallow2.opacity(0.45)))
            .font(Theme.ui(24, .bold)).tracking(2).multilineTextAlignment(.center)
            .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.asciiCapable)
            .submitLabel(.go).onSubmit(submit)
            .foregroundStyle(Theme.tallow).tint(Theme.brass2)
            .padding(.horizontal, 12).frame(minHeight: 58)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.edge, lineWidth: 1))
            .onChange(of: text) { _, v in
                let clean = String(v.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(24))
                if clean != v { text = clean }
            }
    }
}
