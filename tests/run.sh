#!/bin/bash
# The programs of tests/prog, cross-compiled on the host by build/$objtype/cross
# (scripts/build.sh cross), run in the 9space guest (toolchain/rust's tests/guest.sh,
# RUST_DIR): each natively (ocamlopt, NAME) and as bytecode run by the target's
# ocamlrun (ocamlc, NAME.byte; with C libraries, unix or str, one program with
# the runtime and their stubs, -output-complete-exe: 9space has no shared
# libraries for ocamlrun to load them from). Each prints "ok NAME" and no "FAIL".
# exn runs with a stack limit of 64 MB (OCAMLRUNPARAM l, 8M words): the
# default, 1 GB, is more than the guest's memory, and the recursion it tests
# would be killed before Stack_overflow.
# usage: [objtype=amd64|arm64|riscv64] tests/run.sh [NAME...]
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, RUST_DIR
A=${objtype:-amd64}
case $A in amd64) T=x86_64-pc-plan9 ;; arm64) T=aarch64-pc-plan9 ;; riscv64) T=riscv64-unknown-plan9 ;;
*) echo "run.sh: objtype=$A: no port" >&2; exit 1 ;; esac
X=$TOP/build/$A/cross
[ -x "$X/bin/ocamlopt" ] || { echo "run.sh: no $X (scripts/build.sh cross)" >&2; exit 1; }
export PATH=$GCC_DIR/build/$A/cross/bin:$PATH
B=$TOP/build/$A/prog
rm -rf "$B"; mkdir -p "$B"
names=("$@")
[ ${#names[@]} -gt 0 ] || for f in "$TOP"/tests/prog/*.ml; do names+=("$(basename "$f" .ml)"); done
# the libraries a program uses
libs() {
	case $1 in
	signals|sigwait|unixlib) echo "-I +unix unix.$2" ;;
	threadslib) echo "-I +unix unix.$2 -I +threads threads.$2" ;;
	strlib) echo "-I +str str.$2" ;;
	esac
}
files=("$X/bin/ocamlrun")
cmds=()
for n in "${names[@]}"; do
	(cd "$B" && cp "$TOP/tests/prog/$n.ml" . &&
	 "$X/bin/ocamlopt" $(libs $n cmxa) -o "$n" "$n.ml" &&
	 rm -f "$n".cm* "$n.o" &&
	 if [ -n "$(libs $n cma)" ]; then
		"$X/bin/ocamlc" -output-complete-exe $(libs $n cma) -o "$n.byte" "$n.ml"
	 else
		"$X/bin/ocamlc" -o "$n.byte" "$n.ml"
	 fi) ||
		{ echo "run.sh: $n does not build" >&2; exit 1; }
	files+=("$B/$n" "$B/$n.byte")
	env=
	[ $n != exn ] || env="OCAMLRUNPARAM='l=8M' "
	if [ -n "$(libs $n cma)" ]; then run="/tests/$n.byte"; else run="/tests/ocamlrun /tests/$n.byte"; fi
	cmds+=("$env/tests/$n >[2=1] | sed 's/^/native: /'" "$env$run >[2=1] | sed 's/^/byte: /'")
done
# /tmp on an ext4 disk (guest.sh -D): unixlib writes a file there
mkdir -p "$TOP/build/empty"
log=$(objtype=$A SMP=${SMP:-4} MEM=${MEM:-1024} "$RUST_DIR/tests/guest.sh" -D "/n/empty=$TOP/build/empty" \
	"${files[@]}" -- "${cmds[@]}" 2>&1 | tee /dev/stderr)
grep -q '^init: starting' <<<"$log" || { echo "$(basename "$0"): the guest did not boot" >&2; exit 1; }
pass=0 fail=0
for n in "${names[@]}"; do
	for m in native byte; do
		if grep -q "^$m: ok $n\$" <<<"$log" && ! grep -q "^$m: .*FAIL" <<<"$log"; then
			pass=$((pass+1)); echo "PASS $m $n"
		else
			fail=$((fail+1)); echo "FAIL $m $n"
		fi
	done
done
echo "$A: $pass/$((pass+fail)) passed"
[ $fail = 0 ]
