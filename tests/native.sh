#!/bin/bash
# ocamlopt on 9front: the native compiler (build/$objtype/native/bin/ocamlopt,
# scripts/build.sh native) as /tests/ocamlopt, the target stdlib on an ext4 disk
# (build/$objtype/cross/lib/ocaml), and toolchain/gcc's native gcc (/$objtype/gnu,
# the assembler and linker) in the guest; compiles, links and runs tests/prog/hello.ml.
# Prints "stage ok" or "stage FAIL ..."; exits 1 unless compile, link and run are all ok.
# Log: logs/ocamlopt-native$L.log.
# env: MEM (guest MB, 1024), GUEST_TIMEOUT, GCC9OUT (native gcc, default GCC_DIR/out)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, RUST_DIR, TREE
mkdir -p "$TOP/logs"	# not in git (.gitignore): a fresh checkout has none
case ${objtype:=amd64} in
	amd64)	L= ;;
	arm64)	L=.arm64 ;;
	riscv64)	L=.riscv64 ;;
	*)	echo "$0: objtype=$objtype: no target" >&2; exit 1 ;;
esac
export objtype
A=$objtype
N=$TOP/build/$A/native/bin/ocamlopt
[ -x "$N" ] || { echo "$0: no $N (scripts/build.sh native)" >&2; exit 1; }
GCC9OUT=${GCC9OUT:-$GCC_DIR/out/$A/$A/gnu}
# the native gcc, the tree's linker bits and headers, and the target stdlib, on an
# ext4 disk (guest.sh -D); /tmp on the same disk so the compiled files are writable
args=(-x "/tests/ocamlopt=$N" -x "/tests/hello.ml=$TOP/tests/prog/hello.ml"
	-D "/tests/ocaml=$TOP/build/$A/cross/lib/ocaml"
	-D "/$A/gnu=$GCC9OUT" -x "/$A/plan9.ld=$TREE/$A/plan9.ld"
	-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
	-D "/sys/include=$TREE/sys/include")
cmds=(
	"bind -a /$A/gnu/bin /bin"
	"cp /tests/hello.ml /tmp; cd /tmp; /tests/ocamlopt -nostdlib -I /tests/ocaml -c hello.ml >[2=1]; if(test -f /tmp/hello.cmx) echo compile ok; if not echo compile FAIL"
	"cd /tmp; /tests/ocamlopt -nostdlib -I /tests/ocaml -o /tmp/hello /tmp/hello.cmx >[2=1]; if(test -x /tmp/hello) echo link ok; if not echo link FAIL"
	"/tmp/hello >/tmp/hello.out >[2=1]; if(~ \$status '') echo run ok; if not echo run FAIL"
	"sed 's/^/out: /' /tmp/hello.out"
)
MEM=${MEM:-1024} CMDWAIT=${CMDWAIT:-120} GUEST_TIMEOUT=${GUEST_TIMEOUT:-300} \
	"$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" > "$TOP/logs/ocamlopt-native$L.log" 2>&1
grep -E '^(compile|link|run) (ok|FAIL)' "$TOP/logs/ocamlopt-native$L.log" || true
[ "$(grep -cE '^(compile|link|run) ok' "$TOP/logs/ocamlopt-native$L.log")" = 3 ] ||
	{ tail -30 "$TOP/logs/ocamlopt-native$L.log"; exit 1; }