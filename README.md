# 9space-ocaml

OCaml 5.5 for 9space: native code for amd64 (arm64 and riscv64 to follow: OCaml 5
has native backends for them; 386 would be bytecode only), cross-compiled on Linux,
for the gcc-built tree (`TREE` of 9space's `dist/paths.env`). Programs are static
ELF over APE, linked by toolchain/gcc's cross gcc (`GCC_DIR`); ocamlopt itself
runs on 9space (`scripts/build.sh native`).

Log of the port: `NOTES.md`.

## Layout

- `ocaml/`: the OCaml sources: the release archive ocaml-5.5.2.tar.gz (`fetch.sh`:
  `sources.txt`, `sha256.txt`; OCaml publishes no signatures, the sum is GitHub's
  digest of the release asset) as a repository of its own (ignored here), the release
  tagged `5.5.2`; the port is on its branch `plan9` (`git -C ocaml log 5.5.2..plan9`).
- `patches/ocaml/`: that branch as patches (`scripts/patches.sh` writes them after a
  commit in `ocaml/`); this repository holds the port through them.
- `scripts/build.sh`: `host` (OCaml for the build machine from the archive, unchanged,
  `build/host/inst`: OCaml builds a cross compiler only with a compiler of the same
  version), `cross` (the cross compiler for `$objtype`, `build/$objtype/cross`) and
`native` (ocamlopt as a 9space program, `build/$objtype/native/bin/ocamlopt`).
- `scripts/regen-configure.sh`: carries `configure.ac`'s changes into `configure`
  (the release's is Autoconf 2.71's; only the difference two runs of the host's
  autoconf make is applied).
- `tests/`: `prog/*.ml`, run by `run.sh` in the 9space guest, natively and as
  bytecode; `native.sh` runs the native ocamlopt (compile, link, run) in the guest.

## Build

    ./fetch.sh                                # the release archive -> ocaml/, patches on branch plan9
    scripts/build.sh host                     # OCaml 5.5.2 for Linux -> build/host/inst
    objtype=amd64 scripts/build.sh cross      # the cross compiler -> build/amd64/cross
    objtype=amd64 scripts/build.sh native     # ocamlopt as a 9space program -> build/amd64/native/bin
    objtype=amd64 tests/run.sh                # the test programs in the guest
    objtype=amd64 tests/native.sh             # the native ocamlopt in the guest: compile, link, run

## Use

Cross-compiling (the cross gcc on the PATH, for the link):

    PATH=$GCC_DIR/build/amd64/cross/bin:$PATH
    build/amd64/cross/bin/ocamlopt -o hello hello.ml
    build/amd64/cross/bin/ocamlopt -I +unix unix.cmxa -o prog prog.ml

Bytecode runs with the target's `ocamlrun` (`build/amd64/cross/bin/ocamlrun`, a 9space
program): `ocamlrun prog.byte` on 9space.

On 9space, ocamlopt itself runs (native): with toolchain/gcc's native gcc on the
PATH (`bind -a /amd64/gnu/bin /bin`), `build/amd64/native/bin/ocamlopt -nostdlib -I
build/amd64/cross/lib/ocaml -o hello hello.ml` compiles, links and runs a program on
9front; `-nostdlib -I` because the standard-library path baked in is the build
machine's.

## The port

- `configure.ac`: the targets `x86_64-*-plan9*`, `aarch64-*-plan9*`,
  `riscv64-*-plan9*` (system `plan9`: the code generators' generic ELF); no
  shared libraries, no natdynlink; threads are APE's libap (no flags; AX_PTHREAD
  would judge them by the build machine's conventions).
- `runtime/unix.c`: memory is reserved with `mmap(PROT_NONE)` and committed with
  `mprotect`, as on Cygwin: APE's `mmap` ignores `MAP_FIXED`, its `mprotect`
  sets page rights (segprot(2)).

What 9space itself gained for it (tree, toolchain/gcc, clang): see `NOTES.md`.
