#!/usr/bin/env python3
r"""Check a prebuilt Debug-iphonesimulator/Nekularity.app on a NEW disposable device.

python3 scripts/check-media-shelf-upgrade.py --self-test
python3 scripts/check-media-shelf-upgrade.py --app /path/to/Debug-iphonesimulator/Nekularity.app \
    --runtime com.apple.CoreSimulator.SimRuntime.iOS-26-0

Requires Python 3.10+, the default CoreSimulator device set and an installed
compatible iOS runtime. Never accepts a UDID. Only this run's device is deleted.
The optional Darwin immutable-file check exercises retry on a new app launch;
MediaArtworkPrivacyTests covers in-memory filtering and same-process flush.
"""

import argparse
import base64
import copy
import json
import os
from pathlib import Path
import plistlib
import re
import signal
import stat
import subprocess
import sys
import time
import uuid


BUNDLE = 'com.laincat.nekularity'
SUPPORT = Path('Library/Application Support/Nekularity')


class CheckFailed(Exception):
    """Only constant, non-sensitive check names may reach the terminal."""


def require(ok, check):
    if not ok:
        raise CheckFailed(check)


def encode(value):
    return json.dumps(value, separators=(',', ':'), sort_keys=True, allow_nan=False).encode()


def fixture():
    marker = uuid.uuid4().hex
    base = 'http://127.0.0.1:1'
    # There are no installed sources, media server records or credentials.
    # Both remote identities deliberately share the source label AND item ID.
    video = dict(source='NAS', id='7', title='Series', kind='video', chapterIndex=1, duration=100)
    book = dict(source='comic', id='7', title='Book', cover=base + '/book.jpg')
    rows = [
        dict(video, serverID='server-a', time=50, seconds=31,
             cover=base + '/Items/7/Images/Primary?maxHeight=480&api_key=' + marker),
        dict(video, serverID='server-b', time=40, seconds=62,
             cover=base + '/session/' + marker),
        dict(video, time=30, seconds=23, cover=base + '/Items/7/Images/Primary?API%5FKEY=' + marker),
        dict(video, serverID='server-a', id='8', time=25, seconds=17,
             cover='/Items/8/Images/Primary?maxHeight=480'),
        dict(video, source='ordinary', time=20, seconds=14, cover=base + '/poster.jpg?size=4'),
        dict(book, chapterIndex=2, chapterID='c3', chapter='Chapter', page=3, pageCount=8, time=10),
    ]
    original = dict(history=rows, folders=[dict(name='Books', items=[book])])
    expected = copy.deepcopy(original)
    for row in expected['history'][:3]:
        del row['cover']
    raw = encode(original)
    require(raw.count(marker.encode()) == 3, 'fixture-marker-count')
    return raw, expected, marker.encode()


def verify_clean(raw, expected, marker):
    require(marker not in raw, 'shelf-marker')
    try:
        actual = json.loads(raw)
    except (ValueError, UnicodeError):
        raise CheckFailed('shelf-json') from None
    # Compare every field and row in order, including the unbound legacy row.
    # Canonical JSON also distinguishes booleans from integers.
    require(encode(actual) == encode(expected), 'shelf-semantic-preservation')


def checked_file(path):
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_size < 1 << 20,
            'fixture-file-boundary')
    return path.read_bytes(), info.st_ino, info.st_mtime_ns


def fresh_device(devices, previous, name, runtime):
    matches = [d for key, group in devices.items() for d in group
               if key == runtime and d['name'] == name]
    require(len(matches) == 1, 'device-ownership')
    device = matches[0]
    identifier = device['udid'].upper()
    require(str(uuid.UUID(identifier)).upper() == identifier, 'device-id')
    require(all(identifier != old.upper() for old in previous), 'existing-device')
    return device


def checked_container(data, path):
    require(path.is_absolute() and path.is_dir() and not path.is_symlink(), 'container-path')
    expected = data / 'Containers/Data/Application'
    require(path.resolve().parent == expected and str(uuid.UUID(path.name)).upper() == path.name.upper(),
            'container-ownership')
    return path.resolve()


def simctl(*args, timeout=30, child=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith(('SIMCTL_CHILD_', 'DYLD_', 'SIMULATOR_'))}
    if child:
        env.update({'SIMCTL_CHILD_' + key: value for key, value in child.items()})
    try:
        result = subprocess.run(['xcrun', 'simctl', *args], env=env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        raise CheckFailed('simctl-' + args[0] + '-unavailable-or-timeout') from None
    require(result.returncode == 0, 'simctl-' + args[0])
    return result.stdout


def devices():
    return json.loads(simctl('list', 'devices', '--json'))['devices']


def check_app(app):
    require(app.name == 'Nekularity.app' and app.parent.name == 'Debug-iphonesimulator', 'debug-product')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    require(info.get('CFBundleIdentifier') == BUNDLE and info.get('CFBundleExecutable') == 'Nekularity'
            and 'iPhoneSimulator' in info.get('CFBundleSupportedPlatforms', [])
            and (app / 'Nekularity').is_file(), 'simulator-product')


class Trial:
    def __init__(self, runtime, device_type):
        self.runtime = runtime
        self.device_type = device_type
        self.name = 'Nekularity-shelf-' + str(uuid.uuid4())
        self.previous = set()
        self.udid = None
        self.creation_started = False
        self.pids = set()
        self.markers = []
        self.profile = str(uuid.uuid4()).upper()

    def owned(self):
        device = fresh_device(devices(), self.previous, self.name, self.runtime)
        require(device['udid'] == self.udid, 'device-replaced')
        return device

    def create(self, app):
        inventory = devices()
        self.previous = {d['udid'] for group in inventory.values() for d in group}
        require(all(d['name'] != self.name for group in inventory.values() for d in group), 'device-name')
        # Assign deletion authority only for the exact create receipt. A
        # timeout with no receipt must never authorize deletion by name alone.
        self.creation_started = True
        created = simctl('create', self.name, self.device_type, self.runtime, timeout=90).decode().strip()
        require(str(uuid.UUID(created)).upper() == created.upper() and
                all(created.upper() != old.upper() for old in self.previous), 'device-create-receipt')
        self.udid = created
        self.owned()
        simctl('bootstatus', created, '-b', timeout=180)
        parent = (Path.home() / 'Library/Developer/CoreSimulator/Devices').resolve(strict=True)
        data = parent / created / 'data'
        require(data.resolve(strict=True) == data == Path(self.owned()['dataPath']).resolve(strict=True)
                and data.is_dir(), 'device-data-root')
        simctl('install', created, str(app), timeout=120)
        path = Path(simctl('get_app_container', created, BUNDLE, 'data').decode().strip())
        container = checked_container(data, path)
        self.support = container / SUPPORT
        require(self.support.resolve() == self.support and not self.support.exists(), 'fresh-container')
        self.directory = self.support / 'Profiles' / self.profile
        self.directory.mkdir(parents=True, exist_ok=False)
        # One synthetic manifest removes any need to guess which directory the
        # app opened. ProfileStore builds its own fresh credential namespace.
        with (self.support / 'profiles.json').open('xb') as out:
            out.write(encode([dict(id=self.profile, name='Fixture', created=750000000)]))

    def cleanup(self):
        if not self.udid:
            if self.creation_started:
                print('CHECK unconfirmed-create=1 devices-deleted=0', file=sys.stderr)
            return
        if self.owned()['state'] != 'Shutdown':
            try:
                simctl('shutdown', self.udid, timeout=60)
            except CheckFailed:
                # A partially booted device may already have shut down.
                require(self.owned()['state'] == 'Shutdown', 'owned-device-shutdown')
        self.owned()
        simctl('delete', self.udid, timeout=60)
        require(not any(d['udid'] == self.udid for group in devices().values() for d in group), 'device-cleanup')
        print('PASS owned-devices-deleted=1')

    def launch(self, shelf):
        # The existing Debug text seed is written by TideInterfaceStore *after*
        # ShelfStore.load in AppModel.build. PID or a fixed delay is insufficient
        # evidence that a restart reached the same shelf.
        stamp = str(uuid.uuid4())
        folder = 'interface-' + stamp
        text_id = 'user.' + stamp
        text = dict(schemaVersion=3, id=text_id, name='Launch', main=dict(root='page', interfaces=[
            dict(id='page', name='Page', nodes=[dict(id='title', kind='text', text='Ready')])]), look={}, network=[])
        ready = self.directory / folder / 'texts' / (text_id + '.json')
        require(not ready.exists() and ready.resolve() == ready, 'fresh-launch-witness')
        require(self.owned()['state'] == 'Booted', 'device-not-booted')
        env = {'NK_SHELF_FILE': shelf.name, 'NK_INTERFACE_DIR': folder,
               'NK_INTERFACE_SEED_TEXT': base64.b64encode(encode(text)).decode('ascii')}
        result = simctl('launch', self.udid, BUNDLE, child=env, timeout=45).decode().strip()
        match = re.fullmatch(re.escape(BUNDLE) + r':\s*([1-9][0-9]*)', result)
        require(match and match[1] not in self.pids, 'new-app-process')
        self.pids.add(match[1])
        deadline = time.monotonic() + 45
        while not ready.is_file():
            require(time.monotonic() < deadline, 'post-shelf-debug-witness-timeout')
            time.sleep(0.1)
        require(ready.resolve() == ready and json.loads(checked_file(ready)[0])['id'] == text_id,
                'post-shelf-debug-witness')
        simctl('terminate', self.udid, BUNDLE)
        require(not (self.directory / 'shelf.json').exists(), 'default-shelf-touched')

    def seed(self):
        raw, expected, marker = fixture()
        self.markers.append(marker)
        path = self.directory / ('uitest-resume-' + str(uuid.uuid4()) + '.json')
        require(self.directory.resolve() == self.directory, 'fixture-directory')
        with path.open('xb') as out:
            out.write(raw)
        require(checked_file(path)[0] == raw, 'fixture-write')
        return path, expected, marker

    def check(self):
        path, expected, marker = self.seed()
        self.launch(path)
        clean = checked_file(path)
        verify_clean(clean[0], expected, marker)
        self.launch(path)
        again = checked_file(path)
        verify_clean(again[0], expected, marker)
        require(again == clean, 'restart-rewrite')
        print('PASS launches=2 cleaned-covers=3 server-identities=2 preserved-histories=6 restart-rewrites=0')

    def check_failure(self):
        # chmod on a file does not prevent atomic replacement. UF_IMMUTABLE
        # blocks replacement of this one disposable file, never its directory.
        if not hasattr(os, 'chflags') or not hasattr(stat, 'UF_IMMUTABLE'):
            return False
        path, expected, marker = self.seed()
        before = checked_file(path)
        flags = path.lstat().st_flags
        require(not flags & stat.UF_IMMUTABLE, 'initial-file-flags')
        try:
            try:
                os.chflags(path, flags | stat.UF_IMMUTABLE, follow_symlinks=False)
            except (OSError, NotImplementedError):
                return False
            require(path.lstat().st_flags & stat.UF_IMMUTABLE, 'file-flag-not-set')
            self.launch(path)
            require(checked_file(path) == before, 'blocked-original-changed')
        finally:
            # Never change flags on a substitute file, link or directory.
            info = path.lstat()
            require(path.resolve() == path and stat.S_ISREG(info.st_mode) and info.st_ino == before[1]
                    and info.st_nlink == 1, 'restore-file-identity')
            if info.st_flags & stat.UF_IMMUTABLE:
                os.chflags(path, flags, follow_symlinks=False)
                require(path.lstat().st_flags == flags, 'restore-file-flags')
        self.launch(path)
        verify_clean(checked_file(path)[0], expected, marker)
        print('PASS blocked-originals-preserved=1 cold-retry-cleaned=1')
        return True

    def diagnostics(self):
        # Only the newly created device's application process, never host logs.
        logs = simctl('spawn', self.udid, 'log', 'show', '--last', '10m', '--style', 'ndjson',
                      '--info', '--debug', '--predicate', 'process == "Nekularity"', timeout=45)
        hits = sum(logs.count(marker) for marker in self.markers)
        records = 0
        for line in logs.splitlines():
            if not line.startswith(b'{'):
                continue
            event = json.loads(line)
            if str(event.get('processID')) in self.pids:
                records += 1
        print(f'CHECK app-log-window-minutes=10 events={records} marker-hits={hits}')
        require(hits == 0, 'app-log-marker')
        if not records:
            print('SKIP app-log-evidence=0')


def self_test():
    """Offline oracle and ownership checks. No simulator calls or input files."""
    raw, expected, marker = fixture()
    verify_clean(encode(expected), expected, marker)
    bad = [raw, b'{', encode(expected) + marker]
    for index, key, value in [(0, 'seconds', 62), (1, 'serverID', 'server-a'), (2, 'serverID', 'server-a'),
                              (4, 'cover', None), (5, 'page', 1)]:
        changed = copy.deepcopy(expected)
        changed['history'][index][key] = value
        bad.append(encode(changed))
    for item in bad:
        try:
            verify_clean(item, expected, marker)
        except CheckFailed:
            continue
        raise CheckFailed('negative-oracle')
    row = dict(name='test', udid=str(uuid.uuid4()))
    listing = {'runtime': [row]}
    require(fresh_device(listing, set(), 'test', 'runtime') == row, 'creation-control')
    for previous, name in [({row['udid']}, 'test'), ({row['udid'].upper()}, 'test'), (set(), 'other')]:
        try:
            fresh_device(listing, previous, name, 'runtime')
        except CheckFailed:
            continue
        raise CheckFailed('ownership-control')
    print(f'PASS offline-positive=2 offline-negative={len(bad) + 3} simulator-launches=0')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--self-test', action='store_true')
    modes.add_argument('--app', type=Path)
    parser.add_argument('--runtime', help='Installed iOS 26+ runtime identifier')
    parser.add_argument('--device-type', default='com.apple.CoreSimulator.SimDeviceType.iPhone-16')
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    require(sys.platform == 'darwin', 'macos-required')
    require(re.fullmatch(r'com\.apple\.CoreSimulator\.SimRuntime\.iOS-(?:2[6-9]|[3-9]\d)-\d+(?:-\d+)?', args.runtime or ''),
            'runtime-identifier')
    require(re.fullmatch(r'com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-[A-Za-z0-9-]+', args.device_type),
            'device-type')
    app = args.app.resolve(strict=True)
    check_app(app)
    trial = Trial(args.runtime, args.device_type)
    try:
        trial.create(app)
        trial.check()
        if not trial.check_failure():
            print('SKIP immutable-file=0 failure-and-flush=MediaArtworkPrivacyTests')
        trial.diagnostics()
    finally:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        trial.cleanup()


if __name__ == '__main__':
    def interrupted(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupted)
    try:
        main()
    except CheckFailed as error:
        print('FAIL check=' + str(error), file=sys.stderr)
        sys.exit(1)
    except (Exception, KeyboardInterrupt) as error:
        # No exception text, command output, paths, fixture bodies or identifiers.
        print('FAIL category=' + type(error).__name__, file=sys.stderr)
        sys.exit(1)
