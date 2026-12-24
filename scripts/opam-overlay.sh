#!/bin/bash
# An opam repository with the packages whose release needs 9space's patches: dune and the
# others of its archive (dune-configurator, stdune, ...), from the release archive
# (sources.txt, checked as sha256.txt says) with patches/dune, and those of
# patches/packages. It goes before
# opam.ocaml.org's, whose packages are the unpatched release:
#	opam repo add 9space http://HOST/ --rank=1
# Serve the directory over HTTP: 9space's opam takes no local repository (no rsync).
# usage: scripts/opam-overlay.sh OUTDIR	(replaced)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:?usage: opam-overlay.sh OUTDIR}
[ ! -e "$OUT" ] || [ -f "$OUT/repo" ] || [ -z "$(ls -A "$OUT")" ] || { echo "opam-overlay: $OUT is not a repository" >&2; exit 1; }
rm -rf "$OUT"
url=$(awk -F'\t' '$1 == "dune" {print $2}' "$TOP/sources.txt")
f=$(basename "$url")
sum=$(awk -v f="dl/$f" '$2 == f {print $1}' "$TOP/sha256.txt")
ver=${f#dune-}; ver=${ver%.tbz}
[ -n "$url" ] && [ -n "$sum" ] || { echo "opam-overlay: no dune in sources.txt, sha256.txt" >&2; exit 1; }
mkdir -p "$OUT"
echo 'opam-version: "2.0"' > "$OUT/repo"
# the opam fields of the patches in DIR/files
patchlist() {	# DIR
	local p
	echo 'patches: ['; for p in "$1"/files/*; do echo "  \"$(basename "$p")\""; done; echo ']'
	echo 'extra-files: ['
	for p in "$1"/files/*; do echo "  [\"$(basename "$p")\" \"sha256=$(sha256sum < "$p" | cut -d' ' -f1)\"]"; done
	echo ']'
}
# each package of the archive (dune, dune-configurator, stdune, ...): they all build
# from its dune files, as the release's opam file says
for f in "$TOP"/dune/opam/*.opam; do
	n=$(basename "$f" .opam)
	P=$OUT/packages/$n/$n.$ver
	mkdir -p "$P/files"
	cp "$TOP"/patches/dune/*.patch "$P/files/"
	{
		grep -v '^version:' "$f"
		echo
		patchlist "$P"
		printf 'url {\n  src: "%s"\n  checksum: "sha256=%s"\n}\n' "$url" "$sum"
	} > "$P/opam"
done
# other packages with a patch: patches/packages/NAME.VERSION/, the opam file of
# opam.ocaml.org's repository unchanged and the patches
for d in "$TOP"/patches/packages/*/; do
	nv=$(basename "$d")
	P=$OUT/packages/${nv%%.*}/$nv
	mkdir -p "$P/files"
	cp "$d"*.patch "$P/files/"
	{ cat "$d/opam"; patchlist "$P"; } > "$P/opam"
done
tar -C "$OUT" -czf "$OUT/index.tar.gz" repo packages
echo "opam-overlay: $OUT ($(ls "$OUT/packages" | wc -l) packages; dune $ver)"
