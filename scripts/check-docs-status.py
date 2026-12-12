#!/usr/bin/env python3
"""Every published page says whether it describes the release, a plan or history.

The navigation of mkdocs.yml groups pages by status. A Markdown page under the
"Plans" section must open (after its title) with a "Plan" note, a page under
"History" with a "History" note, and a page anywhere else with neither.

Usage: check-docs-status.py [--root DIR] [--selftest]
Exit 1 with one line per violation; exit 0 with a count.
"""
import re
import sys
import tempfile
from pathlib import Path

ENTRY = re.compile(r"^(\s*)- (?:[^:]+: )?(\S+\.md)\s*$")
SECTION = re.compile(r"^  - ([^:]+):\s*$")
NOTE = re.compile(r'^!!! \w+ "([^"]+)"')
PLAN_NOTES = {"Plan", "Partly a plan"}
HISTORY_NOTES = {"History"}


def nav_pages(mkdocs_text):
    """Yield (top-level section, page path) for every Markdown entry of the nav."""
    lines = mkdocs_text.split("\n")
    start = lines.index("nav:") + 1
    section = None
    for line in lines[start:]:
        if line and not line.startswith(" "):
            break
        s = SECTION.match(line)
        if s:
            section = s.group(1)
            continue
        e = ENTRY.match(line)
        if e:
            yield (section if len(e.group(1)) > 2 else None), e.group(2)


def first_note(page_text):
    """The title of the first admonition after the page's title, if it comes before any prose."""
    lines = page_text.split("\n")
    h = next((i for i, l in enumerate(lines) if l.startswith("# ")), None)
    if h is None:
        return None
    for line in lines[h + 1:]:
        if not line.strip():
            continue
        m = NOTE.match(line)
        return m.group(1) if m else None
    return None


def check(root):
    root = Path(root)
    violations, count = [], 0
    for section, rel in nav_pages((root / "mkdocs.yml").read_text(encoding="utf-8")):
        page = root / "docs" / rel
        if not page.exists():
            continue  # generated at build time (the offered API); mkdocs --strict reports a missing page
        count += 1
        note = first_note(page.read_text(encoding="utf-8"))
        if section == "Plans" and note not in PLAN_NOTES:
            violations.append(f"{rel}: under Plans, without a Plan note (first note: {note})")
        elif section == "History" and note not in HISTORY_NOTES:
            violations.append(f"{rel}: under History, without a History note (first note: {note})")
        elif section not in ("Plans", "History") and note in PLAN_NOTES | HISTORY_NOTES:
            violations.append(f"{rel}: under {section or 'the top level'}, but its note says {note}")
    return violations, count


def selftest():
    """The check must fail on each kind of mislabelled page and pass on a correct site."""
    nav = "nav:\n  - Home: index.md\n  - Plans:\n      - P: p.md\n  - History:\n      - H: h.md\nextra: {}\n"
    pages = {
        "index.md": "# Home\n\nText.\n",
        "p.md": '# P\n\n!!! info "Plan"\n    Not done.\n',
        "h.md": '# H\n\n!!! note "History"\n    Old.\n',
    }
    broken = [
        ("p.md", "# P\n\nText.\n"),
        ("h.md", '# H\n\n!!! info "Plan"\n    Wrong.\n'),
        ("index.md", '# Home\n\n!!! note "History"\n    Wrong.\n'),
    ]
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        (root / "docs").mkdir()
        (root / "mkdocs.yml").write_text(nav)
        for name, text in pages.items():
            (root / "docs" / name).write_text(text)
        good, n = check(root)
        if good or n != 3:
            print(f"selftest: a correct site was refused or miscounted: {good} {n}")
            return 1
        for name, text in broken:
            (root / "docs" / name).write_text(text)
            bad, _ = check(root)
            if not bad:
                print(f"selftest: a mislabelled {name} was accepted")
                return 1
            (root / "docs" / name).write_text(pages[name])
    print("selftest: a correct site passes and each mislabelled page fails")
    return 0


def main(argv):
    if "--selftest" in argv:
        return selftest()
    root = argv[argv.index("--root") + 1] if "--root" in argv else Path(__file__).resolve().parent.parent
    violations, count = check(root)
    for v in violations:
        print(v)
    if violations:
        return 1
    print(f"{count} pages: each says whether it describes the release, a plan or history")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
