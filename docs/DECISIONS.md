# Decisions

| Date | Decision | Why | Status |
| --- | --- | --- | --- |
| 2026-09-11 | GitHub is the system of record for development work. | Keeps issue, branch, review, and CI evidence together. | Accepted |
| 2026-09-11 | The initial router is local and deterministic. | It is understandable, testable, and needs no secrets. | Accepted |
| 2026-09-11 | No automatic merges. | A human retains release responsibility. | Accepted |
| 2026-12-13 | Other languages are on hold; v1 ships in English. | The owner's call. When it resumes, Spanish comes first: most of the work is moving the app's text into a String Catalog, after which each language is a translation pass. | On hold |
| 2026-12-13 | An operating day starts in time to reach its first stop as that stop opens; 08:00 only when the first stop sets no opening time. | Starting at 08:00 plus the drive turned up late for early appointments, and for a late first pickup it started the 14-hour clock hours before the driver set off. | Accepted |
| 2026-12-14 | Invoicing, miles by state (IFTA) and iCloud sync are in scope; truck routing is not yet. | The owner asked for the premium set (Today, Lock Screen, reminders, sync, rate con scan, IFTA, detention, POD and invoices, charts, Siri) without truck routing. ELD, multiple drivers, accounts and a server are still out. | Accepted |
| 2026-12-14 | A Today tab replaces the Saved tab; saved loads moved under + on the Loads tab. | Five tabs keeps iOS from adding "More". The driver's day starts on Today; saved loads are a way of adding a load, so they sit with adding one. | Accepted |
| 2026-12-14 | Delivering a load on the planned route doesn't make the route stale. | Working through the plan isn't changing it. Which loads are on the board is `RoutePlanner.boardLoads`: undelivered ones plus those the current route was planned with. | Accepted |
| 2026-12-14 | Route fingerprints compare places by name and address, not object identity. | SwiftData hands back a new `Place` object on each read of `load.pickup`, so identity drifted and Today called a fresh route stale. `Place.isSame(as:)` does the same for the app's other comparisons. | Accepted |
| 2026-12-14 | iCloud sync is on by default and falls back to on-device storage. | Losing a phone shouldn't lose a quarter's paperwork. If CloudKit can't start (signed out, not provisioned) the app opens on the local store rather than failing. The setting applies at next launch. | Accepted |
| 2026-12-14 | The detention clock starts at the appointment or arrival, whichever is later; 2 h free by default. | The common broker rule: arriving early doesn't buy free time. Quarter hours are billed. | Accepted |
| 2026-12-14 | Miles by state are worked out by reverse-geocoding points along the planned route, not from bundled state boundaries or GPS. | No download or data file to license and keep current, and no location permission. It's an estimate (a point every 25 km, lines found to within 3 km) and the screen says to check it against the odometer. | Accepted |
| 2026-12-14 | Fuel is stored in litres and shown in gallons or litres to match the distance setting. | One unit underneath means a Canadian fill-up and a US one add up without conversion bugs; the screen follows the driver's setting like distances do. | Accepted |
| 2026-12-14 | IFTA fuel used in a state is that state's miles divided by the quarter's average fuel economy. | It's how the IFTA return itself works out taxable fuel. Fill-ups give the average and the tax already paid by state; the app doesn't try to track fuel burned per leg. | Accepted |
| 2026-12-14 | An invoice's due date is set when it's sent, from the load's terms; the overdue reminder fires at 9:00 the morning after. | The date the broker was told is the one that counts, even if the terms change later. Morning, not midnight, and not time-sensitive: it's a call to make that day, not an alarm. | Accepted |
| 2026-12-14 | Broker updates go through the driver's own Phone, Messages and Mail. | No server, no account, no texting service to pay for, and the broker sees the driver's own number and address. | Accepted |
| 2026-12-14 | Lock Screen step buttons run a `LiveActivityIntent` in the app's process and name the load by its `PersistentIdentifier`. | The intent can write to the same SwiftData store as the app without opening it, and the identifier survives a load being renamed. The activity is moved on from the snapshot right away so the tap shows at once. | Accepted |

Add significant product and technical choices here with their rationale.
