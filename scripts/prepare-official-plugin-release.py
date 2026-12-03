#!/usr/bin/env python3
"""Build the signed Preview and Table assets for a formal Ghosterm release."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

from plugin_release import DOMAIN

ROOT = Path(__file__).resolve().parents[1]
PLUGINS = ('preview', 'table')
SIGNING_KEY = 'GHOSTERM_PLUGIN_PUBLISHER_SIGNING_KEY'
ASSET_NAMES = {'plugin-index.json'} | {
    f'{name}-{suffix}' for name in PLUGINS for suffix in ('plugin.zip', 'release.json', 'release.sig')
}


def canonical(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':')).encode()


def openssl(*args, data=None, executable='openssl'):
    return subprocess.run([executable, *args], input=data, check=True, stdout=subprocess.PIPE).stdout


def tool(*args, signing=False):
    environment = os.environ.copy()
    if not signing:
        environment.pop(SIGNING_KEY, None)
    result = subprocess.run([sys.executable, '-B', ROOT / 'scripts/gterm-plugin', *args],
                            env=environment, stdout=subprocess.PIPE)
    if result.returncode:
        raise ValueError(result.stdout.decode(errors='replace').strip())
    return result.stdout


def sign(work, key, message, executable='openssl'):
    path = work / 'message'
    path.write_bytes(message)
    return openssl('pkeyutl', '-sign', '-rawin', '-inkey', '/dev/stdin', '-in', path,
                   data=key, executable=executable)


def prepare(args, work):
    key = os.environ[SIGNING_KEY].encode()
    der = openssl('pkey', '-pubout', '-outform', 'DER', data=key)
    if len(der) != 44 or not der.startswith(bytes.fromhex('302a300506032b6570032100')):
        raise ValueError('the plugin publisher key must be Ed25519')
    public = der[12:]
    fingerprint = hashlib.sha256(public).hexdigest()
    policy = json.loads(args.policy.read_bytes())
    signer = work / 'signer.json'
    executable = Path(sys.executable).resolve(strict=True)
    signer.write_bytes(canonical(dict(
        executable=str(executable), sha256=hashlib.sha256(executable.read_bytes()).hexdigest(),
        prefixArguments=['-B', str(Path(__file__).resolve()), '--sign-stdin', shutil.which('openssl')],
        environmentNames=[SIGNING_KEY],
    )))
    stage = work / 'assets'
    stage.mkdir()
    entries = []
    for name in PLUGINS:
        project = ROOT / 'plugins/official' / name
        package = work / f'{name}.zip'
        release = work / name
        tool('pack', project, '--out', package)
        tool('release', 'sign', '--artifact', package, '--policy', args.policy,
             '--key-id', fingerprint, '--signer-json', signer, '--out', release, signing=True)
        descriptor = json.loads((release / 'release.json').read_bytes())
        if descriptor['pluginId'] != f'org.ghosterm.{name}' or descriptor['publisher'] != 'Ghosterm':
            raise ValueError(f'unexpected official plugin identity for {name}')
        with zipfile.ZipFile(release / 'plugin.zip') as payload:
            manifest = json.loads(payload.read('manifest.json'))
        roles = [role for role in ('client', 'executor') if role in manifest]
        capabilities = sorted({requirement for role in roles for requirement in manifest[role]['requires']})
        archive = f'{name}-plugin.zip'
        release_json = f'{name}-release.json'
        release_signature = f'{name}-release.sig'
        for old, new in [('plugin.zip', archive), ('release.json', release_json), ('release.sig', release_signature)]:
            (release / old).rename(stage / new)
        entries.append(dict(
            id=descriptor['pluginId'], name=name, version=descriptor['pluginVersion'],
            role='both' if len(roles) == 2 else roles[0], archive=archive, releaseJSON=release_json,
            releaseSignature=release_signature, archiveBytes=descriptor['artifact']['bytes'],
            archiveSHA256=descriptor['artifact']['sha256'], permissions=[], capabilities=capabilities,
        ))
    index = dict(schemaVersion=1, repository=args.repository, releaseTag=args.tag, publisher='Ghosterm',
                 publisherPublicKey=base64.b64encode(public).decode(),
                 publisherFingerprint=fingerprint, signatureDomain='ghosterm.plugin-index.v1',
                 signature='', plugins=entries)
    statement = DOMAIN + canonical(index)
    index['signature'] = base64.b64encode(sign(work, key, statement)).decode()
    (stage / 'plugin-index.json').write_bytes(canonical(index) + b'\n')
    verify(stage, args.repository, args.tag, work, args.policy)
    if args.also_policy is not None:
        verify(stage, args.repository, args.tag, work, args.also_policy)
    stage.rename(args.out)


def verify(folder, repository, tag, work, policy_path=None):
    index_path = folder / 'plugin-index.json'
    if index_path.stat().st_size > 65536:
        raise ValueError('plugin index exceeds the signature size limit')
    index = json.loads(index_path.read_bytes())
    if (index['schemaVersion'], index['repository'], index['releaseTag'], index['publisher'],
        index['signatureDomain']) != (1, repository, tag, 'Ghosterm', 'ghosterm.plugin-index.v1'):
        raise ValueError('unexpected official plugin index identity')
    public = base64.b64decode(index['publisherPublicKey'], validate=True)
    fingerprint = hashlib.sha256(public).hexdigest()
    if len(public) != 32 or index['publisherFingerprint'] != fingerprint:
        raise ValueError('plugin index publisher fingerprint mismatch')
    signature = base64.b64decode(index['signature'], validate=True)
    index['signature'] = ''
    der = work / 'index-public.der'
    message = work / 'index-statement'
    signed = work / 'index-signature'
    der.write_bytes(bytes.fromhex('302a300506032b6570032100') + public)
    message.write_bytes(DOMAIN + canonical(index))
    signed.write_bytes(signature)
    openssl('pkeyutl', '-verify', '-rawin', '-pubin', '-keyform', 'DER', '-inkey', der,
            '-in', message, '-sigfile', signed)
    entries = index['plugins']
    if [entry['name'] for entry in entries] != list(PLUGINS):
        raise ValueError('unexpected official plugin list')
    policy = policy_path
    if policy is None:
        # Public asset audits check integrity. The configured, root-signed channel
        # policy authorizes the publisher during staging and client installation.
        policy = work / 'index-policy.json'
        channel = json.loads((folder / 'preview-release.json').read_bytes())['channel']
        policy.write_bytes(canonical(dict(
            schemaVersion=1, channel=channel, revokedKeyIds=[], keys=[
                dict(id=fingerprint, publicKey=index['publisherPublicKey'], algorithm='ed25519',
                     publisher='Ghosterm', pluginIds=[f'org.ghosterm.{name}' for name in PLUGINS]),
            ],
        )))
    for entry in entries:
        name = entry['name']
        paths = (f'{name}-plugin.zip', f'{name}-release.json', f'{name}-release.sig')
        if (entry['archive'], entry['releaseJSON'], entry['releaseSignature']) != paths:
            raise ValueError('unexpected official plugin asset name')
        archive, descriptor, signature_path = (folder / path for path in paths)
        receipt = json.loads(tool('release', 'verify', '--artifact', archive, '--descriptor', descriptor,
                                  '--signature', signature_path, '--policy', policy))
        if (receipt['pluginId'], receipt['pluginVersion'], receipt['keyId'], receipt['artifactBytes'],
            receipt['artifactSHA256']) != (f'org.ghosterm.{name}', entry['version'], fingerprint,
                                          entry['archiveBytes'], entry['archiveSHA256']) or entry['id'] != receipt['pluginId']:
            raise ValueError('plugin index does not match signed release assets')


def main():
    if len(sys.argv) == 3 and sys.argv[1] == '--sign-stdin':
        key = os.environ[SIGNING_KEY].encode()
        message = sys.stdin.buffer.read(65565)
        if not 1 <= len(message) <= 65564:
            raise ValueError('invalid signing input size')
        with tempfile.TemporaryDirectory(dir=os.environ['TMPDIR']) as scratch:
            sys.stdout.buffer.write(sign(Path(scratch), key, message, sys.argv[2]))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repository', required=True)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--policy', required=True, type=Path)
    parser.add_argument('--also-policy', type=Path, help='verify the assets against a second platform channel policy')
    parser.add_argument('--out', required=True, type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', args.repository) or not re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+', args.tag):
        parser.error('expected owner/repo and a formal vX.Y.Z tag')
    if args.out.exists() or args.out.is_symlink():
        parser.error('output directory already exists')
    if not os.environ.get(SIGNING_KEY):
        parser.error(f'missing {SIGNING_KEY}')
    (ROOT / 'tmp').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / 'tmp') as scratch:
        prepare(args, Path(scratch))


if __name__ == '__main__':
    main()
