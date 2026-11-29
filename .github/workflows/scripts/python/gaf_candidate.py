"""Build review candidates from Git blobs without executing selected-branch code.

This creates archives/manifest only. It cannot publish files or authorize votes.
"""
import argparse
import hashlib
import importlib.util
import json
import re
import subprocess
import zipfile
from pathlib import Path, PurePosixPath

ROOTS = ('effects', 'env', 'etc', 'loc', 'lua', 'meshes', 'mods', 'projectiles', 'textures', 'units')
EXCLUDED = {'.md', '.txt', '.ps1', '.psm1', '.sh', '.bat'}
FORBIDDEN = {'.exe', '.dll', '.so', '.dylib', '.cmd', '.com', '.msi'}
MAX_FILES = 100_000
MAX_BYTES = 4 * 1024 ** 3


def git(repository, *args):
    result = subprocess.run(['git', '-C', str(repository), *args], capture_output=True, check=True)
    return result.stdout


def selected_roots(value):
    roots = value.split(',')
    if not roots or len(roots) != len(set(roots)) or any(root not in ROOTS for root in roots):
        raise ValueError('Select distinct allowlisted game folders')
    return sorted(roots)


def build(repository, commit, channel, archives, output):
    if channel not in ('faf', 'fafbeta'):
        raise ValueError('Unknown target balance')
    roots = selected_roots(archives)
    # No revision options, paths, shell expressions or arbitrary git commands.
    if commit != 'HEAD' and not re.fullmatch('[0-9a-fA-F]{40}', commit):
        raise ValueError('Use HEAD or a resolved full commit SHA')
    sha = git(repository, 'rev-parse', '--verify', commit + '^{commit}').decode('ascii').strip()
    if not re.fullmatch('[0-9a-f]{40}', sha):
        raise ValueError('Invalid source commit')
    tree = git(repository, 'ls-tree', '-r', '-z', '--full-tree', sha, '--', *roots)
    files = {root: [] for root in roots}
    total = 0
    count = 0
    for record in tree.split(b'\0'):
        if not record:
            continue
        metadata, raw_name = record.split(b'\t', 1)
        mode, kind, oid = metadata.decode('ascii').split()
        name = raw_name.decode('utf-8', errors='strict')
        path = PurePosixPath(name)
        if (path.parts[0] not in files or len(path.parts) < 2 or '\\' in name or ':' in name
                or any(ord(c) < 32 for c in name) or any(p in ('.', '..', '.git') for p in path.parts)
                or mode not in ('100644', '100755') or kind != 'blob'):
            raise ValueError('Unsupported game path or symbolic link: ' + name)
        suffix = path.suffix.lower()
        if suffix in EXCLUDED:
            continue
        if suffix in FORBIDDEN:
            raise ValueError('Executable/native files require a separate administrator release')
        size = int(git(repository, 'cat-file', '-s', oid).decode('ascii'))
        total += size
        count += 1
        if total > MAX_BYTES or count > MAX_FILES:
            raise ValueError('Candidate exceeds build limits')
        files[path.parts[0]].append((name, oid, size))
    if any(not entries for entries in files.values()):
        raise ValueError('A selected game folder has no distributable committed files')
    # A build never overwrites a previously reviewed candidate.
    output = Path(output)
    output.mkdir(parents=True, exist_ok=False)
    kind = 'nx4' if channel == 'fafbeta' else 'nx2'
    packages = []
    for root in roots:
        target = output / (root + '.' + kind)
        with zipfile.ZipFile(target, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for name, oid, expected_size in files[root]:
                info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
                info.external_attr = 0o100644 << 16
                info.compress_type = zipfile.ZIP_DEFLATED
                # Blob lengths are known. Do not force ZIP64 extra fields on
                # every small entry in archives read by the legacy game engine.
                info.file_size = expected_size
                process = subprocess.Popen(['git', '-C', str(repository), 'cat-file', 'blob', oid],
                                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
                actual_size = 0
                try:
                    with archive.open(info, 'w') as stream:
                        for block in iter(lambda: process.stdout.read(65536), b''):
                            actual_size += len(block)
                            if actual_size > expected_size:
                                raise ValueError('Git blob size changed')
                            stream.write(block)
                    if process.wait() != 0 or actual_size != expected_size:
                        raise ValueError('Git blob read failed')
                finally:
                    process.stdout.close()
                    if process.poll() is None:
                        process.kill()
                    process.wait()
        digest = hashlib.sha256()
        with target.open('rb') as stream:
            for block in iter(lambda: stream.read(65536), b''):
                digest.update(block)
        packages.append({'name': target.name, 'sha256': digest.hexdigest(), 'bytes': target.stat().st_size,
                         'files': len(files[root])})
    manifest = {'schema': 1, 'purpose': 'gaf-balance-candidate', 'sourceCommit': sha, 'channel': channel,
                'archives': packages, 'expandedBytes': total, 'fileCount': count}
    if 'lua' in roots:
        # Import only the exporter beside THIS trusted tooling checkout, never
        # Python or Lua from the selected source branch.
        exporter = Path(__file__).resolve().parents[4] / 'scripts/export_game_colors.py'
        spec = importlib.util.spec_from_file_location('trusted_palette_export', exporter)
        palette_export = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(palette_export)
        with zipfile.ZipFile(output / ('lua.' + kind)) as archive:
            names = [n for n in archive.namelist() if n.lower() == 'lua/gamecolors.lua']
            if len(names) != 1 or archive.getinfo(names[0]).file_size > 1024 * 1024:
                raise ValueError('Lua candidate needs one bounded GameColors.lua')
            palette = palette_export.export_palette(archive.read(names[0]).decode('utf-8-sig'))
        raw = (json.dumps(palette, sort_keys=True, separators=(',', ':')) + '\n').encode()
        name = 'game-colors-' + channel + '.json'
        (output / name).write_bytes(raw)
        manifest['palette'] = {'name': name, 'sha256': hashlib.sha256(raw).hexdigest(), 'bytes': len(raw)}
    canonical = json.dumps(manifest, sort_keys=True, separators=(',', ':')).encode()
    manifest['candidateId'] = hashlib.sha256(canonical).hexdigest()
    (output / 'candidate.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repository', required=True, type=Path)
    parser.add_argument('--commit', required=True)
    parser.add_argument('--channel', required=True)
    parser.add_argument('--archives', required=True)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(build(args.repository, args.commit, args.channel, args.archives, args.output), indent=2))


if __name__ == '__main__':
    main()
