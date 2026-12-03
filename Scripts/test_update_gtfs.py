import io
import unittest
import zipfile

import update_gtfs


BT = update_gtfs.AGENCIES_BY_ID["bt"]
IU = update_gtfs.AGENCIES_BY_ID["iu"]


class GTFSConversionTests(unittest.TestCase):
    def make_archive(
        self,
        include_regular_calendar: bool = True,
        route_id: str = "r1",
        stop_id: int = 10,
        trip_id: str = "t1",
    ) -> zipfile.ZipFile:
        files = {
            "routes.txt": (
                "route_id,route_short_name,route_long_name,route_color\n"
                f"{route_id},1,Test Route,112233\n"
            ),
            "trips.txt": (
                "route_id,service_id,trip_id,shape_id,trip_headsign,direction_id,block_id\n"
                f"{route_id},svc,{trip_id},shape1,Downtown,0,\n"
            ),
            "shapes.txt": (
                "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\n"
                "shape1,39.1,-86.5,1\n"
            ),
            "stops.txt": (
                "stop_id,stop_name,stop_lat,stop_lon,location_type\n"
                f"{stop_id},Test Stop,39.1,-86.5,0\n"
            ),
            "stop_times.txt": (
                "trip_id,arrival_time,departure_time,stop_id,stop_sequence\n"
                f"{trip_id},25:05:00,25:05:00,{stop_id},5\n"
            ),
            "calendar_dates.txt": "service_id,date,exception_type\nsvc,20260825,1\n",
        }
        if include_regular_calendar:
            files["calendar.txt"] = (
                "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n"
                "svc,1,1,1,1,1,0,0,20260101,20261231\n"
            )

        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            for name, contents in files.items():
                archive.writestr(name, contents)
        buffer.seek(0)
        return zipfile.ZipFile(buffer)

    def test_preserves_stop_sequence_and_service_exceptions(self) -> None:
        with self.make_archive() as archive:
            resources = update_gtfs.convert(archive)

        self.assertEqual(
            resources["stop_times_optimized.json"]["t1"][0],
            {"s": 10, "a": "25:05:00", "q": 5},
        )
        self.assertEqual(
            resources["service_calendar.json"]["exceptions"][0],
            {"service_id": "svc", "date": "20260825", "exception_type": 1},
        )

    def test_accepts_calendar_dates_only_feed(self) -> None:
        with self.make_archive(include_regular_calendar=False) as archive:
            resources = update_gtfs.convert(archive)

        self.assertEqual(resources["service_calendar.json"]["calendars"], [])
        self.assertEqual(len(resources["service_calendar.json"]["exceptions"]), 1)

    def test_bloomington_transit_ids_are_unchanged(self) -> None:
        with self.make_archive(route_id="7", stop_id=1) as archive:
            resources = update_gtfs.convert(archive, BT)

        self.assertEqual(resources["routes.json"][0]["route_id"], "7")
        self.assertEqual(resources["routes.json"][0]["agency_id"], "bt")
        self.assertEqual(resources["stops_optimized.json"][0]["id"], 1)
        self.assertEqual(resources["trips.json"][0]["service_id"], "svc")

    def test_iu_ids_are_namespaced(self) -> None:
        with self.make_archive(route_id="7", stop_id=1) as archive:
            resources = update_gtfs.convert(archive, IU)

        self.assertEqual(resources["routes.json"][0]["route_id"], "iu:7")
        self.assertEqual(resources["routes.json"][0]["agency_id"], "iu")
        trip = resources["trips.json"][0]
        self.assertEqual(
            (trip["route_id"], trip["trip_id"], trip["service_id"], trip["shape_id"]),
            ("iu:7", "iu:t1", "iu:svc", "iu:shape1"),
        )
        self.assertEqual(resources["stops_optimized.json"][0]["id"], 10_000_001)
        self.assertEqual(
            resources["stop_times_optimized.json"]["iu:t1"][0]["s"], 10_000_001
        )
        self.assertEqual(
            resources["service_calendar.json"]["calendars"][0]["service_id"], "iu:svc"
        )
        self.assertEqual(resources["route_service_hours.json"][0]["route_id"], "iu:7")

    def test_merge_keeps_colliding_raw_ids_apart(self) -> None:
        with self.make_archive(route_id="7", stop_id=1) as bt_archive, \
                self.make_archive(route_id="7", stop_id=1) as iu_archive:
            merged = update_gtfs.merge(
                [update_gtfs.convert(bt_archive, BT), update_gtfs.convert(iu_archive, IU)]
            )

        self.assertEqual(
            sorted(row["route_id"] for row in merged["routes.json"]), ["7", "iu:7"]
        )
        self.assertEqual(
            [row["id"] for row in merged["stops_optimized.json"]], [1, 10_000_001]
        )
        self.assertEqual(set(merged["stop_times_optimized.json"]), {"t1", "iu:t1"})

    def test_merge_rejects_duplicate_ids(self) -> None:
        with self.make_archive() as first, self.make_archive() as second:
            parts = [update_gtfs.convert(first, BT), update_gtfs.convert(second, BT)]

        with self.assertRaises(ValueError):
            update_gtfs.merge(parts)

    def test_rejects_stop_id_outside_agency_block(self) -> None:
        with self.make_archive(stop_id=update_gtfs.STOP_ID_BLOCK) as archive:
            with self.assertRaises(ValueError):
                update_gtfs.convert(archive, BT)

    def test_rejects_raw_id_in_another_agency_namespace(self) -> None:
        with self.make_archive(trip_id="iu:t1") as archive:
            with self.assertRaises(ValueError):
                update_gtfs.convert(archive, BT)

    def test_remove_agency_keeps_other_agency(self) -> None:
        with self.make_archive(route_id="7") as bt_archive, \
                self.make_archive(route_id="7") as iu_archive:
            merged = update_gtfs.merge(
                [update_gtfs.convert(bt_archive, BT), update_gtfs.convert(iu_archive, IU)]
            )

        without_iu = update_gtfs.remove_agency(merged, IU)
        self.assertEqual([row["route_id"] for row in without_iu["routes.json"]], ["7"])
        self.assertEqual([row["id"] for row in without_iu["stops_optimized.json"]], [10])
        self.assertEqual(list(without_iu["stop_times_optimized.json"]), ["t1"])

        without_bt = update_gtfs.remove_agency(merged, BT)
        self.assertEqual([row["route_id"] for row in without_bt["routes.json"]], ["iu:7"])
        self.assertEqual(
            [row["service_id"] for row in without_bt["service_calendar.json"]["calendars"]],
            ["iu:svc"],
        )


if __name__ == "__main__":
    unittest.main()
