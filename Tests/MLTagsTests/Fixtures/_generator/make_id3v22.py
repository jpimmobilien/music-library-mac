#!/usr/bin/env python3
"""Erzeugt Fixtures/id3v22.mp3: die Audiodaten von id3v23.mp3 mit einem ID3v2.2-Tag (2.7).

TagLib kann ID3v2.2 lesen, aber nicht schreiben – deshalb wird das Tag hier von Hand gebaut:
TT2, TP1, TAL, TYE, TRK, TCO, COM und ein Bild im v2.2-Rahmen „PIC“ (JPEG, Vorderseite).
Das ursprüngliche ID3v2.3- und ID3v1-Tag werden entfernt, die MPEG-Frames bleiben byte-gleich.

    python3 Tests/MLTagsTests/Fixtures/_generator/make_id3v22.py
"""
import pathlib
import struct

HERE = pathlib.Path(__file__).resolve().parent
FIXTURES = HERE.parent


def syncsafe(n: int) -> bytes:
    return bytes([(n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F])


def unsyncsafe(b: bytes) -> int:
    return (b[0] << 21) | (b[1] << 14) | (b[2] << 7) | b[3]


def frame(fid: str, payload: bytes) -> bytes:
    assert len(fid) == 3
    return fid.encode("ascii") + struct.pack(">I", len(payload))[1:] + payload


def text(fid: str, value: str) -> bytes:
    return frame(fid, b"\x00" + value.encode("latin-1"))


def main() -> None:
    source = (FIXTURES / "id3v23.mp3").read_bytes()
    assert source[:3] == b"ID3"
    size = unsyncsafe(source[6:10])
    footer = 10 if source[5] & 0x10 else 0
    audio = source[10 + size + footer:]
    if len(audio) >= 128 and audio[-128:-125] == b"TAG":
        audio = audio[:-128]
    # erster MPEG-Frame (Sync-Wort)
    start = next(i for i in range(len(audio) - 1) if audio[i] == 0xFF and (audio[i + 1] & 0xE0) == 0xE0)
    audio = audio[start:]

    cover = (FIXTURES / "cover.jpg").read_bytes()
    frames = b"".join([
        text("TT2", "Fixture Title"),
        text("TP1", "Fixture Artist"),
        text("TAL", "Fixture Album"),
        text("TYE", "2021"),
        text("TRK", "3/12"),
        text("TCO", "Rock"),
        frame("COM", b"\x00" + b"eng" + b"\x00" + b"Fixture comment"),
        # PIC: Kodierung, Bildformat (3 Zeichen), Bildtyp (3 = Vorderseite), Beschreibung (nullterminiert), Daten
        frame("PIC", b"\x00" + b"JPG" + b"\x03" + b"\x00" + cover),
    ])
    padding = b"\x00" * 64
    body = frames + padding
    header = b"ID3" + bytes([2, 0, 0]) + syncsafe(len(body))
    (FIXTURES / "id3v22.mp3").write_bytes(header + body + audio)


if __name__ == "__main__":
    main()
