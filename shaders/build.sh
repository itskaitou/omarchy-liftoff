#!/bin/sh
# Needs qsb, from the package qt6-shadertools. The results are kept here, so nobody else does.
cd "$(dirname "$0")" && for f in picture glass; do ${QSB:-/usr/lib/qt6/bin/qsb} --qt6 -o $f.frag.qsb $f.frag || exit 1; done
