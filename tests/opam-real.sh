#!/bin/bash
# opam with real packages from opam.ocaml.org in the 9space guest: init, 9space's overlay
# (scripts/opam-overlay.sh, served by this host over HTTP), a switch with the installed
# compiler, the packages one after the other, then a program that uses them
# (opam-real/demo.rc: yojson, re, csexp, base64, lwt, ppx_deriving).
# cmdliner and ocamlbuild need GNU make (toolchain/gcc). Needs a network and time: dune alone takes a quarter of an hour. Not part of the
# short tests; run it after changes to opam, dune, APE's commands or ext4srv.
# usage: [objtype=amd64] tests/opam-real.sh [PACKAGE...]	(default: the list below; the
#	program only with the default). A PACKAGE may be several, joined by commas.
# Prints each package's result and exits 1 unless all pass. Log: logs/ocaml-opam-real$L.log.
# env (the defaults per architecture below): SMP, MEM (guest MB), CMDWAIT (s per guest
#      line), GUEST_TIMEOUT; DISKMB (12288), KEEPDISK=FILE (keep the guest's disk with the switch)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, RUST_DIR, TREE, OCAML_DIR
mkdir -p "$TOP/logs"
case ${objtype:=amd64} in
	amd64)	L= ; mem=6144 smp=8 wait=2400 time=10800 ;;
	# the arm64 guest has at most 3 GB (boot-cli.sh: highmem=off); both are emulated
	arm64)	L=.$objtype mem=3072 smp=6 wait=9000 time=28800 ;;
	riscv64)	L=.$objtype mem=4096 smp=8 wait=9000 time=28800 ;;
	*)	echo "$0: objtype=$objtype: no target" >&2; exit 1 ;;
esac
export objtype
A=$objtype
INST=$OCAML_DIR/out/$A/$A/ocaml
[ -x "$INST/bin/opam" ] || { echo "$0: no $INST/bin/opam (scripts/build.sh opam, scripts/install.sh)" >&2; exit 1; }
LOG=$TOP/logs/ocaml-opam-real$L.log
demo=
[ $# -gt 0 ] || { demo=1; set -- ocamlfind dune lwt csexp,base64,re,yojson,ppx_deriving bigstringaf menhir cmdliner ocamlbuild; }
T=$(mktemp -d)
srv=
trap '[ -z "$srv" ] || kill $srv; rm -rf "$T"' EXIT
"$TOP/scripts/opam-overlay.sh" "$T/repo" > /dev/null
cp "$TOP/tests/opam-real/demo.rc" "$T/repo/"
python3 -u -m http.server --bind 127.0.0.1 --directory "$T/repo" 0 > "$T/http.log" 2>&1 &
srv=$!
port=
for i in $(seq 100); do
	port=$(sed -n 's/.* port \([0-9]*\) .*/\1/p' "$T/http.log")
	[ -z "$port" ] || break
	sleep 0.1
done
[ -n "$port" ] || { echo "$0: the HTTP server did not start" >&2; cat "$T/http.log" >&2; exit 1; }
args=(-D "/$A/ocaml=$INST" -D "/$A/gnu=$GCC_DIR/out/$A/$A/gnu" -x "/$A/plan9.ld=$TREE/$A/plan9.ld"
	-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
	-D "/sys/include=$TREE/sys/include")
stages=
cmds=("bind -b /$A/gnu/bin /bin" "bind -b /$A/ocaml/bin /bin" webfs HOME=/tmp PATH=/bin
	OPAMCOLOR=never OPAMYES=1 "cd /tmp")
stage() {	# NAME COMMAND
	stages+=" $1"
	cmds+=("$2 >/tmp/out >[2=1]; if(~ \$status '') echo $1 ok; if not {echo $1 FAIL; tail -60 /tmp/out}")
}
stage init 'opam init --bare -n'
stage overlay "opam repo add 9space http://10.0.2.2:$port --all-switches --set-default --rank 1"
stage switch 'opam switch create t ocaml-system'
for p; do
	stage "${p//[,.]/-}" "opam install ${p//,/ }"
done
if [ -n "$demo" ]; then
	stage demo "{hget http://10.0.2.2:$port/demo.rc >/tmp/demo.rc && rc /tmp/demo.rc}"
	cmds+=("sed 's/^/demo: /' /tmp/out")
fi
cmds+=("opam list")
SMP=${SMP:-$smp} MEM=${MEM:-$mem} DISKMB=${DISKMB:-12288} CMDWAIT=${CMDWAIT:-$wait} \
	GUEST_TIMEOUT=${GUEST_TIMEOUT:-$time} KEEPDISK=$KEEPDISK \
	"$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" > "$LOG" 2>&1 || true
bad=
for s in $stages; do
	if grep -q "^$s ok$" "$LOG"; then echo "$s ok"; else echo "$s FAIL"; bad=1; fi
done
if [ -n "$demo" ]; then
	grep '^demo: ' "$LOG" || true
	for w in 'n = \[1; 2; 3\]' 're 42' 'csexp (1:a2:bc)' 'base64 cGxhbiA5' 'lwt ok'; do
		grep -q "^demo: .*$w" "$LOG" || { echo "$0: the program did not print $w" >&2; bad=1; }
	done
fi
[ -z "$bad" ] || { echo "$0: failed, $LOG" >&2; exit 1; }
echo "$A: opam-real ok"
