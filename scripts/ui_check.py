#!/usr/bin/env python3
"""Checks Foyer's SwiftUI code against docs/ui/guidelines.md.

Usage:
  python3 scripts/ui_check.py                 # files changed on this branch vs origin/main
  python3 scripts/ui_check.py --all           # every view file in Packages/Modules/Sources
  python3 scripts/ui_check.py path/to/A.swift path/to/B.swift

Each finding prints as `file:line  [rule]  message  (guidelines §N)`.
Exit code 1 when any finding is an error, so it can gate a build later.
Rules marked "proposed" follow guideline rules that are not final yet;
they print as warnings until docs/ui/guidelines.md drops the *(proposed)* mark.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or ".")
SOURCES = ROOT / "Packages" / "Modules" / "Sources"
GUIDE = ROOT / "docs" / "ui" / "guidelines.md"

# Canonical SF Symbols for an action, by the first words of the button or menu title (guidelines §6).
ICONS: list[tuple[str, set[str]]] = [
    (r"Copy\b", {"doc.on.doc"}),
    (r"Delete\b", {"trash"}),
    (r"Remove\b", {"trash", "minus.circle.fill", "clock.badge.xmark", "hand.raised"}),
    (r"Edit\b", {"pencil", "square.grid.2x2"}),
    (r"(Add|New|Create)\b", {"plus"}),
    (r"Search\b", {"magnifyingglass"}),
    (r"(Interactive|Manual) Search\b", {"list.bullet.rectangle"}),
    (r"Manual Import\b", {"tray.and.arrow.down"}),
    (r"Recreate with Latest Image\b", {"arrow.down.circle"}),
    (r"(Restart|Redeploy|Recreate|Pull and Redeploy)\b", {"arrow.triangle.2.circlepath"}),
    (r"(Refresh|Check Again|Reconnect)\b", {"arrow.clockwise"}),
    (r"(Season )?Files$", {"folder"}),
    (r"Select$", {"checkmark.circle"}),
    (r"Share$", {"square.and.arrow.up"}),
    (r"History$", {"clock.arrow.circlepath"}),
    (r"Open (in |Web UI)", {"safari"}),
    (r"Unmonitor\b", {"bookmark.slash"}),
    (r"Monitor\b", {"bookmark", "calendar.badge.plus"}),
]

TITLE_SMALL_WORDS = {"a", "an", "and", "as", "at", "by", "for", "from", "in", "of", "on", "or", "the", "to", "with"}
# Names written in lower case by their own makers stay that way in titles (guidelines §5).
LOWERCASE_NAMES = {"tmux"}
ALLOWED_SPACING = {0, 2, 4, 8, 12, 16, 24}
ALLOWED_RADII = {6, 12, 14, 16}

LABELLED = re.compile(r'\b(Button|Menu|Label|Toggle)\("((?:[^"\\]|\\.)*)"(?:,\s*systemImage:\s*"([^"]+)")?')


def proposed_rules_approved() -> bool:
    return GUIDE.exists() and "*(proposed" not in GUIDE.read_text()


def changed_files() -> list[Path]:
    base = subprocess.run(["git", "merge-base", "HEAD", "origin/main"], capture_output=True, text=True, cwd=ROOT).stdout.strip()
    out = subprocess.run(["git", "diff", "--name-only", base or "origin/main", "--", "*.swift"], capture_output=True, text=True, cwd=ROOT).stdout
    out += subprocess.run(["git", "ls-files", "--others", "--exclude-standard", "--", "*.swift"], capture_output=True, text=True, cwd=ROOT).stdout
    return sorted({ROOT / p for p in out.split() if p and (ROOT / p).exists()})


def is_view_file(path: Path) -> bool:
    return "Tests" not in path.parts and "Core" not in path.parent.name and path.suffix == ".swift"


def check(path: Path, findings: list, strict_proposed: bool) -> None:
    lines = path.read_text().splitlines()
    rel = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path

    def add(n: int, rule: str, message: str, section: str, proposed: bool = False, minor: bool = False) -> None:
        # Minor rules (spacing, padding, alerts) are fixed in lines you touch, not swept app-wide.
        level = "warn" if minor or (proposed and not strict_proposed) else "error"
        findings.append((level, f"{rel}:{n}", rule, message + (" [proposed rule]" if proposed else ""), section))

    for n, line in enumerate(lines, 1):
        code = line.split("//", 1)[0]
        if not code.strip():
            continue

        for kind, title, icon in LABELLED.findall(code):
            plain = re.sub(r"\\\([^)]*\)", "X", title)
            if kind != "Label" and plain.endswith("…"):
                add(n, "no-ellipsis", f'"{title}" ends with "…"; buttons and menu items never do', "§5")
            words = plain.split()
            if kind in ("Button", "Menu") and len(words) > 1 and words[0][:1].isupper():
                low = [w for w in words[1:] if w[:1].islower() and w not in TITLE_SMALL_WORDS and w not in LOWERCASE_NAMES and w.isalpha()]
                if low and len(words) <= 5 and not plain.endswith("."):
                    add(n, "title-case", f'"{title}" should be Title Case', "§5")
            if kind == "Menu" and plain == "Actions":
                add(n, "more-menu", 'menu named "Actions"; call it "More"', "§1")
            if title == "Retry":
                add(n, "try-again", '"Retry" should be "Try Again"', "§5")
            if title == "Close":
                add(n, "done-not-close", '"Close" should be "Done" (trailing) on a read-only sheet', "§2")
            if title.startswith("Can't Load"):
                add(n, "couldnt-load", f'"{title}" should be "Couldn\'t Load…"', "§5")
            if icon and kind in ("Button", "Menu"):
                for pattern, allowed in ICONS:
                    if re.match(pattern, plain):
                        if icon not in allowed:
                            add(n, "icon", f'"{title}" uses {icon}; the icon list says {" or ".join(sorted(allowed))}', "§6")
                        break
            if icon == "ellipsis.circle" and kind == "Menu":
                add(n, "more-icon", "More menus use `ellipsis`, not `ellipsis.circle`", "§1", proposed=True)
            if icon == "checklist":
                add(n, "select-icon", "Select uses `checkmark.circle`", "§1")

        if "swipeActions" in code:
            add(n, "no-swipe", "swipe actions are never used; use buttons and long-press menus", "§3")
        if "placement: .bottomBar" in code and not any("isSelecting" in l for l in lines[max(0, n - 40):n]):
            add(n, "no-bottom-bar", "bottom toolbars are only for Select mode's Edit / Delete bar", "§1")
        if "placement: .topBarTrailing" in code and "Terminal" not in str(rel):
            add(n, "trailing-placement", "use `.primaryAction` for trailing toolbar items", "§1")
        if re.search(r"Image\(systemName:[^)]*\)", code) and any("ToolbarItem" in l for l in lines[max(0, n - 3):n - 1]):
            add(n, "toolbar-label", "toolbar icon without a name; use Button(\"Name\", systemImage:) or Label", "§1")
        if ".buttonStyle(.borderedProminent)" in code:
            near = "\n".join(lines[max(0, n - 12):n + 3])
            if ".tint(.red)" in near:
                add(n, "floating-red", "red prominent buttons use `.glassProminent` + `.tint(.red)`", "§3", proposed=True)
            elif "actions:" not in near and "ReleaseCard" not in str(rel):
                add(n, "prominent-use", "`.borderedProminent` is only for empty/error state actions and the Grab button; check the button table", "§3")
        if re.search(r'Button\("Cancel"\)', code) and any(".cancellationAction" in l for l in lines[max(0, n - 3):n]):
            add(n, "cancel-x", 'sheet Cancel is an X: Button("Cancel", systemImage: "xmark", role: .cancel)', "§2")
        if re.search(r"\.font\(\.system\(size:", code):
            add(n, "fixed-font", "fixed font size; use a text style so Dynamic Type works", "§7")
        for value in re.findall(r"(?:H|V)Stack\((?:alignment: *\.[a-zA-Z]+, *)?spacing: *([0-9.]+)", code):
            if float(value) not in ALLOWED_SPACING:
                add(n, "spacing", f"stack spacing {value}; use 2, 4, 8, 12, 16 or 24", "§8", minor=True)
        if re.search(r"\.padding\(\.horizontal, *16\)", code):
            add(n, "edge-padding", "`.padding(.horizontal, 16)`; use `.padding(.horizontal)`", "§8", minor=True)
        for value in re.findall(r"cornerRadius: *([0-9.]+)", code):
            if float(value) not in ALLOWED_RADII:
                add(n, "radius", f"corner radius {value}; cards 16, artwork 12, posters 6, site icons 14", "§8")
        m = re.search(r"Circle\(\).*frame\(width: *([0-9]+), *height: *\1\)", code) or re.search(r"frame\(width: *(9|10), *height: *\1\)", code)
        if m and m.group(1) != "8":
            add(n, "status-dot", f"status dot {m.group(1)}pt; dots are 8x8", "§8")
        m = re.search(r'ContentUnavailableView\("Couldn\'t Load[^"]*", systemImage: "([^"]+)"', code)
        if m and m.group(1) != "exclamationmark.triangle":
            add(n, "error-icon", "load errors use `exclamationmark.triangle`", "§10")
        if re.search(r"\.alert\(", code):
            add(n, "alert", "alerts only for information that must be read; results go through FeedbackCenter", "§10", minor=True)
        if "navigationDestination(item:" in code and any("NavigationLink(value:" in l.split("//", 1)[0] for l in lines):
            add(n, "mixed-push", "screen pushes route values too, so a later push can open behind this one; append the route to the stack's path (`\\.libraryPush`)", "§1")


def main(argv: list[str]) -> int:
    strict = proposed_rules_approved()
    if "--all" in argv:
        files = sorted(SOURCES.rglob("*.swift"))
    elif any(a.endswith(".swift") for a in argv):
        files = [Path(a).resolve() for a in argv if a.endswith(".swift")]
    else:
        files = changed_files()
    files = [f for f in files if is_view_file(f)]
    if not files:
        print("No view files to check.")
        return 0
    findings: list = []
    for f in files:
        check(f, findings, strict)
    for level, where, rule, message, section in findings:
        print(f"{level:5} {where}  [{rule}]  {message}  (guidelines {section})")
    errors = sum(1 for f in findings if f[0] == "error")
    print(f"\n{len(files)} files checked: {errors} errors, {len(findings) - errors} warnings."
          + ("" if strict else " Proposed rules are warnings until the guide drops their mark."))
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
