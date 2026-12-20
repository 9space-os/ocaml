#!/bin/bash
# The port as patches: ocaml/'s branch plan9 since the release tag, to patches/ocaml/
# (git format-patch), so this repository (toolchain/ocaml, OCAML_DIR in paths.env) holds the
# port itself (ocaml/ is the release archive as a repository of its own, ignored here).
# After a commit in ocaml/: scripts/patches.sh, then commit patches/.
# fetch.sh applies them to a fresh ocaml/ (git am on the branch plan9).
# usage: scripts/patches.sh
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
BASE=$(cat "$TOP/ocaml/VERSION" | head -1)
mkdir -p "$TOP/patches/ocaml"
rm -f "$TOP/patches/ocaml/"*.patch
git -C "$TOP/ocaml" format-patch -q --no-signature -o "$TOP/patches/ocaml" "$BASE..plan9"
ls "$TOP/patches/ocaml"
