import json
from pathlib import Path
import sys
from threading import Event
import unittest
from unittest.mock import patch


if sys.platform != "win32":
    raise unittest.SkipTest("The workstation launcher is for Windows")

from infra.start_station import StationVision


class StationVisionTest(unittest.TestCase):
    def setUp(self):
        self.vision = StationVision(Path("another folder/worker.local.json"), "test-vision")
        self.vision.cli = Path(__file__)
        self.stopping = Event()
        self.commands = []
        self.loaded = set()
        self.server_running = False

    def cli(self, *args, **kwargs):
        self.commands.append(args)
        if args[:2] == ("server", "status"):
            return json.dumps({"running": self.server_running, "port": 1234})
        if args[:2] == ("server", "start"):
            self.server_running = True
        elif args[:2] == ("server", "stop"):
            self.server_running = False
        elif args[0] == "ps":
            return json.dumps([{"identifier": identifier} for identifier in self.loaded])
        elif args[0] == "load":
            self.assertIn("--identifier", args)
            self.loaded.add(args[args.index("--identifier") + 1])
        elif args[0] == "unload":
            self.loaded.remove(args[1])
        return ""

    def test_stop_unloads_model_and_stops_owned_server(self):
        with patch.object(self.vision, "command", side_effect=self.cli):
            self.vision.prepare(self.stopping)
            self.assertEqual(self.loaded, {self.vision.identifier})
            self.assertTrue(self.server_running)
            self.assertTrue(self.vision.close())
        self.assertFalse(self.server_running)
        self.assertEqual(self.loaded, set())

    def test_stop_preserves_preexisting_server_and_other_models(self):
        self.server_running = True
        self.loaded.add("other-model")
        with patch.object(self.vision, "command", side_effect=self.cli):
            self.vision.prepare(self.stopping)
            self.assertIn(self.vision.identifier, self.loaded)
            self.assertTrue(self.vision.close())
        self.assertEqual(self.loaded, {"other-model"})
        self.assertTrue(self.server_running)
        self.assertNotIn(("server", "stop"), self.commands)

    def test_stop_during_startup_cleans_up_the_api_before_model_load(self):
        def stop_when_api_starts(*args, **kwargs):
            result = self.cli(*args, **kwargs)
            if args[:2] == ("server", "start"):
                self.stopping.set()
            return result

        with patch.object(self.vision, "command", side_effect=stop_when_api_starts):
            self.vision.prepare(self.stopping)
            self.assertTrue(self.vision.close())
        self.assertFalse(self.server_running)
        self.assertFalse(any(args[0] == "load" for args in self.commands))
