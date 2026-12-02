"""Check real input forwarding that the bounded Terraform mock suites omit.

Run: uv run --with 'python-hcl2<8' python tests/check_metrics_ha_wiring.py
"""
from pathlib import Path
import unittest
import hcl2

ROOT = Path(__file__).resolve().parents[1]


def blocks(filename, kind):
    with (ROOT / filename).open() as source:
        return {key: value for block in hcl2.load(source).get(kind, [])
                for key, value in block.items()}


class MetricsWiring(unittest.TestCase):
    def test_owned_exporter_receives_ha_overlay(self):
        owned = blocks("main.tf", "module")["this"]
        self.assertEqual(owned["kube_state_metrics"], {
            "extra_configs": "${local.kube_state_metrics_chart_overrides}"
        })


if __name__ == "__main__":
    unittest.main()
