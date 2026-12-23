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
#          link with $objtype-gcc (bind -a /$objtype/gnu/bin /bin, toolchain/gcc's
#          native gcc)
#   dune:   dune itself for $objtype, from dune/ (branch plan9), in
#          build/$objtype/dune/bin/dune: boot/bootstrap.ml runs under the host
#          toplevel and compiles all of dune with the cross compiler through a
#          wrapper dir on PATH ($T-gcc for its C stubs and asm); the .exe the
#          bootstrap names its output with is dropped (plan9 executables have none)
#   opam:   opam itself for $objtype, built in the guest (out/../tests run there):
#          the source is prepared on the host (scripts/opam-src.sh, the 23 vendored
#          libraries from the release's archives, no network), the guest binds the
#          build's own tools (build/$objtype/native, dune, the standard library at
#          the baked path, toolchain/gcc's native gcc, the tree's plan9.ld and ape)
#          and dune builds src/client/opamMain.exe; menhir is built first (the
#          opam-file-format parser needs the menhir binary on PATH). The binary
#          comes back from the guest's disk (debugfs), stripped. Needs the native
#          gcc installed (toolchain/gcc, out/$objtype/$objtype/gnu).
# A stage's log is logs/$objtype-STAGE.log (host: logs/host.log).
# usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native|dune|opam...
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
	# AR=ar: the cross configure forces a tool prefix ($T-, autoconf cross
	# compilation), so AC_PROG_AR would bake x86_64-pc-plan9-ar into config.ml.
	# The native compiler runs on plan9, whose binutils are installed unprefixed
	# (ar, ld in /$objtype/gnu/bin); there is no $T-ar there. Pointing the archiver
	# at plain ar works on both sides: the build machine's /usr/bin/ar (same binutils,
	# same archive format as the cross ar) and the guest's /$objtype/gnu/bin/ar.
	(export PATH=$HOSTINST/bin:$GCC_DIR/build/$A/cross/bin:$PATH AR=ar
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
	# dune's toolchain check (ocaml_toolchain.ml's make) requires ocaml, ocamldep,
	# ocamlmklib and ocamlobjinfo next to ocamlc; link them the same way. The cross
	# stage compiles tools/ocamldep.cmx and tools/objinfo.cmx but not ocamlmklib,
	# so compile its main module (tools/ocamlmklib.ml) first. The toplevel is the
	# bytecode REPL (upstream OCaml's default ocaml): the native REPL (ocamlnat)
	# evaluates each phrase by linking a camlTOP*.so through Config.mkdll, which
	# configure sets to "shared-libs-not-available" on plan9 (no dynlink by design,
	# NOTES.md), so it can never evaluate; the bytecode REPL interprets phrases
	# directly and needs no dynlink. Its inputs — the compilerlibs .cma and
	# toplevel/topstart.cmo — are cross-stage artifacts (OCAMLC/LINKC in the cross
	# log), so nothing of the toplevel is recompiled here.
	(cd "$b/src" && PATH=$GCC_DIR/build/$A/cross/bin:$PATH "$b/cross/bin/ocamlopt.opt" \
		"${inc[@]}" -c tools/ocamlmklib.ml) \
		>> "$log" 2>&1 ||
		{ echo "build.sh native: failed, $log" >&2; exit 1; }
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

# opam is built in the guest, not on the build machine: opam's own Makefile recipe
# (configure + clone + dune-local) does not run on plan9, and its C stubs and its
# menhir parser need the plan9 toolchain. The source is prepared on the host
# (scripts/opam-src.sh: the 23 vendored libraries from the release's archives, the
# guest has no bash, tar, patch or md5sum). The guest binds the build's own tools —
# no installed tree — so this stage needs nothing but the build's outputs and
# toolchain/gcc's native gcc; scripts/install.sh then installs the binary next to
# dune. menhir is built first in the same guest run: opam-file-format's parser is a
# (menhir ...) stanza with no fallback, so the menhir binary must be on PATH.
opam() {
	local b=$TOP/build/$A log=$TOP/logs/$A-opam.log
	export objtype=$A
	[ -x "$b/native/bin/ocamlopt" ] || { echo "build.sh opam: no $b/native/bin, run build.sh native" >&2; exit 1; }
	[ -x "$b/dune/bin/dune" ] || { echo "build.sh opam: no $b/dune/bin/dune, run build.sh dune" >&2; exit 1; }
	[ -d "$b/cross/lib/ocaml" ] || { echo "build.sh opam: no $b/cross/lib/ocaml, run build.sh cross" >&2; exit 1; }
	[ -e "$b/cross/bin/ocamlrun" ] || { echo "build.sh opam: no $b/cross/bin/ocamlrun, run build.sh cross" >&2; exit 1; }
	[ -e "$b/cross/bin/ocamlyacc" ] || { echo "build.sh opam: no $b/cross/bin/ocamlyacc, run build.sh cross" >&2; exit 1; }
	[ -d "$TOP/opam" ] || { echo "build.sh opam: no opam/, run fetch.sh" >&2; exit 1; }
	local GCC9OUT=${GCC9OUT:-$GCC_DIR/out/$A/$A/gnu}
	[ -d "$GCC9OUT/bin" ] || { echo "build.sh opam: no $GCC9OUT/bin (toolchain/gcc's native gcc)" >&2; exit 1; }
	# the source, prepared on the host
	"$TOP/scripts/opam-src.sh" "$b/opam-src" > "$log" 2>&1 ||
		{ echo "build.sh opam: opam-src.sh failed, $log" >&2; exit 1; }
	# The guest binds the build's tools and the standard library at the baked path
	# /$objtype/ocaml/lib/ocaml (build.sh native's -set-runtime-default), toolchain/gcc's
	# native gcc, and the tree's linker bits (plan9.ld, ape, headers). guest.sh -D puts
	# each dir on an ext4 disk and creates the bind point in the root; dune writes _build
	# into the project root, so the builds run from the disk path itself (a plain dir on
	# ext4srv, creation allowed), not a bind point. /tmp on the same disk holds menhir
	# and the binary. opam-src is the 8th -D: /n/disk/d8.
	# ocamlyacc and ocamlrun (the cross stage's) are -x'd into /$objtype/bin, not /bin:
	# the namespace binds /$cputype/bin to /bin (bind /$cputype/bin /bin), which hides the
	# root's own /bin, so a file placed at /bin is never seen. /$objtype/bin is what /bin
	# is; menhir's front and opam's parsers call ocamlyacc, and bytecode runs via ocamlrun.
	local SRC=/n/disk/d8
	local args=(-D "/native=$b/native"
		-D "/dune=$b/dune"
		-D "/$A/ocaml/lib/ocaml=$b/cross/lib/ocaml"
		-D "/$A/gnu=$GCC9OUT"
		-x "/$A/plan9.ld=$TREE/$A/plan9.ld"
		-D "/$A/lib.gcc=$TREE/$A/lib.gcc" -D "/$A/include=$TREE/$A/include"
		-D "/sys/include=$TREE/sys/include"
		-x "/$A/bin/ocamlrun=$b/cross/bin/ocamlrun"
		-x "/$A/bin/ocamlyacc=$b/cross/bin/ocamlyacc"
		-D "/opam=$b/opam-src")
	# 9front's rc: "=" is not a word character, so a word mid-command may not contain an
	# unquoted "=" (the dune flags are quoted). $status is the process's exit message,
	# empty on a normal exit. The guest's rc exports no PATH; dune finds the tools through
	# it: /bin for the OCaml and gcc tools, and /tmp for menhir (built below) during
	# opam's build. The menhir build needs no menhir on PATH (it self-bootstraps).
	# menhir sits under opam's source root (src_ext/menhir): dune's root walk-up
	# (workspace_root.ml's find) would find opam's dune-project one level up and, at
	# equal priority, let it replace menhir's — the root would become opam's and the
	# whole tree scanned. --root makes menhir its own root explicitly (kind Explicit,
	# no walk-up), as tests/menhir.sh does by giving menhir its own disk; cwd is the
	# menhir dir, so the target resolves there and _build lands in it too.
	# plan 9's ar sits in /bin (the /$objtype/bin base); the binutils ar that bind -a
	# appends is shadowed by it, and ocamlmklib runs "ar rcs" (ocamlmklib.ml), which
	# plan 9's ar rejects (no s flag). Bind GNU ar over /bin/ar so bare ar is the GNU
	# one; a GNU-ar-format archive links fine in the guest (menhir already does).
	local cmds=(
		"bind -a /$A/gnu/bin /bin"
		"bind /$A/gnu/bin/ar /bin/ar"
		"bind -a /native/bin /bin"
		"bind -a /dune/bin /bin"
		"HOME=/tmp"
		"PATH=/bin"
		"cd $SRC/src_ext/menhir"
		"dune build --root $SRC/src_ext/menhir '--profile=release' executable/stage2/main.exe >[2=1]"
		"if(test -f $SRC/src_ext/menhir/_build/default/executable/stage2/main.exe) echo menhir ok; if not echo menhir FAIL"
		"cp $SRC/src_ext/menhir/_build/default/executable/stage2/main.exe /tmp/menhir"
		"chmod +x /tmp/menhir"
		"PATH=/bin:/tmp"
		"cd $SRC"
		"dune build '--profile=release' src/client/opamMain.exe >[2=1]"
		"if(test -f $SRC/_build/default/src/client/opamMain.exe) echo opam ok; if not echo opam FAIL"
		"cp $SRC/_build/default/src/client/opamMain.exe /tmp/opam.bin"
	)
	local img=$TOP/logs/$A-opam.img
	rm -f "$img"
	MEM=${MEM:-2048} DISKMB=${DISKMB:-8192} CMDWAIT=${CMDWAIT:-3600} GUEST_TIMEOUT=${GUEST_TIMEOUT:-7200} \
		KEEPDISK=$img "$RUST_DIR/tests/guest.sh" "${args[@]}" -- "${cmds[@]}" \
		>> "$log" 2>&1
	grep -E '^(menhir|opam) (ok|FAIL)' "$log" || true
	grep -q '^menhir ok' "$log" ||
		{ echo "build.sh opam: the menhir build did not succeed, $log" >&2; tail -40 "$log" >&2; exit 1; }
	grep -q '^opam ok' "$log" ||
		{ echo "build.sh opam: the opam build did not succeed, $log" >&2; tail -40 "$log" >&2; exit 1; }
	mkdir -p "$b/opam/bin"
	rm -f "$b/opam/bin/opam"
	debugfs -R "dump /work/opam.bin $b/opam/bin/opam" "$img" 2>/dev/null ||
		{ echo "build.sh opam: debugfs could not dump /work/opam.bin from $img" >&2; exit 1; }
	rm -f "$img"
	chmod 755 "$b/opam/bin/opam"	# debugfs dump leaves no x bit
	"$GCC_DIR/build/$A/cross/bin/$T-strip" "$b/opam/bin/opam"
	echo "build.sh opam: $b/opam/bin/opam"
}

[ $# -gt 0 ] || { echo "usage: [objtype=amd64|arm64|riscv64] scripts/build.sh host|cross|native|dune|opam..." >&2; exit 1; }
for s; do
	case $s in
	host|cross|native|dune|opam) $s ;;
	*) echo "build.sh: no stage $s" >&2; exit 1 ;;
	esac
done
