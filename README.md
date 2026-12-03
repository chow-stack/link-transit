<div align="center">

<img src=".github/assets/icon.png" width="96" height="96" alt="Link Transit app icon">

# Link Transit

**Live bus tracking for Bloomington, Indiana.**<br>
Bloomington Transit and IU Campus Bus on one map, with real-time arrivals, service alerts and arrival reminders.

<a href="https://apps.apple.com/us/app/link-transit/id6755202112"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us" height="44" alt="Download on the App Store"></a>

[Website](https://chow-stack.github.io/link-transit/) · [App Store](https://apps.apple.com/us/app/link-transit/id6755202112) · [Privacy](https://chow-stack.github.io/link-transit/privacy.html)

![Swift](https://img.shields.io/badge/Swift-5-f05138) ![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0a84ff) ![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black) ![License: MIT](https://img.shields.io/badge/license-MIT-blue)

<br>

<img src=".github/assets/1-map.jpg" width="17%" alt="Every bus in town, on one live map">
<img src=".github/assets/2-stop.jpg" width="17%" alt="Know when your bus arrives">
<img src=".github/assets/3-search.jpg" width="17%" alt="Find the stop nearest you">
<img src=".github/assets/4-routes.jpg" width="17%" alt="Show only the routes you ride">
<img src=".github/assets/5-alert.jpg" width="17%" alt="Never miss your bus">

</div>

<br>

## About

Link is a free, native iPhone app for riding the bus in Bloomington. It combines the public GTFS schedules and GTFS-Realtime feeds of Bloomington Transit and IU Campus Bus, so you can see where every bus is, when the next one reaches your stop, and whether anything is disrupting service.

No account, no ads, no tracking.

> Link is an independent project. It is not affiliated with or endorsed by Bloomington Transit or Indiana University.

## Features

| | |
|---|---|
| **Live map** | Every bus on MapKit, refreshed every 15 seconds, with route shapes and stops. |
| **Real-time arrivals** | Live ETAs where the feed has them, scheduled times where it doesn't. |
| **Routes** | Turn each bus system or single routes on or off, and save favorites. |
| **Service alerts** | A banner and detail sheet for active disruptions. |
| **Arrival reminders** | A local notification before your bus reaches your stop. |
| **Search** | Find a stop by name offline, or a building or address through Apple Maps. |
| **Service hours** | Operating hours for every route, from the service calendar. |
| **Works offline** | Bundled schedule data keeps stops, routes and timetables available without a connection. |

## How it works

```
Bundled JSON  ──▶  StaticDataService, StopTimesService      routes, stops, trips, shapes, stop times
(from GTFS)                       │
                                  │  joined by trip_id
                                  ▼
GTFS-Realtime ──▶  GTFSRealtimeService, RealtimeETAService  vehicle positions, trip updates, alerts
(protobuf)                        │
                                  ▼
                   View models  ──▶  SwiftUI and MapKit
```

- **Static data** is generated from each agency's GTFS ZIP by `Scripts/update_gtfs.py` and bundled in `link/Resources/StaticData/`, so the app opens instantly and works offline.
- **Realtime data** is decoded with [SwiftProtobuf](https://github.com/apple/swift-protobuf) from the official [GTFS-Realtime proto](https://github.com/google/transit/tree/master/gtfs-realtime).
- **Concurrency** uses Swift structured concurrency and actors, with Observation-based view models.
- **No backend.** The app talks only to the agencies' public feeds and needs no API keys.

## Getting started

**Requirements:** macOS with Xcode 26 or newer, and iOS 17 or newer on a device or simulator.

```bash
git clone https://github.com/chow-stack/link-transit.git
cd link-transit
open link.xcodeproj
```

1. Xcode resolves the SwiftProtobuf package automatically.
2. In the **link** target, open **Signing & Capabilities**, choose your own **Team**, and set a **Bundle Identifier** you own (for example `com.yourname.link`).
3. Pick a simulator or device and press **⌘R**.

## Updating transit data

Realtime vehicles are matched to static trips by exact `trip_id`, so each agency's bundled data must come from a single GTFS snapshot. Regenerate it when an agency publishes a new schedule:

```bash
python3 Scripts/update_gtfs.py                                # download every agency's GTFS and regenerate
python3 Scripts/update_gtfs.py --agency iu                    # update one agency, keep the others
python3 Scripts/update_gtfs.py --agency bt --zip path/to.zip  # use a local ZIP for one agency
python3 Scripts/test_update_gtfs.py                           # run the generator's tests
```

The agencies share one set of files, so their IDs are namespaced. Bloomington Transit keeps its raw IDs. Other agencies get a prefix on route, trip, shape and service IDs (`iu:7`) and an offset on stop IDs (IU stop `1` becomes `10000001`). The script (`AGENCIES`) and the app (`TransitAgency.swift`) apply the same rules. The script uses only the Python standard library.

## Using Link for another city

Any agency that publishes GTFS and GTFS-Realtime feeds can work:

1. Add the agency to `AGENCIES` in `Scripts/update_gtfs.py` (GTFS ZIP URL, ID prefix, stop ID offset) and regenerate the static data.
2. Add a matching entry to `TransitAgency.all` in `link/Core/Models/TransitAgency.swift` (feed URLs and the same ID rules).
3. Adjust the initial map region and the brand colors in `Assets.xcassets`.

## Project structure

```
link/
├── LinkApp.swift            App entry point
├── Core/
│   ├── Models/              GTFS models and the generated protobuf
│   ├── Networking/          API client, realtime and ETA services, sync
│   └── Services/            Static data, alerts, notifications, favorites, location
├── Features/                Map, Routes, Favorites, Notifications, Onboarding, Settings
└── Resources/StaticData/    Bundled JSON generated from GTFS
Scripts/                     GTFS to JSON generator and its tests
docs/                        The website, served by GitHub Pages
```

## Privacy

Link has no accounts, analytics, advertising or cross-app tracking. Location stays on the device and is used only to center the map and find nearby stops. Favorites, reminders and preferences are stored locally. Network requests go only to the agencies' public data feeds and, when you search for a place, to Apple Maps. Read the full [privacy policy](https://chow-stack.github.io/link-transit/privacy.html).

## License

Released under the [MIT License](LICENSE).

Transit data is provided by Bloomington Transit and Indiana University (IU Campus Bus) under their own terms. SwiftProtobuf and the GTFS-Realtime proto are licensed under Apache 2.0.

<br>

<div align="center">
<sub>Made by <a href="https://www.linkedin.com/in/caio-bonato/">Caio Bonato</a> in Bloomington, Indiana.</sub>
</div>
