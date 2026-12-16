#!/usr/bin/env python3
"""Construit SharedKit/Resources/Emoji/emoji.json (liste, catégories, teints, mots-clés FR/EN/ES).

Sources Unicode (licence Unicode, libre d'usage) :

    curl -O https://unicode.org/Public/emoji/latest/emoji-test.txt
    BASE=https://raw.githubusercontent.com/unicode-org/cldr-json/main/cldr-json
    curl -o ann-fr.json $BASE/cldr-annotations-full/annotations/fr/annotations.json
    curl -o ann-en.json $BASE/cldr-annotations-full/annotations/en/annotations.json
    curl -o ann-es.json $BASE/cldr-annotations-full/annotations/es/annotations.json
    curl -o der-fr.json $BASE/cldr-annotations-derived-full/annotationsDerived/fr/annotations.json
    curl -o der-en.json $BASE/cldr-annotations-derived-full/annotationsDerived/en/annotations.json
    curl -o der-es.json $BASE/cldr-annotations-derived-full/annotationsDerived/es/annotations.json
    python3 Tools/build_emoji_data.py <dossier contenant ces fichiers>
"""
import json
import os
import re
import sys

OUTPUT = os.path.join(os.path.dirname(__file__), "..", "SharedKit", "Resources", "Emoji", "emoji.json")

# Catégories affichées (comme iOS : visages et personnes ensemble).
CATEGORIES = [
    ("smileys", ["Smileys & Emotion", "People & Body"]),
    ("nature", ["Animals & Nature"]),
    ("food", ["Food & Drink"]),
    ("activities", ["Activities"]),
    ("travel", ["Travel & Places"]),
    ("objects", ["Objects"]),
    ("symbols", ["Symbols"]),
    ("flags", ["Flags"]),
]
GROUP_TO_CATEGORY = {group: index for index, (_, groups) in enumerate(CATEGORIES) for group in groups}
TONES = ["light skin tone", "medium-light skin tone", "medium skin tone", "medium-dark skin tone", "dark skin tone"]
LINE = re.compile(r"^([0-9A-F ]+?)\s*;\s*fully-qualified\s*#\s*(\S+)\s+E(\d+\.\d+)\s+(.+)$")


def strip_fe0f(text):
    return text.replace("️", "")


def load_annotations(folder, language):
    merged = {}
    for name in (f"ann-{language}.json", f"der-{language}.json"):
        with open(os.path.join(folder, name), encoding="utf-8") as handle:
            data = json.load(handle)
        root = data.get("annotations") or data.get("annotationsDerived")
        for emoji, value in root["annotations"].items():
            words = value.get("tts", []) + value.get("default", [])
            merged.setdefault(strip_fe0f(emoji), [])
            for word in words:
                if word not in merged[strip_fe0f(emoji)]:
                    merged[strip_fe0f(emoji)].append(word)
    return merged


def main(folder):
    group = None
    entries = []          # emojis de base, dans l'ordre Unicode
    by_name = {}          # nom → index dans entries
    with open(os.path.join(folder, "emoji-test.txt"), encoding="utf-8") as handle:
        for line in handle:
            if line.startswith("# group:"):
                group = line.split(":", 1)[1].strip()
                continue
            match = LINE.match(line.strip())
            if not match or group not in GROUP_TO_CATEGORY:
                continue
            _, emoji, version, name = match.groups()
            base_name, _, modifier = name.partition(": ")
            if modifier in TONES:
                # Variante de teint unique : rattachée à l'emoji de base.
                if base_name in by_name:
                    entries[by_name[base_name]]["t"].append(emoji)
                continue
            if modifier and "skin tone" in modifier:
                continue   # teints mélangés (couples) : non gérés
            by_name[name] = len(entries)
            entries.append({"e": emoji, "c": GROUP_TO_CATEGORY[group], "v": float(version), "t": []})

    for entry in entries:
        if len(entry["t"]) != 5:
            entry["t"] = []      # seulement les emojis avec les 5 teints complets
        if not entry["t"]:
            del entry["t"]

    keywords = {}
    for language in ("fr", "en", "es"):
        annotations = load_annotations(folder, language)
        keywords[language] = [" | ".join(annotations.get(strip_fe0f(e["e"]), [])) for e in entries]

    os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
    with open(OUTPUT, "w", encoding="utf-8") as handle:
        json.dump({
            "categories": [name for name, _ in CATEGORIES],
            "emojis": entries,
            "keywords": keywords,
        }, handle, ensure_ascii=False, separators=(",", ":"))
    with_tones = sum(1 for e in entries if "t" in e)
    print(f"{len(entries)} emojis ({with_tones} avec teints), {os.path.getsize(OUTPUT) // 1024} Ko")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage : build_emoji_data.py <dossier des sources>")
    main(sys.argv[1])
