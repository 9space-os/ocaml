#!/bin/bash
# The bake proof: the installed ocamlopt and ocamlc (out/$objtype/$objtype/ocaml,
# scripts/install.sh — the stripped binaries with /$objtype/ocaml/lib/ocaml baked in,
# -set-runtime-default in scripts/build.sh) find the standard library at that path
# WITHOUT -nostdlib or -I: they compile, link (toolchain/gcc's native gcc) and run.
# This is what the install CD's /$objtype/ocaml does (stage-dist.sh's boot/ocamlproto);
# native.sh tests the build tree with an explicit -nostdlib -I instead.
# Prints "compile/run/byte/byterun ok" and the program's output; exits 1 unless all
# four stages pass and "hello from OCaml" is printed (native and bytecode).
# Log: logs/ocaml-bake$L.log.
# env: MEM (guest MB, 1024), GUEST_TIMEOUT, GCC9OUT (native gcc, default GCC_DIR/out),
#      OCAMLINST (the install tree, default OCAML_DIR/out/$objtype/$objtype/ocaml)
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
[ -x "$INST/bin/ocamlopt" ] || { echo "$0: no $INST/bin/ocamlopt (scripts/install.sh)" >&2; exit 1; }
GCC9OUT=${GCC9OUT:-$GCC_DIR/out/$A/$A/gnu}
# the install tree at /$objtype/ocaml (the baked path), the native gcc and the tree's
# linker bits on an ext4 disk (guest.sh -D); /tmp on the same disk for the build
args=(-x "/tests/hello.ml=$TOP/tests/prog/hello.ml"
	-D "/$A/ocaml=$INST"
	-D "/$A/gnu=$GCC9OUT" -x "/$A/plan9.ld=$TREE/$A/plan9.ld"
	-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
	-D "/sys/include=$TREE/sys/include")
cmds=(
	"bind -a /$A/gnu/bin /bin"
	"cp /tests/hello.ml /tmp; cd /tmp"
	"/$A/ocaml/bin/ocamlopt -o /tmp/hello /tmp/hello.ml >[2=1]; if(test -f /tmp/hello) echo compile ok; if not echo compile FAIL"
	"/tmp/hello >/tmp/hello.out >[2=1]; if(~ \$status '') echo run ok; if not echo run FAIL"
	"sed 's/^/out: /' /tmp/hello.out"
	"/$A/ocaml/bin/ocamlc -o /tmp/hello.byte /tmp/hello.ml >[2=1]; if(test -f /tmp/hello.byte) echo byte ok; if not echo byte FAIL"
	"/$A/ocaml/bin/ocamlrun /tmp/hello.byte >/tmp/hello.byte.out >[2=1]; if(~ \$status '') echo byterun ok; if not echo byterun FAIL"
	"sed 's/^/byteout: /' /tmp/hello.byte.out"
)
MEM=${MEM:-1024} CMDWAIT=${CMDWAIT:-120} GUEST_TIMEOUT=${GUEST_TIMEOUT:-300} \
	"$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" > "$TOP/logs/ocaml-bake$L.log" 2>&1
grep -E '^(compile|run|byte|byterun) (ok|FAIL)|^(out|byteout): ' "$TOP/logs/ocaml-bake$L.log" || true
[ "$(grep -cE '^(compile|run|byte|byterun) ok' "$TOP/logs/ocaml-bake$L.log")" = 4 ] ||
	{ tail -30 "$TOP/logs/ocaml-bake$L.log"; exit 1; }
grep -q 'hello from OCaml' "$TOP/logs/ocaml-bake$L.log" ||
	{ echo "$0: the program did not print its line" >&2; tail -30 "$TOP/logs/ocaml-bake$L.log"; exit 1; }
echo "$A: bake ok"