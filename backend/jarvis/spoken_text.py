from __future__ import annotations

import re

ENGLISH_FILLERS = {
    "a", "an", "the", "and", "or", "but", "so", "well", "okay", "ok", "sure", "yes", "no",
    "yeah", "yep", "nope", "right", "hmm", "hm", "um", "uh", "oh", "ah", "i", "you", "we",
    "is", "are", "was", "were", "be", "been", "it", "this", "that", "just", "like", "actually",
    "basically", "literally", "please", "thanks", "thank", "sorry", "hey", "hi", "hello",
}

PUNCTUATION = set(".,!?;:\"'()[]{}…—–-_/\\@#$%^&*+=|~`।॥•·")
URL_RE = re.compile(r"https?://\S+|\bwww\.\S+")
MARKDOWN_LINK_RE = re.compile(r"\[[^\]]*\]\([^)]*\)")
CODE_BLOCK_RE = re.compile(r"```[^`]*```|`[^`]+`")
EMOJI_RE = re.compile(
    "["
    "\U0001F600-\U0001F64F"
    "\U0001F300-\U0001F5FF"
    "\U0001F680-\U0001F6FF"
    "\U0001F1E0-\U0001F1FF"
    "\U00002702-\U000027B0"
    "\U000024C2-\U0001F251"
    "]+",
    flags=re.UNICODE,
)
DEVANAGARI_RE = re.compile(r"[\u0900-\u097F]")


def plain_text(text: str) -> str:
    result = text
    result = CODE_BLOCK_RE.sub(" ", result)
    result = MARKDOWN_LINK_RE.sub(" ", result)
    result = URL_RE.sub(" ", result)
    result = EMOJI_RE.sub(" ", result)
    cleaned: list[str] = []
    for ch in result:
        if ch.isspace():
            if cleaned and cleaned[-1] != " ":
                cleaned.append(" ")
            continue
        if ch in PUNCTUATION or ch in "*#>`":
            if cleaned and cleaned[-1] != " ":
                cleaned.append(" ")
            continue
        if ch.isalnum() or DEVANAGARI_RE.match(ch):
            cleaned.append(ch)
    return re.sub(r"\s+", " ", "".join(cleaned)).strip()


def sanitize_hindi_response(text: str) -> str:
    normalized = plain_text(text)
    words = []
    for word in normalized.split():
        token = word.strip("".join(PUNCTUATION))
        if not token:
            continue
        if DEVANAGARI_RE.search(token):
            words.append(token)
        elif token.replace(".", "").replace(",", "").isdigit():
            words.append(token)
        elif token.lower() not in ENGLISH_FILLERS:
            words.append(token)
    return " ".join(words)


def for_tts(text: str) -> str:
    return plain_text(text)


def prepare_for_speech(text: str, hindi_mode: bool) -> str:
    source = sanitize_hindi_response(text) if hindi_mode else plain_text(text)
    return for_tts(source)


def for_display(text: str, hindi_mode: bool) -> str:
    return sanitize_hindi_response(text) if hindi_mode else plain_text(text)
