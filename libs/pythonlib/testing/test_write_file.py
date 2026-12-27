#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_write_file.py - Offline test of write_file(): the content is written
completely, or the file keeps its old content and the error is returned.

A file size limit stands in for the full disk. No LoxBerry is needed.

Usage: python3 libs/pythonlib/testing/test_write_file.py
"""

import os
import resource
import shutil
import sys
import tempfile

HOME = tempfile.mkdtemp(prefix="lbtestwrite_")
os.environ["LBHOMEDIR"] = HOME
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from loxberry.system import write_file

failures = 0


def check(name, got, expected):
    global failures
    if got == expected:
        print("ok   %s" % name)
    else:
        failures += 1
        print("FAIL %s: expected %.80r, got %.80r" % (name, expected, got))


def file_with(name, content):
    path = os.path.join(HOME, name)
    with open(path, "wb") as fh:
        fh.write(content)
    return path


def slurp(path):
    with open(path, "rb") as fh:
        return fh.read()


for name, old, new in (
        ("longer", "old", "new content"),
        ("shorter", "old content", "new"),
        ("same length", "old", "new"),
        ("empty", "old", ""),
        ("large", "old", "x" * 300000),
        ("umlauts", "old", "\u20ac \u00e4"),
):
    path = file_with("normal", old.encode())
    check("%s: no error" % name, write_file(path, new), "")
    check("%s: content" % name, slurp(path), new.encode("utf-8"))

path = os.path.join(HOME, "created")
check("new file: no error", write_file(path, "abc"), "")
check("new file: content", slurp(path), b"abc")

path = file_with("none", b"old")
check("None: no error", write_file(path, None), "")
check("None: empty file", slurp(path), b"")

path = file_with("target", b"old")
os.chmod(path, 0o640)
os.symlink(path, os.path.join(HOME, "link"))
check("link: no error", write_file(os.path.join(HOME, "link"), "new content"), "")
check("link: still a link", os.path.islink(os.path.join(HOME, "link")), True)
check("link: target written", slurp(path), b"new content")
check("permissions kept", os.stat(path).st_mode & 0o7777, 0o640)

check("missing folder: error", write_file(os.path.join(HOME, "missing", "file"), "abc") != "", True)

path = file_with("full", b"old content")
soft, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
resource.setrlimit(resource.RLIMIT_FSIZE, (8192, hard))
error = write_file(path, "n" * 100000)
resource.setrlimit(resource.RLIMIT_FSIZE, (soft, hard))
check("does not fit: error", error != "", True)
check("does not fit: old content kept", slurp(path), b"old content")

if os.path.exists("/dev/full"):
    check("/dev/full: error", write_file("/dev/full", "abc") != "", True)

shutil.rmtree(HOME, ignore_errors=True)
print("\n%s" % ("%d check(s) failed" % failures if failures else "All checks passed"))
sys.exit(1 if failures else 0)
