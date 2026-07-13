import importlib.util
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location("render_compose", Path(__file__).with_name("render_compose.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class RenderComposeTest(unittest.TestCase):
    def test_gateway_is_not_host_published_and_runtime_install_is_absent(self):
        compose = module.render({
            "runtime_image": "registry/smart-home-runtime:1",
            "state_root": "/var/lib/nas/apps/smart-home-runtime",
            "ha_port": 8123,
            "node_red_port": 1880,
        })
        self.assertIn('"127.0.0.1:8123:8123"', compose)
        self.assertIn('"127.0.0.1:1880:1880"', compose)
        self.assertEqual(compose.count("  smart-home-runtime:\n"), 1)
        self.assertNotIn("git clone", compose)
        self.assertNotIn("npm install", compose)


if __name__ == "__main__":
    unittest.main()
