# HelloWorld

My first repo

Just learning how to use Git and Swift

## TruckRoute

A dead-simple iOS app for scheduling and routing a week of trucking loads.
Needs Xcode 16 or later and targets iOS 17+.

### Running it

Either open `TruckRoute.xcodeproj` in Xcode and press Run, or from a terminal:

```sh
./run.sh                  # first available iPhone simulator
./run.sh "iPhone 17 Pro"  # or name one
```

The script builds, boots the simulator, installs and launches. No signing
setup is needed for the simulator. `TruckRouteTests` covers the mileage and
rate-per-mile math, the day/window/service-time scheduling in
`RouteScheduler`, and coordinate resolution in `LoadCoordinateResolver` — all
of it without a network call or a live MapKit request — and runs on every
push. Running on a physical iPhone does need a signing team and a bundle
identifier of your own, set on the target's Signing & Capabilities tab.

Set a home base address under Settings before planning a route — addresses are
geocoded against Apple's live service, so use real ones and expect about a
second per address.

### What it does

- **Addresses tab** — the address book. Yards, customers and docks are entered
  once, with notes for gate codes or dock hours. Typing an address searches
  Apple Maps, and picking a suggestion confirms it against a real location and
  keeps its coordinate, so it never has to be looked up again.
- **Loads tab** — add, edit and delete loads (deleting asks first). Each one
  picks a pickup and a drop-off from a searchable address book, a pickup
  date/time with an optional window close and on-site time, an optional
  delivery window and/or deadline, what it pays, and a reference and notes.
  The form flags a schedule that contradicts itself — a window that closes
  before it opens, a delivery window after the deadline — before it can be
  saved. The tab shows what's outstanding at a glance. Swipe a load to mark it
  delivered; delivered loads drop out of the list and out of routing, and stay
  out of the way behind a "Show delivered" toggle. Everything is stored on the
  device with SwiftData; there is no server and no account.
- **Route tab** — turns the week's loads into an ordered, timed run. Addresses
  are geocoded once and cached (always from each address book entry's current
  address — editing one can never leave a load pointed at where it used to be),
  loads are grouped by pickup day, and within each day the next stop is
  whichever remaining pickup is closest to where the truck currently sits.
  Each leg is then measured with MapKit for real drive time and distance, and
  a schedule is worked out from there: a day starts at 8am unless a pickup's
  window opens later, arriving early at a window means waiting for it, time on
  site pushes back everything after it, and a stop scheduled past its window
  or deadline is flagged right in the list. The route draws on a map, every
  stop has a button to hand off to Apple Maps for turn-by-turn, and the whole
  route sheet — schedule, warnings and anything left out — can be shared as a
  PDF. Empty legs — running to a pickup with nothing on — are marked as
  deadhead, and each load shows its rate per mile measured over loaded *and*
  empty miles, which is the number that decides whether a load was worth
  taking.
- **Today tab** — the next stop, when to leave and when you'll get there,
  with Arrived / Loaded / Delivered as you go, a detention timer, and the
  same on the Lock Screen, in the Dynamic Island and in widgets (where the
  button works too). Reminders to leave and late warnings are local
  notifications. Call, text or email the broker an update with the ETA.
- **Paperwork** — scan a rate confirmation (photo or PDF, read on the phone)
  to fill in a load; keep the POD and receipts with it; send an invoice PDF,
  or email it to the broker. Overdue invoices are flagged and reminded.
- **Fuel log** — fill-ups by quarter; a receipt photo fills in gallons,
  price and state.
- **History tab** — what delivered loads earned by week or customer, a
  12-week chart, what's waiting on payment and how fast each customer pays,
  and miles and fuel by state per quarter for IFTA.
- **Settings** (the gear on Loads) — your yard, costs, units, reminders,
  detention terms, invoice details and iCloud sync.

### Scope

One truck, one route, ordered by nearest-neighbor — not a full optimizer. No
multiple drivers, no GPS tracking, no ELD, no traffic-aware re-routing, no
truck-specific routing, no server. Data syncs only through the owner's own
iCloud.

Loads whose addresses can't be found are listed under "Left out" on the route
rather than silently dropped.
