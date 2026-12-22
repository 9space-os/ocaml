#!/bin/bash
# The ports as patches: each fetched repository's (ocaml/, dune/, opam/) branch
# plan9 since the release tag, to patches/$name/ (git format-patch), so this
# repository (toolchain/ocaml, OCAML_DIR in paths.env) holds the ports
# themselves (the repositories are release archives of their own, ignored
# here). After a commit in one of them: scripts/patches.sh, then commit
# patches/. fetch.sh applies them to a fresh repository (git am on the branch
# plan9). The version is the release's VERSION file, else the (version ...) of
# dune-project, else AC_INIT in configure.ac (fetch.sh the same; opam has no
# VERSION file and no version in its dune-project).
# usage: scripts/patches.sh [name...]
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
for name in ${*:-ocaml dune opam}; do
	ver=
	[ -f "$TOP/$name/VERSION" ] && ver=$(head -1 "$TOP/$name/VERSION")
	[ -n "$ver" ] || ver=$(sed -n 's/^(version \([^)]*\)).*/\1/p' "$TOP/$name/dune-project" | head -1)
	[ -n "$ver" ] || ver=$(sed -n 's/^AC_INIT(\[[^]]*\],\[\([^]]*\)\]).*/\1/p' "$TOP/$name/configure.ac" | head -1)
	[ -n "$ver" ] || { echo "patches.sh: $name: no version (VERSION, dune-project, configure.ac)" >&2; exit 1; }
	mkdir -p "$TOP/patches/$name"
	rm -f "$TOP/patches/$name/"*.patch
	git -C "$TOP/$name" format-patch -q --no-signature -o "$TOP/patches/$name" "$ver..plan9"
	ls "$TOP/patches/$name"
done
