import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
SCRIPT_PATH = PROJECT_ROOT / "apps" / "smart-home-runtime" / "scripts" / "write_edge_proxy.py"
spec = importlib.util.spec_from_file_location("write_edge_proxy", SCRIPT_PATH)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class WriteEdgeProxyTest(unittest.TestCase):
    def test_render_fragment_uses_application_service_key_and_home_assistant_port(self):
        fragment = module.render_fragment({
            "edge_proxy_service_key": "io.nexusgen.smart-home",
            "home_assistant_port": 8123,
        })
        self.assertEqual(fragment, {
            "service_upstreams": {
                "io.nexusgen.smart-home": {
                    "host": "127.0.0.1",
                    "port": 8123,
                }
            },
            "app_proxy": {
                "io.nexusgen.smart-home": {
                    "surface_mode": 2,
                    "response_header_policy": {
                        "frame_embedding": 2,
                    },
                }
            },
        })

    def test_main_writes_fragment_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            defaults = root / "install.defaults.json"
            fragment = root / "edge" / "smart-home.json"
            defaults.write_text(json.dumps({
                "edge_proxy_fragment_path": str(fragment),
                "edge_proxy_service_key": "io.nexusgen.smart-home",
                "home_assistant_port": 8123,
            }), encoding="utf-8")
            original = sys.argv
            try:
                sys.argv = ["write_edge_proxy.py", str(defaults)]
                self.assertEqual(module.main(), 0)
            finally:
                sys.argv = original
            written = json.loads(fragment.read_text(encoding="utf-8"))
            self.assertEqual(written["service_upstreams"]["io.nexusgen.smart-home"]["port"], 8123)
            self.assertEqual(
                written["app_proxy"]["io.nexusgen.smart-home"]["response_header_policy"]["frame_embedding"],
                2,
            )


if __name__ == "__main__":
    unittest.main()
