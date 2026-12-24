#!/bin/bash
# opam on 9front: the opam binary (build/$objtype/opam/bin/opam, scripts/build.sh opam;
# scripts/install.sh installs the same bytes as bin/opam) in the 9space guest
# (toolchain/rust's tests/guest.sh, RUST_DIR). The host serves a repository of one
# package over HTTP (python3, a free port of 127.0.0.1; 10.0.2.2 in the guest);
# opam init --bare fetches its index.tar.gz with hget(1) (webfs(4)) and unpacks it with
# tar(1); repo list, list and show read it; an empty switch is made and the package
# (no source, a build command and an installed file) installed in it.
# Then two opams at once: the second waits for the first one's lock (the kernel's file locks).
# Prints each stage's result; exits 1 unless all pass.
# Log: logs/ocaml-opam$L.log.
# env: MEM (guest MB, 1024), DISKMB (extra MB, 2048), CMDWAIT (s per guest line, 300),
#      GUEST_TIMEOUT, OPAMBIN (the opam binary, default build/$objtype/opam/bin/opam)
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# RUST_DIR
mkdir -p "$TOP/logs"	# not in git (.gitignore): a fresh checkout has none
case ${objtype:=amd64} in
	amd64)	L= ;;
	arm64)	L=.arm64 ;;
	riscv64)	L=.riscv64 ;;
	*)	echo "$0: objtype=$objtype: no target" >&2; exit 1 ;;
esac
OPAM=${OPAMBIN:-$TOP/build/$objtype/opam/bin/opam}
[ -x "$OPAM" ] || { echo "$0: no $OPAM (scripts/build.sh opam)" >&2; exit 1; }
LOG=$TOP/logs/ocaml-opam$L.log
T=$(mktemp -d)
srv=
trap '[ -z "$srv" ] || kill $srv; rm -rf "$T"' EXIT
mkdir -p "$T/repo/packages/hello/hello.1.0" "$T/repo/packages/slow/slow.1.0" "$T/repo/packages/late/late.1.0" "$T/empty"
echo 'opam-version: "2.0"' > "$T/repo/repo"
cat > "$T/repo/packages/hello/hello.1.0/opam" <<'R'
opam-version: "2.0"
synopsis: "the test's package"
maintainer: "9space"
build: ["rc" "-c" "echo hello from the package > hello.txt"]
install: [["mkdir" "-p" "%{share}%"] ["cp" "hello.txt" "%{share}%/hello.txt"]]
R
# two opams at once: slow's build holds the switch's lock while late's opam comes
for p in slow late; do
	{ sed '/^build:/,$d' "$T/repo/packages/hello/hello.1.0/opam"
	  [ $p != slow ] || echo 'build: ["sleep" "15"]'
	} > "$T/repo/packages/$p/$p.1.0/opam"
done
tar -C "$T/repo" -czf "$T/repo/index.tar.gz" repo packages
python3 -u -m http.server --bind 127.0.0.1 --directory "$T/repo" 0 > "$T/http.log" 2>&1 &
srv=$!
port=
for i in $(seq 50); do
	port=$(sed -n 's/.* port \([0-9]*\) .*/\1/p' "$T/http.log")
	[ -z "$port" ] || break
	sleep 0.1
done
[ -n "$port" ] || { echo "$0: the HTTP server did not start" >&2; cat "$T/http.log" >&2; exit 1; }
# /tmp, the guest's HOME, is on the ext4 disk (guest.sh -D): init makes the root there (~/.opam)
args=(-x "/opam=$OPAM" -D "/empty=$T/empty")
# 9front's rc: $status is the process's exit message, empty on a normal exit. HOME and
# PATH: the guest's rc exports neither, opam reads both.
stage() {	# NAME COMMAND: runs it, prints its output and "NAME ok"
	echo "$2 >/tmp/out >[2=1]; if(~ \$status '') echo $1 ok; if not echo $1 FAIL; sed 's/^/$1: /' /tmp/out"
}
cmds=(
	"webfs"
	"HOME=/tmp"
	"PATH=/bin"
	"OPAMCOLOR=never"
	"cd /tmp"
	"chmod +x /opam"
	"$(stage version '/opam --version')"
	"$(stage init "/opam init --bare -n -y test http://10.0.2.2:$port")"
	"$(stage config 'test -f /tmp/.opam/config')"
	"$(stage repos '/opam repo list')"
	"$(stage list '/opam list -a --short')"
	"$(stage switch '/opam switch create -y t --empty')"
	"$(stage install '/opam install -y hello')"
	"$(stage file 'cat /tmp/.opam/t/share/hello.txt')"
	"/opam install -y slow >/tmp/slow >[2=1] &"
	"sleep 5"
	"$(stage late '/opam install -y late')"
	"wait"
	"$(stage both '/opam list --installed --short')"
)
MEM=${MEM:-1024} DISKMB=${DISKMB:-2048} CMDWAIT=${CMDWAIT:-300} GUEST_TIMEOUT=${GUEST_TIMEOUT:-600} \
	"$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" > "$LOG" 2>&1 || true
stages='version init config repos list switch install file late both'
grep -E "^(${stages// /|})(: .*| ok| FAIL)$" "$LOG" || true
die() { echo "$0: $*" >&2; tail -30 "$LOG" >&2; exit 1; }
for s in $stages; do
	grep -q "^$s ok$" "$LOG" || die "opam: $s failed"
done
# the release scripts/opam-src.sh prepares
grep -q '^version: 2\.6\.1' "$LOG" || die "opam did not print its version"
grep -q '^list: hello' "$LOG" || die "the repository's package is not listed"
grep -q '^file: hello from the package' "$LOG" || die "the package's file is not installed"
grep -q '^late: .*Another process has locked' "$LOG" || die "the second opam did not wait for the first one's lock"
[ "$(grep -cE '^both: (hello|late|slow)$' "$LOG")" = 3 ] || die "not all packages of two opams at once are installed"
echo "$objtype: opam ok"
