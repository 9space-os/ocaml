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
`/$objtype/gnu` (`bind -a /$objtype/gnu/bin /bin`), plus the tree's `plan9.ld`,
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
  it. OCaml is not in `DEV=all` (it is built only with build-toolchains).
- `build-toolchains -only ocaml` (needs gcc, whose cross compilers it uses):
  `ocaml-host` (`build.sh host`) and `ocaml-$arch` (`build.sh cross native`,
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
