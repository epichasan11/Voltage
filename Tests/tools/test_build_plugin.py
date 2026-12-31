#!/usr/bin/env python3
"""Tests for Scripts/build_plugin.py (plugin .rbxmx packaging)."""
from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = ROOT / "Scripts" / "build_plugin.py"
SPEC = importlib.util.spec_from_file_location("build_plugin", SCRIPT_PATH)
build_plugin = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(build_plugin)


class BuildPluginTests(unittest.TestCase):
    def test_round_trip(self):
        source = 'print("hi")\n-- ]]> tricky\nlocal x = [[y]]\n'
        document = build_plugin.build_rbxmx(source)
        self.assertIn('class="Script"', document)
        self.assertIn('name="Name">VoltageBridge', document)
        self.assertEqual(build_plugin.extract_source(document), source)

    def test_real_plugin_source_round_trips(self):
        source = (ROOT / "plugins" / "VoltageBridge.server.lua").read_text(encoding="utf-8")
        document = build_plugin.build_rbxmx(source)
        self.assertEqual(build_plugin.extract_source(document), source)
        self.assertIn("plugin:CreateToolbar", source)
        self.assertIn("/plugin/poll", source)
        self.assertIn("VoltageBridgeServer", source)

    def test_empty_source_rejected(self):
        with self.assertRaises(ValueError):
            build_plugin.build_rbxmx("   \n")


if __name__ == "__main__":
    unittest.main()
