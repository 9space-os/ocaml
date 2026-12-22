#!/bin/bash
# The generators on 9front: the installed ocamllex and ocamlyacc
# (out/$objtype/$objtype/ocaml, scripts/install.sh — the stripped binaries) run
# in the 9space guest (toolchain/rust's tests/guest.sh, RUST_DIR): ocamllex
# turns tests/gen/gens.mll into gens.ml (module Gens), ocamlyacc turns
# tests/gen/arith.mly into arith.ml and arith.mli (module Arith); the installed
# ocamlopt compiles and links the chain with tests/gen's exprs.ml, main.ml and
# arithmain.ml (no -nostdlib, no -I: the baked standard library path) and runs
# it — main prints one "word" line per word of "abc de", arithmain parses
# "1 + 2" and prints "1+2". This is what dune on 9front needs from the
# generators (.mll and .mly files; opam's src/format among them).
# Prints "lex/yacc/gcomp/glink/grun ok" and the program's output; exits 1 unless
# all five stages pass and both output lines are there.
# Log: logs/ocaml-gens$L.log.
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
[ -x "$INST/bin/ocamllex" ] || { echo "$0: no $INST/bin/ocamllex (scripts/install.sh)" >&2; exit 1; }
[ -x "$INST/bin/ocamlyacc" ] || { echo "$0: no $INST/bin/ocamlyacc (scripts/install.sh)" >&2; exit 1; }
GCC9OUT=${GCC9OUT:-$GCC_DIR/out/$A/$A/gnu}
# the install tree at /$objtype/ocaml (the baked path), the native gcc and the tree's
# linker bits on an ext4 disk (guest.sh -D); /tmp on the same disk for the build
args=(-x "/tests/gens.mll=$TOP/tests/gen/gens.mll"
	-x "/tests/arith.mly=$TOP/tests/gen/arith.mly"
	-x "/tests/exprs.ml=$TOP/tests/gen/exprs.ml"
	-x "/tests/main.ml=$TOP/tests/gen/main.ml"
	-x "/tests/arithmain.ml=$TOP/tests/gen/arithmain.ml"
	-D "/$A/ocaml=$INST"
	-D "/$A/gnu=$GCC9OUT" -x "/$A/plan9.ld=$TREE/$A/plan9.ld"
	-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
	-D "/sys/include=$TREE/sys/include")
cmds=(
	"bind -a /$A/gnu/bin /bin"
	"cp /tests/gens.mll /tests/arith.mly /tests/exprs.ml /tests/main.ml /tests/arithmain.ml /tmp; cd /tmp"
	"cd /tmp; /$A/ocaml/bin/ocamllex gens.mll >[2=1]; if(test -f /tmp/gens.ml) echo lex ok; if not echo lex FAIL"
	"cd /tmp; /$A/ocaml/bin/ocamlyacc arith.mly >[2=1]; if(test -f /tmp/arith.ml && test -f /tmp/arith.mli) echo yacc ok; if not echo yacc FAIL"
	"cd /tmp; /$A/ocaml/bin/ocamlopt -c exprs.ml arith.mli arith.ml gens.ml main.ml arithmain.ml >[2=1]; if(test -f /tmp/main.cmx && test -f /tmp/arithmain.cmx) echo gcomp ok; if not echo gcomp FAIL"
	"cd /tmp; /$A/ocaml/bin/ocamlopt -o /tmp/genstest exprs.cmx arith.cmx gens.cmx main.cmx arithmain.cmx >[2=1]; if(test -f /tmp/genstest) echo glink ok; if not echo glink FAIL"
	"/tmp/genstest >/tmp/genstest.out >[2=1]; if(~ \$status '') echo grun ok; if not echo grun FAIL"
	"sed 's/^/out: /' /tmp/genstest.out"
)
MEM=${MEM:-1024} CMDWAIT=${CMDWAIT:-120} GUEST_TIMEOUT=${GUEST_TIMEOUT:-300} \
	"$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" > "$TOP/logs/ocaml-gens$L.log" 2>&1
grep -E '^(lex|yacc|gcomp|glink|grun) (ok|FAIL)|^out: ' "$TOP/logs/ocaml-gens$L.log" || true
[ "$(grep -cE '^(lex|yacc|gcomp|glink|grun) ok' "$TOP/logs/ocaml-gens$L.log")" = 5 ] ||
	{ tail -30 "$TOP/logs/ocaml-gens$L.log"; exit 1; }
grep -q '^out: word' "$TOP/logs/ocaml-gens$L.log" ||
	{ echo "$0: the lexer test did not print its lines" >&2; tail -30 "$TOP/logs/ocaml-gens$L.log"; exit 1; }
grep -q '^out: 1+2' "$TOP/logs/ocaml-gens$L.log" ||
	{ echo "$0: the parser test did not print its line" >&2; tail -30 "$TOP/logs/ocaml-gens$L.log"; exit 1; }
echo "$A: gens ok"