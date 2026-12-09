#!/usr/bin/env python3
import argparse
import json
import plistlib
import re
import shutil
import subprocess
from pathlib import Path


def uuids(path):
    result = subprocess.run(
        ['xcrun', 'dwarfdump', '--uuid', str(path)],
        check=True, capture_output=True, text=True,
    )
    return set(re.findall(r'UUID: ([A-F0-9-]+) \(([^)]+)\)', result.stdout))


def dwarf_file(bundle):
    files = list((bundle / 'Contents/Resources/DWARF').glob('*'))
    if len(files) != 1 or not files[0].is_file():
        raise ValueError(f'Invalid dSYM bundle: {bundle}')
    return files[0]


def has_debug_info(path):
    result = subprocess.run(
        ['xcrun', 'dwarfdump', '--debug-info', '--recurse-depth=0', str(path)],
        check=True, capture_output=True, text=True,
    )
    return 'DW_TAG_compile_unit' in result.stdout


def collect(archive, roots, known_missing):
    destination = archive / 'dSYMs'
    destination.mkdir(exist_ok=True)
    candidates = {}
    search = [destination, *roots]
    for root in roots:
        if root.is_dir():
            search.extend(child.resolve() for child in root.iterdir()
                          if child.is_symlink() and child.is_dir())
    for root in search:
        for bundle in root.rglob('*.dSYM'):
            file = dwarf_file(bundle)
            for uuid in uuids(file):
                candidates.setdefault(uuid, []).append(bundle)
    report = []
    applications = archive / 'Products/Applications'
    bundles = [p for p in applications.rglob('*')
               if p.is_dir() and p.suffix in ('.app', '.appex', '.framework')]
    if not any(p.suffix == '.app' for p in bundles):
        raise ValueError('Archive has no application')
    for bundle in sorted(bundles):
        with (bundle / 'Info.plist').open('rb') as stream:
            executable = plistlib.load(stream)['CFBundleExecutable']
        binary = bundle / executable
        required = uuids(binary)
        if not required:
            raise ValueError(f'No Mach-O UUID: {binary}')
        matches = {candidate for uuid in required for candidate in candidates.get(uuid, [])}
        valid = [candidate for candidate in sorted(matches)
                 if required <= uuids(dwarf_file(candidate)) and has_debug_info(dwarf_file(candidate))]
        status = 'missing'
        if valid:
            source = next((candidate for candidate in valid
                           if candidate.parent.resolve() == destination.resolve()), valid[0])
            target = destination / (bundle.name + '.dSYM')
            if source.parent.resolve() != destination.resolve():
                if target.exists():
                    raise ValueError(f'Refusing to overwrite mismatched symbols: {target}')
                shutil.copytree(source, target)
            status = 'present'
        report.append({'binary': str(binary.relative_to(archive)),
                       'uuids': sorted(required), 'status': status,
                       'known_missing': bundle.name in known_missing})
    return report


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('archive', type=Path)
    parser.add_argument('--search', action='append', type=Path, default=[])
    parser.add_argument('--known-missing', type=Path, required=True)
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    known = json.loads(args.known_missing.read_text())
    report = collect(args.archive, args.search, known)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n')
    missing = [item for item in report if item['status'] == 'missing']
    for item in missing:
        print('Missing dSYM:', item['binary'], '(known)' if item['known_missing'] else '(NEW)')
    print(f'{len(report) - len(missing)}/{len(report)} binaries have matching nonempty dSYMs')
    if any(not item['known_missing'] for item in missing):
        raise SystemExit('New missing dSYMs; see symbol report')


if __name__ == '__main__':
    main()
