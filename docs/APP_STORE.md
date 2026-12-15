# App Store listing — draft

Everything App Store Connect asks for before "Submit for Review", filled in
from what the app actually does. Edit freely; nothing here has been entered
into App Store Connect yet.

## Still needed from the owner

- [ ] **Register the App Group and iCloud container (blocks any new build).**
      Added 2026-12-14 for widgets, the Live Activity and iCloud sync. Until
      they exist, a release archive fails with "Provisioning profile ...
      doesn't match the entitlements file's values". At
      developer.apple.com → Certificates, Identifiers & Profiles:
      1. Identifiers → App Groups → + → `group.com.n0funallowed.TruckRoute`.
      2. Identifiers → iCloud Containers → + → `iCloud.com.n0funallowed.TruckRoute`.
      3. App ID `com.n0funallowed.TruckRoute`: tick App Groups (choose the
         group), iCloud (CloudKit, choose the container) and Push
         Notifications (CloudKit uses silent pushes to sync).
      4. App ID `com.n0funallowed.TruckRoute.Widgets` (create it if it isn't
         there): tick App Groups, choose the same group.
      With automatic signing, the next archive picks these up.
- [ ] **Deploy the CloudKit schema to Production** before an App Store or
      external TestFlight release: CloudKit Console → the container →
      Schema → Deploy Schema Changes. Run a Debug build signed into iCloud
      once first so the development schema exists. Without this, sync works
      in development builds and silently does nothing in release ones.
- [ ] **Privacy policy URL.** Required. The owner is hosting it on their own
      site: `docs/PRIVACY.md` is the text (fill in the contact line). Paste
      the URL into App Store Connect → App Privacy.
- [ ] **Support URL.** Required. A page on the same site with a contact
      email is enough.
- [ ] **Screenshots.** Required for 6.9" iPhone only: v1 is iPhone-only
      (decided 2026-12-12; `TARGETED_DEVICE_FAMILY = 1`), so no iPad ones.
      Drafts are in `docs/screenshots/iphone-6.9/` (1320 × 2868, the size
      App Store Connect asks for). They were taken on a 6.3" simulator and
      scaled up about 9%, so they're a touch soft; retake them on an iPhone
      Pro Max simulator before submitting if that matters. To reproduce: run
      a Debug build with the launch argument `-TruckRouteDemoData YES`
      (replaces the simulator's data with made-up sample loads), and
      `xcrun simctl status_bar <device> override --time 9:41`.
      The set, in order (retake: the Today tab is new and the Saved tab
      has moved under + on Loads):
      1. Today — next stop, leave-by time and Arrived / Loaded / Delivered
      2. Lock Screen with the trip's Live Activity
      3. Route tab — summary card and map
      4. Loads tab — a week of loads
      5. Invoice preview, or a scanned rate confirmation filling in a load
      6. History — the weekly chart and miles by state
- [ ] **Name.** The App Store Connect record is "TruckRoute Dispatch" (the
      home-screen name is "TruckRoute"). Keep, or change before submitting.
- [ ] **Price.** Free (decided 2026-12-12) — set under Pricing and
      Availability.

## Listing text

**Subtitle** (30 max): `Loads, routes, invoices, IFTA`

**Promotional text** (170 max):
> Your next stop, when to leave, and whether you'll make it, right on the
> Lock Screen. Scan a rate con to add a load, send the invoice from the dock,
> and get miles by state for IFTA.

**Description:**
> TruckRoute plans a one-truck week. Enter your loads once and it works out
> the order to run them in, how long each drive takes, when you'll arrive at
> every stop and what the week actually pays.
>
> PLAN THE WEEK
> • Add loads with pickup and delivery windows, deadlines and time on site
> • TruckRoute orders them by day, measures every leg with Apple Maps and
>   times each stop — waiting for windows, flagging anything that will be late
> • Arrival times include US driving-hour limits: the 11-hour and 14-hour
>   rules, the 30-minute break and 10 hours off
>
> KNOW WHAT IT PAYS
> • Rate per mile across loaded and empty miles, the run home included
> • Set your cost per mile (or work it out from fuel price and MPG) to see
>   what you keep on each load and each week
> • "Is it worth it?" checks a new load against the rest of your week before
>   you take it
>
> LESS TYPING
> • Save the loads you run again and again, and add them to any day in a
>   couple of taps
> • Keep yards, customers and docks in an address book, with gate codes and
>   dock hours in the notes
> • Share a place from Apple Maps or Google Maps straight into TruckRoute
>
> ON THE ROAD
> • Today shows your next stop, when to leave and when you'll get there,
>   and warns you early if a deadline is slipping
> • Tap Arrived, Loaded and Delivered as you go; the times are kept
> • Your next stop on the Lock Screen, in the Dynamic Island and in widgets
> • Reminders when it's time to leave and when detention starts
> • A dock timer that flags waits past free time, priced at your rate
> • Tap Arrived, Loaded and Delivered right from the Lock Screen
> • Call, text or email the broker an update with your ETA in one tap
> • Ask Siri "What's my next stop?"
> • Turn-by-turn directions to any stop in Apple Maps or Google Maps
>
> PAPERWORK AND GETTING PAID
> • Scan a rate confirmation, or pick a PDF, and the load fills itself in;
>   it's read on your phone
> • Keep the signed proof of delivery and receipts with each load
> • Send an invoice PDF in one tap, with detention and the POD attached
> • Email the invoice straight to the broker's billing address
> • See what's overdue, get a reminder the morning after it's due, and
>   which customers pay fastest
>
> THE NUMBERS
> • Weekly earnings and rate-per-mile charts
> • A fuel log: snap the receipt and the gallons, price and state fill in
> • Miles and fuel by state for each quarter's IFTA return, with your MPG
>   and net taxable gallons, exported as a spreadsheet
> • History by week or customer, and a CSV for your accountant
>
> PRIVATE BY DESIGN
> No account, no sign-up, no ads. Your loads stay on your device and in your
> own iCloud.
>
> Drive times and miles are car estimates from Apple Maps and don't account
> for truck restrictions such as low bridges or weight limits. Always follow
> posted restrictions and your own hours-of-service records.

**Keywords** (100 max, comma-separated, no spaces needed):
`trucking,load planner,owner operator,dispatch,ifta,invoice,rate per mile,deadhead,freight,trucker`

(Changed 2026-12-14: "ifta" and "invoice" in, "route planner" and "hos" out, to stay under 100.)

**Category:** Primary *Navigation*; secondary *Business*.

**Age rating:** 4+ (no objectionable content in any category).

**Copyright:** `2026 <owner's name or business>`

## App Privacy ("nutrition label")

Answer **"No, we do not collect data from this app."**

Why that's accurate: there is no server, account, analytics or advertising
SDK. Loads, addresses and settings are stored on the device with SwiftData
and UserDefaults, and synced through the user's own private iCloud database,
which the developer can't access; Apple doesn't count that as collection.
Photos and scans are processed on the device. Address searches and drive-time requests go to Apple's
MapKit service, which Apple's own guidance does not count as the developer
collecting data. The privacy manifest (`TruckRoute/PrivacyInfo.xcprivacy`)
declares no tracking and no collected data types, and gives reason `CA92.1`
for UserDefaults.

## Export compliance

Already answered in the build: `ITSAppUsesNonExemptEncryption = NO`. The app
uses only Apple's system networking (HTTPS to MapKit).

## Notes for App Review

> TruckRoute needs no account or login. To try it: tap "Set home base" on the
> Loads tab and add any real address (for example "1 Infinite Loop,
> Cupertino"), then "Add a load" with a pickup and drop-off — new addresses
> can be added from the load form. The Route tab then plans and times the
> week. The Today tab then shows the next stop; tap Arrived, Loaded and
> Delivered to move through it, and Invoice on the delivered card. "Scan a
> rate confirmation" under + on the Loads tab reads a photo or PDF on the
> device (the camera is only used there). Siri: "What's my next stop in
> TruckRoute". The Share extension appears as "TruckRoute" on the share sheet
> in Apple Maps and opens a new address filled in from the shared place.
> History → Fuel log → + reads a fuel receipt photo on the device. When the
> trip is shown on the Lock Screen (Today → ⋯ → Show on Lock Screen), the
> Live Activity's button records Arrived / Loaded / Delivered without
> opening the app.
