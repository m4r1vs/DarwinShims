#!/usr/bin/env python3
"""Checks that the app bundle contains the Reforma fonts. Doesn't start the app."""

import unittest

from harness import APP_PATH

FONTS = [
    f"Reforma2018-{weight}{style}.otf"
    for weight in ("Blanca", "Gris", "Negra")
    for style in ("", "Italica")
]


class TestFonts(unittest.TestCase):
    def test_bundled_fonts_exist(self):
        for name in FONTS:
            path = APP_PATH / "Contents" / "Resources" / name
            self.assertTrue(path.exists(), f"Font missing in bundle: {name}")
            self.assertGreater(path.stat().st_size, 50000, f"Font file is too small: {name}")


if __name__ == "__main__":
    unittest.main()
