#!/usr/bin/env bash
# section.sh: lets a skill started for one section of a feature stop at its own end.
# A skill started for a single section asks `stops`; if it stops, it records `done` when its own
# work is finished, so whoever started it can tell later which skills have finished. The caller
# sets two environment variables, TT_SECTION and TT_SECTION_RUN. This script knows nothing about
# the program that sets them. Needs bash only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: section.sh mode
       section.sh stops
       section.sh done <folder> <skill>
       section.sh finished <folder>

mode prints the value of TT_SECTION, or nothing when it is unset or empty.

stops prints nothing. It exits 0 when the skill was started for one section (TT_SECTION is set,
non-empty and not "quick") and so must stop at its own end, and 1 otherwise.

done records that <skill> finished: when stops would exit 1 it does nothing and exits 0;
otherwise it appends one line to <folder>/.tt/section-finished.tsv:
  <epoch seconds> <TAB> <TT_SECTION> <TAB> <TT_SECTION_RUN> <TAB> <skill>

finished prints <folder>/.tt/section-finished.tsv as it is, or nothing when it is not there.

Variables:
  TT_SECTION      a section key (explore debug plan breakdown build review merge) or quick;
                  any non-empty value other than quick counts as a section
  TT_SECTION_RUN  an opaque run id chosen by the caller

Exit: 0 ok, 1 not started for a section (stops), 2 usage or environment error.
EOF
}

die() { echo "section.sh: $1" >&2; exit "${2:-1}"; }

cmd=${1:-}
[ $# -gt 0 ] && shift

# one-line text: no tabs or line breaks
oneline() { printf '%s' "$1" | tr '\t\r\n' '   '; }

# is_section: true when this skill was started for one section
is_section() {
	local s=${TT_SECTION:-}
	[ -n "$s" ] && [ "$s" != quick ]
}

case $cmd in
-h | --help) usage; exit 0 ;;
mode)
	[ $# -eq 0 ] || { usage; exit 2; }
	[ -z "${TT_SECTION:-}" ] || printf '%s\n' "$TT_SECTION"
	exit 0 ;;
stops)
	[ $# -eq 0 ] || { usage; exit 2; }
	if is_section; then exit 0; fi
	exit 1 ;;
done)
	[ $# -eq 2 ] || { usage; exit 2; }
	is_section || exit 0
	dir=${1%/}; [ -n "$dir" ] || dir=/
	[ -d "$dir" ] || die "no such folder: $dir" 2
	mkdir -p "$dir/.tt" 2>/dev/null || die "can't write $dir/.tt" 2
	file="$dir/.tt/section-finished.tsv"
	printf '%s\t%s\t%s\t%s\n' "$(date +%s)" "$(oneline "${TT_SECTION:-}")" "$(oneline "${TT_SECTION_RUN:-}")" "$(oneline "$2")" >>"$file" \
		|| die "can't write $file" 2
	exit 0 ;;
finished)
	[ $# -eq 1 ] || { usage; exit 2; }
	dir=${1%/}; [ -n "$dir" ] || dir=/
	file="$dir/.tt/section-finished.tsv"
	[ -f "$file" ] && cat "$file"
	exit 0 ;;
*) usage; exit 2 ;;
esac
