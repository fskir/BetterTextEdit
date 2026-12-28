"""Write a single-leaf Finder layout for a newly created installer volume."""
import plistlib
import struct
import sys
from pathlib import Path


def words(*values):
    return struct.pack(">" + "I" * len(values), *values)


def entry(name, key, value):
    data = words(len(name)) + name.encode("utf-16be") + key.encode("ascii")
    if isinstance(value, dict):
        value = plistlib.dumps(value, fmt=plistlib.FMT_BINARY)
    return data + b"blob" + words(len(value)) + value


def local_alias(raw):
    # Omit the nested alias to the build machine's writable disk image.
    data = bytearray(raw[:150])
    i = 150
    while True:
        tag, size = struct.unpack_from(">hH", raw, i)
        end = i + 4 + size + size % 2
        if tag != 20:
            data.extend(raw[i:end])
        if tag == -1:
            break
        i = end
    struct.pack_into(">H", data, 4, len(data))
    return bytes(data)


alias = local_alias(sys.stdin.buffer.read())
entries = [
    entry(".", "bwsp", dict(WindowBounds="{{180, 160}, {450, 340}}",
                          ShowSidebar=False, ShowToolbar=False, ShowStatusBar=False,
                          ShowPathbar=False, ShowTabView=False)),
    entry(".", "icvp", dict(backgroundType=2, backgroundImageAlias=alias,
                          iconSize=88.0, textSize=13.0, arrangeBy="none",
                          gridSpacing=100.0, labelOnBottom=True, showItemInfo=False,
                          showIconPreview=True, viewOptionsVersion=1)),
    words(1) + b"\0.vSrnlong" + words(1),
    words(1) + b"\0.vstltypeicnv",
    entry("Applications", "Iloc", words(340, 168, 0xffffffff, 0xffff0000)),
    entry("BetterTextEdit.app", "Iloc", words(110, 168, 0xffffffff, 0xffff0000)),
]
# Buddy allocator offsets are relative to byte four.
header = words(1) + b"Bud1" + words(2048, 2048, 2048)
tree = words(2, 0, len(entries), 1, 4096)
allocator = words(3, 0, 2048+11, 32+5, 4096+12).ljust(1032, b"\0")
allocator += words(1) + b"\x04DSDB" + words(1)
for power in range(32):
    allocator += words(1, 1 << power) if 6 <= power <= 10 or power >= 13 else words(0)
leaf = words(0, len(entries)) + b"".join(entries)
assert len(leaf) <= 4096
Path(sys.argv[1]).write_bytes(header.ljust(36, b"\0") + tree.ljust(2016, b"\0")
                              + allocator.ljust(2048, b"\0") + leaf.ljust(4096, b"\0"))
