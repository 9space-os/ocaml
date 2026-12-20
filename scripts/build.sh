#!/bin/bash
# OCaml for 9space, built on Linux.
#   host:  OCaml itself for the build machine, from the release archive unchanged
#          (dl/), in build/host/inst: OCaml builds a cross compiler only with a
#          compiler of the same version (INSTALL.adoc, "Building a cross compiler")
#   cross: the cross compiler Linux -> $objtype, from ocaml/ (branch plan9), in
#          build/$objtype/cross: ocamlopt and ocamlc whose programs run on 9space,
#          linked by toolchain/gcc's cross gcc (GCC_DIR) against the tree's APE
# A stage's log is logs/$objtype-STAGE.log (host: logs/host.log).
# usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross...
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, ...
A=${objtype:-amd64}
# OCaml 5 has native code for these; 386 would be bytecode only (no port yet)
case $A in
amd64)	T=x86_64-pc-plan9 ;;
arm64)	T=aarch64-pc-plan9 ;;
riscv64)	T=riscv64-unknown-plan9 ;;
*)	echo "build.sh: objtype=$A: no port" >&2; exit 1 ;;
esac
VER=$(head -1 "$TOP/ocaml/VERSION")
ARCHIVE=$TOP/dl/ocaml-$VER.tar.gz
HOSTINST=$TOP/build/host/inst
J=${J:-$(nproc)}
mkdir -p "$TOP/logs"

host() {
	local b=$TOP/build/host
	rm -rf "$b/src" "$HOSTINST"
	mkdir -p "$b/src"
	tar -xzf "$ARCHIVE" -C "$b/src" --strip-components=1
	(cd "$b/src" &&
	 ./configure --prefix="$HOSTINST" --disable-ocamldoc &&
	 make -j"$J" && make install) > "$TOP/logs/host.log" 2>&1 ||
		{ echo "build.sh host: failed, logs/host.log" >&2; exit 1; }
	echo "build.sh host: $HOSTINST ($("$HOSTINST/bin/ocamlopt" -version))"
}

cross() {
	local b=$TOP/build/$A log=$TOP/logs/$A-cross.log
	[ -x "$HOSTINST/bin/ocamlopt" ] || { echo "build.sh cross: no host OCaml, run build.sh host" >&2; exit 1; }
	[ "$("$HOSTINST/bin/ocamlopt" -version)" = "$VER" ] ||
		{ echo "build.sh cross: the host OCaml is not $VER" >&2; exit 1; }
	[ -x "$GCC_DIR/build/$A/cross/bin/$T-gcc" ] ||
		{ echo "build.sh cross: no $T-gcc in $GCC_DIR/build/$A/cross" >&2; exit 1; }
	# OCaml builds in its source directory: a copy of ocaml/ for each target
	mkdir -p "$b/src"
	rsync -a --delete --exclude .git "$TOP/ocaml/" "$b/src/"
	rm -rf "$b/cross"
	(export PATH=$HOSTINST/bin:$GCC_DIR/build/$A/cross/bin:$PATH
	 cd "$b/src" &&
	 ./configure --prefix="$b/cross" --target=$T --disable-ocamldoc --disable-debugger &&
	 make crossopt -j"$J" && make installcross) > "$log" 2>&1 ||
		{ echo "build.sh cross: failed, $log" >&2; exit 1; }
	echo "build.sh cross: $b/cross ($T)"
}

[ $# -gt 0 ] || { echo "usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross..." >&2; exit 1; }
for s; do
	case $s in
	host|cross) $s ;;
	*) echo "build.sh: no stage $s" >&2; exit 1 ;;
	esac
done
