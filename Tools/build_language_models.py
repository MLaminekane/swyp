#!/usr/bin/env python3
"""Construit les modèles de langue n-gramme (SQLite) embarqués dans SharedKit.

Source : phrases Tatoeba (https://tatoeba.org), licence CC-BY 2.0 FR.

    curl -O https://downloads.tatoeba.org/exports/per_language/fra/fra_sentences.tsv.bz2
    curl -O https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2
    curl -O https://downloads.tatoeba.org/exports/per_language/spa/spa_sentences.tsv.bz2
    python3 Tools/build_language_models.py fr fra_sentences.tsv.bz2
    python3 Tools/build_language_models.py en eng_sentences.tsv.bz2
    python3 Tools/build_language_models.py es spa_sentences.tsv.bz2

Le découpage en mots DOIT rester identique à SharedKit/Prediction/Tokenizer.swift.
"""
import bz2
import os
import re
import sqlite3
import sys
import unicodedata
from collections import Counter, defaultdict

OUTPUT_DIR = os.path.join(os.path.dirname(__file__), "..", "SharedKit", "Resources", "LanguageModels")

# Élisions françaises séparées du mot suivant : « l'arbre » → « l' » + « arbre ».
FRENCH_ELISIONS = {"l", "d", "j", "m", "n", "s", "t", "c", "qu", "jusqu", "lorsqu", "puisqu", "quoiqu"}
# Prénoms omniprésents dans Tatoeba (« Tom », « Mary ») : ils fausseraient les prédictions.
EXCLUDED = {"tom", "mary", "marie", "maría", "tom's", "mary's"}

SENTENCE_START = "<s>"
MAX_WORDS = 60_000
MIN_WORD_COUNT = 2
MIN_NGRAM_COUNT = 2
MAX_BIGRAM_SUCCESSORS = 24
MAX_TRIGRAM_SUCCESSORS = 8

WORD = r"[^\W\d_]+(?:[-'][^\W\d_]+)*'?"
TOKEN_RE = re.compile(rf"({WORD})|([.!?…\n]+)|(\S)")


def fold(word: str) -> str:
    """Minuscules sans accents (comme `TextFolding.fold` côté Swift)."""
    decomposed = unicodedata.normalize("NFD", word.lower())
    return unicodedata.normalize("NFC", "".join(c for c in decomposed if unicodedata.category(c) != "Mn"))


def split_elision(token: str, language: str):
    if language == "fr" and "'" in token:
        head, _, tail = token.partition("'")
        if head.lower() in FRENCH_ELISIONS and tail:
            return [head + "'"] + split_elision(tail, language)
    return [token]


def segments(text: str, language: str):
    """Découpe une phrase en suites de mots sans ponctuation entre eux.
    Renvoie des tuples (début_de_phrase, [mots])."""
    text = unicodedata.normalize("NFC", text.replace("’", "'"))
    # « ¿ » et « ¡ » ouvrent la phrase sans couper le contexte, comme dans Tokenizer.swift.
    text = re.sub("[¿¡]", " ", text)
    current, at_start, result = [], True, []

    def flush(next_is_start):
        nonlocal current, at_start
        if current:
            result.append((at_start, current))
        current, at_start = [], next_is_start

    for match in TOKEN_RE.finditer(text):
        word, sentence_end, other = match.groups()
        if word:
            for part in split_elision(word, language):
                if part.lower() in EXCLUDED:
                    flush(False)
                else:
                    current.append(part)
        elif sentence_end:
            flush(True)
        else:
            flush(False)   # virgule, guillemet, chiffre… : on coupe le contexte
    flush(True)
    return result


def read_sentences(path):
    with bz2.open(path, "rt", encoding="utf-8") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 3:
                yield parts[2]


def build(language: str, corpus: str):
    unigrams = Counter()
    surface = defaultdict(Counter)      # graphie la plus fréquente (hors début de phrase)
    bigrams = Counter()
    trigrams = Counter()

    for sentence in read_sentences(corpus):
        for at_start, words in segments(sentence, language):
            lowered = [w.lower() for w in words]
            for index, (word, low) in enumerate(zip(words, lowered)):
                unigrams[low] += 1
                # En espagnol, une citation rouvre une phrase (« dijo: "Hola" ») : sa majuscule ne compte pas.
                if index > 0 or not (at_start or language == "es"):
                    surface[low][word] += 1
            context = ([SENTENCE_START] if at_start else []) + lowered
            for a, b in zip(context, context[1:]):
                bigrams[(a, b)] += 1
            for a, b, c in zip(context, context[1:], context[2:]):
                trigrams[(a, b, c)] += 1

    vocabulary = [w for w, n in unigrams.most_common(MAX_WORDS) if n >= MIN_WORD_COUNT]
    ids = {SENTENCE_START: 0}
    for word in vocabulary:
        ids[word] = len(ids)

    def keep_top(counter, key_len, limit):
        grouped = defaultdict(list)
        for key, count in counter.items():
            if count >= MIN_NGRAM_COUNT and all(w in ids for w in key):
                grouped[key[:key_len]].append((count, key))
        for group in grouped.values():
            group.sort(reverse=True)
            yield from group[:limit]

    path = os.path.join(OUTPUT_DIR, f"{language}.sqlite")
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    if os.path.exists(path):
        os.remove(path)
    db = sqlite3.connect(path)
    db.executescript("""
        PRAGMA page_size = 4096;
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE words(id INTEGER PRIMARY KEY, word TEXT NOT NULL, lower TEXT NOT NULL,
                           folded TEXT NOT NULL, count INTEGER NOT NULL);
        CREATE TABLE bigrams(w1 INTEGER NOT NULL, w2 INTEGER NOT NULL, count INTEGER NOT NULL,
                             PRIMARY KEY(w1, w2)) WITHOUT ROWID;
        CREATE TABLE trigrams(w1 INTEGER NOT NULL, w2 INTEGER NOT NULL, w3 INTEGER NOT NULL,
                              count INTEGER NOT NULL, PRIMARY KEY(w1, w2, w3)) WITHOUT ROWID;
    """)
    total = sum(unigrams[w] for w in vocabulary)
    sentence_count = sum(n for (a, _), n in bigrams.items() if a == SENTENCE_START)
    db.executemany("INSERT INTO meta VALUES (?, ?)", [
        ("language", language), ("total", str(total)), ("source", "Tatoeba, CC-BY 2.0 FR"),
    ])
    rows = [(0, SENTENCE_START, SENTENCE_START, "", sentence_count)]
    for word in vocabulary:
        display = surface[word].most_common(1)[0][0] if surface[word] else word
        rows.append((ids[word], display, word, fold(word), unigrams[word]))
    db.executemany("INSERT INTO words VALUES (?, ?, ?, ?, ?)", rows)
    db.executemany("INSERT INTO bigrams VALUES (?, ?, ?)",
                   [(ids[a], ids[b], n) for n, (a, b) in keep_top(bigrams, 1, MAX_BIGRAM_SUCCESSORS)])
    db.executemany("INSERT INTO trigrams VALUES (?, ?, ?, ?)",
                   [(ids[a], ids[b], ids[c], n) for n, (a, b, c) in keep_top(trigrams, 2, MAX_TRIGRAM_SUCCESSORS)])
    db.executescript("""
        CREATE INDEX words_folded ON words(folded, count DESC);
        CREATE INDEX words_lower ON words(lower);
    """)
    db.commit()
    db.execute("VACUUM")
    counts = [db.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in ("words", "bigrams", "trigrams")]
    db.close()
    size = os.path.getsize(path) / 1_000_000
    print(f"{language}: {counts[0]} mots, {counts[1]} bigrammes, {counts[2]} trigrammes, {size:.1f} Mo")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("fr", "en", "es"):
        sys.exit("Usage : build_language_models.py fr|en|es corpus.tsv.bz2")
    build(sys.argv[1], sys.argv[2])
