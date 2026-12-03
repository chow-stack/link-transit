# Link: Bloomington Bus Tracker

**A fast, native iOS app for riding the bus in Bloomington, Indiana: Bloomington Transit and IU Campus Bus on one map, with live bus locations, real-time arrivals, service alerts, and arrival reminders.**

Link combines the public GTFS schedules and GTFS-Realtime feeds of Bloomington Transit and IU Campus Bus. Riders can see where every bus is right now, when the next one reaches their stop, and whether anything is disrupting service. It needs no account and has no ads or tracking.

![Swift](https://img.shields.io/badge/Swift-5-f05138) ![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0a84ff) ![iOS](https://img.shields.io/badge/iOS-17%2B-black) ![License: MIT](https://img.shields.io/badge/license-MIT-blue)

> Link is an independent project. It is not affiliated with or endorsed by Bloomington Transit or Indiana University.

---

## Contents

- [Features](#features)
- [Architecture](#architecture)
- [Getting started](#getting-started)
- [Updating transit data](#updating-transit-data)
- [Adapting Link to another transit agency](#adapting-link-to-another-transit-agency)
- [Project structure](#project-structure)
- [Privacy](#privacy)
- [License](#license)

## Features

- **Live map.** Bus positions refresh every 15 seconds on MapKit, with route shapes, stops, and route color badges.
- **Real-time arrivals.** Stop sheets combine GTFS-Realtime trip updates with the static schedule, so you get live ETAs where available and scheduled times where not.
- **Routes tab.** Turn IU Campus Bus or Bloomington Transit on or off, pick single routes, and save favorites.
- **Service alerts.** A banner and detail sheet for active disruptions, refreshed every minute.
- **Arrival reminders.** Local notifications before a bus reaches a chosen stop.
- **Favorites.** Saved stops, persisted with SwiftData.
- **Service hours.** Per-route operating hours based on the service calendar.
- **Search.** Find a stop by name, even offline, or a building or address through Apple Maps to see the nearest stops.
- **Directions.** Hand-off to Apple Maps or Google Maps, with a remembered preference.
- **Resilient networking.** Fast timeouts, exponential-backoff retries, offline detection, and a network status banner. Bundled schedule data keeps stops, routes, and timetables available offline.
- **Polish.** Onboarding, light and dark themes, loading shimmer, and an in-app privacy policy.

## Architecture

```
                 ┌─────────────────────────────┐
Bundled JSON ──▶ │ StaticDataService            │  routes, stops, trips, shapes,
(from GTFS ZIP)  │ StopTimesService             │  stop times, service calendar
                 └──────────────┬──────────────┘
                                │ trip_id join
                 ┌──────────────▼──────────────┐
GTFS-Realtime ─▶ │ GTFSRealtimeService (proto)  │  vehicle positions, trip updates, alerts
(.pb over HTTPS) │ RealtimeETAService           │
                 └──────────────┬──────────────┘
                                ▼
                 MapViewModel / BusInfoViewModel ──▶ SwiftUI views (MapKit)
```

- **Static data** is generated ahead of time from the agency's GTFS ZIP by `Scripts/update_gtfs.py` and bundled in `link/Resources/StaticData/`, so the app launches instantly and works offline.
- **Realtime data** is decoded from Protocol Buffers with [SwiftProtobuf](https://github.com/apple/swift-protobuf). `link/Core/Models/gtfs-realtime.pb.swift` is generated from the official [GTFS-Realtime proto](https://github.com/google/transit/tree/master/gtfs-realtime).
- **Concurrency** uses Swift structured concurrency and actors, with Observation-based view models.
- **No backend.** The app talks only to the agency's public feeds, and it needs no API keys.

## Getting started

### Requirements

- macOS with **Xcode 26** or newer
- iOS 17 or newer (device or simulator)

### Build and run

```bash
git clone https://github.com/chow-stack/link-transit.git
cd link-transit
open link.xcodeproj
```

1. Xcode resolves the SwiftProtobuf package automatically.
2. Select the **link** target → **Signing & Capabilities**, choose your own **Team**, and change the **Bundle Identifier** to one you own (for example `com.yourname.link`).
3. Pick a simulator or device and press **⌘R**.

## Updating transit data

The app joins realtime vehicles to static trips by exact `trip_id`, so each agency's bundled data must come from one GTFS snapshot of that agency. Regenerate it whenever an agency publishes a new schedule:

```bash
python3 Scripts/update_gtfs.py                                # download every agency's GTFS ZIP and regenerate
python3 Scripts/update_gtfs.py --agency iu                    # update one agency, keep the others
python3 Scripts/update_gtfs.py --agency bt --zip path/to.zip  # use a local ZIP for one agency
python3 Scripts/test_update_gtfs.py                           # run the generator's tests
```

Several agencies share one set of files, so their IDs get namespaces. Bloomington Transit keeps its raw IDs. Other agencies get a prefix on route, trip, shape and service IDs (`iu:7`) and an offset on stop IDs (IU stop `1` becomes `10000001`). The script (`AGENCIES`) and the app (`TransitAgency.swift`) apply the same rules.

The script uses only the Python standard library.

## Adapting Link to another transit agency

Any agency that publishes GTFS and GTFS-Realtime feeds can work:

1. Add the agency to `AGENCIES` in `Scripts/update_gtfs.py` (GTFS ZIP URL, ID prefix, stop ID offset) and regenerate the static data.
2. Add a matching entry to `TransitAgency.all` in `link/Core/Models/TransitAgency.swift` (feed URLs and the same ID rules).
3. Adjust the initial map region and branding colors in `Assets.xcassets`.

## Project structure

```
link/
├── LinkApp.swift               App entry point
├── Core/
│   ├── Models/                 GTFS models (Route, Stop, Trip, Vehicle, Alert, ...) and generated protobuf
│   ├── Networking/             API config, client, GTFS-Realtime and ETA services, sync, errors
│   └── Services/               Static data, stop times, alerts, notifications, favorites, location, theme
├── Features/
│   ├── Map/                    Main map, bus and stop sheets, alerts, service hours
│   ├── Favorites/
│   ├── Notifications/          Arrival reminder setup and management
│   ├── Onboarding/
│   ├── Routes/                 Routes tab: bus systems, route list, favorites
│   └── Settings/               Preferences and privacy policy
└── Resources/StaticData/       Bundled JSON generated from GTFS
Scripts/                        GTFS → JSON generator and its tests
```

## Privacy

Link has no accounts, analytics, advertising, or cross-app tracking. Location is used only on the device, to center the map and find nearby stops. Favorites, reminders, and preferences are stored locally. Network requests go to the transit agencies' public data feeds and, when you search for a place, to Apple Maps. See the full policy in the app under **Settings → Privacy Policy**.

## License

Released under the [MIT License](LICENSE).

Transit data is provided by Bloomington Transit and Indiana University (IU Campus Bus) under their own terms. SwiftProtobuf and the GTFS-Realtime proto are licensed under Apache 2.0.
