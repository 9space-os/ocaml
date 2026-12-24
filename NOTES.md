# 9space-ocaml — Log

## Part 1 (2026-12-20): OCaml 5.5.2, the cross compiler for amd64

OCaml 5.5.2 (2026-10-23, the newest release): the archive's sha256 is GitHub's
digest of the release asset; OCaml signs nothing. Licence LGPL-2.1 with OCaml's
linking exception: like gcc, a toolchain outside the tree (the tree stays
permissive); this repository's own files are MIT, the patches OCaml's licence.

Route: OCaml builds a cross compiler (`make crossopt`, `Makefile.cross`) only with
an installed compiler of the same version: `scripts/build.sh host` builds 5.5.2
for Linux from the archive, unchanged; `scripts/build.sh cross` then the cross
compiler for `x86_64-pc-plan9` with toolchain/gcc's cross gcc. A native compiler
on 9space (the compiler itself cross-compiled) is Part 2.

### OCaml

- `configure.ac`: `x86_64-*-plan9*`, `aarch64-*-plan9*`, `riscv64-*-plan9*` with
  system `plan9`. The amd64 emitter knows no `plan9` (x86_proc: `S_unknown`) and
  takes its generic ELF paths, which are right: `.L` labels, `.rodata`, sections by
  name. Shared libraries and natdynlink off (9space has no dynamic linking).
- Threads: `PTHREAD_LIBS=''` for `*-*-plan9*`, as for `*-pc-windows`. AX_PTHREAD
  decides by `$host_os`: building the cross compiler on Linux it demanded
  `_REENTRANT` from the target's compiler.
- `configure` is the release's (Autoconf 2.71); `scripts/regen-configure.sh` runs
  the host's autoconf (2.73) over the release's `configure.ac` and the changed one
  and applies only their difference: the patch to `configure` stays as small as
  the change.
- `runtime/unix.c`: the minor heaps' reservation (max_domains times the largest
  minor heap) is `mmap(PROT_NONE)` and `mprotect` commits, the way OCaml already
  does it on Cygwin: APE's `mmap` ignores `MAP_FIXED` (its memory is malloc's), its
  `mprotect` is real (segprot(2), 2026-12-10).
- Without a futex on Plan 9 OCaml takes its condition-variable fallback
  (`CAML_PLAT_FUTEX_FALLBACK`); `caml_executable_name` finds nothing (no
  /proc/self/exe) and the runtime searches `argv[0]` in `$PATH`, as on other
  systems without it.

### 9space, fixed on the way (the causes, not around them)

- **sigaltstack** (tree): OCaml 5 runs signal handlers on an alternate stack
  (`SA_ONSTACK`, one per domain): OCaml code runs on small fiber stacks of its own,
  and a handler must not run there. Plan 9's kernel built the note's frame (Ureg,
  the note, 256 bytes kept) below the interrupted stack pointer, always. New system
  call `notestack` (55, notify(2)): a proc's note stack; `notify()` of every arch
  builds the frame at its top unless the proc is on it already (`port/notesp`).
  rfork with RFMEM starts without one (two procs must not share it), fork keeps it,
  exec drops it. APE's `sigaltstack`, `stack_t`, `SS_*`, `SIGSTKSZ` on it.
- **pthread_cleanup_push/pop** (tree, APE): AX_PTHREAD's test needs them. No
  cancellation in APE: the handlers run at `pthread_exit` and at `pop(1)`.
- **strerror_r** (tree, APE): GNU's form (`char *`) for everyone; now as glibc:
  POSIX's (`int`, libap's `__xpg_strerror_r`) unless `_GNU_SOURCE`. Programs
  built before keep `strerror_r` (GNU's), so does kencc's `_REENTRANT_SOURCE`.
- **getlogin_r** (tree, APE): the same: POSIX's (`int`, `__posix_getlogin_r`) for
  gcc and clang, APE's own for kencc; `_POSIX_LOGIN_NAME_MAX`.
- **S_IFSOCK** (tree, APE): was `S_IFIFO` (9front's since 2011), so every pipe was
  a socket to `S_ISSOCK`, and OCaml's `switch` on the file type had one case
  twice. Now 0140000; libbsd marks its sockets in `_fdinfo` (`__fdsocket`, at
  `_sock_newrock`: socket, accept, socketpair), `fstat` says `S_IFSOCK` for them.
- `suseconds_t`; `TCIFLUSH` & co. and `tcsendbreak` declared (APE's termios
  functions say ENOTTY, as before); `inet_ntop`'s source `const`.
- `sigwait` is declared and says ENOSYS: APE keeps no pending signals
  (`sigsuspend`, `sigpending` are stubs of 9front's too). Real signal masks are an
  open task (dist/docs/open.md); until then `Unix.sigwait` raises.
- **-u main** (toolchain/gcc `plan9.h`, clang's `Plan9.cpp`): `main` in an archive
  (ocamlrun's is in `libcamlrun.a`) was never linked: the only reference, libgcc's
  `__wrap_main`, comes after every archive. `-u main` (with the start files) does
  what a crt1.o's reference does elsewhere.
- **mmap** (tree, APE): a new mapping was zeroed page by page with memset (APE's
  memory is malloc's): OCaml's reservation (max_domains minor heaps,
  `mmap(PROT_NONE)`, gigabytes) touched every page and the guest ran out of
  memory. Now its whole pages are given back with segfree(2) and come back
  zeroed on first touch; only the partial pages at the ends are cleared.
- **fork kept no thread-specific data** (tree, APE): the child of `fork` in a
  program with pthreads lost the forking thread's keys (`pthread_getspecific`
  gave NULL; OCaml's domain state is one): `__pthread_forkchild` keeps that
  thread's keys and cleanup handlers.
- **getprotobynumber** (tree, APE libbsd): was missing (Unix's
  `getprotobynumber`); asks /net/cs like getprotobyname.
- **kill failed with EPERM** (tree, kernel): a proc's note queue (NNOTE, 5) full
  of the same signal made `postnote` fail, and APE's `kill` said EPERM; POSIX
  merges a pending signal. Now a user note already pending counts as posted when
  the queue is full (`pushnote`, proc(3)).

### State

amd64: `tests/run.sh` 18/18 (each program native and as bytecode: hello,
exn, gc, effects, domains, signals, threadslib, unixlib, strlib). The tree with
these changes: static 22/22, apegnutest 270/270. arm64 and riscv64: the
configure targets are there, not yet built. The native compiler on 9space is
Part 2; next: dune and opam.

## Part 2 (2026-12-20): the native compiler on 9space

`scripts/build.sh native` produces `build/$objtype/native/bin/ocamlopt`, ocamlopt
as a 9space program: the target libraries of the cross stage (their `.cmxa`, and
the `.cmi`, in `build/$objtype/src`, compiled by the cross ocamlopt for the
target) linked by the cross ocamlopt itself, stripped with toolchain/gcc's
`$objtype-strip`. `-nostdlib` with the explicit `-I` of the source directories:
the `standard_library_default` baked in is a path of the build machine, not
9front's. Linking an executable assembles `caml_startup` with the cross ocamlopt's
C compiler, so the build machine's PATH carries toolchain/gcc's cross bin
(`$objtype-gcc`).

### zstd, the cause

The target `.cmi`/`.cmx` came out zstd-compressed and a 9space ocamlopt could not
read them — there is no libzstd for plan9 to decompress with. The cause is
`Makefile.cross`'s `HOST_ZSTD_LIBS=ZSTD_LIBS=$(ocamlopt -config-var
compression_c_libraries)`: it asks the host ocamlopt, which linked the build
machine's libzstd, and passes `ZSTD_LIBS` to the target build
(`COMPRESSED_MARSHALING_FLAGS`). So `--without-zstd` in the host configure is what
empties it (and the cross configure's too): `compression_c_libraries` is then `""`
(`misc.ml`'s `no_compression`), the marshaling stays uncompressed, and the native
ocamlopt reads the target stdlib. Verified: `stdlib.cmi` begins with the
uncompressed small magic (`84 95 a6 be`), none of the 72 `.cmi` carry a zstd frame.

### On 9front

ocamlopt assembles and links with `$objtype-gcc` — toolchain/gcc's native gcc at
`/$objtype/gnu` (`bind -b /$objtype/gnu/bin /bin`), plus the tree's `plan9.ld`,
`lib.gcc`, `include`. `tests/native.sh` runs it in a guest: it compiles, links
and runs `tests/prog/hello.ml` (compile ok, link ok, run ok; "hello from OCaml
5.5.2 on Unix (64-bit)").

### Open

- `standard_library_default` was a build-machine path (pass `-I`, as
  tests/native.sh does); Part 3 bakes `/$objtype/ocaml/lib/ocaml` in.
- Only ocamlopt was native; Part 3 makes `ocamlc` native too.
- 386: bytecode only, no port.

## Part 3 (2026-12-21): the installed compiler, the bake, and the CD

The native compiler is now a self-contained tree that goes on the CD — the
toolchain stays outside the tree (like gcc and Rust), staged by stage-dist.sh
to `/$objtype/ocaml` (`boot/ocamlproto`).

### The bake

`scripts/build.sh native` links **ocamlopt and ocamlc** (both native now) with
`-set-runtime-default standard_library_default=/$objtype/ocaml/lib/ocaml`, so
they find the standard library at that path with no `-I` and no `-nostdlib` —
the build machine's path is gone. `tests/bake.sh` proves it in a guest: the
install tree at `/$objtype/ocaml`, toolchain/gcc's native gcc, compiles, links
and runs `tests/prog/hello.ml`, native and as bytecode ("hello from OCaml 5.5.2
on Unix (64-bit)"). `tests/native.sh` still tests the build tree with an explicit
`-nostdlib -I`.

### The install tree

`scripts/install.sh` makes `out/$objtype/$objtype/ocaml` (the tree that goes to
`/$objtype/ocaml`) and an archive of it (`ocaml-plan9-$objtype.tgz`, paths from
/): `bin/ocamlopt`, `bin/ocamlc`, `bin/ocamlrun` (stripped with toolchain/gcc's
`$objtype-strip`), `lib/ocaml` (the cross stage's standard library and its
runtime archives), and a README. ocamlopt and ocamlc link with 9space's gcc
(`/$objtype/gnu`), which must be installed too.

### The distribution

- `stage-dist.sh` stages the tree to `/$objtype/ocaml` when `OCAML_OUT` is set
  (`DEV=…ocaml`, or `OCAML_OUT` in the environment); `boot/ocamlproto` copies
  it. OCaml is in `DEV=all` (tree 8bfacd7e4; build-toolchains' default stays
  without it).
- `build-toolchains -only ocaml` (needs gcc, whose cross compilers it uses):
  `ocaml-host` (`build.sh host`) and `ocaml-$arch` (`build.sh cross native dune`,
  `install.sh`) for amd64, arm64 and riscv64 — no 386 (bytecode only).
- `build-all -iso` puts OCaml on the CD if it is built; `mkcd -dev ocaml`
  (any profile but nix).

### `Sys.signal` on Plan 9

Plan 9 has no equivalent for some signals OCaml names; `sigaction` then says
`EINVAL`. The runtime raised a bare system error for every failed install.
`runtime/signals.c` now remembers `errno` and raises
`Invalid_argument "Sys.signal: unavailable signal"` on `EINVAL`, so the caller
tells an unavailable signal from a real system error.

### Open

- dune and opam native (the compiler set is complete; the bootstrap is next).
- arm64 and riscv64: the steps are there, not yet built or verified (amd64 is).
- 386: bytecode only, no port.
- `Unix.sigwait` raises: APE keeps no pending signals.

## Part 4 (2026-12-22): dune

dune 3.25.0 (MIT), OCaml's build system. `fetch.sh` fetches it as `dune/`
(sources.txt, sha256.txt); its version is dune-project's `(version 3.25.0)` —
it has no VERSION file — the same way in fetch.sh and patches.sh. The port is
the branch `plan9` of its source repository, exported as the patches in
`patches/dune/`; fetch.sh applies them with `git am` (round-trip verified:
applying them all to a fresh 3.25.0 checkout gives the same tree).

### The port

- 0001–0006, the build fixes: stat's timestamps at second precision (APE's
  struct stat has only seconds; the branch treats them like the Windows/HAIKU
  ones), lmdb's BYTE_ORDER from ape/endian.h (no netinet/in.h),
  `dune_getrusage_self` returns None (plan9 has no getrusage; dune_trace then
  omits the args), no `sys/syscall.h` (nothing below the include uses it),
  readdir's file kind from ape's d_stat (plan9's dirent has no d_type), lev
  includes sys/wait.h for the WIF* macros (glibc and APE both have it).
- 0007, a Plan9 platform: stdune's `Platform.OS` gains a `Plan9` variant,
  detected via `__plan9__` before `Other`; the exhaustive matches on
  `Platform.OS.value` gain their arms (the threaded console, the file watcher
  backend and xdg-open take the same path as Other: no inotify on plan9).
- 0008, completion and signals: dune's scheduler blocks its signal watcher in
  `Thread.wait_signal` — `sigwait()`, which APE stubs out with ENOSYS — and a
  thread blocked in a syscall never reaches a safe point to run OCaml signal
  handlers. Completion must be reaped on the main thread instead, the proc
  that forked: APE's sigchld queue feeds `wait_unix`. The signal watcher
  mirrors the Windows pipe on plan9: the SIGINT handler writes a byte, the
  waiter reads it, retrying on EINTR (a note interrupts the blocked read);
  the event queue polls rather than blocks on the condition variable, so the
  main thread reaps finished children; each sleep enters a blocking section,
  which keeps the handler running. The watcher is not killed and joined at
  shutdown (its no-op interrupt handler cannot wake the pipe read; APE ends a
  program's other threads at exit, so it ends with the process). Only SIGINT
  reaches a handler: SIGQUIT and SIGTERM have none, APE's default action ends
  the process (known limitation).

### The build

- `build.sh native` links the tools dune requires next to ocamlc: ocaml (the
  bytecode REPL — the compilerlibs .cma and topstart.cmo, `-linkall`, linked by
  the cross ocamlc with `-custom`; the native REPL ocamlnat cannot evaluate on
  plan9, it links a camlTOP*.so through Config.mkdll, which configure sets to
  "shared-libs-not-available" with no dynlink), ocamldep, ocamlmklib,
  ocamlobjinfo. The cross stage compiles ocamldep's and objinfo's modules and
  the toplevel's topstart.cmo; ocamlmklib's is compiled here; ocamldep,
  ocamlmklib and ocamlobjinfo are linked by the cross ocamlopt like ocamlopt
  and ocamlc.
- `build.sh dune` runs dune's bootstrap: `boot/bootstrap.ml` interprets
  `boot/duneboot.ml` under the host toplevel, which compiles all of dune with
  the cross compiler. duneboot drives the tools as external programs from
  PATH, so a wrapper dir supplies them: the host's ocamllex, ocamlyacc and
  toplevel (the generators only emit text; the cross ocamlyacc segfaults on
  the build machine), the cross ocamlopt/ocamlc/ocamldep for the target's
  programs, toolchain/gcc's cross gcc for dune's C stubs and asm. The
  bootstrap names its output `_boot/dune.exe`; plan9 executables have no
  extension, so it is dropped. ~25 s on the dev machine.
- `install.sh` puts the tools and dune in the install tree and the archive
  (bin/: ocamlopt, ocamlc, ocaml, ocamldep, ocamlmklib, ocamlobjinfo,
  ocamlrun, dune).

### Verified

In a guest, the install tree staged as an extra ufs: `dune build` on a hello
project (8 jobs, ~27 s, "Saving workspace cache…", no sigwait error) and
`./_build/default/hello.exe` prints "Hello, world!". The run also exposed a
boot-cli.sh defect — a command whose output ends with `\r` (dune's progress
bar) leaves rc's prompt on the same line, and the prompt detection never
matched, so the harness waited and then hung; fixed in the tree (`tr '\r'
'\n'` in the prompt detection). `tests/run.sh` is 20/20 now (sigunavail.ml:
`Sys.signal` refuses the signals plan9 has no equivalent for). dune's own
test suite targets upstream host development, not this cross-build
environment; the guest run is the verification here.

### Open

- opam native (sandbox off, a repository overlay for 9space's patches).
- arm64 and riscv64: the steps are there (dune included), not yet built.
- 386: bytecode only, no port.
- dune under SIGQUIT/SIGTERM: APE's default ends the process (no handler).

## Part 5 (2026-12-22): ocamllex and ocamlyacc, the generators

The lexer and parser generators as 9space programs, next to ocamlc. dune runs
them as external programs from PATH (the install tree's README binds
/$objtype/ocaml/bin there): with them dune builds `.mll` and `.mly` files, and
opam's src/format needs both.

- ocamllex, built by `build.sh native`: lex's eleven modules — parser.ml and
  lexer.ml the cross stage generates with the host's generators (OCAMLYACC,
  OCAMLEX) — compiled by the cross ocamlopt and linked against stdlib.cmxa
  (Parsing and the rest) and the lex modules themselves. Not compilerlibs: its
  own Lexer and Parser modules collide with lex's. Two things the compile needs:
  `-I ./stdlib -I lex` and not the full search path (parsing/parser.cmi,
  parsing/lexer.cmi and driver/main.cmi would be found for lex's Parser, Lexer
  and Main), and the modules in dependency order — ocamlopt does not sort
  topologically (cset before syntax, table before lexgen, ...).
- ocamlyacc needs no build of its own: the cross stage compiles yacc's C code
  with $T-gcc, so `build/$objtype/cross/bin/ocamlyacc` is already a 9space
  program; `install.sh` strips it next to ocamlrun, like the runtime.

`install.sh` puts both in the tree's bin/ (ocamllex among the tools dune
requires, ocamlyacc like ocamlrun).

### Verified

`tests/gens.sh`, a guest, the install tree: the installed ocamllex turns
tests/gen/gens.mll into a lexer (gens.ml, module Gens), the installed ocamlyacc
turns tests/gen/arith.mly into a parser (arith.ml, arith.mli, module Arith), the
installed ocamlopt compiles and links the chain with exprs.ml, main.ml and
arithmain.ml (the baked standard-library path, no -nostdlib, no -I) and runs it
— main prints one "word" line per word of "abc de", arithmain parses "1 + 2"
and prints "1+2". All five stages and both output lines must be there.

## Part 6 (2026-12-23): the review's fixes

- **REPL, a library's C stubs**: `Dll.open_dll` does nothing without shared
  libraries, so a script can say `unix.cma`, whose stubs `build.sh native` links into
  the REPL. But `Symtable.of_prim` checks no primitive when Config.host and
  Config.target differ, and in the native tools, compiled by the cross compiler, they do
  (host is the build machine): `#load "str.cma"` was taken, and the first call of a
  stub jumped to 0. Without shared libraries the check is made always: the REPL and
  ocamlc name the missing primitive. str.cma is linked into the REPL too;
  threads.cma is refused.
- **dune, `(system ...)`**: patch 0009 ran them with rc, which fails on POSIX syntax
  (`echo let x = 42`: token '='). Now APE's sh, `/bin/ape/sh` (not in PATH).
- **fchdir** (tree, APE): changed to `/fd/n`, which is no directory: always ENOTDIR.
  Now to the descriptor's name (fd2path, `ap/gnu/at.c`); apegnutest checks it.
- `unix.cma` and `str.cma` are "Force custom": `ocamlc unix.cma x.ml` makes an
  executable with its own runtime; it is run itself, not by ocamlrun.
- After a change in `dune/`, `build.sh dune` and `install.sh` again: the install tree
  had a dune without patch 0010.

## Part 7 (2026-12-23): opam

opam 2.6.1, `src/client/opamMain.exe` built with dune, with the vendored libraries
`scripts/opam-src.sh` prepares. At first built in the guest (13 min); cross-compiled
since Part 8.

- GNU ar over `/bin/ar` in the build: ocamlmklib runs `ar rcs`, which 9front's ar
  refuses.
- opam knows Plan 9 as a system (`OpamStd.Sys.Plan9`, os `plan9`): it downloads with
  hget(1), which belongs to the system as the BSDs' fetch and ftp do, and unpacks with
  tar(1) started in the target directory (tar has no `-C`; it takes the compression
  from the file's extension, gzip without one).
- **fcntl's locks** (tree, APE): F_SETLK, F_SETLKW and F_GETLK said EINVAL, and opam
  stopped at its first lockf. Now they are granted, as flock's always were: Plan 9 has
  no advisory locks, so two opams at once are not kept apart.

`tests/opam.sh`: the host serves a repository of one package over HTTP; in the guest
version, init --bare, repo list, list, an empty switch, install, the installed file.

Limits: HTTP repositories only (local ones need rsync; git, hg and darcs theirs), no
depexts, no sandbox. A compiler from the repository is not tried: its packages build
OCaml from its own release. Real packages: Part 9.

## Part 8 (2026-12-23): arm64 and riscv64

- **main modules**: crossopt compiles only the compilerlibs again for the target;
  `driver/optmain.o`, `driver/main.o` and `toplevel/topstart.o` stay the build
  machine's. On amd64 they linked by chance, for arm64 ld refused them ("file in wrong
  format"). `build.sh native` compiles them with the cross compiler, and puts them into
  the installed compiler-libs.
- **riscv64, jump tables**: `Lswitch` jumps to table + 4 * index, but the assembler
  makes the table's `j` 2 bytes long where the target has compressed instructions (RVC):
  every larger match landed in a wrong place (illegal instruction, faults in Printf).
  The table is in `.option norvc` now. A candidate for upstream.
- **opam** is cross-compiled for all three: `dune build -x plan9` with a dune for the
  build machine (`build/host/dune`) and a findlib.conf that names the host's and the
  target's tools. menhir and the generators run on the build machine. About a minute;
  in the guest it took 13, and emulated arm64 and riscv64 would have taken hours.
- **`bind -b`, not `-a`**, for `/$objtype/gnu/bin`: after /bin, ocamlopt's `ar` is
  9front's, whose archives have no ELF symbol index and names cut to 16 characters. GNU
  ld crashed on them (arm64, riscv64: menhir's link, a null symbol name in
  `_bfd_elf_archive_symbol_lookup`, the cross ld on Linux too; amd64 linked). The tests
  bind before now, as the README of the install tree always said.
  The crash itself is fixed in toolchain/gcc's ld (its NOTES.md, the same day).
- **386**: no port (the user's decision, 2026-12-23). Tried: bytecode only, OCaml 5 has
  no native code for 32 bits; the compiler and dune ran, opam did not (a constant that
  does not fit 31 bits).

## Part 9 (2026-12-23): opam with real packages

The packages of opam.ocaml.org in the amd64 guest, a switch with the installed compiler
(`ocaml-system`). What it took, by cause:

- **dune's packages** need this port's patches: `scripts/opam-overlay.sh` makes a
  repository of them, which goes before opam.ocaml.org's. Its bundled blake3 chose C
  code without the SIMD parts it then linked for; on plan9 it takes the Unix assembly,
  as the bootstrap does (patches/dune 0012).
- **ape.rc**: opam runs packages' commands through a hook on Plan 9
  (`wrap-build-commands` and so on, where Linux has its sandbox; also with
  `--disable-sandboxing`): APE's name space, as ape/psh makes it, so that `/bin/sh`,
  `sed`, `make` are POSIX's. opam itself stays outside, it wants 9front's tar.
- **bytecode programs did not start**: ocamlc wrote the build machine's path of ocamlrun
  into them (`#!/home/...`); `bake.sh` had only run them as `ocamlrun prog`. The cross
  stage sets TARGET_BINDIR and TARGET_LIBDIR now and `--disable-suffixing` (ocamlrun, not
  ocamlrun-a106); `Makefile.config` is installed with 9space's paths.
- **opam**: a lock file is closed before it is removed (Plan 9 keeps an open removed
  file's directory from going: "Directory not empty" when a switch was removed); the
  verbose log is read without O_NONBLOCK. `Unix.has_symlink` is false.
- **the tree** (its MEMORY.md, the same day): APE's make (-C, -j, include by a rule,
  `$(X:.a=.b)`, `$<`), sed -i, cut, tr, install, ls (ocamlfind's configure and Makefile
  need them as POSIX has them); tar and ocaml-tar's checksums; ext4srv
  lost directory entries while a directory changed, and left a directory's mtime as it was
  when entries came or went (dune did not see newly installed libraries); Unix sockets with equal base names
  shared one /srv file, so all dunes met at one.

- **GNU make** (toolchain/gcc, `/$objtype/gnu/bin/make`): cmdliner, ocamlbuild and others
  use `$(shell)`, `ifeq`, `+=`; ape.rc puts it before APE's.
- **`ocaml` started by the path** did not find its bytecode ("unable to open file
  'ocaml'"): `caml_executable_name` asks `/proc/<pid>/text` for the program's file now
  (fd2path(2)). `ocamlc.opt` and the other `.opt` names are rc scripts.
- **gcc** predefines `_DEFAULT_SOURCE` as glibc and musl do, for `<stdlib.h>`'s `alloca`
  (lwt). clang does not yet.
- **`ocamlopt -pack`** (ocamlbuild) called `x86_64-pc-plan9-ld`, a name 9space does not
  have: `PARTIALLD` is `$T-gcc -r -nostdlib` now, the same name on both sides.
- **lwt**: APE lacked getgrnam_r, getgrgid_r and O_NOFOLLOW, and `<sys/un.h>` had no
  guard (tree). mincore and multicast options do not exist: `patches/packages/lwt.6.1.4`,
  the functions raise Lwt_unix.Not_available.

`tests/opam-real.sh` repeats it from an empty disk (40 minutes, a network): all green on
amd64 (2026-12-23) and riscv64 (2026-12-24; emulated, four hours).

**arm64 is open** (2026-12-24): dune's bootstrap failed five times out of five in the
emulated guest with 6 processors and 3 GB. gcc's driver faulted three times (twice at the
same pc, reading a `va_arg` for `%s`), ocamlopt once, gas once refused a relocation:
wrong values, not a missing function. 1200 gcc runs, 500 with 704 MB and 480 of ocamlopt,
all on 6 processors, were clean. The other arm64 tests run with one processor
(toolchain/rust's guest.sh). cmdliner and ocamlbuild, which do not need dune, install.
The likely cause is the kernel's: arm64's `spllo` did not return the old level, system calls
ended with interrupts on, and a process could go on with another's FP registers (gcc copies
a `va_list` through them). The fix (tree) is being tested.
