"""Detect negated grep assertions in shell test sources without executing them."""

import re
import sys
from collections import deque
from pathlib import Path

HEREDOC = re.compile(r'''<<([-~]?)[ \t]*(['"]?)([\w.-]+)\2''')
SEGMENT = re.compile(r';+|&&|\|\||[()]|(?<!\S)[{}](?!\S)|(?<!\S)(?:then|do)(?!\S)')
GREP = re.compile(r'(?:command\s+)?(?:grep|egrep|fgrep)(?=\s|$)')
RUN = re.compile(r'run(?=\s|$)')
RUN_OPTIONS = re.compile(r'(?:(?:-\d+|--separate-stderr)\s+)*')
STATUS = r'\$(?:status\b|\{status\})'
STATUS_TEST = re.compile(rf'''(?:"{STATUS}"|{STATUS})\s+(-ne|!=|-gt)\s+(?:"0"|0)(?=\s|$)''')


class ParseError(ValueError):
    pass


def logical_lines(text):
    """Yield (physical start line, original first line, masked logical line)."""
    masked = []
    docs = deque()
    quote = ''
    substitutions = []
    start = 1
    original = ''
    for number, line in enumerate(text.splitlines(keepends=True), 1):
        if docs and not masked:
            delimiter, strip_tabs, _ = docs[0]
            body = line.rstrip('\n')
            if (body.lstrip('\t') if strip_tabs else body) == delimiter:
                docs.popleft()
            continue
        if not masked:
            start, original = number, line.rstrip('\n')
        i = 0
        while i < len(line):
            ch = line[i]
            if ch == '\\' and quote != "'" and i + 1 < len(line):
                if line[i + 1] == '\n' and quote != "$'":
                    break  # join the next line without the backslash or newline
                masked.append('xx')
                i += 2
                continue
            if quote in ('', '"') and line.startswith('$((' if not quote else '$(', i):
                # Arithmetic shifts are not heredocs. Nested quotes in $(...) do
                # not close the outer double quote.
                width = 2 if quote else 3
                substitutions.append([width - 1, len(masked), number, quote])
                quote = ''
                masked.append('x')
                i += width
                continue
            if quote:
                if ch == quote[-1]:
                    masked.append(ch)
                    quote = ''
                else:
                    masked.append('x')
            elif substitutions and ch in '()':
                frame = substitutions[-1]
                frame[0] += 1 if ch == '(' else -1
                if frame[0] == 0:
                    _, offset, quote_line, quote = substitutions.pop()
                    masked[offset:] = ['x']
                else:
                    masked.append(ch)
            elif ch in "\"'":
                # Keep only complete quoted operands used by the status check.
                operand = re.match(r'"(?:' + STATUS + r'|0)"', line[i:]) if ch == '"' else None
                if operand:
                    masked.append(operand[0])
                    i += len(operand[0])
                    continue
                quote = "$'" if ch == "'" and i and line[i - 1] == '$' else ch
                quote_line = number
                masked.append(ch)
            elif ch == '#' and (not masked or masked[-1][-1] in ' \t;|&()<>'):
                i = len(line)
                continue
            elif ch == '<' and line.startswith('<<<', i):
                masked.append('<<<')
                i += 3
                continue
            elif ch == '<' and not substitutions and (doc := HEREDOC.match(line, i)):
                docs.append((doc[3], doc[1] == '-', number))
                masked.append('x')
                i = doc.end()
                continue
            else:
                masked.append(ch)
            i += 1
        else:
            if not quote and not substitutions:
                yield start, original, ''.join(masked)
                masked.clear()
    if quote or substitutions:
        raise ParseError(quote_line if quote else substitutions[-1][2], 'quote')
    if docs:
        raise ParseError(docs[0][2], 'heredoc')
    if masked:
        yield start, original, ''.join(masked)


def findings(text):
    pending = None
    for number, original, masked in logical_lines(text):
        if masked.startswith('}') or masked.lstrip().startswith('@test '):
            pending = None
        for segment in SEGMENT.split(masked):
            command = segment.strip()
            if run := RUN.match(command):
                pending = None
                command = command[run.end():].lstrip()
                command = command[RUN_OPTIONS.match(command).end():]
                if GREP.match(command):
                    pending = number, original
                continue_status = False
            else:
                continue_status = True
            if command.startswith('! ') and GREP.match(command[1:].rsplit('|', 1)[-1].lstrip()):
                yield number, 'negated', original
            if continue_status and pending and re.search(STATUS, command):
                if STATUS_TEST.search(command):
                    yield pending[0], 'run-status', pending[1]
                pending = None


def main(root):
    excluded = (root / 'helpers/refute-match.bash').resolve()
    scanned = found = 0
    for path in sorted(root.rglob('*')):
        if path.suffix not in {'.bats', '.bash', '.sh'}:
            continue
        try:
            if not path.is_file() or path.resolve() == excluded:
                continue
            for number, kind, original in findings(path.read_text(encoding='utf-8')):
                print(f'{path}:{number}: {kind}: {original.strip()}')
                found += 1
        except (OSError, UnicodeDecodeError) as exc:
            print(f'{path}: read error: {exc}', file=sys.stderr)
            return 2
        except ParseError as exc:
            number, kind = exc.args
            print(f'{path}:{number}: parse error: unterminated {kind}', file=sys.stderr)
            return 2
        scanned += 1
    print(f'scanned {scanned} files, {found} findings', file=sys.stderr)
    return int(bool(found)) if scanned else 2


if __name__ == '__main__':
    sys.exit(main(Path(sys.argv[1])))
