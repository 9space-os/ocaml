#!/bin/bash
# OCaml for an installed 9front system: the tree out/$objtype/$objtype/ocaml that goes to
# /$objtype/ocaml, and an archive of it with paths from / (on 9front: cd /; tar xzf
# out/$objtype/ocaml-plan9-$objtype.tgz). The tree's sys/src/build/host/guest/stage-dist.sh
# puts the tree on the install CD if asked (OCAML_OUT=$OCAML_DIR/out/$objtype).
#   bin/ocamlopt, bin/ocamlc   the native compilers for plan9/$objtype (build.sh native)
#   bin/ocaml, bin/ocamldep, bin/ocamlmklib, bin/ocamlobjinfo
#                              the tools dune requires next to ocamlc (build.sh native)
#   bin/ocamllex, bin/ocamlyacc
#                              the lexer and parser generators (ocamllex: build.sh
#                              native; ocamlyacc: the cross stage's)
#   bin/ocamlc.opt, ...        rc scripts that start the program without .opt
#   bin/ocamlrun               the bytecode runtime (the cross stage's)
#   bin/dune                   dune, the build system (build.sh dune)
#   bin/opam                   opam, the package manager (build.sh opam; installed
#                              when that stage has run, skipped otherwise)
#   lib/ocaml/                 the standard library and its runtime archives
#   README
# Stripped, except bin/ocaml (the bytecode toplevel, copied unstripped below).
# ocamlopt and ocamlc find the standard library as /$objtype/ocaml/lib/ocaml
# (baked in with -set-runtime-default, scripts/build.sh). They link with toolchain/gcc's
# gcc (/$objtype/gnu), which must be installed too.
# usage: [objtype=amd64|arm64|riscv64] scripts/install.sh [outdir]   (default out/$objtype)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, ... (the distribution's paths.env)
A=${objtype:-amd64}
case $A in
	amd64)	X=x86_64-pc-plan9 ;;
	arm64)	X=aarch64-pc-plan9 ;;
	riscv64)	X=riscv64-unknown-plan9 ;;
	*)	echo "install.sh: objtype=$A: no port" >&2; exit 1 ;;
esac
OUT=${1:-$TOP/out/$A}
B=$TOP/build/$A
D=$OUT/$A/ocaml
STRIP=$GCC_DIR/build/$A/cross/bin/$X-strip
die() { echo "install.sh: $*" >&2; exit 1; }
for t in ocamlopt ocamlc ocaml ocamldep ocamlmklib ocamlobjinfo ocamllex; do
	[ -x "$B/native/bin/$t" ] || die "no $B/native/bin/$t: objtype=$A scripts/build.sh native"
done
[ -d "$B/cross/lib/ocaml" ] || die "no $B/cross/lib/ocaml: objtype=$A scripts/build.sh cross"
ocamlrun=$B/cross/bin/ocamlrun
[ -e "$ocamlrun" ] || die "no $ocamlrun: objtype=$A scripts/build.sh cross"
ocamlyacc=$B/cross/bin/ocamlyacc
[ -e "$ocamlyacc" ] || die "no $ocamlyacc: objtype=$A scripts/build.sh cross"
[ -x "$B/dune/bin/dune" ] || die "no $B/dune/bin/dune: objtype=$A scripts/build.sh dune"

rm -rf "$D"
mkdir -p "$D/bin" "$D/lib"
for t in ocamlopt ocamlc ocamldep ocamlmklib ocamlobjinfo ocamllex; do
	"$STRIP" -o "$D/bin/$t" "$B/native/bin/$t"
done
# bin/ocaml is the bytecode toplevel, not stripped: its bytecode is appended after
# the ELF (startup_byt.c, APPENDED mode) and strip would drop it (scripts/build.sh).
cp "$B/native/bin/ocaml" "$D/bin/ocaml"
"$STRIP" -o "$D/bin/ocamlyacc" "$ocamlyacc"
"$STRIP" -o "$D/bin/ocamlrun" "$ocamlrun"
"$STRIP" -o "$D/bin/dune" "$B/dune/bin/dune"
# the names packages' Makefiles use for the native ones (links on other systems, which
# Plan 9 has not)
for t in ocamlopt ocamlc ocamldep ocamlobjinfo ocamllex; do
	printf '#!/bin/rc\nexec /%s/ocaml/bin/%s $*\n' "$A" "$t" > "$D/bin/$t.opt"
	chmod 755 "$D/bin/$t.opt"
done
# opam when it is built (build.sh opam); skipped otherwise, so an
# install before that stage still succeeds
opam=
if [ -x "$B/opam/bin/opam" ]; then
	"$STRIP" -o "$D/bin/opam" "$B/opam/bin/opam"
	opam=1
fi
cp -r "$B/cross/lib/ocaml" "$D/lib/ocaml"
# what packages read of the configuration: the place on 9space, not the build machine's
sed -i "s|$B/cross|/$A/ocaml|g" "$D/lib/ocaml/Makefile.config"
version=$(head -1 "$TOP/ocaml/VERSION")
port=$(cd "$TOP/ocaml" && git log -1 --format='%h %cd' --date=short)
sed "s/@objtype@/$A/g; s/@version@/$version/; s/@port@/$port/" > "$D/README" <<'R'
OCaml for 9front (plan9/@objtype@), @version@, from 9space's OCaml port (github.com/9space-os/ocaml, port @port@)

	bind -b /@objtype@/gnu/bin /bin		gcc: ocamlopt links with it
	bind -b /@objtype@/ocaml/bin /bin
	echo 'print_endline "hello";' > hello.ml
	ocamlopt -o hello hello.ml && hello		native
	ocamlc -o hello hello.ml && ocamlrun hello	bytecode

bin/	ocamlopt, ocamlc, ocaml, ocamldep, ocamlmklib, ocamlobjinfo,
	ocamllex, ocamlyacc, ocamlrun, dune
lib/ocaml/	the standard library and its runtime archives

ocamlopt and ocamlc find the standard library as /@objtype@/ocaml/lib/ocaml (baked in).
They assemble and link with 9space's gcc (github.com/9space-os/gcc) against
/@objtype@/lib.gcc/ape (libbsd.a, libap.a, APE) and /@objtype@/plan9.ld; bind /@objtype@/gnu/bin.

dune builds OCaml projects by running ocamlopt, ocamlc and the other tools
(ocaml, the bytecode REPL; ocamldep, ocamlmklib, ocamlobjinfo; ocamllex and
ocamlyacc for .mll and .mly files) from PATH; the bind above puts them there.
It needs no compiler of its own.
R
if [ -n "$opam" ]; then
	{
		echo ""
		echo "bin/opam is opam, the OCaml package manager. It runs with the OCaml tools and gcc"
		echo "on PATH (the binds above)"
		echo "and fetches with hget(1): webfs(4) must run. PATH and HOME must be set:"
		echo "	PATH=/bin HOME=\$home opam init --bare"
		echo "Repositories over HTTP only: rsync, git and hg ones need those commands."
	} >> "$D/README"
fi
cd "$OUT"
tar -C "$OUT" --format=ustar --owner=sys --group=sys -czf "ocaml-plan9-$A.tgz" "$A/ocaml"
du -sh "$D" "ocaml-plan9-$A.tgz"
ls -l "$D/bin" | awk 'NR > 1 {print $5, $9}'