#if DEBUG
import SwiftUI

// A Debug build can show the game without a server, for the CI's screenshots (.github/workflows/ios-native.yml):
//   -tour NAME,NAME…   those moments one after another in one launch, for the CI's pictures (a launch for each is
//                      what takes the time on its Macs): each, once drawn, writes Documents/tour/ready ("N NAME"), and
//                      the next comes only when the CI writes N to Documents/tour/next, having photographed it
//                      (ci/shots.sh): never on its own, or a slow picture (the Duo's take 17 seconds) leaves it behind
//   -demo NAME [-tv]   one moment of Fixtures.json (tools/fixtures.mjs), as that phone saw it, or as the TV did;
//                      NAME+free shows it as a free game in the app (the Trials a pass would add, listed)
//   -render-all        every moment, phone and TV, drawn to Documents/shots/*.png, then Documents/shots/done
//   -render-store      the App Store's moments at its sizes (iPhone 6.9", 1320 × 2868; iPhone Duo, 2007 × 2853; the TV
//                      as an iPad 13", 2752 × 2064) to Documents/store/*.png, then Documents/store/done (store/compose.py
//                      adds the captions, and makes the 6.3" set from the 6.9")
//   -art               every drawing, for comparing with the website's
//   -play ROOM TOKEN   a Table as the player that token belongs to (with -server URL, the CI's local Worker)
//   -watch ROOM        a Table as its TV (with -server URL)
//   -twin              with -play, the phone as if AirPlayed to a TV: the TV's session for its Table, with its sound,
//                      drawn at 1920 × 1080 in a corner (for a simulator without a second display)
//   -heartbeat         with -play, Documents/heartbeat touched from the main thread twice a second (the CI's watchdog
//                      samples the main thread when it goes stale)
//   -shop [-nosaved]   the start screen with the passes priced as in Store.storekit, and two saved codes (or none:
//                      App Review's screenshot of the passes)
//   -screen NAME       the start screen's own screens (join, host, passes, tv), with or without -shop
//   -intro [N]         the premise, at its Nth screen (from 0)
//   -page NAME         How to play, the questions, the terms or the privacy notice (rules, faq, terms, privacy)
//   -bought            the sheet after a purchase
enum Demo {
    static let screen: Route? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return nil }
        return ["join": Route.join, "host": .host, "passes": .passes, "tv": .tv][args[i + 1]]
    }()

    static let fixtures: [String: JSON] = {
        guard let url = Bundle.main.url(forResource: "Fixtures", withExtension: "json"), let d = try? Data(contentsOf: url), let j = try? JSON(data: d) else { return [:] }
        return j.object
    }()

    @MainActor static let launch: AnyView? = {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-art") { return AnyView(ArtSheet()) }
        if args.contains("-render-all") { return AnyView(RenderAll()) }
        if args.contains("-render-store") { return AnyView(RenderStore()) }
        if args.contains("-shop") || args.contains("-bought") {
            Shop.shared.show(night: .init(id: Shop.nightID, price: "£4.99", period: nil, product: nil),
                             host: .init(id: Shop.hostID, price: "£19.99", period: "a year", product: nil))
            if args.contains("-nosaved") { for c in SavedCodes.all { SavedCodes.remove(c.pass) } } // a run before may have saved some
            else {
                SavedCodes.add("OATH-K7QM-2XRD", sub: false)
                SavedCodes.add("OATH-H4WN-P9TC", sub: true)
            }
            Shop.shared.reload()
            if args.contains("-bought") { return AnyView(BoughtSheet(bought: .init(pass: "OATH-K7QM-2XRD", sub: false), open: { _ in })) }
            return AnyView(HomeView())
        }
        if let i = args.firstIndex(of: "-page"), i + 1 < args.count, let p = Page(rawValue: args[i + 1]) { return AnyView(PageView(page: p)) }
        if let i = args.firstIndex(of: "-intro") { return AnyView(IntroView(start: i + 1 < args.count ? Int(args[i + 1]) ?? 0 : 0, ready: "Let’s play") {}) }
        if let i = args.firstIndex(of: "-play"), i + 2 < args.count {
            let room = args[i + 1]
            UserDefaults.standard.set(args[i + 2], forKey: Session.tokKey(room))
            if args.contains("-heartbeat") { heartbeat() }
            let twin = args.contains("-twin")
            if twin { Task { @MainActor in AppModel.shared.externalConnected = true } }
            return AnyView(NavigationStack { TableView(session: AppModel.shared.session(for: Target(room: room))) }
                .overlay(alignment: .bottomTrailing) { if twin { Twin() } })
        }
        if let i = args.firstIndex(of: "-watch"), i + 1 < args.count {
            return AnyView(NavigationStack { TableView(session: AppModel.shared.session(for: Target(room: args[i + 1], start: .tv))) })
        }
        if let i = args.firstIndex(of: "-tour"), i + 1 < args.count { return AnyView(Tour(names: args[i + 1].split(separator: ",").map(String.init))) }
        if let i = args.firstIndex(of: "-demo"), i + 1 < args.count, let s = session(args[i + 1], tv: args.contains("-tv")) {
            return AnyView(TableView(session: s))
        }
        return nil
    }()

    private static func heartbeat() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("heartbeat")
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in try? Data().write(to: url) }
        RunLoop.main.add(t, forMode: .common)
    }

    @MainActor static func session(_ name: String, tv: Bool) -> Session? {
        let free = name.hasSuffix("+free"), key = free ? String(name.dropLast(5)) : name
        guard let f = fixtures[key] else { return nil }
        var j = tv || f["phone"].isNull ? f["tv"] : f["phone"]
        if free, case .object(var o) = j {
            o["locked"] = .array(["Memory Wall", "What Changed?", "Snap", "Rock Paper Scissors Royale", "The Statue", "Hum It", "Draw It"].map { .string($0) })
            j = .object(o)
        }
        guard let v = Snapshot(j) else { return nil }
        let s = Session(room: f["code"].string ?? "K7Q2XM", screen: tv || f["phone"].isNull ? .tv : .play)
        let peek = f["peekList"].isNull ? nil : f["peekList"].array.map { Peek(name: $0["name"].string ?? "?", role: $0["role"].string, alive: $0["alive"].bool ?? true) }
        let rejoin = f["rejoin"].array.map { Rejoin(id: $0["id"].string ?? "", name: $0["name"].string ?? "?") }
        s.show(v, rejoin: rejoin, away: f["away"].strings, peek: peek, tools: f["tools"].bool ?? false, rolePeek: f["peek"].bool ?? false)
        s.myRole = f["myRole"].int ?? 0
        if f["offerOpen"].bool == true { s.offerOpen = "o\(v.round)" } // recruiting: the offer opened, past its veil
        return s
    }
}

// -tour: the moments one after another, each a Table of its own, as -demo shows one. One run of them for the app, not
// one for each window: the iPhone Duo gives the app a window on each of its screens, and two runs answered each
// other's "next" and raced ahead of the pictures.
@MainActor @Observable private final class TourRun {
    static let shared = TourRun()
    private(set) var at = 0
    private(set) var session: Session?
    @ObservationIgnored private var started = false
    private static let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("tour")

    func start(_ names: [String]) {
        if started { return }
        started = true
        Task { await run(names) }
    }

    private func run(_ names: [String]) async {
        let fm = FileManager.default, ready = TourRun.dir.appendingPathComponent("ready"), next = TourRun.dir.appendingPathComponent("next")
        try? fm.removeItem(at: TourRun.dir)
        try? fm.createDirectory(at: TourRun.dir, withIntermediateDirectories: true)
        for (n, name) in names.enumerated() {
            at = n
            session = Demo.session(name, tv: false)
            try? await Task.sleep(for: .milliseconds(n == 0 ? 2500 : 1500)) // drawn, and its fade-in over
            try? Data("\(n) \(name)".utf8).write(to: ready, options: .atomic)
            // until the CI says it has this one (for two minutes at most, if it's gone)
            for _ in 0..<1200 {
                if let said = try? String(contentsOf: next, encoding: .utf8), said.trimmingCharacters(in: .whitespacesAndNewlines) == "\(n)" { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        try? Data("ok".utf8).write(to: TourRun.dir.appendingPathComponent("done"), options: .atomic)
    }
}

private struct Tour: View {
    let names: [String]
    private var run: TourRun { TourRun.shared }
    var body: some View {
        ZStack {
            Backdrop()
            if let s = run.session { TableView(session: s).id(run.at) }
        }
        .onAppear { run.start(names) }
    }
}

// every moment drawn to a picture: the phone at 390 points wide, the TV at 1280 × 720
private struct RenderAll: View {
    @State private var done = 0
    var body: some View {
        ZStack {
            Backdrop()
            Text("Rendering \(done) of \(Demo.fixtures.count)…").font(Theme.ui(18)).foregroundStyle(Theme.tallow)
        }
        .task { await render() }
    }

    @MainActor private func render() async {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in Demo.fixtures.keys.sorted() + ["lobby-host+free"] {
            if let s = Demo.session(name, tv: false), !s.isTV {
                let r = ImageRenderer(content: PhonePicture(session: s))
                r.proposedSize = ProposedViewSize(width: 390, height: nil)
                r.scale = 1.5
                if let png = r.uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("phone-" + name + ".png")) }
            }
            if let s = Demo.session(name, tv: true) {
                let r = ImageRenderer(content: TVView().environment(s).environment(\.rendering, true).frame(width: 1280, height: 720))
                r.scale = 1
                if let png = r.uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("tv-" + name + ".png")) }
            }
            done += 1
            await Task.yield()
        }
        try? Data("ok".utf8).write(to: dir.appendingPathComponent("done"))
    }
}

// the App Store's pictures: the phone at 440 × 956 points at 3×, the TV at 1376 × 1032 points at 2×
private struct RenderStore: View {
    static let phone = ["oath", "roles-forsworn", "likely-open", "vote-mine", "night-forsworn-picked", "end-winner"]
    static let tv = ["lobby-host", "quiz-open", "talk", "reveal-exiled", "dawn-revealed", "end-host"]
    var body: some View {
        ZStack { Backdrop(); Text("Rendering the store’s pictures…").font(Theme.ui(18)).foregroundStyle(Theme.tallow) }
            .task { await render() }
    }
    @MainActor private func render() async {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("store")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, name) in RenderStore.phone.enumerated() {
            guard let s = Demo.session(name, tv: false) else { continue }
            let r = ImageRenderer(content: PlayView().environment(s).environment(\.rendering, true)
                .frame(width: 440, height: 956, alignment: .top).clipped().background(Backdrop()))
            r.scale = 3
            if let png = r.uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("phone-\(i + 1)-" + name + ".png")) }
            await Task.yield()
        }
        // the iPhone Duo, open: 669 × 951 points, the Table's sidebar beside the screen, as it draws there
        for (i, name) in RenderStore.phone.enumerated() {
            guard let s = Demo.session(name, tv: false) else { continue }
            let r = ImageRenderer(content: PlayView().environment(s).environment(\.rendering, true).environment(\.renderWidth, 669)
                .frame(width: 669, height: 951, alignment: .top).clipped().background(Backdrop()))
            r.scale = 3
            if let png = r.uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("duo-\(i + 1)-" + name + ".png")) }
            await Task.yield()
        }
        for (i, name) in RenderStore.tv.enumerated() {
            guard let s = Demo.session(name, tv: true) else { continue }
            let r = ImageRenderer(content: TVView().environment(s).environment(\.rendering, true).frame(width: 1376, height: 1032))
            r.scale = 2
            if let png = r.uiImage?.pngData() { try? png.write(to: dir.appendingPathComponent("tv-\(i + 1)-" + name + ".png")) }
            await Task.yield()
        }
        try? Data("ok".utf8).write(to: dir.appendingPathComponent("done"))
    }
}

private struct PhonePicture: View {
    let session: Session
    var body: some View {
        PlayView()
            .environment(session)
            .environment(\.rendering, true)
            .frame(width: 390)
            .background(Backdrop())
    }
}

// every icon, the seals and the crest, for setting beside the website's (src/art.js)
private struct ArtSheet: View {
    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 18) {
                Crest().frame(width: 120, height: 140).foregroundStyle(Theme.brass2)
                Columns(6, spacing: 12) {
                    ForEach(Art.icons.keys.sorted(), id: \.self) { n in
                        VStack(spacing: 4) { Icon(name: n).frame(width: 44, height: 44); Text(n).font(Theme.ui(11)) }.foregroundStyle(Theme.brass2)
                    }
                }
                HStack(spacing: 10) {
                    ForEach(["#e3b53c", "#4f93dc", "#e87a45", "#37b87f", "#b06ae0", "#e5436f"], id: \.self) { c in Seal(name: "Annie", color: c).frame(width: 52, height: 52) }
                }
                HStack(spacing: 14) {
                    BigSeal(kind: .forsworn, icon: "blade").frame(width: 100, height: 100)
                    BigSeal(kind: .loyal, icon: "candle").frame(width: 100, height: 100)
                    BigSeal(kind: .steel, icon: "scales").frame(width: 100, height: 100)
                }
                Text("The Betrayal").font(Theme.disp(44)).foregroundStyle(Theme.brass2)
                Text("IM Fell · the Reckoning").font(Theme.book(26)).foregroundStyle(Theme.tallow)
                Text("ALEGREYA SANS SC · Alegreya Sans").font(Theme.ui(18)).foregroundStyle(Theme.tallow2)
            }
            .padding(16)
        }
    }
}

// -twin's TV: what a second display would show, laid out at 1080p and shrunk into the corner
private struct Twin: View {
    private let model = AppModel.shared
    var body: some View {
        if let tv = model.externalTV {
            TVView(external: true).environment(tv).id(tv.room)
                .frame(width: 1920, height: 1080).scaleEffect(0.18, anchor: .bottomTrailing)
                .allowsHitTesting(false)
        }
    }
}
#endif
