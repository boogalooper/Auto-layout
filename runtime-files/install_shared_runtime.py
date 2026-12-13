"""Install verified, content-addressed models; no third-party dependencies.

Called by the BAT while SharedRuntime/install.lock is held. Local model names
remain unchanged for existing applications. Never write into a linked file.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def verified(path, expected):
    return path.is_file() and digest(path) == expected


def download(url, output, curl):
    try:
        subprocess.run([curl, '-L', '--fail', '--silent', '--show-error',
                        '--retry', '4', '--connect-timeout', '20', '--max-time', '600',
                        '--output', str(output), url], check=True)
    except (OSError, subprocess.CalledProcessError):
        output.unlink(missing_ok=True)
        subprocess.run(['certutil.exe', '-urlcache', '-split', '-f', url, str(output)],
                       check=True, stdout=subprocess.DEVNULL)


def publish_model(shared, candidates, expected, urls, curl, name):
    if verified(shared, expected):
        print(f'Shared model OK: {name}', flush=True)
        return
    shared.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.install-', dir=shared.parent) as tmp:
        staged = Path(tmp) / 'model'
        for candidate in candidates:
            if verified(candidate, expected):
                shutil.copyfile(candidate, staged)
                if not verified(staged, expected):
                    raise OSError(f'Model changed while copying: {candidate}')
                print(f'Reusing installed model: {name}', flush=True)
                break
        else:
            for url in urls:
                try:
                    print(f'Downloading {name}...', flush=True)
                    download(url, staged, curl)
                    if verified(staged, expected):
                        break
                    print(f'[WARN] SHA-256 mismatch: {url}', flush=True)
                except (OSError, subprocess.CalledProcessError) as exc:
                    print(f'[WARN] {exc}', flush=True)
                staged.unlink(missing_ok=True)
            else:
                raise OSError(f'No verified source for {name}')
        # Atomic replacement; an existing hardlink is never modified in place.
        if not verified(staged, expected):
            raise OSError(f'Invalid staged model: {name}')
        os.replace(staged, shared)


def install_alias(shared, local, expected):
    local.parent.mkdir(parents=True, exist_ok=True)
    if local.is_file() and os.path.samefile(shared, local):
        return 'hardlink (existing)'
    with tempfile.TemporaryDirectory(prefix='.install-', dir=local.parent) as tmp:
        staged = Path(tmp) / local.name
        try:
            os.link(shared, staged)
            mode = 'hardlink'
        except OSError:
            # Filesystems/security software may disallow hardlinks.
            if verified(local, expected):
                return 'copy (existing; hardlink unavailable)'
            shutil.copyfile(shared, staged)
            mode = 'copy (hardlink unavailable)'
        if not verified(staged, expected):
            raise OSError(f'Invalid local model: {local.name}')
        os.replace(staged, local)
        return mode


def install(shared_root, local_dir, manifest, legacy_dirs=(), curl='curl.exe'):
    entries = json.loads(manifest.read_text(encoding='utf-8'))
    seen = set()
    for entry in entries:
        name, expected, urls = entry['name'], entry['sha256'].lower(), entry['urls']
        if (not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*', name)
                or name.lower() in seen or not re.fullmatch(r'[0-9a-f]{64}', expected)
                or not urls or any(not url.startswith('https://') for url in urls)):
            raise ValueError(f'Invalid model manifest entry: {name}')
        seen.add(name.lower())
    for entry in entries:
        name, expected = entry['name'], entry['sha256'].lower()
        shared = shared_root / 'models' / 'sha256' / expected
        local = local_dir / name
        candidates = [local] + [folder / name for folder in legacy_dirs]
        publish_model(shared, candidates, expected, entry['urls'], curl, name)
        mode = install_alias(shared, local, expected)
        print(f'{name}: {mode}', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--shared', required=True, type=Path)
    parser.add_argument('--local', required=True, type=Path)
    parser.add_argument('--manifest', required=True, type=Path)
    parser.add_argument('--legacy', action='append', default=[], type=Path)
    parser.add_argument('--curl', default='curl.exe')
    args = parser.parse_args()
    try:
        install(args.shared, args.local, args.manifest, args.legacy, args.curl)
    except Exception as exc:
        print(f'[ERROR] Shared model installation failed: {exc}', flush=True)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
