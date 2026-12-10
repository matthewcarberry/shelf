#!/usr/bin/env bash
# Builds a small Shelf library for the phone-app checks: one real-sized audiobook
# ("Smoke Test Audiobook": cover.jpg, cover embedded, an 84 s first track and two long
# ones at 128 kb/s, so the files are as big as real ones), a dozen tiny extra audiobooks,
# and one EPUB ("Smoke Test Ebook").
#
# Usage: make-test-library.sh <library-dir>    (needs ffmpeg and python3)
set -euo pipefail
root=$1
lib="$root/Test Author/Smoke Test Audiobook"
mkdir -p "$lib"
ffmpeg -loglevel error -y -f lavfi -i "color=c=0xd6336c:s=600x600" -frames:v 1 "$lib/cover.jpg"
n=0
for len in 84 1500 600; do
  n=$((n + 1))
  ffmpeg -loglevel error -y -f lavfi -i "anoisesrc=color=pink:amplitude=0.05:duration=$len" -i "$lib/cover.jpg" \
    -map 0:a -map 1:v -ac 2 -ar 44100 -c:a libmp3lame -b:a 128k -c:v copy -id3v2_version 3 \
    -metadata:s:v title="Album cover" -metadata:s:v comment="Cover (front)" \
    -metadata title="Chapter $n" -metadata album="Smoke Test Audiobook" \
    -metadata artist="Test Author" -metadata track=$n "$lib/0$n.mp3"
done
for b in $(seq 1 12); do
  extra="$root/Other Author/Zz Extra Book $b"
  mkdir -p "$extra"
  ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=500:duration=5" -c:a libmp3lame -b:a 32k \
    -metadata title="Part 1" -metadata album="Zz Extra Book $b" -metadata artist="Other Author" "$extra/01.mp3"
done

mkdir -p "$root/Test Author/Smoke Test Ebook"
python3 - "$root/Test Author/Smoke Test Ebook/Smoke Test Ebook.epub" <<'PY'
import sys, zipfile
path = sys.argv[1]
chapter = "".join(f"<p>Paragraph {i}. The quick brown fox jumps over the lazy dog.</p>" for i in range(1, 60))
files = {
    "META-INF/container.xml": """<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>""",
    "OEBPS/content.opf": """<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="id">urn:uuid:5d7c1b0e-0000-4000-8000-5e1f5e1f5e1f</dc:identifier>
    <dc:title>Smoke Test Ebook</dc:title>
    <dc:creator>Test Author</dc:creator>
    <dc:language>en</dc:language>
    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>""",
    "OEBPS/nav.xhtml": """<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>
<body><nav epub:type="toc"><ol><li><a href="chapter1.xhtml">Chapter One</a></li></ol></nav></body></html>""",
    "OEBPS/chapter1.xhtml": f"""<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter One</title></head>
<body><h1>Chapter One</h1>{chapter}</body></html>""",
}
with zipfile.ZipFile(path, "w") as z:
    z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
    for name, text in files.items():
        z.writestr(name, text, compress_type=zipfile.ZIP_DEFLATED)
PY
find "$root" -type f | sort
