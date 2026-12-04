#!/usr/bin/env python3
"""The reviewed import set rejects missing, extra and same-count substituted symbols."""
import tempfile
import unittest
from pathlib import Path

from offline_check import checked_imports


class ImportBaselineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.symbols = Path(__file__).with_name("swiftui-imports.txt").read_text().splitlines()

    def check(self, symbols):
        with tempfile.TemporaryDirectory(prefix="ggapp-imports-") as directory:
            manifest = Path(directory) / "spisyms.c"
            manifest.write_text("const char *const gg_spi_syms[] = {\n" +
                                "".join(f'  "{symbol[1:]}",\n' for symbol in symbols) + "  0};\n")
            return checked_imports(manifest)

    def test_accepts_reviewed_inventory(self):
        self.assertEqual(self.check(self.symbols), set(self.symbols))

    def test_rejects_missing_import(self):
        with self.assertRaises(AssertionError):
            self.check(self.symbols[1:])

    def test_rejects_additional_import(self):
        with self.assertRaises(AssertionError):
            self.check(self.symbols + ["_$s7SwiftUI_UNREVIEWED_TEST_IMPORT"])

    def test_rejects_same_count_substitution(self):
        with self.assertRaises(AssertionError):
            self.check(self.symbols[1:] + ["_$s7SwiftUI_UNREVIEWED_TEST_IMPORT"])


if __name__ == "__main__":
    unittest.main()
