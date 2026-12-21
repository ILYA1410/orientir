import concurrent.futures
import unittest
from unittest.mock import patch

from infra.relay import Broker, CLIENT_TTL, HEARTBEAT_TTL, LEGACY_MAX_AUDIO, MAX_ACTIVE_CLIENTS, MAX_AUDIO, MAX_STATIONS


class RelayTest(unittest.TestCase):
    def setUp(self):
        self.broker = Broker({})
        for name in ("primary", "backup"):
            self.broker.station_request(name, "127.0.0.1", "heartbeat", {})
        self.primary, self.backup = self.broker.stations.values()

    def mark(self, station, ready=True, vision=True):
        self.broker.worker(station, "heartbeat", {"ready": ready, "speech": True, "vision": vision})

    def accept(self, station):
        return self.broker.worker(station, "poll", {})[1]["job"]

    def reply(self, station, job, text):
        self.broker.worker(station, "result", {"id": job["id"], "status": 200, "data": {"text": text}})

    def test_retries_in_flight_request_on_backup(self):
        self.mark(self.primary)
        self.mark(self.backup)
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            response = pool.submit(self.broker.dispatch, "/ask?jpeg_bytes=3", b"abc")
            primary_job = self.accept(self.primary)
            self.mark(self.primary, ready=False)
            backup_job = self.accept(self.backup)
            self.assertEqual(backup_job, primary_job)
            self.reply(self.primary, primary_job, "stale")
            self.assertFalse(response.done())
            self.reply(self.backup, backup_job, "reserve")
            self.assertEqual(response.result(timeout=1), (200, {"text": "reserve"}))

    def test_expired_heartbeat_makes_station_unavailable(self):
        with patch("infra.relay.time.monotonic", return_value=100):
            self.mark(self.primary)
            self.assertEqual(self.broker.health()[0], 200)
        with patch("infra.relay.time.monotonic", return_value=100 + HEARTBEAT_TTL):
            self.assertEqual(self.broker.health()[0], 503)

    def test_unknown_workstation_registers_and_capacity_is_reclaimed(self):
        broker = Broker({})
        with patch("infra.relay.time.monotonic", return_value=100):
            for i in range(MAX_STATIONS):
                self.assertEqual(broker.station_request(f"station-{i}", "192.0.2.1",
                    "heartbeat", {"ready": True})[0], 200)
            self.assertEqual(broker.station_request("overflow", "192.0.2.1",
                "heartbeat", {"ready": True})[0], 429)
            self.assertEqual(broker.station_request("station-0", "192.0.2.2",
                "heartbeat", {"ready": True})[0], 409)
        with patch("infra.relay.time.monotonic", return_value=100 + HEARTBEAT_TTL):
            self.assertEqual(broker.station_request("new", "192.0.2.2",
                "heartbeat", {"ready": True})[0], 200)
            self.assertEqual(list(broker.stations), ["new"])

    def test_long_audio_only_goes_to_a_station_that_accepts_it(self):
        self.mark(self.primary)
        self.assertEqual(self.broker.health()[1]["max_audio_bytes"], LEGACY_MAX_AUDIO)
        long_question = b"abc" + bytes(16 * 32_000)
        self.assertEqual(self.broker.dispatch("/ask?jpeg_bytes=3", long_question)[0], 413)
        self.broker.worker(self.backup, "heartbeat", {"ready": True, "speech": True,
                                                      "max_audio_bytes": MAX_AUDIO})
        self.assertEqual(self.broker.health()[1]["max_audio_bytes"], MAX_AUDIO)
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            response = pool.submit(self.broker.dispatch, "/ask?jpeg_bytes=3", long_question)
            job = self.accept(self.backup)
            self.reply(self.backup, job, "accepted")
            self.assertEqual(response.result(timeout=1)[0], 200)

    def test_monitor_only_returns_active_anonymous_clients(self):
        with patch("infra.relay.time.monotonic", return_value=100):
            old = self.broker.note_client("192.0.2.1")
            other = self.broker.note_client("192.0.2.2")
            self.assertNotEqual(old, other)
            self.assertRegex(old, r"^[0-9a-f]{16}$")
        with patch("infra.relay.time.monotonic", return_value=101 + CLIENT_TTL):
            self.assertEqual(self.broker.note_client("192.0.2.2"), other)
            self.assertEqual(self.broker.worker(self.primary, "heartbeat", {"monitor": True}),
                             (200, {"clients": [other]}))
            self.assertEqual(self.broker.worker(self.backup, "heartbeat", {}), (200, {}))

    def test_recent_clients_are_bounded(self):
        oldest = self.broker.note_client("192.0.2.1")
        for i in range(MAX_ACTIVE_CLIENTS):
            self.broker.note_client(f"2001:db8::{i:x}")
        _, payload = self.broker.worker(self.primary, "heartbeat", {"monitor": True})
        self.assertEqual(len(payload["clients"]), MAX_ACTIVE_CLIENTS)
        self.assertNotIn(oldest, payload["clients"])

    def test_guest_limits_clients_separately_from_authenticated_dispatch(self):
        with patch.object(self.broker, "dispatch", return_value=(200, {})) as dispatch:
            with patch("infra.relay.time.monotonic", return_value=1):
                self.assertEqual(self.broker.dispatch_guest("/frame", b"a", "first")[0], 200)
                self.assertEqual(self.broker.dispatch_guest("/frame", b"a", "second")[0], 429)
                self.assertEqual(self.broker.dispatch_guest("/ask?jpeg_bytes=1", b"a", "first")[0], 200)
            with patch("infra.relay.time.monotonic", return_value=1.2):
                self.assertEqual(self.broker.dispatch_guest("/frame", b"a", "first")[0], 429)
                self.assertEqual(self.broker.dispatch_guest("/frame", b"a", "second")[0], 200)
                self.assertEqual(self.broker.dispatch("/frame", b"a")[0], 200)
            self.assertEqual(dispatch.call_count, 4)

    def test_prefers_available_vision_model(self):
        self.mark(self.primary, vision=False)
        self.mark(self.backup)
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            response = pool.submit(self.broker.dispatch, "/ask?jpeg_bytes=3", b"abc")
            job = self.accept(self.backup)
            self.reply(self.backup, job, "vision")
            self.assertEqual(response.result(timeout=1), (200, {"text": "vision"}))
