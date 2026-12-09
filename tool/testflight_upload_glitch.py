#!/usr/bin/env python3
import base64
import binascii
import os
from pathlib import Path
import plistlib
import re
import secrets
import shlex
import signal
import subprocess
import sys
import tempfile


VARIABLES = ('ASC_API_KEY_FILE', 'ASC_KEY_ID', 'ASC_ISSUER_ID',
             'IOS_SIGNING_P12_BASE64', 'IOS_SIGNING_P12_PASSWORD')


def upload(root, env):
    if env.get('CI_COMMIT_REF_PROTECTED') != 'true':
        raise ValueError('TestFlight requires a protected release tag')
    version = re.search(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)',
                        (root / 'pubspec.yaml').read_text(), re.M)
    if not version or env.get('CI_COMMIT_TAG') != 'v' + version[1]:
        raise ValueError('Release tag must match pubspec.yaml version')
    missing = [name for name in VARIABLES if not env.get(name)]
    if missing:
        raise ValueError('Missing CI variables: ' + ', '.join(missing))
    if not re.fullmatch(r'[A-Z0-9]{10}', env['ASC_KEY_ID']):
        raise ValueError('Invalid ASC_KEY_ID')
    if not re.fullmatch(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}', env['ASC_ISSUER_ID']):
        raise ValueError('Invalid ASC_ISSUER_ID')
    try:
        key = Path(env['ASC_API_KEY_FILE']).read_bytes()
    except (OSError, ValueError):
        raise ValueError('ASC_API_KEY_FILE must be a readable GitLab file variable') from None
    if len(key) > 65536 or not key.startswith(b'-----BEGIN PRIVATE KEY-----'):
        raise ValueError('ASC_API_KEY_FILE must contain a PEM private key')
    try:
        certificate = base64.b64decode(env['IOS_SIGNING_P12_BASE64'], validate=True)
    except (ValueError, binascii.Error):
        raise ValueError('IOS_SIGNING_P12_BASE64 must be valid base64') from None
    if not certificate:
        raise ValueError('IOS_SIGNING_P12_BASE64 is empty')
    options = root / 'ios/ExportOptionsUploadGlitch.plist'
    export = plistlib.loads(options.read_bytes())
    if (export.get('destination') != 'upload' or
            export.get('manageAppVersionAndBuildNumber') is not False or
            export.get('uploadSymbols') is not True):
        raise ValueError('Export options must upload symbols and preserve build numbers')
    child_env = {k: v for k, v in env.items() if k not in VARIABLES}

    def run(command, quiet=False):
        result = subprocess.run(command, cwd=root, env=child_env, text=True,
                                capture_output=quiet)
        if result.returncode:
            raise RuntimeError(f'{Path(command[0]).name} {command[1]} failed (exit {result.returncode})')
        return result.stdout or ''

    with tempfile.TemporaryDirectory(prefix='glitch-testflight-') as directory:
        private = Path(directory)
        api_key = private / 'AuthKey.p8'
        api_key.write_bytes(key)
        api_key.chmod(0o600)
        p12 = private / 'signing.p12'
        p12.write_bytes(certificate)
        p12.chmod(0o600)
        keychain = str(private / 'signing.keychain-db')
        password = secrets.token_urlsafe(32)
        run(['openssl', 'pkey', '-in', str(api_key), '-noout'], quiet=True)
        previous = shlex.split(run(['security', 'list-keychains', '-d', 'user'], quiet=True))
        created = False
        try:
            run(['security', 'create-keychain', '-p', password, keychain], quiet=True)
            created = True
            run(['security', 'set-keychain-settings', '-u', '-t', '21600', keychain], quiet=True)
            run(['security', 'unlock-keychain', '-p', password, keychain], quiet=True)
            run(['security', 'import', str(p12), '-k', keychain,
                 '-P', env['IOS_SIGNING_P12_PASSWORD'], '-T', '/usr/bin/codesign'], quiet=True)
            run(['security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:',
                 '-s', '-k', password, keychain], quiet=True)
            identities = run(['security', 'find-identity', '-v', '-p', 'codesigning', keychain], quiet=True)
            for kind in ('Development', 'Distribution'):
                if f'"Apple {kind}:' not in identities:
                    raise ValueError(f'Signing bundle must include a valid Apple {kind} identity')
            run(['security', 'list-keychains', '-d', 'user', '-s', keychain, *previous], quiet=True)
            auth = ['-allowProvisioningUpdates', '-authenticationKeyPath', str(api_key),
                    '-authenticationKeyID', env['ASC_KEY_ID'],
                    '-authenticationKeyIssuerID', env['ASC_ISSUER_ID']]
            archive = root / 'build/ios/archive/Runner.xcarchive'
            print('Preparing Flutter configuration and archiving with API authentication', flush=True)
            run(['flutter', 'build', 'ios', '--release', '--no-pub', '--no-codesign', '--config-only'])
            run(['xcodebuild', '-workspace', 'ios/Runner.xcworkspace', '-scheme', 'Runner',
                 '-configuration', 'Release', '-destination', 'generic/platform=iOS',
                 '-archivePath', str(archive), *auth, 'archive'])
            app = archive / 'Products/Applications/Runner.app'
            for bundle, identifier in [(app, 'me.espr.mangayomi'),
                    (app / 'PlugIns/DownloadWidgetGlitch.appex', 'me.espr.mangayomi.downloads')]:
                info = plistlib.loads((bundle / 'Info.plist').read_bytes())
                if (info.get('CFBundleIdentifier') != identifier or
                        info.get('CFBundleShortVersionString') != version[1] or
                        info.get('CFBundleVersion') != version[2]):
                    raise ValueError('Archive app/widget identifier or version mismatch')
            run([sys.executable, 'tool/apple_symbols_glitch.py', str(archive),
                 '--search', 'ios/Frameworks', '--search', 'ios/Pods', '--search', 'ios/.symlinks/plugins',
                 '--known-missing', 'tool/apple_symbols_missing_glitch.json',
                 '--report', 'build/ios/symbols-report.json'])
            print('Uploading archive with API authentication', flush=True)
            run(['xcodebuild', '-exportArchive', '-archivePath', str(archive),
                 '-exportOptionsPlist', str(options), '-exportPath', 'build/ios/testflight', *auth])
        finally:
            if created:
                try:
                    run(['security', 'list-keychains', '-d', 'user', '-s', *previous], quiet=True)
                finally:
                    run(['security', 'delete-keychain', keychain], quiet=True)


def main():
    def interrupted(signum, frame):
        raise SystemExit(128 + signum)
    signal.signal(signal.SIGTERM, interrupted)
    try:
        upload(Path(__file__).resolve().parent.parent, dict(os.environ))
    except (ValueError, RuntimeError, OSError):
        error = sys.exc_info()[1]
        print(str(error) if isinstance(error, (ValueError, RuntimeError))
              else 'Required build tool or file is unavailable', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
