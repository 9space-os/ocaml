#!/bin/bash
# OCaml for 9space, built on Linux.
#   host:  OCaml itself for the build machine, from the release archive unchanged
#          (dl/), in build/host/inst: OCaml builds a cross compiler only with a
#          compiler of the same version (INSTALL.adoc, "Building a cross compiler")
#   cross: the cross compiler Linux -> $objtype, from ocaml/ (branch plan9), in
#          build/$objtype/cross: ocamlopt and ocamlc whose programs run on 9space,
#          linked by toolchain/gcc's cross gcc (GCC_DIR) against the tree's APE
#   native: ocamlopt itself as a 9space program, in build/$objtype/native: the
#          target libraries of the cross stage (their .cmxa/.cmi, uncompressed)
#          linked by the cross ocamlopt; on 9front it assembles and links with
#          $objtype-gcc (bind -a /$objtype/gnu/bin /bin, toolchain/gcc's native gcc)
# A stage's log is logs/$objtype-STAGE.log (host: logs/host.log).
# usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native...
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
	 ./configure --prefix="$HOSTINST" --disable-ocamldoc --without-zstd &&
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
	 ./configure --prefix="$b/cross" --target=$T --disable-ocamldoc --disable-debugger --without-zstd &&
	 make crossopt -j"$J" && make installcross) > "$log" 2>&1 ||
		{ echo "build.sh cross: failed, $log" >&2; exit 1; }
	echo "build.sh cross: $b/cross ($T)"
}

native() {
	local b=$TOP/build/$A log=$TOP/logs/$A-native.log
	[ -x "$b/cross/bin/ocamlopt.opt" ] ||
		{ echo "build.sh native: no cross compiler, run build.sh cross" >&2; exit 1; }
	# the target libraries in src were compiled by the cross ocamlopt for $T (their
	# .cmi are uncompressed, --without-zstd); linking them with the cross ocamlopt
	# produces ocamlopt and ocamlc as 9space programs. -nostdlib with the explicit
	# -I, and -set-runtime-default: the standard library the compiler finds is
	# /$objtype/ocaml/lib, where scripts/install.sh puts it (the build machine's
	# path, which -set-runtime-default replaces, would not exist on 9front).
	# Linking an executable assembles caml_startup with the cross ocamlopt's C compiler
	# ($T-gcc), so that must be on the build machine's PATH (toolchain/gcc's cross bin).
	local inc=(-nostdlib
		-I ./stdlib -I otherlibs/dynlink -I utils -I parsing -I typing -I bytecomp
		-I file_formats -I lambda -I middle_end -I middle_end/closure
		-I middle_end/flambda -I middle_end/flambda/base_types -I asmcomp -I driver
		-I toplevel -I tools -I runtime -I otherlibs/str -I otherlibs/systhreads
		-I otherlibs/unix -I otherlibs/runtime_events)
	local stdlib=(-set-runtime-default "standard_library_default=/$A/ocaml/lib/ocaml")
	local strip=$GCC_DIR/build/$A/cross/bin/$T-strip
	mkdir -p "$b/native/bin"
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlopt" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamloptcomp.cmxa driver/optmain.cmx) \
		> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlc" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamlbytecomp.cmxa driver/main.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	"$strip" "$b/native/bin/ocamlopt"
	"$strip" "$b/native/bin/ocamlc"
	echo "build.sh native: $b/native/bin/ocamlopt $b/native/bin/ocamlc"
}

[ $# -gt 0 ] || { echo "usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native..." >&2; exit 1; }
for s; do
	case $s in
	host|cross|native) $s ;;
	*) echo "build.sh: no stage $s" >&2; exit 1 ;;
	esac
done
