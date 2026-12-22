#!/bin/bash
# menhir on 9front: the vendored menhir snapshot (opam's src_ext/menhir, prepared
# by scripts/opam-src.sh) builds in the 9space guest (toolchain/rust's tests/guest.sh,
# RUST_DIR) with the installed dune and OCaml (out/$objtype/$objtype/ocaml,
# scripts/install.sh). dune bootstraps menhir itself: stage 1's parser is made by the
# installed ocamlyacc, stage 1's menhir binary then generates stage 2's parser (the
# (env (binaries ...)) binding in driver/stage2/dune), and executable/stage2/main.exe —
# the menhir CLI — links against unix. The guest runs it with --version (settings.ml
# parses at module init, prints the version and exits 0), and the binary is extracted
# from the guest's disk (debugfs) to build/menhir, which opam's build needs on PATH
# (opam-file-format's (menhir ...) stanza has no fallback).
# Prints "build ok", menhir's exit status and its version line; exits 1 unless the
# build and the run pass and the binary extracts.
# Log: logs/ocaml-menhir$L.log. The disk image: logs/menhir$L.img (kept).
# env: MEM (guest MB, 2048), DISKMB (extra MB, 4096), CMDWAIT (s per guest line, 1800),
#      GUEST_TIMEOUT, GCC9OUT (native gcc, default GCC_DIR/out), OCAMLINST (install tree)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, RUST_DIR, TREE, OCAML_DIR
mkdir -p "$TOP/logs"	# not in git (.gitignore): a fresh checkout has none
case ${objtype:=amd64} in
	amd64)	L= ;;
	arm64)	L=.arm64 ;;
	riscv64)	L=.riscv64 ;;
	*)	echo "$0: objtype=$objtype: no target" >&2; exit 1 ;;
esac
export objtype
A=$objtype
INST=${OCAMLINST:-$OCAML_DIR/out/$A/$A/ocaml}
[ -x "$INST/bin/dune" ] || { echo "$0: no $INST/bin/dune (scripts/install.sh)" >&2; exit 1; }
GCC9OUT=${GCC9OUT:-$GCC_DIR/out/$A/$A/gnu}
MENHIR=${MENHIRSRC:-$TOP/build/$A/opam-src/src_ext/menhir}
[ -d "$MENHIR" ] || { echo "$0: no $MENHIR (scripts/opam-src.sh)" >&2; exit 1; }
# the install tree at /$objtype/ocaml (the baked stdlib path), the native gcc and the
# tree's linker bits on an ext4 disk (guest.sh -D), the menhir source too; /tmp on the
# same disk for the binary and the run.
# guest.sh -D binds each disk dir plain (bind /n/disk/dN dst), and the kernel forbids
# creation in a mounted directory without MCREATE ("mounted directory forbids creation",
# EPERM) — dune writes _build into the project root, so the build runs from the disk path
# itself (/n/disk/d6: a plain dir on ext4srv, creation allowed), not the bind point.
# menhir is the 6th -D argument below; the plain bind at /menhir is left unused.
SRC=/n/disk/d6
args=(-D "/$A/ocaml=$INST"
	-D "/$A/gnu=$GCC9OUT" -x "/$A/plan9.ld=$TREE/$A/plan9.ld"
	-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
	-D "/sys/include=$TREE/sys/include"
	-D "/menhir=$MENHIR")
# 9front's rc: "=" is not a word character (it is the assignment token), so a word
# mid-command may not contain an unquoted "=" — the dune flag is quoted. On plan9 rc's
# $status is the process's exit message, empty on a normal exit (plan9.c Waitfor sets
# it from the wait message), so the run is tested with if(~ $status '') like the other
# tests, printing "menhir-exit 0" or "FAIL".
# The guest's rc exports no PATH (rcmain sets only the lowercase path, for rc's own command
# lookup), but dune finds ocamlc and the other tools through PATH: set it to /bin, where the
# bind -a above puts the ocaml and gcc tools.
cmds=(
	"bind -a /$A/gnu/bin /bin"
	"bind -a /$A/ocaml/bin /bin"
	"HOME=/tmp"
	"PATH=/bin"
	"cd $SRC"
	"dune build '--profile=release' executable/stage2/main.exe >[2=1]"
	"if(test -f $SRC/_build/default/executable/stage2/main.exe) echo build ok; if not echo build FAIL"
	"cp $SRC/_build/default/executable/stage2/main.exe /tmp/menhir.bin"
	"/tmp/menhir.bin --version >/tmp/menhir.out >[2=1]; if(~ \$status '') echo menhir-exit 0; if not echo menhir-exit FAIL"
	"sed 's/^/menhir: /' /tmp/menhir.out"
)
IMG=$TOP/logs/menhir$L.img
rm -f "$IMG"
MEM=${MEM:-2048} DISKMB=${DISKMB:-4096} CMDWAIT=${CMDWAIT:-1800} GUEST_TIMEOUT=${GUEST_TIMEOUT:-2400} \
	KEEPDISK=$IMG "$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" \
	> "$TOP/logs/ocaml-menhir$L.log" 2>&1
grep -E '^(build|menhir-exit|menhir: )' "$TOP/logs/ocaml-menhir$L.log" || true
[ "$(grep -c '^build ok' "$TOP/logs/ocaml-menhir$L.log")" = 1 ] ||
	{ echo "$0: the menhir build did not succeed" >&2; tail -40 "$TOP/logs/ocaml-menhir$L.log"; exit 1; }
grep -q '^menhir-exit 0' "$TOP/logs/ocaml-menhir$L.log" ||
	{ echo "$0: the menhir binary did not run cleanly" >&2; tail -20 "$TOP/logs/ocaml-menhir$L.log"; exit 1; }
# the version comes from dune-project's (version 20260209) via %{version:menhir}
grep -q '^menhir: menhir, version 20260209' "$TOP/logs/ocaml-menhir$L.log" ||
	{ echo "$0: menhir did not print its version" >&2; tail -20 "$TOP/logs/ocaml-menhir$L.log"; exit 1; }
[ -f "$IMG" ] || { echo "$0: no disk image $IMG" >&2; exit 1; }
rm -f "$TOP/build/menhir$L"
debugfs -R "dump /work/menhir.bin $TOP/build/menhir$L" "$IMG" 2>/dev/null ||
	{ echo "$0: debugfs could not dump /work/menhir.bin from $IMG" >&2; exit 1; }
file "$TOP/build/menhir$L"
echo "$A: menhir ok"