# App Store listing — draft

Everything App Store Connect asks for before "Submit for Review", filled in
from what the app actually does. Edit freely; nothing here has been entered
into App Store Connect yet.

## Still needed from the owner

- [ ] **Privacy policy URL.** Required. `docs/PRIVACY.md` is ready to host —
      GitHub Pages, a Google Site or any web page works. Paste the URL into
      App Store Connect → App Privacy.
- [ ] **Support URL.** Required. Can be the same page with a contact email
      added, or a simple contact page.
- [ ] **Screenshots.** Required for 6.9" iPhone. The app also runs on iPad
      (`TARGETED_DEVICE_FAMILY = 1,2`), so 13" iPad screenshots are required
      too — or turn iPad off before submitting if it shouldn't ship there.
      Drafts are in `docs/screenshots/iphone-6.9/` (1320 × 2868, the size
      App Store Connect asks for). They were taken on a 6.3" simulator and
      scaled up about 9%, so they're a touch soft; retake them on an iPhone
      Pro Max simulator before submitting if that matters. To reproduce: run
      a Debug build with the launch argument `-TruckRouteDemoData YES`
      (replaces the simulator's data with made-up sample loads), and
      `xcrun simctl status_bar <device> override --time 9:41`.
      The set, in order:
      1. Route tab — summary card and map
      2. Loads tab — a week of loads
      3. Route stop list with arrival times and driving-limit breaks
      4. New load form
      5. History by week
      6. Saved tab
- [ ] **Name.** The App Store Connect record is "TruckRoute Dispatch" (the
      home-screen name is "TruckRoute"). Keep, or change before submitting.
- [ ] **Price.** Free or paid — set under Pricing and Availability.

## Listing text

**Subtitle** (30 max): `Plan loads, routes and pay`

**Promotional text** (170 max):
> Enter the week's loads and get them in order, with real drive times,
> arrival times that respect driving-hour limits, and what each load pays
> per mile once the empty miles are counted.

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
> • Turn-by-turn directions to any stop in Apple Maps or Google Maps
> • Share the whole route sheet as a PDF
> • Mark loads delivered and paid; History totals them by week or customer
>
> PRIVATE BY DESIGN
> No account, no sign-up, no ads. Your loads and addresses stay on your
> device.
>
> Drive times and miles are car estimates from Apple Maps and don't account
> for truck restrictions such as low bridges or weight limits. Always follow
> posted restrictions and your own hours-of-service records.

**Keywords** (100 max, comma-separated, no spaces needed):
`trucking,load planner,owner operator,dispatch,route planner,rate per mile,deadhead,hos,freight,trucker`

**Category:** Primary *Navigation*; secondary *Business*.

**Age rating:** 4+ (no objectionable content in any category).

**Copyright:** `2026 <owner's name or business>`

## App Privacy ("nutrition label")

Answer **"No, we do not collect data from this app."**

Why that's accurate: there is no server, account, analytics or advertising
SDK. Loads, addresses and settings are stored on the device with SwiftData
and UserDefaults. Address searches and drive-time requests go to Apple's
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
> week. The Share extension appears as "TruckRoute" on the share sheet in
> Apple Maps and opens a new address filled in from the shared place.
