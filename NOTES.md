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
on 9space (the compiler itself cross-compiled) comes next.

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
configure targets are there, not yet built. Next: the native compiler on
9space (OCaml cross-compiled itself), then dune and opam.
