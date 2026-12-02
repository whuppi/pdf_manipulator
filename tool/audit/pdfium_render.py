#!/usr/bin/env python3
"""Renders one page of a PDF with PDFium, for the outside-check gate.

    pdfium_render.py <pdf> <page> <dpi> <out.png>

<page> is one-based, like pdftoppm's -f. The output is an RGBA PNG on a white
page: annotations and form fields are drawn, as pdftoppm draws them. The
size is the page box in points times dpi / 72, rounded up by PDFium.

Exits 0 on success; a PDFium error exits non-zero with its message.
"""

import struct
import sys
import zlib

import pypdfium2 as pdfium
import pypdfium2.raw as pdfium_c


def write_png(path, width, height, stride, buffer):
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        rows += buffer[y * stride : y * stride + width * 4]

    def chunk(name, body):
        data = name + body
        return struct.pack(">I", len(body)) + data + struct.pack(">I", zlib.crc32(data))

    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n")
        out.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
        out.write(chunk(b"IDAT", zlib.compress(bytes(rows), 6)))
        out.write(chunk(b"IEND", b""))


def main(argv):
    if len(argv) != 5:
        sys.stderr.write(__doc__)
        return 2
    path, page_number, dpi, out = argv[1], int(argv[2]), float(argv[3]), argv[4]
    document = pdfium.PdfDocument(path)
    document.init_forms()
    page = document[page_number - 1]
    bitmap = page.render(
        scale=dpi / 72,
        fill_color=(255, 255, 255, 255),
        draw_annots=True,
        may_draw_forms=True,
        force_bitmap_format=pdfium_c.FPDFBitmap_BGRA,
        rev_byteorder=True,
    )
    write_png(out, bitmap.width, bitmap.height, bitmap.stride, bytes(bitmap.buffer))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
