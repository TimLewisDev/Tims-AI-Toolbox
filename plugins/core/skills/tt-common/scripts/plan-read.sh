#!/usr/bin/env bash
# plan-read.sh: read or move the revision a breakdown's "plan read:" line, or a
# progress document's "Brief read:" line, says its work was last checked against.
set -eu

usage() {
	cat >&2 <<'EOF'
usage: plan-read.sh set <document> <revision> [--date <YYYY-MM-DD>]
       plan-read.sh get <document>

Works on the first line, in the document's first 25 lines, that matches
"plan read:" or "Brief read:" (any case of the first letter). Two forms:
  - a breakdown's header: (plan read: revision 1, 2026-10-01)
  - a lite progress document's: Brief read: revision 1, 2026-12-02
The revision is the number after "revision " on that line.

get  prints the revision number alone. Exit 0; exit 1 with a message when no
     such line is in the window, or the line has no "revision <number>".
set  moves the line to "revision <revision>, <date>": --date defaults to
     today. The rest of the line (parentheses, link text, bold markers) is
     kept. Exit 1 with a message when there is no line, as for get. When the
     line already holds the revision, nothing is written, not even the date.
     Prints one line saying what it did.

Only that one line of the document changes. Line endings are kept, and the
write is atomic (a temp file in the document's folder, then a move).

Exit: 0 done, 1 no line or no revision found, 2 usage error.
EOF
	exit 2
}

die() { echo "plan-read.sh: $*" >&2; exit 2; }

case "${1:-}" in -h | --help) usage ;; esac
[ $# -ge 2 ] || usage
cmd=$1; doc=$2; shift 2

rev=""; date=""
case $cmd in
	get) [ $# -eq 0 ] || usage ;;
	set)
		[ $# -ge 1 ] || usage
		rev=$1; shift
		while [ $# -gt 0 ]; do
			case "$1" in
				--date) [ $# -ge 2 ] || usage; date=$2; shift 2 ;;
				*) usage ;;
			esac
		done
		case $rev in '' | *[!0-9]*) die "not a revision: $rev" ;; esac
		if [ -z "$date" ]; then
			date=$(date '+%Y-%m-%d')
		else
			printf '%s\n' "$date" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || die "not a date (YYYY-MM-DD): $date"
		fi ;;
	*) usage ;;
esac
[ -f "$doc" ] || die "no such file: $doc"

pat='([Pp]lan|[Bb]rief) read:'

# The first line in the first 25 that names a read revision.
lineno=$(head -n 25 "$doc" | tr -d '\r' | grep -nE -m 1 "$pat" | cut -d: -f1 || true)
if [ -z "$lineno" ]; then
	echo "plan-read.sh: no \"plan read:\" or \"Brief read:\" line in the first 25 lines of $doc" >&2
	exit 1
fi
line=$(sed -n "${lineno}p" "$doc" | tr -d '\r')
old=$(printf '%s\n' "$line" | grep -oE "$pat"'[^0-9]*revision [0-9]+' | head -n 1 | grep -oE '[0-9]+$' || true)
if [ -z "$old" ]; then
	echo "plan-read.sh: line $lineno of $doc has no \"revision <number>\"" >&2
	exit 1
fi

if [ "$cmd" = get ]; then
	printf '%s\n' "$old"
	exit 0
fi

if [ "$old" = "$rev" ]; then
	echo "plan read: revision $rev unchanged"
	exit 0
fi

crlf=0
[ "$(head -c 4096 "$doc" | tr -dc '\r' | wc -c)" -gt 0 ] && crlf=1
dir=$(dirname "$doc")
t1=$(mktemp "$dir/.plan-read.XXXXXX")
trap 'rm -f "$t1"' EXIT
tr -d '\r' <"$doc" | sed -E "${lineno}s/(${pat}[^0-9]*)revision [0-9]+(, [0-9]{4}-[0-9]{2}-[0-9]{2})?/\\1revision ${rev}, ${date}/" >"$t1"
if [ "$crlf" = 1 ]; then
	t2=$(mktemp "$dir/.plan-read.XXXXXX")
	trap 'rm -f "$t1" "$t2"' EXIT
	sed 's/$/\r/' "$t1" >"$t2"
	mv "$t2" "$doc"
else
	mv "$t1" "$doc"
fi
echo "plan read: revision $old -> $rev"
