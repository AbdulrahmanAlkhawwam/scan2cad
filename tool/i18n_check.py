"""Check translations: every tr('...') text in lib/ has an Arabic entry.

Usage: python3 tool/i18n_check.py [files...]
Prints texts missing from lib/l10n/ar_*.dart, entries whose {n}
placeholders differ, and unused entries. Exit code 1 if something is missing.
"""
import glob
import re
import sys

STR = r"'(?:[^'\\]|\\.)*'"
SEQ = rf"(?:{STR}\s*)+"


def unquote(seq):
    out = ''
    for lit in re.findall(STR, seq):
        body = lit[1:-1]
        out += re.sub(r"\\(.)", lambda m: {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), body)
    return out


def table():
    entries = {}
    for f in glob.glob('lib/l10n/ar_*.dart'):
        src = open(f, encoding='utf-8').read()
        for m in re.finditer(rf"({SEQ}):\s*({SEQ}),", src):
            entries[unquote(m.group(1))] = (unquote(m.group(2)), f)
    return entries


def used(files):
    keys = {}
    for f in files:
        src = open(f, encoding='utf-8').read()
        for m in re.finditer(rf"\btr\(\s*({SEQ})", src):
            keys.setdefault(unquote(m.group(1)), f)
        # Check titles: Check('Title', ...) / Check(\n 'Title'
        for m in re.finditer(rf"\bCheck\(\s*({SEQ})", src):
            keys.setdefault(unquote(m.group(1)), f)
    return keys


def main():
    files = sys.argv[1:] or [f for f in glob.glob('lib/**/*.dart', recursive=True) if '/l10n/' not in f and not f.endswith('i18n.dart')]
    t = table()
    u = used(files)
    missing = [(k, f) for k, f in u.items() if k not in t]
    bad = [k for k in u if k in t and sorted(re.findall(r'\{\d\}', k)) != sorted(re.findall(r'\{\d\}', t[k][0]))]
    for k, f in missing:
        print(f'MISSING  {f}: {k!r}')
    for k in bad:
        print(f'PLACEHOLDERS differ: {k!r} -> {t[k][0]!r}')
    if len(sys.argv) == 1:
        for k in sorted(set(t) - set(u)):
            print(f'unused   {t[k][1]}: {k!r}')
    print(f'{len(u)} texts used, {len(t)} translated, {len(missing)} missing, {len(bad)} placeholder problems')
    sys.exit(1 if missing or bad else 0)


if __name__ == '__main__':
    main()
