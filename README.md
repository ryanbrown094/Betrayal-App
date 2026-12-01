# The Betrayal for iPhone (native)

A native iPhone and iPad app for **Modern**: everyone plays on their own phone, against the same game server and API as
the website. Nothing in it is a web view.

**The server is another repo:** [ryanbrown094/Betrayal-Website](https://github.com/ryanbrown094/Betrayal-Website), the Cloudflare Worker
that runs thebetrayal.co.uk (its `HANDOVER.md` explains it, §4.8 and §6.2a for the app). Paths below such as
`worker/src/modern.js` or `src/modern-ui.js` are in that repo. The tools here expect a clone of it beside this one
(`../Betrayal-Website`), or its path in `SERVER`.

Every screen of the server repo's `src/modern-ui.js` is redrawn in SwiftUI, with the palette and type of
`src/modern.css`, the art of `src/art.js` and the music of `src/audio.js`. It stands on its own: booking, joining, the TV, How to play, the terms and the privacy notice
are all in the app, so it needs the game server (the Worker's API) but none of the website's pages. Classic isn't in it.

## Run it

You need a Mac with Xcode 16 or later.

1. Clone this repo (Xcode → Integrate → Clone, `https://github.com/ryanbrown094/Betrayal-App.git`) and open
   `TheBetrayal.xcodeproj`.
2. Pick an iPhone simulator at the top of the window and press **Run** (⌘R).

**On your own iPhone:** plug it in (or pair it over Wi-Fi), choose it at the top of the window, then in the target's
**Signing & Capabilities** tab choose your **Team**. Your Apple ID works as a free personal team: the app runs on your
phone for 7 days at a time. TestFlight and the App Store need the Apple Developer Program. The bundle identifier is
`uk.co.thebetrayal.app` (the old web-view app, since removed from the server repo, used the same one, so this replaces
it on a phone).

**To test on your own:** **Practice against bots** on the start screen: one person and the bots, who play every part,
Trials included. It's also how Apple's reviewer plays a whole game.

**Buying, from Xcode:** the shared scheme runs the app with `Store.storekit` (Xcode's StoreKit testing: test prices,
Apple's test purchase sheet, no money). The real server refuses those purchases ("only work on a development server")
and the app says so. To get a code from one, run the Worker locally (in the server repo) with
`npx wrangler dev --var APPSTORE_LOCAL:1` and
launch the app with `-server http://<your Mac's address>:8787` (Edit Scheme → Run → Arguments). To try real sandbox
purchases (TestFlight, or a sandbox tester), set the scheme's StoreKit Configuration to None; that needs the products set
up in App Store Connect (the server repo's HANDOVER §6.2a).

## What it does

- **The start screen** (`UI/HomeView.swift`): two choices, **Join a game** and **Host a game**, then Practice against
  bots, Your passes, How to play (the premise in five screens, which a phone also sees before its first game) and FAQs.
  Join a Table with its code, by scanning the TV's QR code (`UI/Scanner.swift`)
  or from a `thebetrayal://join/CODE` link; use the device as a Table's TV; start your own Table, free or with a pass. It
  makes the website's calls (`POST /api/games`, then `GET /api/g/CODE/m`), offers "carry on or start a new game" to a
  pass whose game is still open and the test choice to the master passcode, and refuses a Table already set up for Classic.
- **Free games and passes** (the server repo's `worker/src/tiers.js`, HANDOVER §4.8): with no code the app starts a
  free game, with ads between rounds and the base Trials; a **Night Pass** (consumable) makes every game started in its
  24 hours ad-free with every Trial, and the **Host Pass** (yearly subscription) every game while it's paid. The app's
  codes are a pool of their own (every call to `/api/games` says `app: true`): website codes don't open Tables here.
  Pass codes stay out of sight: **Your passes** lists each by name and state and the app uses it itself. There's no way
  to type a code in: only purchases in the app unlock anything (App Review 3.1.1; promotions use Apple's offer codes).
  **Practice against
  bots** opens a practice game (`practice: true`): the bots play every part and the Trials that need people in the
  room are left out.
  Every response from an app-made Table carries its tier (`room.tier`), which `Model/Session.swift` keeps as `tier`.
- **Ads in free games** (`Media/Ads.swift`), with Google's AdMob SDK (`GoogleMobileAds` through Swift Package Manager,
  13.11 or later in 13.x; Google's consent library comes with it). The SDK starts only at a free game, after Google's
  consent form and Apple's tracking question. A banner sits at the foot of a free game's screens all game (the large
  size in the lobby, the smaller one once the game starts); an interstitial may show as each Reckoning's debate starts
  (the table is talking, not tapping), at each night once that phone's choice is in (a Ghost's at once, the Forsworn's
  once they agree), and on the results, on the host's phone too but never the TV, with no gap or cap beyond the
  server's limits (from the first round; `ADS_ENABLED=0` on the server turns ads off). Each is loaded beforehand while
  nobody is tapping (the day, a break, the debate, the reveal, the dawn: a load keeps the phone busy for a few seconds),
  one try a quiet phase; an ad that hasn't loaded by its moment, or whose moment has passed, is skipped. Between Trials, a
  player's phone says "The host can remove ads for everyone tonight." **Ad choices** on the start screen reopens
  Google's form where the law asks for it.
  - **AdMob's IDs** are in `Info.plist`: the app ID (`GADApplicationIdentifier`) and the units (`BTAdBanner`,
    `BTAdInterstitial`). Only Release builds
    (TestFlight, the App Store) use the real units: a Debug build always shows Google's test ads, as AdMob's rules
    require while developing. Google's consent form is the GDPR message in AdMob's Privacy & messaging (none shows
    until one is published there), and `SKAdNetworkItems` holds Google's list of SKAdNetwork identifiers.
- **Offers to the host** (`UI/Offers.swift`, all their limits in one place): in a free game's lobby once three have
  joined (instead of the host's banner, until waved away); a strip at the Reckoning's debate in rounds 2 and 4 on the host's phone,
  with a matching corner card on the TV that has nothing to tap; and the Host Pass on the host's results. Players are
  never offered anything. Each ad and offer seen or tapped, and each purchase started, is counted by the server
  (`/api/app/event`; the server repo's HANDOVER §4.8 has the figures and the weekly host conversion).
- **Buying passes** (`Model/Shop.swift`, `UI/ShopView.swift`): Apple's in-app purchase, at the App Store's price. Each
  purchase goes to `POST /api/appstore/claim`, which checks it with Apple and returns its code (the server repo's
  HANDOVER §6.2a); only then does the app finish the purchase, so a code is never lost to a dropped connection
  (unfinished purchases are claimed again at the next launch). Passes bought, or used, are kept on the phone under
  **Your passes**, with what each can do now (`POST /api/app/codes`: ready, ad-free until a time, used, lapsed).
  **Restore purchases** brings a Host Pass to a new phone; **Manage subscription** is Apple's own sheet.
- **How to play, the terms and the privacy notice** (`UI/Pages.swift`): the website's pages rewritten for the app (Apple
  takes the payments, codes are kept on the phone, the camera reads QR codes). Change them with the website's
  (`site/pages/rules.html`, `terms.html`, `privacy.html` in the server repo).
- **The game** (`UI/PhoneView.swift`, `PhonePhases.swift`, `PhoneTrial.swift`, `Tools.swift`): every phase, every
  Trial, the host's tools (with the three checks before **Show me the roles**), pause, rejoin requests and last words,
  in the voice of the server repo's HANDOVER §5.9 (full, short sentences, each game name explained where a player
  first meets it; the app words its own screens, and the Trials' rules come from the server). As on the website: the lobby's code, QR code and **Share the code** on every phone; the host told
  whose phone has been quiet a minute (the reply's `away`), with **Take out**; a phone that lost its place in the lobby
  offered its own name back (`reclaim`); a one-tap rating at the end, then one question they can skip (`RateCard` in `UI/PhonePhases.swift`: "What did you love most?" for a 4 or 5, "What should we change?" for 1 to 3, up to 280 characters, **Send** or **Skip**, sent as `m/act {a: "comment", v}`, an empty `v` for Skip; the view's `me.commented`, `Model/Snapshot.swift`, says it's done; the server repo's HANDOVER §4.5); and **Report a problem** (the host's Tools, the
  foot of the lobby and the end), sent to `/api/report` with this device's recent log. The top bar floats over the
  screen as it scrolls and the host's moves at its foot, in Liquid Glass from iOS 26 (`UI/Glass.swift`; the system's
  thin material before, a flat fill drawn offscreen); Your role is in the top bar, the same on every phone. From 540
  points wide (an iPad, the iPhone Duo open; not its 466-point cover) the start screen's menu is a sidebar, and in a game the Table's sidebar
  (`TableSidebar`) sits beside the screen, holding what the top bar holds on a phone (back, the player, the Table and
  Purse, Your role, the host's Pause and Tools) and who's still in, this player's holdings and the host's moves.
  `Model/Session.swift` does what the page's `poll`, `send`, `doJoin` and `doCreate` do: it polls
  `GET /api/g/CODE/m` about once a second (faster during Snap, slower in the background, and every 5 then 15 seconds
  after two quiet minutes with nothing owed and no clock running, back at once on a change or a tap), with the screen's
  fingerprint (`&t=`, the reply's `tag`) so an unchanged screen costs a few bytes; sends taps to `m/act` (something typed
  waits for a tap still on its way, and stays in its field until it has gone); and keeps the phone's token under the
  page's own storage name (`bt-m-CODE`). A host on a new phone with the Table's pass (**Carry on** on the start screen)
  takes back their seat through `m/create` once the old phone has been quiet 20 seconds. The host sees when the Table
  closes (`room.expires`: 48 hours after the start) in the lobby and Tools, with a warning under six hours (a finished game's Table closes two hours after anyone last tapped anything, unless they play again: the server's HANDOVER §4.5; every screen then says it has closed); **Back to the
  game** lasts until then.
- **Recruiting** (the server repo's HANDOVER §5.2: the Whisper and the Last Offer, a twist): the server leaves it out of
  an app's Table unless the app asks, and this one does (`recruit: true` in `m/create`, `Model/Session.swift`). On a
  recruiting night only the Forsworn's phones say so (`me.recruit`: they choose one of the Loyal, and see the answer).
  The chosen player's phone shows the usual night, with a still veil under the names ("Hold your phone close") that opens
  on the offer (`me.offer`, `OfferCard` in `UI/PhonePhases.swift`): Accept or Refuse, once, with the clock, and the
  answer after. It buzzes once when the offer arrives. A recruit's role turns Forsworn at the night's end, and every
  screen follows the view's role. Your role lists the Forsworn's offers (`me.offers`) and who joined when (`me.joined`,
  allies' `joined`); a dawn with nobody poisoned says only that (`dawn.unsure`); the end's who-was-who says who
  "joined the Forsworn on night N".
- **The talking time:** in the lobby the host chooses Short, Normal or Long talk before each vote (`opts.talk`). How to
  play (`UI/Pages.swift`) explains both, as the website's rules do.
- **The update prompt** (`Updates` in `Model/Shop.swift`, `UpdateCard` in `UI/ShopView.swift`): on the start screen and
  in a Table's lobby, each phone asks the App Store for its newest version
  (`itunes.apple.com/lookup?bundleId=uk.co.thebetrayal.app`, kept four hours, nothing shown offline) and, if this one
  is older than it, asks the player to update so their game matches everyone else's, with **Update** (the App Store
  page) and **Not now**.
- **The TV** (`UI/TVView.swift`): the TV page's every screen, sized to the screen as the page sizes it in `vh` and `vw`.
  Its QR code is `thebetrayal://join/CODE`: an iPhone's Camera opens the app at that Table. Guests need the app (there's
  no Android version); the app's scanner also reads the website TV's codes.
  - **On a TV:** AirPlay the phone to a TV (or use a cable). The app gives the second display a scene of its own
    (`ExternalDisplay` in `App/TheBetrayalApp.swift`) showing the TV of the Table the phone is at, with the music. It
    never mirrors the phone, so a player's role can't reach the TV.
  - **On an iPad or a spare phone:** under **Set up a TV** on the start screen, type the Table code and choose **Use
    this screen as the TV**.
    The narrator and sound buttons are in its bottom-left corner, as on the website.
- **Device logs and crashes** (`Model/Trail.swift`): each phone and TV sends what happened on it to its Table's log on
  the server (`POST /api/g/CODE/events`, as the website's browsers do): what it is (model, iOS, app version, host,
  player or TV), whose phone, each screen, each action sent (never anything typed), ads, offers, purchases, connection
  trouble, going to the background, errors (everything the app shows a player as a problem) and crashes (MetricKit, on
  the next launch, to the Table the device was last at). Each device is a random number at each Table. `/admin` → a
  room → **What the devices saw** lists every device and shows one device's log or all; errors and crashes also reach
  the **Errors** tab with the Table's code.
- **What the website can't do on an iPhone, the app does:** it taps the phone when something needs its player, taps
  the host's when a step only they can move on comes up by itself and again a minute later (`hostWait` in
  `Model/Logic.swift`), and hard ten seconds before a clock closes on an unanswered question (the page's `navigator.vibrate`, which iPhones
  ignore); it keeps the screen awake at a Table while its player owes an answer, a clock is running on their screen,
  something changed in the last two minutes, or it's giving a TV its picture (a TV screen always).
- **The model** (`Model/`) reads the server's views leniently: a field that's missing, or of another type, reads as
  nothing rather than failing the screen, so the server can add fields without breaking the app.

## Where the look comes from

| | made from | by |
|---|---|---|
| fonts (`Resources/Fonts`) | `worker/public/fonts`, latin and latin-ext joined; Grenze Gotisch fixed at 400 and 600 | `tools/fonts.py` |
| icons, seals, crest | the SVG in `src/art.js`, kept as text and drawn natively | `UI/Art.swift` reads the path data |
| music and sounds (`Resources/Sound`) | the synthesiser in `src/audio.js`, rendered in headless Chromium: each scene a seamless 16-bar loop, each sound effect the Modern page plays | `node tools/sounds.mjs` |
| colours, sizes, spacing | `src/modern.css` | by hand, in `UI/Theme.swift` and `UI/Components.swift` |
| app icon | the seal, as the server repo's `tools/brand/make_seal.py` renders the web icons | |

After changing `src/art.js`'s drawings, copy them into `UI/Art.swift`. After changing `src/audio.js`, run the server
repo's `./build.sh` and then, here, `node tools/sounds.mjs`.

## When the game changes

The app shows what the server sends, so most rule changes need no app change. A new screen, a new kind of Trial item
or new words on the page do: change `src/modern-ui.js`, then the matching view here, and run
`node tools/fixtures.mjs > TheBetrayal/Debug/Fixtures.json` here so the checks below see the new moment. The checks
warn when the server's rules engine no longer plays the recorded game.

## Checks

`.github/workflows/ios.yml` runs on one of GitHub's Macs, on its Xcode 27 image (`runs-on: xcode-27`, the iPhone
Duo's and iPhone 18's simulators), on every push that changes more than Markdown (or by hand,
with options to play the whole game, to choose the server repo's branch, and to run instead the QA games, `qa`: a
whole game hosted on a small iPhone, one as a guest on a large one with bigger text, and a stress game on an iPad TV;
or `airplay`: a practice game with the TV on a second display, watched for a hang):

1. `ci/main.swift` builds the model with `swiftc` and reads every moment of `Debug/Fixtures.json` (a whole game
   recorded from the real rules engine by `tools/fixtures.mjs`), and every drawing.
2. It builds the app (Debug and Release) and runs it in the iPhone simulator: the start screen, the art (`-art`), the
   start screen's join, host and passes screens with made-up prices and saved codes (`-shop -screen passes`), the sheet
   after a purchase (`-bought`), the premise's five screens (`-intro 0`), the four pages (`-page rules`), two dozen recorded moments as the phone shows them (`-tour NAME,…`: one launch
   steps through them, each photographed once it's drawn; `-demo NAME` shows one), and every moment as
   phone and TV drawn offscreen (`-render-all`, which can't draw text fields or glass). Meanwhile, each on a Mac of its
   own, the iPhone Duo closed, as it boots (the cover, 466 × 678 points, its status bar down one side), and an iPad Pro
   (the sidebars): the start screen's screens and two dozen moments. The game against bots (step 3) and the Release build have Macs
   too, and a last job gathers the pictures (a run is about a quarter of an hour). A shot still on the launch screen is taken again 12
   seconds later, and a warning says if it's still blank; `ci/shots.sh` has the ways of photographing, `ci/device.py`
   picks the simulators. The Duo's inner screen can't be had on the CI's image (opening it takes
   Simulator's menu, and the image has no Simulator app). The App Store's pictures: the phone's are the app's own screens
   on the big iPhone (`-demo NAME`); the Duo's (669 × 951 points, with the sidebar) and the TV's are drawn offscreen
   (`-render-store`); `store/compose.py` captions them (see `store/listing.md`). `ci/main.swift` also checks which Table a scanned code or link opens.
3. It checks out the server repo, starts its Worker (`wrangler dev`, with a test master passcode), and `ci/drive.py`
   plays a game against
   bots as the host while the app shows the host's phone (`-server URL -play ROOM TOKEN`), photographing each new screen.
   Pushes play the first round; a run by hand can play the whole game.

**The server repo is private,** so step 3 (and the fixtures check) needs a token, made once:

1. GitHub → your picture → **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate
   new token**. Repository access: **Only select repositories → ryanbrown094/Betrayal-Website**. Permissions: **Contents:
   Read-only**. Pick an expiry, generate it and copy it.
2. This repo → **Settings → Secrets and variables → Actions → New repository secret**: name `SERVER_REPO_TOKEN`, the
   token as its value.

Without it, the run builds and photographs the app but skips the game against bots.

The pictures are the run's `ios-native-screens` artifact and, as one commit, the ref `refs/screens/ios-native` (not a
branch, so nothing deploys it): `git fetch origin refs/screens/ios-native && git show FETCH_HEAD --stat`. A run takes
about ten minutes. This repo is public, so its runs cost nothing; while it was private, Mac minutes counted ten times
against the account's Actions allowance, and the month's ran out.

The Debug build's launch arguments (`Debug/Demo.swift`) are compiled out of Release, and `Fixtures.json` is left out of
the Release bundle.

## Releasing

A new version goes to App Review from GitHub, without a Mac or App Store Connect's website, through the App Store
Connect API (`ci/asc.py`) and the key in the `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` secrets (an Admin team key):

1. In a pull request: the new version number in the project (`MARKETING_VERSION`, for both configurations), its
   What's New in `store/whats-new.txt`, and, if they've changed, App Review's notes (`store/review-notes.txt`) and the
   screenshots (`python3 store/compose.py` from the CI's pictures, into `store/screenshots/`). Merge it.
2. Actions → **Release to the App Store** → Run workflow on `main`. It builds with the next build number App Store
   Connect hasn't seen (never bumped by hand), uploads, waits for Apple to process the build, then makes the version
   (live as soon as App Review approves it; with **on_approval** off, released by hand), sets What's New, the build
   and the notes, and with **screenshots** sends `store/screenshots/` into the sets of their sizes. With **submit**,
   it submits the version, with any pass versions waiting to go (a changed price or wording: the new In-App Purchase,
   subscription and group versions), together in one review submission; without it, look the version over in App Store
   Connect, then Actions → **App Store Connect** → `submit` (or submit on the website).
3. Once App Review approves it, it goes live (with **on_approval** off, release it in App Store Connect).

Actions → **App Store Connect** runs one task by hand: `check` (only reads: the app's versions, and each pass's
versions, wording, price and territories), `adstxt` (where AdMob looks for `app-ads.txt`), `analytics` (Apple's
reports: impressions, page views and downloads by source), `promo` (`store/listing.md`'s promotional text, live without
a new version), `pages` (the custom product pages in `store/custom-pages.json`: each a copy of the live page with its
own promotional text and keywords, which must be among the live version's), `event` (the In-App Event in
`store/event.json`, with its pictures in `store/event/`), `screenshots`, `prepare`, `submit-preview` (what would go,
only reads) or `submit` (a version, passes, custom pages and events that are ready; pages and events can go while a
version is with App Review). A release's `prepare` also sends the description, keywords and promotional text from
`store/listing.md`. **Upload to App Store Connect** only builds and uploads. App Privacy, age rating and the reply to a message
from App Review have no API, and stay on the website.

## Not checked yet

- The TV over AirPlay: the CI's simulator can't show a second display, so it has only been tried by hand, on the
  owner's iPhone (builds 2 to 4).
- Buying: the StoreKit code has only been built, never run against the App Store. The server's half is tested with
  Apple stubbed (`node qa/appstore.mjs`) and with an Xcode-style purchase on `wrangler dev`. Before release: a sandbox
  purchase of each product through TestFlight, a restore on a second device, and a sandbox refund.
- The QR scanner and the `thebetrayal://` link need a real iPhone (the simulator has no camera).
- App Store review: passes are sold only in the app, and the website's codes don't open Tables in it, so the app never
  depends on anything bought elsewhere.
