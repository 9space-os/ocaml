#!/bin/bash
# OCaml for 9space, built on Linux.
#   host:  OCaml itself for the build machine, from the release archive unchanged
#          (dl/), in build/host/inst: OCaml builds a cross compiler only with a
#          compiler of the same version (INSTALL.adoc, "Building a cross compiler")
#   cross: the cross compiler Linux -> $objtype, from ocaml/ (branch plan9), in
#          build/$objtype/cross: ocamlopt, ocamlc and ocamlyacc (a C program,
#          the parser generator) whose programs run on 9space, linked by
#          toolchain/gcc's cross gcc (GCC_DIR) against the tree's APE
#   native: the 9space programs of the compiler, in build/$objtype/native:
#          ocamlopt and ocamlc, the tools dune requires next to ocamlc
#          (ocaml, the bytecode REPL; ocamldep, ocamlmklib, ocamlobjinfo) and
#          ocamllex, the lexer generator. The target libraries of the cross
#          stage (their .cmxa/.cmi, uncompressed) linked by the cross ocamlopt,
#          the REPL by the cross ocamlc (bytecode); on 9front they assemble and
#          link with $objtype-gcc (bind -b /$objtype/gnu/bin /bin, toolchain/gcc's
#          native gcc)
#   dune:   dune itself for $objtype, from dune/ (branch plan9), in
#          build/$objtype/dune/bin/dune: boot/bootstrap.ml runs under the host
#          toplevel and compiles all of dune with the cross compiler through a
#          wrapper dir on PATH ($T-gcc for its C stubs and asm); the .exe the
#          bootstrap names its output with is dropped (plan9 executables have none)
#   opam:   opam itself for $objtype, cross-compiled with dune (built for the build
#          machine first, in build/host/dune) from build/$objtype/opam-src, which
#          scripts/opam-src.sh prepares, to build/$objtype/opam/bin/opam
# A stage's log is logs/$objtype-STAGE.log (host: logs/host.log).
# usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native|dune|opam...
set -e
TOP=$(cd "$(dirname "$0")/.." && pwd)
. "$TOP/scripts/9space-paths.sh"	# GCC_DIR, ...
A=${objtype:-amd64}
# OCaml 5 has native code for these; no 386 (it would be bytecode only)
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
	# AR=ar: the cross configure forces a tool prefix ($T-, autoconf cross
	# compilation), so AC_PROG_AR would bake x86_64-pc-plan9-ar into config.ml.
	# The native compiler runs on plan9, whose binutils are installed unprefixed
	# (ar, ld in /$objtype/gnu/bin); there is no $T-ar there. Pointing the archiver
	# at plain ar works on both sides: the build machine's /usr/bin/ar (same binutils,
	# same archive format as the cross ar) and the guest's /$objtype/gnu/bin/ar.
	# TARGET_BINDIR, TARGET_LIBDIR: where scripts/install.sh's tree is on 9space; ocamlc
	# writes the first into bytecode programs (#!/$objtype/ocaml/bin/ocamlrun), ocamlrun
	# has the second. --disable-suffixing: that name, not ocamlrun-a106.
	(export PATH=$HOSTINST/bin:$GCC_DIR/build/$A/cross/bin:$PATH AR=ar
	 export TARGET_BINDIR=/$A/ocaml/bin TARGET_LIBDIR=/$A/ocaml/lib/ocaml
	 # ocamlopt -pack links with gcc -r: the compiler has the same name on both sides,
	 # $T-ld is not on 9space
	 export PARTIALLD="$T-gcc -r -nostdlib"
	 cd "$b/src" &&
	 ./configure --prefix="$b/cross" --target=$T --disable-suffixing --disable-ocamldoc --disable-debugger --without-zstd &&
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
	# The programs' main modules: the cross stage leaves the build machine's objects of
	# them (crossopt compiles only the compilerlibs again for the target), which link
	# by chance where both have the same processor. Compiled here for $T, and put in
	# place of those installcross installed. ocamlmklib's it does not compile at all.
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" -I toplevel/native -g -c driver/optmain.ml driver/main.ml toplevel/topstart.ml \
		tools/ocamldep.ml tools/objinfo.ml tools/ocamlmklib.ml &&
	 cp driver/{optmain,main}.{cmx,o} toplevel/topstart.o "$b/cross/lib/ocaml/compiler-libs/") \
		> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlopt" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamloptcomp.cmxa driver/optmain.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlc" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamlbytecomp.cmxa driver/main.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	# dune's toolchain check (ocaml_toolchain.ml's make) requires ocaml, ocamldep,
	# ocamlmklib and ocamlobjinfo next to ocamlc; link them the same way. The toplevel is the
	# bytecode REPL (upstream OCaml's default ocaml): the native REPL (ocamlnat)
	# evaluates each phrase by linking a camlTOP*.so through Config.mkdll, which
	# configure sets to "shared-libs-not-available" on plan9 (no dynlink by design,
	# NOTES.md), so it can never evaluate; the bytecode REPL interprets phrases
	# directly and needs no dynlink. Its inputs — the compilerlibs .cma and
	# toplevel/topstart.cmo — are cross-stage artifacts (OCAMLC/LINKC in the cross
	# log), so nothing of the toplevel is recompiled here.
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamldep" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamlbytecomp.cmxa tools/ocamldep.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlobjinfo" \
		compilerlibs/ocamlcommon.cmxa compilerlibs/ocamlbytecomp.cmxa compilerlibs/ocamlmiddleend.cmxa tools/objinfo.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" "${stdlib[@]}" -g -o "$b/native/bin/ocamlmklib" \
		compilerlibs/ocamlcommon.cmxa tools/ocamlmklib.cmx) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	# The bytecode REPL: the cross ocamlc.opt links it statically (-custom embeds
	# the runtime and the standard library's path is baked by -set-runtime-default),
	# the compilerlibs .cma and topstart.cmo (exit (Topmain.main ())), -linkall (the
	# REPL loads modules on demand) and -I toplevel/byte for the toplevel interfaces.
	# unix.cma and str.cma are linked in for their C stubs: without dynamic loading
	# the REPL has only the primitives of its own runtime, so "ocaml unix.cma script"
	# and #load "str.cma" work, while a library with other stubs (threads.cma) is
	# refused with the missing primitive's name (bytecomp/symtable.ml).
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlc.opt" \
		-custom "${inc[@]}" "${stdlib[@]}" -I toplevel/byte -linkall \
		-o "$b/native/bin/ocaml" \
		compilerlibs/ocamlcommon.cma compilerlibs/ocamlbytecomp.cma compilerlibs/ocamltoplevel.cma \
		otherlibs/unix/unix.cma otherlibs/str/str.cma \
		toplevel/topstart.cmo) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
	# ocamllex: lex's own modules, compiled and linked natively against
	# stdlib.cmxa (Parsing and the rest) and the lex modules themselves. Not
	# compilerlibs: its own Lexer and Parser modules collide with lex's. Only
	# -I ./stdlib -I lex, not "${inc[@]}": parsing/parser.cmi, parsing/lexer.cmi
	# and driver/main.cmi would be found for lex's Parser, Lexer and Main.
	# parser.ml and lexer.ml the cross stage generates with the host's
	# generators; ocamlopt does not sort topologically, so the modules are in
	# dependency order (cset before syntax, table before lexgen, ...).
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		-nostdlib -I ./stdlib -I lex -c \
		lex/cset.mli lex/table.mli lex/syntax.mli lex/parser.mli lex/lexer.mli \
		lex/lexgen.mli lex/compact.mli lex/common.mli lex/output.mli lex/outputbis.mli lex/main.mli \
		lex/cset.ml lex/table.ml lex/syntax.ml lex/parser.ml lex/lexer.ml \
		lex/lexgen.ml lex/compact.ml lex/common.ml lex/output.ml lex/outputbis.ml lex/main.ml \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: lex compile failed, $log" >&2; exit 1; })
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		-nostdlib -I ./stdlib "${stdlib[@]}" -g -o "$b/native/bin/ocamllex" \
		stdlib/stdlib.cmxa \
		lex/cset.cmx lex/table.cmx lex/syntax.cmx lex/parser.cmx lex/lexer.cmx lex/lexgen.cmx \
		lex/compact.cmx lex/common.cmx lex/output.cmx lex/outputbis.cmx lex/main.cmx \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: ocamllex failed, $log" >&2; exit 1; })
	# strip the native tools; not the toplevel ocaml. It is a bytecode -custom
	# executable: ocamlc appends its bytecode and a trailer after the ELF, and the
	# runtime reads them back from the executable itself at startup (startup_byt.c,
	# APPENDED mode). strip rewrites the ELF and drops that appended data, so a
	# stripped toplevel can no longer find its own bytecode ("unable to open file").
	# The others are native ELF (the cross ocamlopt links them), safe to strip.
	local t
	for t in ocamlopt ocamlc ocamldep ocamlmklib ocamlobjinfo ocamllex; do
		"$strip" "$b/native/bin/$t"
	done
	echo "build.sh native: $b/native/bin (ocamlopt ocamlc ocaml ocamldep ocamlmklib ocamlobjinfo ocamllex)"
}

dune() {
	local b=$TOP/build/$A log=$TOP/logs/$A-dune.log
	[ -x "$HOSTINST/bin/ocaml" ] ||
		{ echo "build.sh dune: no host OCaml, run build.sh host" >&2; exit 1; }
	[ -x "$b/cross/bin/ocamlopt.opt" ] ||
		{ echo "build.sh dune: no cross compiler, run build.sh cross" >&2; exit 1; }
	[ -x "$GCC_DIR/build/$A/cross/bin/$T-gcc" ] ||
		{ echo "build.sh dune: no $T-gcc in $GCC_DIR/build/$A/cross" >&2; exit 1; }
	[ -d "$TOP/dune" ] || { echo "build.sh dune: no dune/, run fetch.sh" >&2; exit 1; }
	# OCaml builds in its source directory: a copy of dune/ for the bootstrap
	# (it writes boot/pps.ml and _boot/ into the tree)
	local src=$b/dune-src
	rm -rf "$src"
	mkdir -p "$src"
	rsync -a --delete --exclude .git "$TOP/dune/" "$src/"
	# duneboot drives the tools as external programs from PATH: the cross
	# compiler for the target's programs, the host's generators and toplevel
	# (duneboot runs under the toplevel, the generators only emit text; the
	# cross ocamlyacc segfaults on the build machine). $T-gcc must be on PATH
	# too: the cross ocamlopt assembles and links its C stubs with it.
	local wrap=$b/dune-wrap/bin
	w() { printf '#!/bin/sh\nexec %s "$@"\n' "$2" > "$wrap/$1"; chmod +x "$wrap/$1"; }
	rm -rf "$b/dune-wrap"
	mkdir -p "$wrap"
	w ocaml      "$HOSTINST/bin/ocaml"
	w ocamlc     "$b/cross/bin/ocamlc.opt"
	w ocamlopt   "$b/cross/bin/ocamlopt.opt"
	w ocamldep   "$b/cross/bin/ocamldep.opt"
	w ocamllex   "$HOSTINST/bin/ocamllex"
	w ocamlyacc  "$HOSTINST/bin/ocamlyacc"
	# boot/bootstrap.ml: interpret duneboot under the host toplevel, which
	# compiles all of dune with the tools above into _boot/dune.exe
	rm -rf "$b/dune"
	mkdir -p "$b/dune/bin"
	(cd "$src" &&
	 PATH="$wrap:$GCC_DIR/build/$A/cross/bin:$PATH" "$HOSTINST/bin/ocaml" boot/bootstrap.ml) \
		> "$log" 2>&1 ||
		{ echo "build.sh dune: failed, $log" >&2; exit 1; }
	local exe=$src/_boot/dune.exe
	[ -f "$exe" ] || { echo "build.sh dune: no $exe, $log" >&2; exit 1; }
	cp "$exe" "$b/dune/bin/dune"
	"$GCC_DIR/build/$A/cross/bin/$T-strip" "$b/dune/bin/dune"
	echo "build.sh dune: $b/dune/bin/dune"
}

# dune for the build machine, from the same source (dune/), for the opam stage; kept
# in build/host/dune while its source has not changed
hostdune() {
	local h=$TOP/build/host log=$TOP/logs/host-dune.log
	local rev
	rev=$(git -C "$TOP/dune" stash create)
	rev=$(git -C "$TOP/dune" rev-parse "${rev:-HEAD}^{tree}")
	[ "$(cat "$h/dune/tree" 2>/dev/null)" != "$rev" ] || return 0
	rm -rf "$h/dune" "$h/dune-src"
	mkdir -p "$h/dune/bin" "$h/dune-src"
	rsync -a --exclude .git "$TOP/dune/" "$h/dune-src/"
	(cd "$h/dune-src" && PATH=$HOSTINST/bin:$PATH ocaml boot/bootstrap.ml) > "$log" 2>&1 ||
		{ echo "build.sh opam: the host's dune failed, $log" >&2; exit 1; }
	cp "$h/dune-src/_boot/dune.exe" "$h/dune/bin/dune"
	rm -rf "$h/dune-src"
	echo "$rev" > "$h/dune/tree"
}

# opam's own recipe (configure, clone) wants a network and a Unix; scripts/opam-src.sh
# prepares its source with the vendored libraries, and dune cross-compiles it: -x plan9
# builds what runs during the build (menhir, the generators) with the host's compiler
# in _build/default and opam with the cross compiler in _build/default.plan9. dune takes
# the two compilers from a findlib.conf (no ocamlfind needed): NAME the host's,
# NAME(plan9) the target's; ocamlopt it finds next to each ocamlc.
opam() {
	local b=$TOP/build/$A log=$TOP/logs/$A-opam.log t
	[ -x "$b/cross/bin/ocamlc" ] || { echo "build.sh opam: no $b/cross, run build.sh cross" >&2; exit 1; }
	[ -x "$HOSTINST/bin/ocaml" ] || { echo "build.sh opam: no host OCaml, run build.sh host" >&2; exit 1; }
	[ -d "$TOP/opam" ] || { echo "build.sh opam: no opam/, run fetch.sh" >&2; exit 1; }
	hostdune
	objtype=$A "$TOP/scripts/opam-src.sh" "$b/opam-src" > "$log" 2>&1 ||
		{ echo "build.sh opam: opam-src.sh failed, $log" >&2; exit 1; }
	rm -rf "$b/findlib" "$b/opam"
	mkdir -p "$b/findlib/findlib.conf.d" "$b/opam/bin"
	{
		echo "path=\"$HOSTINST/lib/ocaml\""
		echo "path(plan9)=\"$b/cross/lib/ocaml\""
		echo "ocaml=\"$HOSTINST/bin/ocaml\""
		for t in ocamlc ocamldep ocamlmklib ocamlobjinfo; do
			echo "$t=\"$HOSTINST/bin/$t\""
			echo "$t(plan9)=\"$b/cross/bin/$t\""
		done
	} > "$b/findlib/findlib.conf"
	cp "$b/findlib/findlib.conf" "$b/findlib/findlib.conf.d/plan9.conf"
	local exe=_build/default.plan9/src/client/opamMain.exe
	# GIT_CEILING_DIRECTORIES: opam asks git for its own revision, not for this repository's
	(cd "$b/opam-src" &&
	 GIT_CEILING_DIRECTORIES=$b DUNE_CACHE=disabled OCAMLFIND_CONF=$b/findlib/findlib.conf \
	 PATH=$HOSTINST/bin:$GCC_DIR/build/$A/cross/bin:$PATH \
		"$TOP/build/host/dune/bin/dune" build -j "$J" -x plan9 --profile=release $exe) >> "$log" 2>&1 ||
		{ echo "build.sh opam: failed, $log" >&2; exit 1; }
	cp "$b/opam-src/$exe" "$b/opam/bin/opam"
	chmod 755 "$b/opam/bin/opam"
	"$GCC_DIR/build/$A/cross/bin/$T-strip" "$b/opam/bin/opam"
	rm -rf "$b/opam-src/_build"
	echo "build.sh opam: $b/opam/bin/opam"
}

[ $# -gt 0 ] || { echo "usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native|dune|opam..." >&2; exit 1; }
for s; do
	case $s in
	host|cross|native|dune|opam) $s ;;
	*) echo "build.sh: no stage $s" >&2; exit 1 ;;
	esac
done
