# TruckRoute — session handoff

Verified live against GitHub and the local checkout on **2026-10-05**.

## What this is

An iOS app (SwiftUI + SwiftData + MapKit, iOS 17+) for a one-truck operation: enter the week's loads, get them ordered into a route with real drive times and arrival times, and see what each load actually pays per mile. Built from scratch in this repo with the owner, one request at a time.

**"Dead simple" is the owner's stated goal** and has decided several scope calls. ELD, multi-driver, accounts and a backend are deliberately excluded — see README "Scope". Don't add them unasked. (Invoicing, IFTA miles and iCloud sync were on that list until the owner asked for them on 2026-12-14; see the update at the end.)

## Four things that will bite you immediately

**1. The repo was renamed: `HelloWorld` → `TruckRoute`.**
- The local working dir is still `/home/user/HelloWorld`. That's fine — leave it.
- The git remote URL reverts to the old `HelloWorld` URL when the session re-provisions. GitHub redirects, so it's cosmetic.
- **The GitHub MCP tools are scoped by repo name** and reject `TruckRoute` with "Access denied: repository not configured for this session". Fix: `add_repo` with owner `N0FunAllowed`, repo `TruckRoute`. Don't re-clone; the existing checkout is a valid clone of the renamed repo.

**2. There is no Xcode in this environment. You cannot build or run tests locally.**
CI on a macOS runner (Xcode 16.4, iOS 18.5 simulator) is the *only* verification that exists. Workflow: push, wait ~4–11 min, read the runs. Every push produces **two** runs on the same SHA (push event + pull_request event) — check both. This has caught real bugs inspection missed. Don't claim anything compiles or passes until CI says so.

**3. The repo's `CLAUDE.md` says Claude is a reviewer, not an implementer.**
It arrived via an unrelated merge (PR #3, an "AI dev router") partway through, and declares a planner → Codex → reviewer stack with `never_auto_merge: true`. The app code on PR #9 predates it and was written directly by Claude at the owner's explicit direction; the conflict is flagged in the PR body. **Practical upshot: do not merge anything.** The owner asked once, I declined with the reason, and they accepted. Human-approved merges only.

**4. Xcode project quirks**
- Uses `PBXFileSystemSynchronizedRootGroup`, so **new `.swift` files under `TruckRoute/` and `TruckRouteTests/` are picked up automatically** — no `project.pbxproj` editing.
- Swift 5 language mode (not 6), so strict-concurrency errors aren't in play. That also means `@MainActor` violations fail silently rather than at compile time — see the SE-0338 bug below.
- A new stored property on a SwiftData `@Model` needs an **inline default on the property itself** (not just in `init`), or lightweight migration of existing rows breaks.

## Update, 2026-12-08: it has now been run, and it's on TestFlight

- **First simulator run** (iPhone 18 Pro, iOS 27): addresses with Apple Maps confirmation, home base, adding and editing loads, planning (map, ordered stops, times, deadhead, $/mi, totals), the PDF route sheet (paginated), and re-saving a $1,200 rate under a German locale all work.
- **It found two bugs, both fixed with tests:** the first plan after adding a load called itself stale (the fingerprint hashed temporary SwiftData IDs; `d720ffb`), and turning on a delivery window for a load whose pickup had passed gave a zero-length window with no error (`9ba7550`). Also fixed: a failed replan hid the stale warning, and `run.sh` launched the old bundle ID (`66fa2fc`).
- **TestFlight:** the app is "TruckRoute Dispatch". Builds 3 and 4 were uploaded on 2026-12-08 with the App Store Connect API key in `~/Documents/iOS Apps/API/` (not Xcode's account, whose login had expired). The "Internal Testing" group does **not** pick up new builds by itself: add each one after it finishes processing.
- **Still undecided:** in a German region, amounts show as "1.200 €". The app formats money in the phone's local currency; for a US operation that's only right if the phone is set to the US.

59 tests now.

## Where things stand

**Branch:** `claude/trucking-app-routing-prompt-5ckvae` · **PR #9** · base `master`
**CI:** **53 tests, 0 failures**, plus a Release build for arm64 device
**Default branch is `master`, not `main`** — worth knowing before anyone goes looking for it.

PR #9 is the whole app. It has had **two independent reviews**; the second one's fixes landed via PR #10 (merged into this branch 2026-09-28), and five of the six decisions it left open were closed on 2026-10-05 in the TestFlight-readiness round. What it is still waiting on:

1. **An independent review of the PR #10 fixes and the 2026-10-05 round.** Neither has had one. The session that reviewed #9 also wrote the #10 fixes.
2. **Simulator/device QA.** Still never done — see below. This is the one that matters.
3. **One open design decision**, the unknown-schedule asymmetry (below).

### Review history

- [Review 5201662045](https://github.com/N0FunAllowed/TruckRoute/pull/9#pullrequestreview-5201662045) (2026-09-14, against `2660ad3`) — two scheduling blockers: the past-midnight day reset, and an unmeasured leg scheduled as zero travel time. Both fixed in `caaf0d2`.
- [Review 5331164661](https://github.com/N0FunAllowed/TruckRoute/pull/9#pullrequestreview-5331164661) (2026-09-27, against `caaf0d2`) — a fresh Claude session that read every Swift file on the branch. Confirmed the first review's blockers fixed, and found eight more issues. All eight are fixed on the branch now via PR #10. Note its own caveat: same model family as the author, so a human or different-model pass still adds something.

### What PR #10 fixed (6 commits, 12 new tests, 32 → 44)

- **High — a new day still reset to 08:00 even when the previous day's work ran past it** (`eabe5ad`). `caaf0d2` fixed this *within* a day but not at a day boundary: a drop-off window opening Tuesday 14:00 kept the truck there, yet Tuesday's first pickup still scheduled from 08:00 — the truck in two places, and a pickup it will miss reported on time. Now `clock = max(dayStart, clock)`. Because a stop can now be scheduled on a later day than the one it's listed under, the route row shows the weekday when the two differ.
- **High — editing an existing load couldn't change its pickup or drop-off** (`272e2f1`). `loadExisting` ran from `onAppear`, which re-fires when a pushed view pops, so returning from `PlacePicker` reloaded the stored load over the new pick and every other unsaved edit. New loads were unaffected, which made it easy to miss. Found by reading, from documented SwiftUI behaviour — not reproduced on a simulator.
- **Medium — the rate was corrupted on save in comma-decimal locales** (`272e2f1`). Pre-filled in the locale's format, read back by keeping only digits and `.`, so with the region set to Germany $2,400 saved as **$2.40** on any save. New `MoneyInput` owns both directions; round-trip tests cover en_US/de_DE/fr_FR. Non-numeric text now blocks Save.
- **Medium — a load's $/mi was overstated when a leg was unmeasured** (`aab324e`). `?? 0` counted a missing leg as zero miles, so a $1,000 load whose loaded leg failed showed **$100/mi** in green. Now nil unless both legs measured; the math moved into a testable `PlannedRoute.assignLoadMiles()`.
- **Medium — SwiftData `Place` written off the main thread** (`0afbfc0`). Under SE-0338 a plain `async` method runs on the generic executor even when a `@MainActor` caller awaits it, so the resolver read and wrote `Place.latitude/longitude` from a background thread — a latent race that would surface only as an occasional crash. The resolving methods are now `@MainActor`.
- **Low** — `isDelivered` got its inline migration default; "Check this address" no longer applies a lookup result if the text changed meanwhile; the PDF route sheet now prints the load reference.

### The second review's six decisions — five closed on 2026-10-05

1. **Same-day ordering ignored pickup times** — closed. Nearest-neighbor took a 14:00 pickup near the yard before an 08:00 pickup further out, idled six hours, then ran the 08:00 load that evening. Ordering now lives in `RouteOrdering`, pure and testable alongside `RouteScheduler`: earlier opening first, distance breaking ties among pickups opening in the same hour. The hour rounding is deliberate and is the part to argue with — the review wanted "nearest-neighbor among loads already open when the truck is free", which needs travel times the ordering step doesn't have yet.
2. **The route went stale silently** — closed. The Route tab compares a fingerprint of the loads and yard against what was planned, says so, and offers Replan, while keeping the old plan on screen.
3. **The delete buttons inside the edit forms skipped confirmation** — closed. Both confirm now, and the address form shows the same home-base and "N loads use this" warning; that warning moved onto `Place` so the two call sites can't drift.
4. **The map didn't re-fit on Replan** — closed. The camera is `@State`, re-fitted when the stop list changes identity rather than on every update (measuring republishes once per leg).
5. **MapKit throttling** — closed, and it changes how planning feels. `drivingRoute` only ever slept between *retries* despite a comment claiming otherwise, so a 25-load week's 51 legs ran straight into the roughly-50-a-minute ceiling and legs went silently unmeasured. Paced 1.25s apart now, which makes planning a big week take about a minute.

The nits went with them: the PDF is stamped when it's exported rather than when the Route tab last redrew, and turning on a window or deadline seeds from the pickup instead of *now* (which on any future load was before the pickup, so the form opened onto a validation error).

**Still open — the one that is a judgement call, not a bug:**

6. **The unknown-schedule question is asymmetric.** A *known* overrun carries into the next day, but an *unknown* one is still assumed to finish by 08:00. Keeping the recovery is defensible — propagating would let one unmeasured Monday leg blank the whole week, and both the unknown stop and the missing leg are already flagged — but it deserves a deliberate yes. Pinned by `testANewOperatingDayRecoversFromAnEarlierMissingLeg`, which the code comment points at.

### Shipping

`docs/TESTFLIGHT.md` is the runbook. What was wrong before 2026-10-05, none of it visible from a simulator build: the bundle ID was `com.example.TruckRoute`, which Apple will not let you register; there was no asset catalog at all, so no app icon, which App Store Connect rejects; and export compliance was unanswered, so TestFlight would ask on every build. All three are fixed. The one thing that can't be set from this side is `DEVELOPMENT_TEAM`.

CI now also builds Release for arm64 device, not just Debug for a simulator — an archive can fail where a simulator build succeeds.

### Other open PRs and issues

| PR | What | State |
|---|---|---|
| **#9** | The app itself | Green; needs a review of the #10 and 2026-10-05 rounds, and QA |
| **#6** | `feature/load-expenses` — per-load cost/profit (issue #5, built by Codex) | Open, off `master`, **conflicts with #9** |
| **#8** | `infra/use-shared-ai-workflows` | Open, untouched |

**PR #6 was reviewed separately on its own PR.** It has the same money-parsing bug on six fields, no tests despite issue #5 requiring them, and a cost/profit summary that doesn't add up. Its merge with #9 is something **git reports as clean in `PlannedRoute.swift` but that won't compile** — both sides append parameters to `RouteStop`'s initializer right after `loadRate` (#6 adds `loadCost`; #9 adds `windowStart` / `deadline` / `serviceDurationMinutes`) and both edit the same regions of `Load.swift`, `RoutePlanner.swift`, `LoadFormView.swift`, `LoadListView.swift`, `RouteView.swift`. The reviewer's recommendation: **merge #9 first, then rework #6 on top** — a deliberate reconciliation keeping both the cost and scheduling fields as named, defaulted parameters, not a drive-by conflict resolution.

**Open issues:** #5 (per-load operating costs — what PR #6 implements) and #7 (automate Claude review for PRs; flagged high-risk in its own description, wires GitHub events to an external API, wants a security review before enabling).

## What's in the app

- **`Place`** — address book. Apple Maps autocomplete confirms an address is real before saving; the confirmed coordinate is cached on the place and cleared when the address is edited.
- **`Load`** — pickup/drop-off chosen from the address book, pickup date + optional window close, optional delivery window and/or deadline, on-site service time, rate (via `MoneyInput`), reference, notes, delivered flag. The form blocks self-contradicting schedules and non-numeric rates.
- **`RoutePlanner`** (`@MainActor @Observable`) — groups loads by pickup day, hands each day to `RouteOrdering`, measures each leg with MapKit (paced 1.25s apart, one retry), closes the loop with a return-to-yard deadhead leg, then hands the stops to the scheduler. Also publishes `plannedSignature`, the fingerprint the Route tab uses to notice it has gone stale.
- **`RouteOrdering`** — pure, synchronous, no MapKit. Decides what order a day's loads are worked in: earlier opening first, distance breaking ties within the hour.
- **`RouteScheduler`** — pure, synchronous, no MapKit or network. Arrival/departure per stop from travel time, windows and service duration; a day starts at the later of 08:00 and the previous day's last departure; early arrival waits; past-deadline stops flagged. The piece worth testing directly and the one that's had the most bugs.
- **`LoadCoordinateResolver`** — `@MainActor`; resolves coordinates from a place's *current* address, geocoder injected for tests.
- **`RoutePDFRenderer` + `RouteShareDocument`** — paginated route-sheet PDF via `UIGraphicsPDFRenderer`, shared through `ShareLink` with a timestamped, collision-proof filename.
- **Money** — rate per mile/km over *all* miles (loaded + empty), nil for a load with an unmeasured leg, deadhead surfaced explicitly and dashed on the map, miles/km toggle in Settings driving both distances and rate labels.

**Tests (53, all without MapKit or network):** `RouteSchedulerTests` 16 (pinned to a fixed UTC calendar and base date so absolute-time assertions can't flake on DST or a midnight rollover), `PlannedRouteTests` 14, `RouteOrderingTests` 9 (same fixed calendar), `LoadCoordinateResolverTests` 6, `MoneyInputTests` 5 (locale round trips), `FormatTests` 3.

## Things worth knowing, not just facts

- **The scheduler is where the bugs live.** Five real ones so far: travel time skipped on a day's first stop (`if`/`else if`); the operating day derived from a mutable clock, which broke past midnight; the inverse facet of that, where a genuine new day failed to reset; an unmeasured MapKit leg treated as zero travel time, so stops read "on time" when arrival was unknown; and a new day resetting to 08:00 even when the previous day's work ran past it. Not one was caught by casually reading the code — two by CI, three by review passes that went looking. Treat changes there with suspicion and add tests.
- **Reading found what CI never could.** The `onAppear` data loss, the off-main-actor SwiftData write and the address-lookup race were all found by reading, and none of them has a test. CI proves compilation and math; it cannot see a SwiftUI lifecycle bug or a data race.
- **Nothing has ever been run on a simulator or device. Not once.** This is the single biggest gap and the highest-value next step. `docs/TESTFLIGHT.md` lists the six things to drive first, each one a bug fixed by reading rather than by running — so each is unconfirmed in exactly the way a human driving the app would confirm.
- The regression tests are confirmed by CI to *pass* against the fixes. That they *fail* against the old code was established by reading the old logic, not by running it.

## Conventions

- Commit messages explain *why*, often several sentences, and end with the Co-Authored-By and Claude-Session trailers the harness specifies.
- Push only to `claude/trucking-app-routing-prompt-5ckvae`. Don't open PRs unless asked. Surface risky or irreversible things before doing them. The repo's `CLAUDE.md` and `config/router.json` (`never_auto_merge: true`) say merges are the owner's call — when one happens it's because they asked for it in so many words.
- **The branch moves between sessions.** PR #10 was merged into it by another session while this doc was being written. Fetch before assuming a head SHA, and rebase rather than force-push.
- The owner values honesty about what's verified vs. assumed and has responded well to flagged uncertainty — that's why the caveats above are phrased the way they are.

## Likely next steps, in order

1. **Run it.** Simulator or device, following `docs/TESTFLIGHT.md`'s list. Needs a Mac with Xcode, which this environment is not. Everything else is downstream of this.
2. **An independent review** of the PR #10 fixes and the 2026-10-05 round, by a human or a different model. Neither has had one.
3. **Decide the unknown-schedule asymmetry** — the one open design question.
4. **Rework #6 on top of `master`** once #9 is in — note the merge that git calls clean but that won't compile.
5. Issue #7 (automated Claude review workflow) is unstarted and wants a security review first.

## Update, 2026-12-08 (later): build 5

Built from the comparison with similar apps (trucker load-profit and route tools). Each piece is its own commit with tests (92 in all) and was checked in the simulator:

- **Currency** (`Currency.swift`): picked in Settings; changes the symbol only, never converts.
- **Costs and profit** (`OperatingCosts.swift`, issue #5, replacing PR #6): one cost per mile in Settings, charged on every mile including deadhead, plus optional extra costs per load. The route and PDF show "You keep" per load and for the week, profit per mile, and what the empty miles cost.
- **Directions** (`NavigationApp.swift`): Apple Maps or Google Maps. The app, the route summary and the PDF all say the miles and times are car estimates, since MapKit has no truck routing.
- **Is it worth it?** (`LoadComparison.swift`, `LoadCheckSection.swift`): on the load form, plans the pickup day with and without the load. The planner now takes `PlanLoad` values and caches measured legs.
- **History tab** (`History.swift`, `HistoryView.swift`): delivered loads by week or customer. It uses the miles each plan writes onto the load (`routeDistance`, `routeLoadedDistance`).

## Update, 2026-12-08 (evening): builds 6–7

- **Keyboard** (`KeyboardDismiss.swift`): a Done bar above the keyboard and drag-to-dismiss on Settings, the load form and the address form. It's drawn by hand because `ToolbarItemGroup(placement: .keyboard)` didn't appear on current iOS.
- **Driving-hour limits** (`DrivingRules.swift`, `RouteScheduler.drive`): US property-carrying rules (11 h driving, 14 h window, 30-min break after 8 h, 10 h off). On by default, with a switch in Settings. Legs show the breaks and rests they needed. Not modelled: the 60/70-hour week, split sleeper, short-haul.
- **Worth-it check** now plans the whole outstanding week. The leg cache is static, so it reuses the Route tab's drives.
- **Paid tracking**: `Load.isPaid`. History has a "Waiting on payment" list and shows what each week and customer still owes.
- **Fuel calculator** in Settings fills in the cost per mile (`OperatingCosts.perUnit(fuelPrice:economy:otherPerUnit:unit:)`).

## Update, 2026-12-09: PR #9 merged; build 8

- **PR #9 was squash-merged into `master`** at the owner's request (`882ec7c`), closing #5. The required check is named `Build TruckRoute`; the CI job had been renamed and had to be named that again before the merge was allowed. Keep that job name.
- **Share to TruckRoute** (`TruckRouteShare/`, `Shared/SharedPlace.swift`): a share extension, the second target. It reads what Apple Maps, Google Maps or Safari hand it and opens the app with `truckroute://add-place?place=<base64 JSON>`. It opens the app through the responder chain and the Objective-C runtime, because `UIApplication.open` isn't allowed in extensions. If iOS ever stops allowing that, the extension says so. There is **no App Group**: automatic signing with the API key can't register one. Adding a fallback that stores the share until the app opens would need the group created in the developer portal first.
- **Reading links** (`MapsLink.swift`): Apple `ll`/`coordinate`/`address`/`name`, Google `!3d!4d` (the place) before `@lat,lng` (the map centre), `q=`/`query=`, Google's consent-page `continue=`, and share text (name on line 1, address after). Short links (`maps.app.goo.gl`, `goo.gl/maps`, `maps.apple/p`) are followed through their redirects. Tested in `MapsLinkTests`.
- **Find on the map** (`MapPlacePicker.swift`): search, tap a business, or drag the pin. The pin's screen point is converted with `MapReader` because the camera centre isn't under the pin. The card is an overlay, not a safe-area inset: an inset made the card's height changes move the camera and loop the lookup.
- **Reverse lookups** use `MKReverseGeocodingRequest` on iOS 26+. `CLGeocoder.reverseGeocodeLocation` never returned in the iOS 27 simulator.
- Verified in the simulator: map search, picking a business, dropped pins, and Safari → Share → TruckRoute filling in the form. Not tried: sharing from the Apple Maps and Google Maps apps themselves (the simulator's Maps wanted an ads agreement first; Google Maps isn't installed).

## Update, 2026-12-11: saved loads

- **Saved tab** (`SavedLoad`, `SavedLoadsView`, `SavedLoadFormView`): loads run again and again, kept without a date. Tap one, pick any number of days on the calendar, and one load is added per day; or "Change details first" opens it in the load form. Loads become saved ones from the Saved tab's +, from "Save for reuse" in the load form, or by long-pressing a load.
- Times are stored as wall-clock minutes after midnight of the pickup day (`1440 + 900` = 15:00 next day), so a run across a daylight-saving change still lands on the paperwork's times. `SavedLoadTests` covers this.
- `LoadDraft` is now the plain-value form of a load. The load form builds one, and its schedule checks moved onto it (`LoadFormView.endsAfter` forwards there).
- **Settings left the tab bar** for a gear on the Loads screen, keeping five tabs so iOS doesn't add a "More" tab. The owner chose this.
- PR #8 and issue #7 were closed at the owner's request.

## Update, 2026-12-12: release polish (PR #13)

An overnight pass for a first App Store submission. Build 11 is on TestFlight; later commits are in the PR.

- **First run:** the Loads tab's empty state is a "Plan your week" guide with Set home base / Add a load. `HomeBasePicker` (address picker → `Place.makeHomeBase`) is used from Settings, Loads and Route. Adding an address from any picker selects it and closes the picker.
- **Unsaved edits:** `.cancelButton(hasChanges:)` (`Views/DiscardChanges.swift`) on the load, saved load and address forms: asks before discarding, blocks swipe-down while there are changes.
- **Route remembers:** `LegStore` keeps measured drives in Caches/MeasuredLegs.json (14 days, ≤400 legs, ≤400 points each); `RoutePlanner.legCache` starts from it. The Route tab plans by itself when it has nothing on screen.
- **Offline:** geocoder errors become `GeocodingError.offline/.notFound`; the first directions request that fails for want of a connection (`RoutePlanner.isOffline`) stops the rest of that plan from trying, and the Route tab shows a "No internet connection" banner.
- **Route sheet PDF** redesigned: totals panel, stops grouped by day with a time column, page footer, no split stops.
- **History → CSV** (`HistoryCSV`, formula-safe). The share extension's activation rule now excludes files and delimited text, so it doesn't offer itself for the CSV.
- **Release files:** `PrivacyInfo.xcprivacy`, `docs/APP_STORE.md` (listing draft + owner to-do), `docs/PRIVACY.md`, draft screenshots in `docs/screenshots/iphone-6.9/`.
- **Sample data:** Debug builds only, launch argument `-TruckRouteDemoData YES` (replaces the store). Not compiled into Release.

Owner decisions (2026-12-12): v1 is iPhone-only and free; the owner hosts the privacy and support pages; the share extension keeps opening the app directly (if App Review objects, switch it to saving the place for the app to pick up on next launch). What's still to do is listed at the top of `docs/APP_STORE.md`.

## Update, 2026-12-13: review fixes

A pass through the app as a new user would meet it, after build 14.

- **Arrival times:** `RouteScheduler` starts each operating day in time to reach its first stop as it opens (`dayStart(reaching:)`, which allows for any break the drive needs under the driving limits), and only falls back to 08:00 when that stop has no opening time or no measured drive. The yard's start stop now carries `scheduledDeparture`, shown as "Leave Mon 7:16 AM" on the Route tab and in the PDF's time column.
- **Address search:** `AddressCompleter.bias(toward:)` leans suggestions toward the address being edited or the home base (about 6°), and in the map picker toward the visible map (at least 2°). Before this, results followed the phone's guessed location: in the simulator, California.
- **Picked addresses:** `PickedAddress` builds one line without the country. When Apple Maps resolves "2100 Swift Rd" to just the street, the number is kept and the form warns that the pin may be off. A name filled in from one pick is replaced by the next, and a street address no longer becomes its own name.
- **Address form:** suggestions (at most 6) sit directly under the Address field instead of below the footer, where the keyboard hid them. "Couldn't find" says what to try, and Find on the map opens already searching for what was typed.
- **First run:** `HomeBaseSheet` opens straight on the address form ("Home Base") when the address book is empty.
- **Load forms:** Rate and Extra costs use the shared `MoneyField` (`Views/MoneyField.swift`) beside a label with the currency symbol. "Time on site" moved out of the Pickup section and is now "Time at each stop", with a footer saying it covers loading and unloading.
- **Route tab:** when no running cost is set there's a "Set your cost per mi" button that opens Settings as a sheet.
- **Not changed:** some places aren't in Apple's data under the name a driver uses ("Walmart Elwood" finds nothing; "Walmart Distribution" finds the Elwood DC first). The drop-off picker doesn't mark the chosen pickup. `docs/PROJECT_BRIEF.md` still describes the original prototype.

## Update, 2026-12-14: premium features (PR #13)

The owner asked for everything on the "make it feel premium" list except truck routing. All of it is in, tested in the simulator and by 224 unit tests (`xcodebuild test` passes). **Build 16 can't be archived until the owner registers the App Group and iCloud container**: see the top of `docs/APP_STORE.md`.

- **Today tab** (`Views/TodayView.swift`, `Models/TripProgress.swift`): the next stop with leave-by and projected arrival, Navigate, and one primary button that steps through Arrived → Loaded → Arrived → Delivered → Back at yard. Times land on `Load` (`headedToPickupAt`, `arrivedAtPickup`, `leftPickup`, `arrivedAtDropoff`, `deliveredAt`). `TripProgress.state` turns route + recorded times into phases; `projectedArrivals` carries a late start forward through the day. A stop planned for an earlier day offers "Already delivered". The Saved tab moved under + on Loads.
- **Lock Screen, Dynamic Island, widgets** (`TruckRouteWidgets/`, `TripShared/`): the app writes `TripSnapshot` to `trip.json` in the App Group (`TripSync.update`), the widget extension reads it. `LiveTrip` starts/updates/ends the Live Activity. `TripSyncer` (in `TruckRouteApp.swift`) re-syncs on any change and every minute.
- **Reminders** (`TripReminders.plan`): leave-by, "deadline slipping" and "detention starts" as local, time-sensitive notifications, id prefix `trip.`.
- **iCloud** (`makeContainer(iCloud:)`): every `@Model` property has an inline default and every relationship is optional with an explicit inverse, as CloudKit requires. **Test containers must pass `cloudKitDatabase: .none`**: now that the app has the iCloud entitlement, a plain in-memory `ModelConfiguration` turns on CloudKit mirroring and crashes on save ("No eligible connection available").
- **Rate con scan** (`RateConParser`, `TextRecognizer`, `RateConScanSheet`): camera (VisionKit, device only), photo or PDF → Vision OCR on the device → load number, rate, broker, pickup and delivery with times → a pre-filled load form that says what it couldn't find. The document is kept on the load.
- **Paperwork and invoices** (`LoadDocument`, `DocumentCapture.swift`, `InvoiceRenderer`, `InvoiceSheet`): documents use `.externalStorage`. Invoice numbers count up from 1001 (`BusinessInfo.takeInvoiceNumber`) and stick to the load. Detention lines appear when a rate per hour is set.
- **Miles by state** (`StateMileage`, `StateMilesRecorder`, `StateMilesReport`, `StateMilesView`): after each plan, points every 25 km along each leg's stored path are reverse-geocoded (`GeocodingService.jurisdiction(at:)`, paced at one a second), crossings found by halving to 3 km, scaled to MapKit's distance, and written to `Load.stateMiles` / `homeRunStateMiles`. Per-leg answers are cached in Caches/StateMiles.json. History → Miles by state shows a quarter and exports CSV in miles and km. On iOS 26 the state only comes from `MKMapItem.placemark` (deprecated), hence one deprecation warning.
- **History**: a 12-week chart (pay bars or $/mi line, tap to read a week), invoice action and "Invoice 1006 sent Dec 12 · 2 days ago" on unpaid loads.
- **Siri / Shortcuts** (`Services/TripIntents.swift`): "What's my next stop in TruckRoute" reads the snapshot; "Open today".
- **Not verified on a device**: VisionKit's document camera, widgets placed on a real home screen, iCloud sync between two phones, notification delivery. The Live Activity was seen on the simulator's Lock Screen.

## Update, 2026-12-14 (later): fuel, getting paid, broker updates, Lock Screen steps (PR #13)

The owner said "implement whatever else you think would be great". Four things went in, each checked in the simulator:

- **Fuel log and IFTA fuel** (`Models/FuelPurchase.swift`, `Services/FuelReceiptParser.swift`, `Views/FuelLogView.swift`): fill-ups by quarter under History → Fuel log, and "Log fuel" in Today's ⋯ menu. A receipt photo, scan or PDF is read on the device. The reader takes the diesel line (not DEF or reefer fuel), the volume, the price, the fuel total and the state or province from the "City, ST 12345" line. Fuel is stored in **litres** and shown as gallons or litres to match the distance setting. `StateMilesReport` now takes the quarter's fill-ups. It shows fuel bought per state, the average mpg, the fuel used per state (that state's miles ÷ average) and net taxable fuel (used − bought; a negative figure is a credit). The screen is now titled "Fuel tax (IFTA)" and the CSV has Taxable / Tax-Paid / Net columns. Fill-ups with no state are counted separately rather than guessed.
- **Getting paid** (`Models/Payments.swift`): when an invoice is shared, `recordInvoiceSent` stores the due date, worked out from the load's terms ("Net 30", "Net-45", "Due on receipt"). `PaymentStatus` sorts History's unpaid list with overdue first, in red ("Overdue 49 days · was due Oct 26"); the header adds "$500 overdue". `Load.paidAt` is set by the paid toggles. By customer shows "Pays in about N days". The **overdue-invoice reminder** (Settings, on by default) fires at 9:00 the morning after the due date, id prefix `invoice.`, and isn't time-sensitive.
- **Broker updates** (`Models/CheckCall.swift`, `Views/MailComposer.swift`): a load has a broker phone and email, typed in or read off the rate con. Read in this order: billing / AP addresses first, then the top of the page, skipping carrier lines. The ⋯ on Today's card has a Broker section: Call, Text update, Email update and Share update. The text is written for the moment, e.g. "Load #HB48213: On the way to pickup at Prairie Foods DC, Aurora, IL 60505. ETA 10:57 AM.". It adds lateness against the appointment and detention when either applies. A delivered load gets "Tell the broker". The invoice sheet can **email the invoice PDF straight to the broker** through Mail (only offered when the phone can send mail; the simulator can't).
- **Lock Screen steps** (`TripShared/TripStepIntent.swift`, `Services/TripStepRunner.swift`): the Live Activity and the expanded Dynamic Island have the same one button as Today: Arrived / Loaded / Delivered / Back at yard. It's a `LiveActivityIntent`, so it runs in the app's process without opening the app. The app installs the handler at launch (`TripStepRunner.install`). The snapshot carries each stop's load as a base64 `PersistentIdentifier` (`LoadKey`). After a tap the runner records the time on the load, saves, and moves the activity on at once from the snapshot (`TripSnapshot.advanced`), so the Lock Screen doesn't wait for the next sync. A second tap on a stale button is ignored. Checked on the simulator: Arrived in the Dynamic Island → "At the dock 0:01" with Loaded, and Today showed the arrival.
- **Demo data** has broker contacts, load numbers, invoices 1001–1006 (1001 overdue), paid dates and four fill-ups.
- **Not verified**: Mail compose and Messages (the simulator has neither), the document camera, and the step buttons on a locked device (on the simulator they were tapped from the Dynamic Island).
- **Schema**: `FuelPurchase` is new, and `Load` and `SavedLoad` have new fields (`brokerPhone`, `brokerEmail`, `invoiceDueAt`, `paidAt`). All have defaults, so the local store migrates by itself. **The CloudKit schema must be deployed to production again** before a TestFlight/App Store build syncs them.
