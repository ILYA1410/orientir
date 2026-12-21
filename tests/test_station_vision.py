import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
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

    def test_downloads_missing_selected_model_before_loading(self):
        self.vision.model = "qwen3-vl-2b-instruct"
        with patch.object(self.vision, "command", side_effect=self.cli), \
             patch.object(self.vision, "available_model", side_effect=[None, "lmstudio-community/qwen3-vl-2b-instruct"]), \
             patch.object(self.vision, "download", return_value=True) as download:
            self.vision.prepare(self.stopping)
            download.assert_called_once_with(self.stopping)
            self.assertIn("lmstudio-community/qwen3-vl-2b-instruct",
                          next(args for args in self.commands if args[0] == "load"))

    def test_does_not_download_available_selected_model(self):
        self.vision.model = "qwen3-vl-8b-instruct"
        with patch.object(self.vision, "command", side_effect=self.cli), \
             patch.object(self.vision, "available_model", return_value=self.vision.model), \
             patch.object(self.vision, "download") as download:
            self.vision.prepare(self.stopping)
            download.assert_not_called()
            self.assertIn(self.vision.identifier, self.loaded)

    def test_downloads_projector_and_weights_to_configured_directory(self):
        self.vision.model = "qwen3-vl-2b-instruct"
        with TemporaryDirectory() as directory:
            home = Path(directory)
            settings = home / ".lmstudio"
            settings.mkdir()
            models = home / "custom models"
            (settings / "settings.json").write_text(json.dumps({"downloadsFolder": str(models)}))
            commands = []

            def fake_download(args, **kwargs):
                commands.append(args)
                Path(args[args.index("--output") + 1]).write_bytes(b"test")
                process = unittest.mock.Mock()
                process.poll.return_value = process.returncode = 0
                return process

            with patch("infra.start_station.Path.home", return_value=home), \
                 patch("infra.start_station.subprocess.Popen", side_effect=fake_download):
                self.assertTrue(self.vision.download(self.stopping))
                self.assertTrue(self.vision.download(self.stopping))
            self.assertEqual(len(commands), 2)
            repository = models / "lmstudio-community" / "Qwen3-VL-2B-Instruct-GGUF"
            self.assertTrue((repository / "mmproj-Qwen3-VL-2B-Instruct-F16.gguf").is_file())
            self.assertTrue((repository / "Qwen3-VL-2B-Instruct-Q4_K_M.gguf").is_file())
            self.assertTrue(all(args[-1].startswith("https://huggingface.co/") for args in commands))
