"""Copy the distributable runtime payload into the installed venv."""
from pathlib import Path
import os
import shutil
import sys


def copy_checked(source: Path, destination: Path) -> None:
    if source.resolve() == destination.resolve():
        return
    staged = destination.with_name(destination.name + '.new')
    try:
        shutil.copyfile(source, staged)
        if staged.read_bytes() != source.read_bytes():
            raise OSError(f'Copy verification failed: {source}')
        os.replace(staged, destination)
    finally:
        staged.unlink(missing_ok=True)


def install(payload: Path, destination: Path, installer: Path) -> None:
    required = ('auto-layout-api.pyw', 'install_runtime_files.py', 'stop_server.ps1', 'models.json', 'install_shared_runtime.py')
    legacy = destination.parent / 'venv.legacy'
    if legacy.is_dir():
        # These files belong to Auto Layout and survive environment replacement.
        for folder in ('updates', 'presets'):
            if (legacy / folder).is_dir():
                shutil.copytree(legacy / folder, destination / folder, dirs_exist_ok=True)
        for item in legacy.iterdir():
            if item.is_file() and item.suffix.lower() in {'.json', '.txt', '.log'} and item.name not in {'models.json', 'runtime_version.txt'}:
                copy_checked(item, destination / item.name)
    for name in required:
        if not (payload / name).is_file():
            raise FileNotFoundError(payload / name)
    destination.mkdir(parents=True, exist_ok=True)
    for name in required:
        copy_checked(payload / name, destination / name)
    copy_checked(installer, destination / 'install_runtime.bat')
    document = payload / 'README.md'
    if not document.is_file():
        document = payload.parent / 'README.md'
    if document.is_file():
        copy_checked(document, destination / 'README.md')
    (destination / 'tmp').mkdir(exist_ok=True)
    print(f'Runtime code installed: {destination}')


if __name__ == '__main__':
    try:
        install(*(Path(v) for v in sys.argv[1:4]))
    except Exception as exc:
        print(f'[ERROR] {exc}', file=sys.stderr)
        raise SystemExit(1)
