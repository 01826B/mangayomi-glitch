#!/usr/bin/env python3
import base64
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from testflight_upload_glitch import VARIABLES, upload


class UploadTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / 'pubspec.yaml').write_text('version: 0.9.297+13002\n')
        (self.root / 'ios').mkdir()
        (self.root / 'ios/ExportOptionsUploadGlitch.plist').write_bytes(plistlib.dumps({
            'destination': 'upload', 'manageAppVersionAndBuildNumber': False, 'uploadSymbols': True}))
        self.key = self.root / 'key.p8'
        self.key.write_text('-----BEGIN PRIVATE KEY-----\ntest fixture\n')
        self.env = dict(CI_COMMIT_REF_PROTECTED='true', CI_COMMIT_TAG='v0.9.297',
                        ASC_API_KEY_FILE=str(self.key), ASC_KEY_ID='ABCDEFGHIJ',
                        ASC_ISSUER_ID='12345678-1234-1234-1234-123456789012',
                        IOS_SIGNING_P12_BASE64=base64.b64encode(b'fixture').decode(),
                        IOS_SIGNING_P12_PASSWORD='secret-password', PATH='/usr/bin')
        self.commands = []
        self.private = None
        self.failure = None
        self.wrong_version = False
        self.identities = '"Apple Development: fixture"\n"Apple Distribution: fixture"'

    def run_command(self, command, **kwargs):
        self.commands.append(command)
        self.assertFalse(set(VARIABLES) & kwargs['env'].keys())
        if command[:2] == ['openssl', 'pkey']:
            self.private = Path(command[3]).parent
            self.assertEqual(self.private.stat().st_mode & 0o777, 0o700)
            for name in ('AuthKey.p8', 'signing.p12'):
                self.assertEqual((self.private / name).stat().st_mode & 0o777, 0o600)
        if command[:2] == self.failure:
            return subprocess.CompletedProcess(command, 1, '', 'secret-password')
        if command == ['security', 'list-keychains', '-d', 'user']:
            return subprocess.CompletedProcess(command, 0, '"/Users/test/Library/Keychains/login keychain-db"\n', '')
        if command[:2] == ['security', 'find-identity']:
            return subprocess.CompletedProcess(command, 0, self.identities, '')
        if command[0] == 'xcodebuild' and command[-1] == 'archive':
            app = self.root / 'build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app'
            for path, identifier in [(app, 'me.espr.mangayomi'),
                    (app / 'PlugIns/DownloadWidgetGlitch.appex', 'me.espr.mangayomi.downloads')]:
                path.mkdir(parents=True, exist_ok=True)
                (path / 'Info.plist').write_bytes(plistlib.dumps({
                    'CFBundleIdentifier': identifier, 'CFBundleShortVersionString': '0.9.297',
                    'CFBundleVersion': '13001' if self.wrong_version else '13002'}))
        return subprocess.CompletedProcess(command, 0, '', '')

    def assert_cleaned(self):
        self.assertFalse(self.private.exists())
        self.assertEqual(self.commands[-2], ['security', 'list-keychains', '-d', 'user', '-s',
                                            '/Users/test/Library/Keychains/login keychain-db'])
        self.assertEqual(self.commands[-1][:2], ['security', 'delete-keychain'])

    def test_upload_uses_api_for_archive_and_export(self):
        with patch('testflight_upload_glitch.subprocess.run', side_effect=self.run_command):
            upload(self.root, self.env)
        xcode = [c for c in self.commands if c[0] == 'xcodebuild']
        self.assertEqual(len(xcode), 2)
        for command in xcode:
            self.assertIn('-allowProvisioningUpdates', command)
            self.assertEqual(command[command.index('-authenticationKeyID') + 1], 'ABCDEFGHIJ')
            self.assertIn('-authenticationKeyIssuerID', command)
            self.assertIn('-authenticationKeyPath', command)
        symbols = next(i for i, c in enumerate(self.commands) if c[1] == 'tool/apple_symbols_glitch.py')
        self.assertLess(symbols, self.commands.index(xcode[1]))
        flutter = next(c for c in self.commands if c[0] == 'flutter')
        self.assertIn('--config-only', flutter)
        self.assertNotIn('ipa', flutter)
        self.assert_cleaned()

    def test_invalid_inputs_do_not_start_tools(self):
        for field, value in [('CI_COMMIT_REF_PROTECTED', 'false'), ('CI_COMMIT_TAG', 'v0.9.296'),
                             ('ASC_KEY_ID', ''), ('ASC_KEY_ID', 'invalid'),
                             ('ASC_ISSUER_ID', 'invalid'), ('ASC_API_KEY_FILE', '/missing'),
                             ('IOS_SIGNING_P12_BASE64', 'invalid')]:
            with self.subTest(field=field, value=value), patch('testflight_upload_glitch.subprocess.run') as run:
                with self.assertRaises(ValueError):
                    upload(self.root, {**self.env, field: value})
                run.assert_not_called()

    def test_failures_restore_keychains_without_exposing_password(self):
        for failure in [['security', 'import'], ['flutter', 'build'], ['xcodebuild', '-workspace'],
                        ['xcodebuild', '-exportArchive'], [sys.executable, 'tool/apple_symbols_glitch.py']]:
            with self.subTest(failure=failure):
                self.commands = []
                self.failure = failure
                with patch('testflight_upload_glitch.subprocess.run', side_effect=self.run_command):
                    with self.assertRaises(RuntimeError) as error:
                        upload(self.root, self.env)
                self.assertNotIn('secret-password', str(error.exception))
                self.assert_cleaned()

    def test_version_mismatch_prevents_upload(self):
        self.wrong_version = True
        with patch('testflight_upload_glitch.subprocess.run', side_effect=self.run_command):
            with self.assertRaisesRegex(ValueError, 'version mismatch'):
                upload(self.root, self.env)
        self.assertFalse(any('-exportArchive' in c for c in self.commands))
        self.assert_cleaned()

    def test_missing_signing_identity_prevents_build(self):
        self.identities = '"Apple Development: fixture"'
        with patch('testflight_upload_glitch.subprocess.run', side_effect=self.run_command):
            with self.assertRaisesRegex(ValueError, 'Distribution'):
                upload(self.root, self.env)
        self.assertFalse(any(c[0] == 'flutter' for c in self.commands))
        self.assert_cleaned()

    def test_interruption_cleans_up(self):
        def interrupt(command, **kwargs):
            if command[0] == 'flutter':
                raise SystemExit(143)
            return self.run_command(command, **kwargs)
        with patch('testflight_upload_glitch.subprocess.run', side_effect=interrupt):
            with self.assertRaises(SystemExit):
                upload(self.root, self.env)
        self.assert_cleaned()


if __name__ == '__main__':
    unittest.main()
