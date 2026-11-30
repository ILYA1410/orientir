import concurrent.futures
import unittest
from unittest.mock import patch

from infra.relay import Broker, HEARTBEAT_TTL


class RelayTest(unittest.TestCase):
    def setUp(self):
        self.broker = Broker({"phone_token": "test", "stations": {"primary": "a", "backup": "b"}})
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

    def test_prefers_available_vision_model(self):
        self.mark(self.primary, vision=False)
        self.mark(self.backup)
        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            response = pool.submit(self.broker.dispatch, "/ask?jpeg_bytes=3", b"abc")
            job = self.accept(self.backup)
            self.reply(self.backup, job, "vision")
            self.assertEqual(response.result(timeout=1), (200, {"text": "vision"}))
