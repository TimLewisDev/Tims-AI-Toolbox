#!/usr/bin/env bash
# keep-earlier.sh: copy files that are about to be written over into a dated
# earlier-versions folder in the feature folder. Never moves or deletes the
# original. Needs bash only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: keep-earlier.sh <folder> <path>...

Copies each existing file, with cp -p, to
  <folder>/.tt/<prefix> - Earlier versions/<stamp>/<path with "/" written "__">
and prints each destination on its own line. The original stays where it is.

A <path> is relative to <folder> (for example
".tt/<prefix> - Familiarisation/focus-log.md" or "<prefix> - Familiarisation.md"),
or the same path with <folder>/ in front. A path outside <folder>, or with a
".." component, is refused before anything is copied.

<prefix> is the text before the last " - " in the file's name (for a file in a
".tt/<name>/" folder, in the folder's name). A name with no " - " is skipped
with a line on stderr. A path that does not exist, or is not a regular file, is
skipped silently. One <stamp> (YYYY-MM-DD-HHMMSS) is used for the whole call; a
folder that already exists is never reused, so a second call in the same second
gets <stamp>-2.

Exit: 0 copied or nothing to copy, 1 a copy failed, 2 usage error.
EOF
}

case ${1:-} in -h | --help) usage; exit 0 ;; esac
[ $# -ge 2 ] || { usage; exit 2; }

folder=$1; shift
[ "${folder%/}" != "" ] && folder=${folder%/}
[ -d "$folder" ] || { echo "keep-earlier.sh: no such folder: $folder" >&2; exit 2; }

# Work out every relative path first, textually, so a bad argument stops the
# call before anything is copied.
rels=()
for arg in "$@"; do
	rel=$arg
	case $rel in "$folder"/*) rel=${rel#"$folder"/} ;; esac
	case $rel in
	/* | [A-Za-z]:*) echo "keep-earlier.sh: not inside $folder: $arg" >&2; exit 2 ;;
	esac
	case "/$rel/" in
	*/../*) echo "keep-earlier.sh: not inside $folder: $arg" >&2; exit 2 ;;
	esac
	rels+=("$rel")
done

stamp=$(date +%Y-%m-%d-%H%M%S)
nclaimed=0
claimed_prefix=()
claimed_dest=()

for rel in "${rels[@]}"; do
	# the folder's own name for a file inside .tt/<folder>/, else the file's name
	name=${rel##*/}
	case $rel in
	.tt/*/*) name=${rel#.tt/}; name=${name%%/*} ;;
	esac
	prefix=${name% - *}
	if [ "$prefix" = "$name" ]; then
		echo "keep-earlier.sh: no prefix in $name; skipped: $rel" >&2
		continue
	fi

	[ -f "$folder/$rel" ] || continue

	# the destination folder for this prefix, claimed the first time it is needed
	dest=""
	i=0
	while [ "$i" -lt "$nclaimed" ]; do
		if [ "${claimed_prefix[$i]}" = "$prefix" ]; then dest=${claimed_dest[$i]}; break; fi
		i=$((i + 1))
	done
	if [ -z "$dest" ]; then
		base="$folder/.tt/$prefix - Earlier versions"
		mkdir -p "$base" || { echo "keep-earlier.sh: cannot create $base" >&2; exit 1; }
		dest="$base/$stamp"; n=1
		until mkdir "$dest" 2>/dev/null; do
			n=$((n + 1))
			[ "$n" -le 99 ] || { echo "keep-earlier.sh: no free folder under $base" >&2; exit 1; }
			dest="$base/$stamp-$n"
		done
		claimed_prefix[$nclaimed]=$prefix
		claimed_dest[$nclaimed]=$dest
		nclaimed=$((nclaimed + 1))
	fi

	copyname=${rel//\//__}
	if cp -p -- "$folder/$rel" "$dest/$copyname"; then
		echo "$dest/$copyname"
	else
		echo "keep-earlier.sh: could not copy $rel" >&2
		exit 1
	fi
done

exit 0
