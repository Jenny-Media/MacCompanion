"""Collect debug symbols before disposing of the source-built OpenSSL objects."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

NAME = 'OpenSSL.framework.dSYM'
DWARF = Path('Contents/Resources/DWARF/OpenSSL')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def identities(path):
    lines = subprocess.check_output(['xcrun', 'dwarfdump', '--uuid', path], text=True)
    return sorted(tuple(row.split()[1:3]) for row in lines.splitlines() if row.startswith('UUID: '))


def verify(binary, symbols, expected=None):
    dwarf = symbols / DWARF
    ids = identities(binary)
    if not ids or ids != identities(dwarf):
        raise ValueError('OpenSSL framework and dSYM UUIDs do not match')
    # A linker-only -g can yield a matching but empty symbol file.
    info = subprocess.check_output(['xcrun', 'dwarfdump', '--debug-info', '--name=SSL_new', dwarf])
    if b'DW_TAG_subprogram' not in info or b'DW_AT_decl_file' not in info:
        raise ValueError('OpenSSL dSYM lacks source-level debug information')
    record = {str(p.relative_to(symbols)): digest(p) for p in symbols.rglob('*') if p.is_file()}
    if expected is not None and record != expected:
        raise ValueError('OpenSSL dSYM changed after generation')
    return record


def generate(framework):
    binary = framework / 'OpenSSL'
    symbols = framework.parent / NAME
    with tempfile.TemporaryDirectory(dir=framework.parent) as tmp:
        built = Path(tmp) / NAME
        subprocess.run(['xcrun', 'dsymutil', binary, '-o', built], check=True)
        record = verify(binary, built)
        if symbols.exists():
            shutil.rmtree(symbols)
        built.rename(symbols)
    return record


def install(archive, source, expected):
    binary = archive / 'Products/Applications/Mac Companion.app/Frameworks/OpenSSL.framework/OpenSSL'
    verify(binary, source, expected)
    destination = archive / 'dSYMs' / NAME
    if not destination.exists():
        shutil.copytree(source, destination)
    verify(binary, destination, expected)


if __name__ == '__main__':
    import json
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path, required=True)
    parser.add_argument('--openssl', type=Path, required=True)
    args = parser.parse_args()
    manifest = json.loads((args.openssl / 'iphoneos-provenance.json').read_bytes())
    install(args.archive, args.openssl / 'iphoneos' / NAME, manifest['debugSymbols'])
