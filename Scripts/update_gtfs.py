#!/usr/bin/env python3
"""Regenerate Link's bundled static JSON resources from each agency's GTFS ZIP.

The app joins GTFS-Realtime vehicles to static trips by exact trip_id, so each
agency's resources must come from one GTFS snapshot of that agency.

Several agencies share one set of output files. Their IDs can collide (BT and
IU Campus Bus both have a route "7"), so every agency except Bloomington Transit
gets a namespace. The app applies the same rules to realtime data in
`AgencyIDMapper.swift`; keep the two in step.
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import sys
import tempfile
import urllib.request
import zipfile
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path


# Each agency owns a block of this many stop IDs. Stop IDs stay integers in the
# app (saved reminders store them), so a namespace is an offset, not a prefix.
STOP_ID_BLOCK = 10_000_000


@dataclass(frozen=True)
class Agency:
    id: str
    name: str
    gtfs_url: str
    # Prefix for route, trip, shape and service IDs. Empty keeps the raw ID.
    id_prefix: str
    # Added to every stop ID. Must be a multiple of STOP_ID_BLOCK.
    stop_id_offset: int

    def string_id(self, raw: str) -> str:
        return self.id_prefix + raw

    def stop_id(self, raw: int) -> int:
        if not 0 <= raw < STOP_ID_BLOCK:
            raise ValueError(
                f"{self.id}: stop_id {raw} is outside 0..{STOP_ID_BLOCK - 1}"
            )
        return self.stop_id_offset + raw

    def owns_string_id(self, value: str) -> bool:
        if self.id_prefix:
            return value.startswith(self.id_prefix)
        # The agency without a prefix owns every ID no other agency claims.
        return not any(
            value.startswith(other.id_prefix) for other in AGENCIES if other.id_prefix
        )

    def owns_stop_id(self, value: int) -> bool:
        return self.stop_id_offset <= value < self.stop_id_offset + STOP_ID_BLOCK


# Bloomington Transit keeps raw IDs, so saved favorites, filters and reminders
# from earlier app versions still match.
AGENCIES = (
    Agency(
        id="bt",
        name="Bloomington Transit",
        gtfs_url=(
            "https://s3.amazonaws.com/etatransit.gtfs/"
            "bloomingtontransit.etaspot.net/gtfs.zip"
        ),
        id_prefix="",
        stop_id_offset=0,
    ),
    Agency(
        id="iu",
        name="IU Campus Bus",
        gtfs_url="https://s3.amazonaws.com/etatransit.gtfs/iucbs.etaspot.net/gtfs.zip",
        id_prefix="iu:",
        stop_id_offset=10_000_000,
    ),
)
AGENCIES_BY_ID = {agency.id: agency for agency in AGENCIES}
RESOURCE_FILES = (
    "routes.json",
    "trips.json",
    "shapes.json",
    "stops_optimized.json",
    "stop_times_optimized.json",
    "route_service_hours.json",
    "service_calendar.json",
)
WEEKDAYS = (
    "monday",
    "tuesday",
    "wednesday",
    "thursday",
    "friday",
    "saturday",
    "sunday",
)
REQUIRED_FILES = {
    "routes.txt",
    "trips.txt",
    "shapes.txt",
    "stops.txt",
    "stop_times.txt",
}


def parse_args() -> argparse.Namespace:
    repository_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "--agency",
        choices=sorted(AGENCIES_BY_ID),
        help=(
            "Update only this agency. The other agencies' data is kept from "
            "the existing output files."
        ),
    )
    source = parser.add_mutually_exclusive_group()
    source.add_argument(
        "--zip", type=Path, help="Use an existing GTFS ZIP (needs --agency)"
    )
    source.add_argument(
        "--url", help="Override the agency's GTFS ZIP URL (needs --agency)"
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=repository_root / "link" / "Resources" / "StaticData",
        help="StaticData output directory",
    )
    args = parser.parse_args()
    if (args.zip or args.url) and not args.agency:
        parser.error("--zip and --url need --agency")
    return args


def read_source(agency: Agency, zip_path: Path | None, url: str | None) -> bytes:
    if zip_path:
        return zip_path.read_bytes()

    request = urllib.request.Request(
        url or agency.gtfs_url,
        headers={"User-Agent": "Link-GTFS-Updater/1.0"},
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read()


def read_table(archive: zipfile.ZipFile, filename: str) -> list[dict[str, str]]:
    with archive.open(filename) as raw_file:
        text_file = io.TextIOWrapper(raw_file, encoding="utf-8-sig", newline="")
        return list(csv.DictReader(text_file))


def required(row: dict[str, str], key: str, source: str) -> str:
    value = (row.get(key) or "").strip()
    if not value:
        raise ValueError(f"{source}: missing required {key}")
    return value


def optional_int(value: str | None) -> int | None:
    value = (value or "").strip()
    return int(value) if value else None


def time_to_minutes(value: str) -> int:
    parts = value.split(":")
    if len(parts) != 3:
        raise ValueError(f"Invalid GTFS time: {value}")
    hour, minute, second = (int(part) for part in parts)
    return hour * 60 + minute + (1 if second >= 30 else 0)


def minutes_to_time(value: int) -> str:
    hour, minute = divmod(value, 60)
    return f"{hour:02d}:{minute:02d}"


def convert(
    archive: zipfile.ZipFile, agency: Agency = AGENCIES[0]
) -> dict[str, object]:
    """Convert one agency's GTFS ZIP, with that agency's IDs applied."""
    sid = agency.string_id
    archive_files = set(archive.namelist())
    missing = REQUIRED_FILES - archive_files
    if missing:
        raise ValueError(f"GTFS ZIP is missing: {', '.join(sorted(missing))}")
    if not {"calendar.txt", "calendar_dates.txt"}.intersection(archive_files):
        raise ValueError("GTFS ZIP must include calendar.txt or calendar_dates.txt")

    route_rows = read_table(archive, "routes.txt")
    trip_rows = read_table(archive, "trips.txt")
    shape_rows = read_table(archive, "shapes.txt")
    stop_rows = read_table(archive, "stops.txt")
    stop_time_rows = read_table(archive, "stop_times.txt")
    calendar_rows = (
        read_table(archive, "calendar.txt") if "calendar.txt" in archive_files else []
    )
    calendar_date_rows = (
        read_table(archive, "calendar_dates.txt")
        if "calendar_dates.txt" in archive_files
        else []
    )

    routes = [
        {
            "route_id": sid(required(row, "route_id", "routes.txt")),
            "route_short_name": required(row, "route_short_name", "routes.txt"),
            "route_long_name": required(row, "route_long_name", "routes.txt"),
            "route_color": (row.get("route_color") or "").strip() or None,
            "agency_id": agency.id,
        }
        for row in route_rows
    ]

    trips = [
        {
            "route_id": sid(required(row, "route_id", "trips.txt")),
            "service_id": sid(required(row, "service_id", "trips.txt")),
            "trip_id": sid(required(row, "trip_id", "trips.txt")),
            "shape_id": (
                sid(shape_id) if (shape_id := (row.get("shape_id") or "").strip()) else None
            ),
            "trip_headsign": (row.get("trip_headsign") or "").strip(),
            "direction_id": optional_int(row.get("direction_id")),
            "block_id": (row.get("block_id") or "").strip() or None,
        }
        for row in trip_rows
    ]

    shapes = [
        {
            "shape_id": sid(required(row, "shape_id", "shapes.txt")),
            "shape_pt_lat": float(required(row, "shape_pt_lat", "shapes.txt")),
            "shape_pt_lon": float(required(row, "shape_pt_lon", "shapes.txt")),
            "shape_pt_sequence": int(
                required(row, "shape_pt_sequence", "shapes.txt")
            ),
        }
        for row in shape_rows
    ]
    shapes.sort(key=lambda row: (row["shape_id"], row["shape_pt_sequence"]))

    stops = [
        {
            "id": agency.stop_id(int(required(row, "stop_id", "stops.txt"))),
            "name": required(row, "stop_name", "stops.txt"),
            "lat": float(required(row, "stop_lat", "stops.txt")),
            "lon": float(required(row, "stop_lon", "stops.txt")),
        }
        for row in stop_rows
        if (row.get("location_type") or "0").strip() in {"", "0"}
    ]
    stops.sort(key=lambda row: row["id"])

    ordered_stop_times: dict[str, list[tuple[int, dict[str, object]]]] = defaultdict(list)
    trip_time_bounds: dict[str, tuple[int, int]] = {}
    for row in stop_time_rows:
        trip_id = sid(required(row, "trip_id", "stop_times.txt"))
        arrival_time = required(row, "arrival_time", "stop_times.txt")
        sequence = int(required(row, "stop_sequence", "stop_times.txt"))
        ordered_stop_times[trip_id].append(
            (
                sequence,
                {
                    "s": agency.stop_id(
                        int(required(row, "stop_id", "stop_times.txt"))
                    ),
                    "a": arrival_time,
                    "q": sequence,
                },
            )
        )
        minutes = time_to_minutes(arrival_time)
        if trip_id in trip_time_bounds:
            current_start, current_end = trip_time_bounds[trip_id]
            trip_time_bounds[trip_id] = (
                min(current_start, minutes),
                max(current_end, minutes),
            )
        else:
            trip_time_bounds[trip_id] = (minutes, minutes)

    stop_times = {
        trip_id: [entry for _, entry in sorted(entries, key=lambda item: item[0])]
        for trip_id, entries in sorted(ordered_stop_times.items())
    }

    active_weekdays_by_service: dict[str, set[str]] = defaultdict(set)
    for row in calendar_rows:
        service_id = sid(required(row, "service_id", "calendar.txt"))
        for weekday in WEEKDAYS:
            if (row.get(weekday) or "0").strip() == "1":
                active_weekdays_by_service[service_id].add(weekday)

    route_hours: dict[str, dict[str, list[int]]] = defaultdict(dict)
    for trip in trips:
        bounds = trip_time_bounds.get(trip["trip_id"])
        if bounds is None:
            continue
        route_id = str(trip["route_id"])
        service_id = str(trip["service_id"])
        for weekday in active_weekdays_by_service.get(service_id, set()):
            if weekday in route_hours[route_id]:
                current = route_hours[route_id][weekday]
                current[0] = min(current[0], bounds[0])
                current[1] = max(current[1], bounds[1])
            else:
                route_hours[route_id][weekday] = [bounds[0], bounds[1]]

    route_service_hours = []
    for route in routes:
        route_id = route["route_id"]
        weekday_hours = route_hours.get(route_id, {})
        route_service_hours.append(
            {
                "route_id": route_id,
                "service_hours": {
                    weekday: (
                        {
                            "start": minutes_to_time(weekday_hours[weekday][0]),
                            "end": minutes_to_time(weekday_hours[weekday][1]),
                        }
                        if weekday in weekday_hours
                        else None
                    )
                    for weekday in WEEKDAYS
                },
            }
        )

    service_calendar = {
        "calendars": [
            {
                "service_id": sid(required(row, "service_id", "calendar.txt")),
                **{
                    weekday: (row.get(weekday) or "0").strip() == "1"
                    for weekday in WEEKDAYS
                },
                "start_date": required(row, "start_date", "calendar.txt"),
                "end_date": required(row, "end_date", "calendar.txt"),
            }
            for row in calendar_rows
        ],
        "exceptions": [
            {
                "service_id": sid(
                    required(row, "service_id", "calendar_dates.txt")
                ),
                "date": required(row, "date", "calendar_dates.txt"),
                "exception_type": int(
                    required(row, "exception_type", "calendar_dates.txt")
                ),
            }
            for row in calendar_date_rows
        ],
    }

    resources: dict[str, object] = {
        "routes.json": routes,
        "trips.json": trips,
        "shapes.json": shapes,
        "stops_optimized.json": stops,
        "stop_times_optimized.json": stop_times,
        "route_service_hours.json": route_service_hours,
        "service_calendar.json": service_calendar,
    }
    check_ownership(resources, agency)
    validate(resources)
    return resources


def check_ownership(resources: dict[str, object], agency: Agency) -> None:
    """Fail if a raw ID would land in another agency's namespace.

    Example: a BT trip_id that starts with "iu:" would be read as an IU trip.
    """
    string_ids = [row["route_id"] for row in resources["routes.json"]]
    string_ids += [row["trip_id"] for row in resources["trips.json"]]
    string_ids += [row["service_id"] for row in resources["trips.json"]]
    string_ids += [row["shape_id"] for row in resources["shapes.json"]]
    foreign = sorted({value for value in string_ids if not agency.owns_string_id(value)})
    if foreign:
        raise ValueError(f"{agency.id}: IDs fall in another agency's namespace: {foreign[:10]}")


def remove_agency(resources: dict[str, object], agency: Agency) -> dict[str, object]:
    """Return a copy of merged resources without one agency's rows."""
    keep = lambda value: not agency.owns_string_id(value)  # noqa: E731
    calendar = resources["service_calendar.json"]
    return {
        "routes.json": [r for r in resources["routes.json"] if keep(r["route_id"])],
        "trips.json": [r for r in resources["trips.json"] if keep(r["trip_id"])],
        "shapes.json": [r for r in resources["shapes.json"] if keep(r["shape_id"])],
        "stops_optimized.json": [
            r for r in resources["stops_optimized.json"] if not agency.owns_stop_id(r["id"])
        ],
        "stop_times_optimized.json": {
            trip_id: entries
            for trip_id, entries in resources["stop_times_optimized.json"].items()
            if keep(trip_id)
        },
        "route_service_hours.json": [
            r for r in resources["route_service_hours.json"] if keep(r["route_id"])
        ],
        "service_calendar.json": {
            "calendars": [r for r in calendar["calendars"] if keep(r["service_id"])],
            "exceptions": [r for r in calendar["exceptions"] if keep(r["service_id"])],
        },
    }


def merge(parts: list[dict[str, object]]) -> dict[str, object]:
    """Merge per-agency resources into one set of output files, then validate."""
    merged: dict[str, object] = {
        "routes.json": [],
        "trips.json": [],
        "shapes.json": [],
        "stops_optimized.json": [],
        "stop_times_optimized.json": {},
        "route_service_hours.json": [],
        "service_calendar.json": {"calendars": [], "exceptions": []},
    }
    for part in parts:
        for filename in ("routes.json", "trips.json", "shapes.json",
                         "stops_optimized.json", "route_service_hours.json"):
            merged[filename].extend(part[filename])
        for trip_id, entries in part["stop_times_optimized.json"].items():
            if trip_id in merged["stop_times_optimized.json"]:
                raise ValueError(f"Duplicate stop-time trip_id after merge: {trip_id}")
            merged["stop_times_optimized.json"][trip_id] = entries
        for key in ("calendars", "exceptions"):
            merged["service_calendar.json"][key].extend(part["service_calendar.json"][key])

    merged["shapes.json"].sort(key=lambda row: (row["shape_id"], row["shape_pt_sequence"]))
    merged["stops_optimized.json"].sort(key=lambda row: row["id"])
    merged["stop_times_optimized.json"] = dict(
        sorted(merged["stop_times_optimized.json"].items())
    )
    validate(merged)
    return merged


def load_resources(directory: Path) -> dict[str, object]:
    resources: dict[str, object] = {}
    for filename in RESOURCE_FILES:
        resources[filename] = json.loads((directory / filename).read_text(encoding="utf-8"))
    # Files written before multi-agency support have no agency_id on routes.
    for route in resources["routes.json"]:
        route.setdefault("agency_id", AGENCIES[0].id)
    return resources


def validate(resources: dict[str, object]) -> None:
    routes = resources["routes.json"]
    trips = resources["trips.json"]
    shapes = resources["shapes.json"]
    stops = resources["stops_optimized.json"]
    stop_times = resources["stop_times_optimized.json"]
    service_calendar = resources["service_calendar.json"]

    route_ids = {row["route_id"] for row in routes}
    trip_ids = {row["trip_id"] for row in trips}
    shape_ids = {row["shape_id"] for row in shapes}
    stop_ids = {row["id"] for row in stops}

    if len(route_ids) != len(routes):
        raise ValueError("Duplicate route_id values")
    if len(trip_ids) != len(trips):
        raise ValueError("Duplicate trip_id values")
    if len(stop_ids) != len(stops):
        raise ValueError("Duplicate stop id values")
    shape_points = {(row["shape_id"], row["shape_pt_sequence"]) for row in shapes}
    if len(shape_points) != len(shapes):
        raise ValueError("Duplicate shape points (shape_id, shape_pt_sequence)")
    calendar_ids = [row["service_id"] for row in service_calendar["calendars"]]
    if len(set(calendar_ids)) != len(calendar_ids):
        raise ValueError("Duplicate service_id values in calendars")
    unknown_agencies = {row.get("agency_id") for row in routes} - set(AGENCIES_BY_ID)
    if unknown_agencies:
        raise ValueError(f"Routes with unknown agency_id: {sorted(map(str, unknown_agencies))}")
    route_hour_ids = [row["route_id"] for row in resources["route_service_hours.json"]]
    if len(set(route_hour_ids)) != len(route_hour_ids):
        raise ValueError("Duplicate route_id values in route service hours")

    service_ids = {
        row["service_id"] for row in service_calendar["calendars"]
    }
    service_ids.update(
        row["service_id"] for row in service_calendar["exceptions"]
    )

    unknown_trip_routes = {row["route_id"] for row in trips} - route_ids
    unknown_trip_shapes = {
        row["shape_id"] for row in trips if row["shape_id"] is not None
    } - shape_ids
    trips_without_stop_times = trip_ids - set(stop_times)
    unknown_stop_time_trips = set(stop_times) - trip_ids
    unknown_stop_ids = {
        entry["s"] for entries in stop_times.values() for entry in entries
    } - stop_ids

    failures = {
        "trip route IDs": unknown_trip_routes,
        "trip shape IDs": unknown_trip_shapes,
        "trips without stop times": trips_without_stop_times,
        "stop-time trip IDs": unknown_stop_time_trips,
        "stop-time stop IDs": unknown_stop_ids,
        "trip service IDs": {row["service_id"] for row in trips} - service_ids,
    }
    messages = [
        f"Unknown {label}: {sorted(values)[:10]}"
        for label, values in failures.items()
        if values
    ]
    if messages:
        raise ValueError("\n".join(messages))

    if not all(38.5 <= row["lat"] <= 40.0 and -88.0 <= row["lon"] <= -85.0 for row in stops):
        raise ValueError("One or more stops have coordinates outside the Bloomington region")


def write_resources(resources: dict[str, object], output: Path) -> None:
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="link-gtfs-") as temp_directory:
        temp_path = Path(temp_directory)
        for filename, payload in resources.items():
            destination = temp_path / filename
            destination.write_text(
                json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
                encoding="utf-8",
            )
        for filename in resources:
            (temp_path / filename).replace(output / filename)


def convert_agency(agency: Agency, zip_path: Path | None, url: str | None) -> dict[str, object]:
    source = read_source(agency, zip_path, url)
    with zipfile.ZipFile(io.BytesIO(source)) as archive:
        resources = convert(archive, agency)
    print(
        f"{agency.name}: {len(resources['routes.json'])} routes, "
        f"{len(resources['trips.json'])} trips, "
        f"{len(resources['stops_optimized.json'])} stops"
    )
    return resources


def main() -> int:
    args = parse_args()
    try:
        if args.agency:
            agency = AGENCIES_BY_ID[args.agency]
            existing = remove_agency(load_resources(args.output), agency)
            parts = [existing, convert_agency(agency, args.zip, args.url)]
        else:
            parts = [convert_agency(agency, None, None) for agency in AGENCIES]
        resources = merge(parts)
        write_resources(resources, args.output)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        print(f"GTFS update failed: {error}", file=sys.stderr)
        return 1

    routes = resources["routes.json"]
    trips = resources["trips.json"]
    stops = resources["stops_optimized.json"]
    stop_times = resources["stop_times_optimized.json"]
    print(
        "Updated static GTFS: "
        f"{len(routes)} routes, {len(trips)} trips, {len(stops)} stops, "
        f"{len(stop_times)} stop-time trip entries"
    )
    print(f"Output: {args.output.resolve()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
