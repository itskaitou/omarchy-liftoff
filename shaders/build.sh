#!/bin/sh
# Needs qsb, from the package qt6-shadertools. The result is kept here, so nobody else does.
cd "$(dirname "$0")" && ${QSB:-/usr/lib/qt6/bin/qsb} --qt6 -o picture.frag.qsb picture.frag
