#!/bin/bash
# scripts/regen-configure.sh: carry ocaml/configure.ac's changes into ocaml/configure.
# The release's configure is made by Autoconf 2.71; a host's newer Autoconf would
# rewrite all of it.  So both the release's configure.ac (tag 5.5.2) and the
# current one go through the host's autoconf, and only the difference between those
# two outputs is applied to configure: the patch to configure stays the size of the
# change to configure.ac.
# usage: scripts/regen-configure.sh
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
src=$TOP/ocaml
tag=$(head -1 "$src/VERSION")
w=$(mktemp -d "$TOP/build/regen.XXXXXX")
trap 'rm -rf "$w"' EXIT
for t in old new; do
	mkdir "$w/$t"
	if [ $t = old ]; then
		git -C "$src" archive "$tag" configure.ac aclocal.m4 build-aux VERSION | tar -x -C "$w/$t"
	else
		(cd "$src" && tar -cf - configure.ac aclocal.m4 build-aux VERSION) | tar -x -C "$w/$t"
	fi
	(cd "$w/$t" && autoconf --force -o configure.gen configure.ac 2>/dev/null)
done
diff -u "$w/old/configure.gen" "$w/new/configure.gen" > "$w/d.patch" && { echo "regen-configure: no change"; exit 0; }
git -C "$src" show "$tag:configure" > "$w/configure"
patch -s "$w/configure" < "$w/d.patch"
cp "$w/configure" "$src/configure"
echo "regen-configure: configure updated ($(grep -c '^[-+][^-+]' "$w/d.patch") lines)"
