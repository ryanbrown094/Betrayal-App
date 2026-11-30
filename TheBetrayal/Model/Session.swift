import Foundation
import Observation

// One Table, as one phone (or the TV) takes part: it joins, polls what it may see, and sends taps. The same steps as
// src/modern-ui.js (api, take, poll, send, doJoin, doCreate), with the token kept on the phone like the page's
// localStorage, under the same name.
@MainActor @Observable
final class Session {
    enum Screen: Equatable { case join, create(test: Bool), choose, wait, nogame, play, tv }
    struct Toast: Equatable { let text: String; let error: Bool }
    // a question before a tap that can't be taken back (the page's confirm() and prompt())
    struct Ask: Identifiable {
        let id = UUID()
        let title: String
        var message: String? = nil
        var yes = "Yes"
        var typed = false // the answer must be typed (the host's last resort)
        let then: (String) -> Void
    }

    let room: String
    var screen: Screen
    private(set) var view: Snapshot?
    private(set) var rejoin: [Rejoin] = []
    private(set) var hostGone = false // the host's phone has been quiet for two minutes: this phone may take over as host
    private(set) var away: [String] = [] // the host's phone only: players whose phone has been quiet a minute (they'd hold every clock)
    private(set) var reclaim: String?    // joining in the lobby: this name is taken by a phone gone quiet, which may be this person's own
    var reporting = false                // Report a problem is open
    private(set) var tier = Tier.full // read from every response
    var peekList: [Peek]?
    var tools = false
    var myRole = 0 // Your role: 0 shut, 1 its veil, 2 open
    var ask: Ask?
    var toast: Toast?
    private(set) var online = true
    private(set) var busy = false
    private(set) var classic = false
    var pass: String?           // the booking code, for the host setting the Table up
    var returning = false       // the host back on a new phone: the booking code takes back their seat (the server's m/create)
    @ObservationIgnored private var triedBack = false
    var practice = false        // a practice game being set up: one person and the bots
    @ObservationIgnored var useSavedName = false // join or set up with the name saved on this phone (typed on the start screen), not ask for it
    var rolePeek = false        // the role card is showing (the veil was tapped)
    var offerOpen = ""          // recruiting: the night ("o" and the round) whose offer this player has opened (offerOpen in modern-ui.js)
    var background = false      // the app is in the background: poll slowly
    private(set) var freshKey = "" // the screen's key: a new one fades the screen in
    private(set) var token: String?
    // when the Table closes (the room's expires, the server's milliseconds). Before the host starts the game it's
    // waiting: it then closes `hours` after the start, and expires is only how long it waits for that.
    private(set) var closes: Double?
    private(set) var waiting = false
    private(set) var hours: Double = 48

    @ObservationIgnored private var off: Double = 0 // the server's clock minus this phone's, in milliseconds
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var beat: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var buzzed = ""
    @ObservationIgnored private var buzzEnd: Double = 0
    @ObservationIgnored private var cueKey = ""
    @ObservationIgnored private var tickKey = ""
    @ObservationIgnored private var adKeys: Set<String> = [] // the breaks this phone has had its chance of an ad at
    @ObservationIgnored var demo = false // a Debug build showing a recorded moment: no polling, no sound
    @ObservationIgnored private var whoKey = "" // who this device is at the Table, as last logged (Trail)
    // the host's nudges (nudgeHost in modern-ui.js): what waits on their tap, since when, and when this phone last sent one
    @ObservationIgnored private var hostKey = ""
    @ObservationIgnored private var hostAt: Double = 0
    @ObservationIgnored private var nudged = false
    @ObservationIgnored private var tapAt: Double = 0
    // the screen's fingerprint, as the last full reply gave it (the poll's &t=), and the game's version it stands for,
    // which a "nothing new" reply moves on
    @ObservationIgnored private var tag = ""
    @ObservationIgnored private var ver = 0
    // when this phone last saw something change or its player tapped (this phone's own clock): after two quiet minutes
    // with nothing owed, it polls more slowly and lets the screen sleep
    @ObservationIgnored private var stirred = Date().timeIntervalSince1970 * 1000
    @ObservationIgnored private var awake = false

    var isTV: Bool { screen == .tv }

    init(room: String, screen: Screen? = nil, pass: String? = nil) {
        self.room = room
        self.pass = pass
        let tok = UserDefaults.standard.string(forKey: Session.tokKey(room))
        token = tok
        if let screen { self.screen = screen }
        else if UserDefaults.standard.string(forKey: Session.reqKey(room)) != nil && tok == nil { self.screen = .wait }
        else { self.screen = tok != nil ? .play : .join }
    }

    nonisolated static func tokKey(_ room: String) -> String { "bt-m-" + room }
    nonisolated static func reqKey(_ room: String) -> String { "bt-mreq-" + room }

    // ---- the clocks: the server's time, and the game's, which stands still while the host has paused
    func now() -> Double { Date().timeIntervalSince1970 * 1000 + off }
    func gameNow() -> Double { view?.paused ?? now() }
    func secondsLeft(_ end: Double?) -> Int { max(0, Int(ceil(((end ?? 0) - gameNow()) / 1000))) }

    // ---- starting and stopping
    func start() {
        guard !demo else { return }
        Trail.shared.open(room, tv: isTV)
        if returning, token == nil, !triedBack {
            triedBack = true
            Task { await comeBack() }
        } else if useSavedName, token == nil, let name = UserDefaults.standard.string(forKey: "bt-name"), !name.isEmpty {
            useSavedName = false
            if screen == .join { Task { await join(name: name) } }
            else if screen == .create(test: false) { Task { await create(name: name) } }
        }
        if loop == nil {
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.poll()
                    // in short steps, so a tap or a return to the screen cuts a slow wait short
                    var slept = 0.0
                    while !Task.isCancelled {
                        let wait = self.pollWait()
                        if slept >= wait { break }
                        let step = min(wait - slept, 1.2)
                        try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                        slept += step
                    }
                }
            }
        }
        if beat == nil {
            beat = Task { [weak self] in
                while !Task.isCancelled {
                    self?.heartbeat()
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
    }

    func stop() {
        loop?.cancel(); loop = nil
        beat?.cancel(); beat = nil
        awake = false // (the Table's screen lets it sleep as it goes)
        if !demo { Trail.shared.flush(room) }
    }

    // how long until the next poll: fast in Snap, slower in the background, and through a long quiet wait (two minutes
    // with nothing new and nothing owed) every 5 seconds, then after ten minutes every 15. The TV never slows.
    private func pollWait() -> Double {
        let it = view?.trial?.item
        if it?.k == "snap" && it?.stage == "open" { return 0.35 }
        var wait = 1.2
        if !isTV, view != nil, !wanted {
            let quiet = Date().timeIntervalSince1970 * 1000 - stirred
            if quiet > 600_000 { wait = 15 } else if quiet > 120_000 { wait = 5 }
        }
        return background ? max(wait, 4) : wait
    }

    // something changed, or the player tapped or came back to the app: polling at full speed again
    func stir() { stirred = Date().timeIntervalSince1970 * 1000 }

    // whether this player is wanted now: something they owe (an answer, a vote, their role to see, their turn, a Ghost's
    // question), a clock running on their screen, or a change in the last two minutes. The screen stays awake only then.
    // (Not a step waiting on the host's tap, nor a Trial's introduction: either can wait all night.)
    var wanted: Bool {
        guard let v = view, let me = v.me, !me.left else { return false }
        let need = v.needsMe
        if (!need.isEmpty && !need.hasPrefix("trial")) || v.owedEnd != nil { return true }
        if let it = v.trial?.item, it.ghostPlay, it.stage == "open", it.mine == nil { return true }
        if v.paused == nil, let end = v.mainClock(tv: false), end > now() { return true }
        return Date().timeIntervalSince1970 * 1000 - stirred < 120_000
    }

    // ---- when the Table closes, for the host
    private var closeTime: String? {
        guard let c = closes else { return nil }
        let d = Date(timeIntervalSince1970: c / 1000)
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " at " + d.formatted(date: .omitted, time: .shortened)
    }
    var closing: String? {
        if waiting { return "Once you start the game, this Table stays open for " + Words.plural(max(1, Int(hours.rounded())), "hour") + ". Then it closes, and nobody can play on it." }
        guard let t = closeTime else { return nil }
        return "This Table stays open until " + t + ". Then it closes, and nobody can play on it."
    }
    // under six hours left
    var closingSoon: String? {
        guard !waiting, let c = closes, let t = closeTime else { return nil }
        let left = c - now()
        guard left > 0, left < 6 * 3_600_000 else { return nil }
        let h = Int(left / 3_600_000)
        return (h >= 1 ? "This Table closes in about " + Words.plural(h, "hour") : "This Table closes in less than an hour") + ", at " + t + ". Finish the game before then. After that, nobody can play on it."
    }

    // a Debug build's recorded moment (tools/fixtures.mjs), shown without a server
    func show(_ v: Snapshot, rejoin: [Rejoin] = [], away: [String] = [], peek: [Peek]? = nil, tools: Bool = false, rolePeek: Bool = false) {
        demo = true
        view = v
        off = v.now - Date().timeIntervalSince1970 * 1000
        freshKey = v.screenKey
        self.rejoin = rejoin
        self.away = away
        peekList = peek
        self.tools = tools
        self.rolePeek = rolePeek
    }

    // ---- talking to the server
    func poll() async {
        guard [.play, .tv, .wait].contains(screen) else { return }
        do {
            if screen == .wait {
                let r = try await API.room(room, "m/join", body: ["req": UserDefaults.standard.string(forKey: Session.reqKey(room)) ?? ""])
                if let t = r.json["tok"].string { setToken(t); UserDefaults.standard.removeObject(forKey: Session.reqKey(room)); screen = .play }
                else if r.json["gone"].bool == true { UserDefaults.standard.removeObject(forKey: Session.reqKey(room)); screen = .join; say(r.error ?? "The host didn’t let you back in.", error: true) }
            } else {
                let q = "m?v=" + (view != nil ? String(ver) : "") + "&me=" + (view?.me?.id ?? "") + (view != nil && !tag.isEmpty ? "&t=" + tag : "")
                let r = try await API.room(room, q, token: isTV ? nil : token)
                if r.json["none"].bool == true {
                    classic = r.json["classic"].bool == true
                    view = nil
                    if !isTV { screen = .nogame }
                } else { take(r.json) }
            }
            if !online { Trail.shared.log(room, "net", "reached the server again") }
            online = true
        } catch {
            if online { Trail.shared.log(room, "net", "can’t reach the server") }
            online = false
        }
    }

    private func take(_ j: JSON) {
        let local = Date().timeIntervalSince1970 * 1000
        if let n = j["now"].double { off = n - local }
        if let v = Snapshot(j["view"]) {
            if let me = v.me, !demo, !isTV {
                let key = me.id + (me.director ? " · host" : "")
                if key != whoKey { whoKey = key; Trail.shared.role(room, me.director ? "host" : "player"); Trail.shared.log(room, "who", "player " + key) }
            }
            // a place the Table no longer knows (taken out in the lobby, a new game without them, let back in on another
            // phone): the name screen, not "Connecting…" for ever
            if !isTV && !demo && token != nil && v.me == nil {
                clearToken(); view = nil; screen = .join
                return say("You’re no longer at this Table. Type your name to join it again.", error: true)
            }
            stir() // (a full view comes only when something this phone sees has changed: otherwise the tag says "nothing new")
            view = v; off = v.now - local; ver = v.ver; tag = j["tag"].string ?? ""; changed()
            if v.phase == "end", v.me != nil, !demo, !isTV { Review.finished(room) } // the rating prompt waits for this
        }
        else if j["same"].bool == true, let n = j["ver"].int { ver = max(ver, n) } // nothing new for this phone, though the game moved on
        if let t = Tier(j["room"]["tier"]), t != tier { tier = t }
        let rm = j["room"]
        if !rm.isNull && !isTV {
            let e = rm["expires"].double, w = rm["waiting"].bool == true, h = rm["hours"].double ?? 48
            if w != waiting { waiting = w }
            if h != hours { hours = h }
            if e != closes { closes = e; if let e, token != nil, !demo { Recent.remember(room, until: e / 1000) } } // Back to the game, until it closes
        }
        if tier.tier == "free", tier.ads?.enabled == true, !isTV, !demo { Ads.shared.prepare() }
        hostGone = j["hostGone"].bool == true && !isTV && !demo
        if !isTV && !demo { away = j["away"].strings } // with every reply, "nothing new" included
        if !j["rejoin"].isNull { rejoin = j["rejoin"].array.compactMap { r in r["id"].string.map { Rejoin(id: $0, name: r["name"].string ?? "?") } } }
        else if !j["view"].isNull { rejoin = [] }
        if !j["peek"].isNull { peekList = j["peek"].array.map { Peek(name: $0["name"].string ?? "?", role: $0["role"].string, alive: $0["alive"].bool ?? false) } }
    }

    // a tap: dropped while another action is on its way, so a double tap isn't sent twice
    func send(_ a: [String: Any]) {
        guard !busy, !demo else { return }
        busy = true
        Task { await deliver(a) }
    }

    // something typed (the Forsworn's chat, an answer, last words): it waits for an action already on its way rather than
    // being dropped, and says whether it went, so the words can stay in their field until they have
    @discardableResult
    func post(_ a: [String: Any]) async -> Bool {
        guard !demo else { return false }
        var waited = 0
        while busy && waited < 100 { try? await Task.sleep(nanoseconds: 100_000_000); waited += 1 }
        guard !busy else { say("That didn’t send. Try again.", error: true); return false }
        busy = true
        return await deliver(a)
    }

    // (busy is set by the caller)
    @discardableResult
    private func deliver(_ a: [String: Any]) async -> Bool {
        defer { busy = false }
        tapAt = now(); stir()
        Trail.shared.log(room, "act", a["a"] as? String ?? "?") // the action's name, never what was typed
        do {
            let r = try await API.room(room, "m/act", body: a, token: token)
            if r.json["lost"].bool == true {
                clearToken(); screen = .join
                say("This phone lost its place. Type your name to ask the host to let you back in.", error: true)
                return false
            }
            take(r.json)
            if let e = r.error { say(e, error: true); return false }
            return r.ok
        } catch { say("Can’t reach the game. Check you’re online.", error: true); return false }
    }

    // the host uses a pass on this free game (the server's m/upgrade): no ads for anyone, and every Trial from the next
    // one on. Returns the server's reason when it can't.
    func upgrade(_ pass: String) async -> String? {
        guard !demo else { return nil }
        do {
            let r = try await API.room(room, "m/upgrade", body: ["pass": pass], token: token)
            guard r.ok else { return r.error ?? "That didn’t work. Try again." }
            take(r.json)
            Shop.shared.remember(pass)
            Task { await Shop.shared.refresh() }
            return nil
        } catch { return "Can’t reach the game. Check you’re online." }
    }

    func act(_ a: String, _ v: Any? = nil) {
        var body: [String: Any] = ["a": a]
        if let v { body["v"] = v }
        send(body)
    }

    func confirm(_ title: String, yes: String = "Yes", then: @escaping () -> Void) {
        ask = Ask(title: title, yes: yes) { _ in then() }
    }

    // mine: this is the person whose name it is, on another phone (the lobby only: the server offers it as reclaim)
    func join(name: String, mine: Bool = false) async {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return say("Type your name.", error: true) }
        say("Joining…")
        do {
            var body: [String: Any] = ["name": name]
            if mine { body["reclaim"] = true }
            let r = try await API.room(room, "m/join", body: body)
            reclaim = r.error != nil ? r.json["reclaim"].string : nil
            if r.json["none"].bool == true {
                if r.json["classic"].bool == true { classic = true; return say("This Table is set up for a different kind of game, so it can’t be played in the app. Ask the host to start a new Table in the app instead.", error: true) }
                return say("This Table hasn’t been set up yet. The host needs to open it first.", error: true)
            }
            if let t = r.json["tok"].string { setToken(t); take(r.json); screen = .play; toast = nil; start(); return }
            if let q = r.json["req"].string { UserDefaults.standard.set(q, forKey: Session.reqKey(room)); screen = .wait; toast = nil; start(); return }
            say(r.status == 404 ? "There’s no Table with that code." : r.error ?? "That didn’t work.", error: true)
        } catch { say("Can’t reach the game. Check you’re online.", error: true) }
    }

    func create(name: String, bots: Int? = nil) async {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return say("Type your name.", error: true) }
        say("Opening…")
        // recruit: this app shows the Whisper and the Last Offer, so its games may have them (the server leaves them out
        // of an app's Table unless it's asked)
        var body: [String: Any] = ["name": name, "pass": pass ?? "", "recruit": true]
        if let bots { body["test"] = true; body["bots"] = bots }
        do {
            let r = try await API.room(room, "m/create", body: body)
            if let t = r.json["tok"].string { setToken(t); take(r.json); screen = .play; toast = nil; start(); return }
            // the host coming back, while their old phone is still in the game: they close it there and try again
            if r.json["busy"].bool == true && token == nil {
                return say("Your game is still open on another phone. Close the app on that phone, wait half a minute, then tap Carry on as host again.", error: true)
            }
            if r.json["mode"].string == "modern" {
                screen = token != nil ? .play : .join
                if token == nil { say(r.error ?? "This Table is already set up. Join it with your name.", error: true) } else { start() }
                return
            }
            say(r.error ?? "That didn’t work.", error: true)
        } catch { say("Can’t reach the server. Check you’re online.", error: true) }
    }

    // the host on a new phone, with the booking code and no place saved: the server gives back the booker's own seat once
    // the old phone has been quiet for 20 seconds (m/create). The name is only asked for if there's none on this phone.
    func comeBack() async {
        let saved = UserDefaults.standard.string(forKey: "bt-name") ?? ""
        await create(name: saved.trimmingCharacters(in: .whitespaces).isEmpty ? "Host" : saved)
    }

    func say(_ text: String, error: Bool = false) {
        if error && !demo { Trail.shared.log(room, "error", text) } // every problem this phone shows its player
        toast = text.isEmpty ? nil : Toast(text: text, error: error)
        toastTask?.cancel()
        guard !text.isEmpty else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func letIn(_ r: Rejoin, _ yes: Bool) {
        rejoin.removeAll { $0.id == r.id }
        send(["a": yes ? "letin" : "keepout", "v": r.id])
    }

    private func setToken(_ t: String) {
        token = t
        UserDefaults.standard.set(t, forKey: Session.tokKey(room))
        Recent.remember(room, until: closes.map { $0 / 1000 })
    }

    private func clearToken() {
        token = nil
        UserDefaults.standard.removeObject(forKey: Session.tokKey(room))
    }

    // ---- what a change of screen sets off: the fade, a buzz for this player, the TV's sound
    private func changed() {
        guard let v = view else { return }
        if v.screenKey != freshKey {
            freshKey = v.screenKey; if v.phase != "roles" { rolePeek = false }
            if !demo {
                var what = v.phase
                if let t = v.trial { what += " · " + t.key + " " + t.stage; if let it = t.item { what += " " + it.stage } }
                Trail.shared.log(room, "view", what + " · round \(v.round) · v\(v.ver)")
            }
        }
        if !isTV {
            let k = v.needsMe
            if !k.isEmpty && k != buzzed { if !buzzed.isEmpty || k != "roles" { Feedback.buzz() }; buzzed = k }
        }
        if Sound.shared.follows(self) {
            Sound.shared.scene(v.scene)
            if v.cueKey != cueKey { cueKey = v.cueKey; Sound.shared.cue(v.cueSound) }
        }
        adMoment(v)
    }

    // a free game's full-page ads, on every player's phone, the host's included (never the TV): as each Reckoning's
    // debate starts (its clock runs on, but the table is talking, not tapping), at each night once this phone's choice
    // is in (a Ghost's at once, the Forsworn's once they agree), and the results once they've been seen. Each is loaded
    // beforehand while nobody is tapping, one try a quiet phase (a load that finds no ad isn't retried every poll), and
    // skipped if it isn't ready or its moment has passed.
    private func adMoment(_ v: Snapshot) {
        guard !demo, !isTV, tier.tier == "free", let limits = tier.ads, limits.enabled, let me = v.me else { return }
        if v.phase == "lobby" { adKeys.removeAll() } // a new game at the same Table has its own breaks
        let load = "load \(v.phase) \(v.round)"
        if ["day", "break", "talk", "reveal", "dawn"].contains(v.phase), !adKeys.contains(load), Ads.shared.preload() { adKeys.insert(load) }
        let chosen = v.phase == "night" && (!me.alive || (v.night?.done == true && !me.split))
        let key = v.round > limits.afterRound && v.phase == "talk" ? "talk \(v.round)"
            : v.round > limits.afterRound && chosen ? "night \(v.round)"
            : v.phase == "end" ? "end" : ""
        guard !key.isEmpty, !adKeys.contains(key) else { return }
        adKeys.insert(key)
        let phase = v.phase
        Task {
            try? await Task.sleep(for: .seconds(phase == "end" ? 8 : 1.5))
            // (not over an offer that reached this phone meanwhile, still unanswered)
            let offered = view?.me?.offer.map { $0.answer == nil } ?? false
            if view?.phase == phase && view?.paused == nil && !offered { Ads.shared.interstitial(room: room, limits: limits, placement: phase == "end" ? "P3" : phase == "talk" ? "P2" : "P7") }
        }
    }

    // Report a problem: what went wrong, with this device's recent log; the server keeps the Table for its replay.
    // Returns the report's reference, or why it didn't send.
    func report(what: String, expected: String, email: String) async -> (id: String?, error: String?) {
        let w = what.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return (nil, "Tell us what went wrong first.") }
        Trail.shared.log(room, "report", "sent a report")
        Trail.shared.flush(room)
        var body: [String: Any] = ["room": room, "what": w, "snap": ""]
        body["device"] = Trail.device(room)
        body["host"] = view?.me?.director == true
        body["build"] = Trail.build + " app"
        body["ua"] = "TheBetrayal/" + Trail.build + " · " + Trail.model
        body["url"] = isTV ? "app TV" : "app"
        body["expected"] = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        body["email"] = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = view { body["phase"] = v.phase + " · round \(v.round)"; body["ver"] = v.ver }
        body["crumbs"] = Trail.shared.recent(room)
        do {
            let r = try await API.call("/api/report", body: body)
            guard r.ok, let id = r.json["id"].string else { return (nil, (r.error ?? "It didn’t send") + ". Check the connection and try again.") }
            return (id, nil)
        } catch { return (nil, "It didn’t send. Check the connection and try again.") }
    }

    // the host's phone is tapped when a step only they can move on comes up by itself (not straight after their own tap),
    // and once more if it's still waiting a minute later
    private func nudgeHost(_ v: Snapshot) {
        let k = v.hostWait(at: gameNow()), t = now()
        if k != hostKey { hostKey = k; hostAt = t; nudged = false; if !k.isEmpty && t - tapAt > 3000 { Feedback.buzz() }; return }
        if !k.isEmpty && !nudged && t - hostAt > 60000 { nudged = true; Feedback.buzz() }
    }

    private func heartbeat() {
        // a player's screen stays awake only while they're wanted, or while it gives a TV its picture (AirPlay or a
        // cable, which a locked phone would stop); the TV's always does (TableView)
        if !isTV && !demo, (wanted || AppModel.shared.externalConnected) != awake { awake.toggle(); Feedback.keepAwake(awake) }
        guard let v = view else { return }
        if !isTV && !demo { nudgeHost(v) }
        if !isTV, let e = v.owedEnd {
            let r = Int(ceil((e - now()) / 1000))
            if r > 0 && r <= 10 && buzzEnd != e { buzzEnd = e; Feedback.late() }
        }
        if Sound.shared.follows(self), v.paused == nil, let end = v.mainClock(tv: isTV) {
            let r = Int(ceil((end - now()) / 1000)), k = "\(end):\(r)"
            if r > 0 && r <= 5 && k != tickKey { tickKey = k; Sound.shared.cue(["alarm"]) }
            else if r == 0 && tickKey != "\(end)" { tickKey = "\(end)"; Sound.shared.cue(["chime"]) }
        }
    }
}

// The Table this phone played last, so the start screen can offer "Back to the game" until it closes (the room's
// expires, kept fresh each time the Table is reached; 48 hours from the first join if it was never heard)
enum Recent {
    private static let roomKey = "recent.room", atKey = "recent.at", untilKey = "recent.until"
    static var room: String? {
        let d = UserDefaults.standard, now = Date().timeIntervalSince1970, until = d.double(forKey: untilKey)
        guard let r = d.string(forKey: roomKey), until > 0 ? now < until : now - d.double(forKey: atKey) < 48 * 3600,
              d.string(forKey: Session.tokKey(r)) != nil else { return nil }
        return r
    }
    // until: when the Table closes, in seconds since 1970
    static func remember(_ room: String, until: Double? = nil) {
        let d = UserDefaults.standard
        if d.string(forKey: roomKey) != room { d.set(Date().timeIntervalSince1970, forKey: atKey); d.removeObject(forKey: untilKey) }
        d.set(room, forKey: roomKey)
        if let until { d.set(until, forKey: untilKey) }
    }
}
