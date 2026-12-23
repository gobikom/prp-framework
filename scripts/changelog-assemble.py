#!/usr/bin/env python3
"""Fold changelog fragments into CHANGELOG.md at release time (prp-framework#362).

Each PR writes its entry to its own file, changelog.d/<issue>[-slug].md, so parallel PRs never
edit the same lines of CHANGELOG.md. The release PR runs this script once:

    scripts/changelog-assemble.py X.Y.Z [--date YYYY-MM-DD] [--root DIR] [--dry-run]

It moves the entries still under `## [Unreleased]` (the older way) and every fragment into a new
`## [X.Y.Z] — DATE` section placed right under an empty `## [Unreleased]`, then removes the
fragments it folded. --dry-run prints the new CHANGELOG.md and changes nothing.

Fragment format: one or more `### <Section>` headings (Added, Changed, Deprecated, Removed,
Fixed, Security), each followed by at least one non-blank line. Any other line starting with
`#` is refused, so a fragment can never add a release heading. Every refusal prints
`error: ...` on stderr, exits 1 and writes nothing. Nothing in CI requires a fragment.
"""

import argparse
import datetime
import os
import pathlib
import re
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
SECTIONS = ('Added', 'Changed', 'Deprecated', 'Removed', 'Fixed', 'Security')
UNRELEASED = '## [Unreleased]'


class Refused(Exception):
    pass


def is_unreleased(line):
    # Same test as tests/helpers/release-versions.bash.
    return line == UNRELEASED or line.startswith(UNRELEASED + ' ')


def parse_sections(lines, where):
    """Map section name -> trimmed lines, in input order. Refuses anything outside a known section."""
    sections, current = {}, None
    for number, line in enumerate(lines, 1):
        if line.startswith('#'):
            match = re.fullmatch(r'### (\S+)[ \t]*', line)
            if not match or match.group(1) not in SECTIONS:
                raise Refused(f'{where}:{number}: only "### <{"|".join(SECTIONS)}>" headings are allowed: {line!r}')
            current = []
            sections.setdefault(match.group(1), []).append(current)
        elif current is None:
            if line.strip():
                raise Refused(f'{where}:{number}: text before the first "### <Section>" heading')
        else:
            current.append(line)
    for name, blocks in sections.items():
        if any(not trimmed(block) for block in blocks):
            raise Refused(f'{where}: a "### {name}" heading has no entry under it')
    return {name: [line for block in blocks for line in trimmed(block)] for name, blocks in sections.items()}


def trimmed(lines):
    start, end = 0, len(lines)
    while start < end and not lines[start].strip():
        start += 1
    while end > start and not lines[end - 1].strip():
        end -= 1
    return lines[start:end]


def regular_file(path, what):
    if path.is_symlink() or not path.is_file():
        raise Refused(f'{what} is not a regular file (symlinks are refused): {path}')


def fragment_paths(directory):
    if directory.is_symlink():
        raise Refused(f'{directory} is a symlink')
    if not directory.exists():
        return []
    if not directory.is_dir():
        raise Refused(f'{directory} is not a directory')
    paths = []
    for path in sorted(directory.iterdir(), key=lambda p: p.name):
        if path.name == 'README.md':
            continue
        if not path.name.endswith('.md'):
            raise Refused(f'unexpected entry in {directory.name}/ (only *.md fragments): {path.name}')
        regular_file(path, 'fragment')
        paths.append(path)
    return paths


def assemble(root, version, date):
    changelog = root / 'CHANGELOG.md'
    regular_file(changelog, 'CHANGELOG.md')
    lines = changelog.read_text(encoding='utf-8').split('\n')
    marks = [i for i, line in enumerate(lines) if is_unreleased(line)]
    if len(marks) != 1:
        raise Refused(f'CHANGELOG.md needs exactly one "{UNRELEASED}" heading, found {len(marks)}')
    if any(re.match(rf'## \[{re.escape(version)}\]', line) for line in lines):
        raise Refused(f'CHANGELOG.md already has a "## [{version}]" heading')
    start = marks[0]
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith('## ')), len(lines))

    legacy = parse_sections(lines[start + 1:end], 'CHANGELOG.md [Unreleased]')
    merged = {name: [trimmed(body)] for name, body in legacy.items()}
    legacy_count = sum(len(trimmed(body)) for body in legacy.values())
    paths = fragment_paths(root / 'changelog.d')
    for path in paths:
        text = path.read_text(encoding='utf-8')
        if not text.strip():
            raise Refused(f'changelog.d/{path.name}: empty fragment')
        for name, body in parse_sections(text.split('\n'), f'changelog.d/{path.name}').items():
            merged.setdefault(name, []).append(trimmed(body))
    if not legacy_count and not paths:
        raise Refused('nothing to release: no fragment in changelog.d/ and no entry under [Unreleased]')

    release = [UNRELEASED, '', f'## [{version}] — {date}', '']
    for name in SECTIONS:
        if name in merged:
            release += [f'### {name}'] + [line for block in merged[name] for line in block] + ['']
    new_lines = lines[:start] + release + lines[end:]
    return '\n'.join(new_lines), paths, legacy_count


def main(argv=None):
    parser = argparse.ArgumentParser(description='Fold changelog.d/ fragments into CHANGELOG.md.')
    parser.add_argument('version', help='release version, X.Y.Z')
    parser.add_argument('--date', default=datetime.date.today().isoformat(), help='YYYY-MM-DD (default: today)')
    parser.add_argument('--root', type=pathlib.Path, default=ROOT, help='repository root')
    parser.add_argument('--dry-run', action='store_true', help='print the new CHANGELOG.md, change nothing')
    args = parser.parse_args(argv)
    try:
        if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', args.version):
            raise Refused(f'version must be X.Y.Z: {args.version!r}')
        try:
            if datetime.date.fromisoformat(args.date).isoformat() != args.date:
                raise ValueError
        except ValueError:
            raise Refused(f'--date must be YYYY-MM-DD: {args.date!r}') from None
        text, paths, legacy_count = assemble(args.root, args.version, args.date)
    except (Refused, OSError, UnicodeDecodeError) as err:
        print(f'error: {err}', file=sys.stderr)
        return 1

    if args.dry_run:
        sys.stdout.write(text)
        for path in paths:
            print(f'would remove {path}', file=sys.stderr)
        return 0

    changelog = args.root / 'CHANGELOG.md'
    try:
        fd, tmp = tempfile.mkstemp(dir=args.root, prefix='.CHANGELOG.', suffix='.tmp')
        try:
            with os.fdopen(fd, 'w', encoding='utf-8', newline='\n') as out:
                out.write(text)
            os.chmod(tmp, changelog.stat().st_mode & 0o777)
            os.replace(tmp, changelog)
        except BaseException:
            os.unlink(tmp)
            raise
    except OSError as err:
        print(f'error: CHANGELOG.md not changed: {err}', file=sys.stderr)
        return 1
    status = 0
    for path in paths:
        try:
            os.remove(path)
            print(f'removed {path}')
        except OSError as err:
            print(f'error: CHANGELOG.md was written but {path} could not be removed: {err}', file=sys.stderr)
            status = 1
    print(f'assembled {args.version}: {len(paths)} fragment(s), {legacy_count} legacy line(s)')
    return status


if __name__ == '__main__':
    sys.exit(main())
