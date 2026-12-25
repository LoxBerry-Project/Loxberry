#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_install_pth.py - offline tests for install_pth.py and the boot script
system/daemons/system/01-pythonpth (#1661).

Everything happens in a throw-away venv below a temp dir, so the system
python3 and the productive installation are never touched.

    python3 test_install_pth.py
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PYLIB = os.path.dirname(HERE)                       # libs/pythonlib
REPO = os.path.dirname(os.path.dirname(PYLIB))      # repository / LBHOMEDIR
INSTALL_PTH = os.path.join(PYLIB, "install_pth.py")
BOOT_SCRIPT = os.path.join(REPO, "system", "daemons", "system", "01-pythonpth")


def run(cmd, env=None):
    return subprocess.run(cmd, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, universal_newlines=True)


class InstallPthTest(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pthtest_")
        self.venv = os.path.join(self.tmp, "venv")
        res = run([sys.executable, "-m", "venv", "--without-pip", self.venv])
        if res.returncode != 0:
            self.skipTest("cannot create a venv: " + res.stdout)
        self.python = os.path.join(self.venv, "bin", "python3")
        # Run from the temp dir: the current directory must not make
        # "import loxberry" work by itself.
        self.env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        self.env.pop("PYTHONPATH", None)
        os.chdir(self.tmp)

    def tearDown(self):
        os.chdir(HERE)
        shutil.rmtree(self.tmp, ignore_errors=True)

    def can_import(self):
        res = run([self.python, "-c",
                   "import loxberry, os; print(os.path.dirname(loxberry.__file__))"],
                  env=self.env)
        return res.returncode == 0, res.stdout.strip()

    def pth_files(self):
        found = []
        for root, _dirs, files in os.walk(os.path.join(self.venv, "lib")):
            found += [os.path.join(root, f) for f in files if f == "loxberry.pth"]
        return found

    def test_writes_pth_and_is_idempotent(self):
        ok, _ = self.can_import()
        self.assertFalse(ok, "loxberry must not be importable before")

        res = run([self.python, INSTALL_PTH, "--libdir", PYLIB], env=self.env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertIn("Wrote:", res.stdout)

        pth = self.pth_files()
        self.assertEqual(len(pth), 1, pth)
        with open(pth[0], encoding="utf-8") as fh:
            self.assertEqual(fh.read(), os.path.abspath(PYLIB) + "\n")

        ok, where = self.can_import()
        self.assertTrue(ok, where)
        self.assertEqual(os.path.realpath(where),
                         os.path.realpath(os.path.join(PYLIB, "loxberry")))

        res = run([self.python, INSTALL_PTH, "--libdir", PYLIB], env=self.env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertIn("Already up to date", res.stdout)

    def test_print_writes_nothing(self):
        res = run([self.python, INSTALL_PTH, "--libdir", PYLIB, "--print"], env=self.env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertIn("Would write:", res.stdout)
        self.assertEqual(self.pth_files(), [])

    def test_boot_script(self):
        # The boot script calls "python3" from PATH; put the venv first so it
        # writes into the venv instead of the system python.
        env = dict(self.env, LBHOMEDIR=REPO,
                   PATH=os.path.join(self.venv, "bin") + os.pathsep + self.env.get("PATH", ""))
        res = run(["sh", BOOT_SCRIPT], env=env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertEqual(len(self.pth_files()), 1, res.stdout)
        ok, where = self.can_import()
        self.assertTrue(ok, where)

        # second boot: nothing to do
        res = run(["sh", BOOT_SCRIPT], env=env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertIn("Already up to date", res.stdout)

    def test_boot_script_without_pythonlib(self):
        env = dict(self.env, LBHOMEDIR=self.tmp,
                   PATH=os.path.join(self.venv, "bin") + os.pathsep + self.env.get("PATH", ""))
        res = run(["sh", BOOT_SCRIPT], env=env)
        self.assertEqual(res.returncode, 0, res.stdout)
        self.assertEqual(self.pth_files(), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
