#!/usr/bin/env python3
"""Checks the string catalogues against the source, with no Xcode needed.

The English text is the key and a missing key falls back to English, so nothing
fails at build time or at run time when a string is added and not translated:
the screen is simply half in one language. This is what notices.

It reports, and exits 1 for:
  * a key one language has and another does not
  * a translation that lost or gained a placeholder
  * an entry no source file mentions any more
  * a string the source asks to have localized that no catalogue holds
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Kilowise"
LANGUAGES = ["en", "de", "fr", "ja", "zh-Hans", "zh-Hant"]

# Calls whose first argument is an interface string. Anything else that is
# localized further down — a title handed to a component — is caught only when
# it disappears, so a new component belongs in this list.
LOCALIZING = re.compile(
    r"(?:\bappString|\bappFormat|\bAppText\.string|\bAppText\.format|\bText|\bLabel|\bButton|\bSection"
    r"|\bPicker|\bToggle|\bTextField|\bSecureField|\bProgressView|\bLabeledContent|\bSectionCard|\bCardHeader"
    r"|\bSettingsNote|\bDetailRow|\bMetricTile|\bErrorCard|\bEmptyState|\bLoadingPanel|\bChartNeedsMoreHistory"
    r"|\.navigationTitle|\.accessibilityLabel|\.accessibilityHint|\.confirmationDialog|\.alert)"
    r"\(\s*(?:title:\s*|needs:\s*|text:\s*)?$"
)

# Written the same in every language: units, names, sample codes.
NOT_WORDS = {
    "", "—", "·", "%", "Kilowise", "Tessalytics", "TeslaMate", "Tesla", "VIN", "kW", "kWh", "AC", "DC", "FSD",
    "ABCD-EFGH", "https://example.com",
}


def literals(source):
    """Every string literal with its offset, its text, and whether it is multi-line."""
    i, end = 0, len(source)
    while i < end:
        if source.startswith("//", i):
            newline = source.find("\n", i)
            i = end if newline < 0 else newline
        elif source.startswith("/*", i):
            i = source.index("*/", i) + 2
        elif source.startswith('"""', i):
            close = source.index('"""', i + 3)
            yield i, source[i + 3:close], True
            i = close + 3
        elif source[i] == '"':
            j = i + 1
            while source[j] != '"':
                if source.startswith("\\(", j):
                    start, depth, j = j + 2, 1, j + 2
                    while depth:
                        if source[j] == '"':
                            j += 1
                            while source[j] != '"':
                                j += 2 if source[j] == "\\" else 1
                        elif source[j] in "()":
                            depth += 1 if source[j] == "(" else -1
                        j += 1
                    for offset, text, multiline in literals(source[start:j - 1]):
                        yield start + offset, text, multiline
                else:
                    j += 2 if source[j] == "\\" else 1
            yield i, source[i + 1:j], False
            i = j + 1
        else:
            i += 1


def unescaped(text, multiline):
    if multiline:
        text = re.sub(r"\\\n\s*", "", text).strip()
        text = "\n".join(line.strip() for line in text.split("\n"))
    text = re.sub(r"\\u\{([0-9a-fA-F]+)\}", lambda match: chr(int(match[1], 16)), text)
    return text.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")


def catalogue(language):
    path = SOURCE / "Resources" / f"{language}.lproj" / "Localizable.strings"
    entry = re.compile(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', re.M)
    return {unescaped(key, False): unescaped(value, False) for key, value in entry.findall(path.read_text())}


def placeholders(text):
    return sorted(re.findall(r"%(?:\d+\$)?[@%]", text))


def main():
    problems = []
    catalogues = {language: catalogue(language) for language in LANGUAGES}
    english = catalogues["en"]

    for language, table in catalogues.items():
        for key in sorted(english.keys() ^ table.keys()):
            problems.append(f"{language}: only one of en and {language} has {key!r}")
        for key, value in table.items():
            if placeholders(key) != placeholders(value):
                problems.append(f"{language}: placeholders changed in {key!r}")
            if not value.strip():
                problems.append(f"{language}: empty translation for {key!r}")

    used = set()
    for path in sorted(SOURCE.rglob("*.swift")):
        source = path.read_text()
        for offset, raw, multiline in literals(source):
            text = unescaped(raw, multiline)
            used.add(text)
            if text in english or text in NOT_WORDS or "\\(" in text or not re.search(r"[A-Za-z]", text):
                continue
            if LOCALIZING.search(source[max(0, offset - 80):offset]):
                line = source.count("\n", 0, offset) + 1
                problems.append(f"{path.relative_to(ROOT)}:{line}: not in any catalogue: {text!r}")

    problems += [f"no source file uses {key!r}" for key in sorted(english.keys() - used)]
    for problem in problems:
        print(problem)
    print(f"{len(english)} strings in {len(LANGUAGES)} languages, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
