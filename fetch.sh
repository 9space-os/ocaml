#!/bin/bash
# Download the sources of the tools (sources.txt) to dl/, check them against
# sha256.txt (they publish no signatures; the sum is GitHub's digest of the
# release asset), unpack each to its directory and make that a repository of its
# own: the release as the commit tagged with its version, the port on the branch
# plan9 from patches/$name (git am).  scripts/patches.sh writes the patches back
# after a commit there.  The version is the release's VERSION file, else the
# (version ...) of dune-project, else AC_INIT in configure.ac.  A directory is
# left as it is if it exists.
# usage: ./fetch.sh
set -e
cd "$(dirname "$0")"
mkdir -p dl
git config user.email >/dev/null 2>&1 || export GIT_COMMITTER_NAME=${GIT_COMMITTER_NAME:-9space} GIT_COMMITTER_EMAIL=${GIT_COMMITTER_EMAIL:-9space@localhost}
while IFS=$'\t' read -r name url; do
	case $name in ''|\#*) continue ;; esac
	f=dl/$(basename "$url")
	[ -s "$f" ] || curl -fL -o "$f" "$url"
	grep " $f\$" sha256.txt | sha256sum -c --quiet ||
		{ echo "fetch: $f: not the sha256 of sha256.txt" >&2; exit 1; }
	[ -d "$name" ] && { echo "fetch: $name/ is there, left as it is"; continue; }
	mkdir "$name.tmp"
	tar -xf "$f" -C "$name.tmp" --strip-components=1
	ver=
	[ -f "$name.tmp/VERSION" ] && ver=$(head -1 "$name.tmp/VERSION")
	[ -n "$ver" ] || ver=$(sed -n 's/^(version \([^)]*\)).*/\1/p' "$name.tmp/dune-project" | head -1)
	[ -n "$ver" ] || ver=$(sed -n 's/^AC_INIT(\[[^]]*\],\[\([^]]*\)\]).*/\1/p' "$name.tmp/configure.ac" | head -1)
	[ -n "$ver" ] || { echo "fetch: $name: no version (VERSION, dune-project, configure.ac)" >&2; exit 1; }
	(cd "$name.tmp" && git init -q -b release && git add -A &&
	 git -c user.name=release -c user.email=release@localhost commit -qm "$ver (the release archive)" &&
	 git tag "$ver" && git switch -q -c plan9 &&
	 { ! ls ../patches/$name/*.patch >/dev/null 2>&1 || git am -q ../patches/$name/*.patch; })
	mv "$name.tmp" "$name"
	echo "fetch: $name/: $ver, branch plan9 with $(ls patches/$name/*.patch 2>/dev/null | wc -l) patches"
done < sources.txt
