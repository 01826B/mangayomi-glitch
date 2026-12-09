#!/usr/bin/env python3
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from apple_symbols_glitch import collect, dwarf_file, uuids


@unittest.skipUnless(sys.platform == 'darwin', 'Requires Apple toolchain')
class AppleSymbolsTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.archive = self.root / 'App.xcarchive'
        self.bundle = self.archive / 'Products/Applications/Test.app'
        self.bundle.mkdir(parents=True)
        (self.bundle / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': 'Test'}))
        self.source = self.root / 'test.c'
        self.source.write_text('int answer(void) { return 42; }\n')
        self.binary = self.bundle / 'Test'
        obj = self.root / 'test.o'
        subprocess.run(['xcrun', 'clang', '-g', '-c', str(self.source), '-o', str(obj)], check=True)
        subprocess.run(['xcrun', 'clang', '-dynamiclib', str(obj), '-o', str(self.binary)], check=True)
        self.symbols = self.root / 'dependency/Test.app.dSYM'
        self.symbols.parent.mkdir()
        subprocess.run(['xcrun', 'dsymutil', str(self.binary), '-o', str(self.symbols)], check=True)

    def test_collects_matching_symbols_and_is_idempotent(self):
        for _ in range(2):
            report = collect(self.archive, [self.symbols.parent], {})
            self.assertEqual(report[0]['status'], 'present')
        self.assertEqual(uuids(self.binary), uuids(dwarf_file(self.archive / 'dSYMs/Test.app.dSYM')))

    def test_relative_archive_prefers_existing_symbols(self):
        collect(self.archive, [self.symbols.parent], {})
        previous = Path.cwd()
        try:
            os.chdir(self.root)
            self.assertEqual(collect(Path('App.xcarchive'), [self.symbols.parent], {})[0]['status'], 'present')
        finally:
            os.chdir(previous)

    def test_wrong_uuid_is_not_copied(self):
        self.source.write_text('int answer(void) { return 99; }\n')
        obj = self.root / 'test.o'
        subprocess.run(['xcrun', 'clang', '-g', '-c', str(self.source), '-o', str(obj)], check=True)
        subprocess.run(['xcrun', 'clang', '-dynamiclib', str(obj), '-o', str(self.binary)], check=True)
        report = collect(self.archive, [self.symbols.parent], {})
        self.assertEqual(report[0]['status'], 'missing')
        self.assertFalse((self.archive / 'dSYMs/Test.app.dSYM').exists())

    def test_matching_but_empty_dsym_is_rejected(self):
        shutil.rmtree(self.symbols)
        subprocess.run(['xcrun', 'strip', '-S', str(self.binary)], check=True)
        subprocess.run(['xcrun', 'dsymutil', str(self.binary), '-o', str(self.symbols)],
                       check=True, capture_output=True)
        self.assertEqual(uuids(self.binary), uuids(dwarf_file(self.symbols)))
        self.assertEqual(collect(self.archive, [self.symbols.parent], {})[0]['status'], 'missing')

    def test_plugin_symlink_and_duplicate_bundle_names(self):
        plugins = self.root / 'plugins'
        plugins.mkdir()
        (plugins / 'test_plugin').symlink_to(self.symbols.parent, target_is_directory=True)
        destination = self.archive / 'dSYMs'
        destination.mkdir()
        shutil.copytree(self.symbols, destination / 'Test.app 1.dSYM')
        self.assertEqual(collect(self.archive, [plugins], {})[0]['status'], 'present')
        shutil.rmtree(destination)
        self.assertEqual(collect(self.archive, [plugins], {})[0]['status'], 'present')

    def test_empty_archive_fails(self):
        shutil.rmtree(self.bundle)
        with self.assertRaisesRegex(ValueError, 'no application'):
            collect(self.archive, [], {})

    def test_cli_reports_and_rejects_new_missing_symbols(self):
        known = self.root / 'known.json'
        known.write_text('{}')
        report = self.root / 'report.json'
        args = [sys.executable, str(Path(__file__).with_name('apple_symbols_glitch.py')), str(self.archive),
                '--known-missing', str(known), '--report', str(report)]
        result = subprocess.run(args, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(json.loads(report.read_text())[0]['status'], 'missing')
        known.write_text('{"Test.app": "fixture"}')
        self.assertEqual(subprocess.run(args, capture_output=True).returncode, 0)


if __name__ == '__main__':
    unittest.main()
