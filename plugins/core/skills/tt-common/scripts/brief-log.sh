#!/usr/bin/env bash
# brief-log.sh: write a minimal, confirmed, quick-pace lite Focus Log from a
# signed-off plan or from a ticket, so tt-lite-brief can start from it without
# an exploration. Needs bash, awk, sed and git (for the repo's build hint).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
. "$here/plan-doc.sh"

usage() {
	cat >&2 <<'EOF'
usage: brief-log.sh <folder> <prefix> --from plan|ticket [--text <file>]
       brief-log.sh mini-plan <focus log> <out file>

Writes <folder>/.tt/<prefix> - Familiarisation/focus-log.md.
  plan    reads "<prefix> - Tech Plan.md", or the older "<prefix> - Comprehensive
          Tech Plan.md" (plan-doc.sh finds it; it must not be a draft)
  ticket  reads "<prefix> - Ticket.md", or the file named by --text when
          there is no such ticket (--text is allowed only with ticket)
An existing log is copied aside with keep-earlier.sh first.
Exit: 0 written (the log's path is printed), 1 the source is missing or the plan is a draft, 2 usage error.

mini-plan writes a one-step stand-in plan from a Focus Log's Acceptance and Seams, for the breakdown scripts.
Exit: 0 written (the path is printed), 1 the log has no Acceptance items, 2 usage error or no such log.
EOF
	exit 2
}

# ---- mini-plan: a one-step stand-in plan from a Focus Log ----------------------
mini_plan() {
	[ $# -eq 2 ] || usage
	local log=$1 out=$2
	[ -f "$log" ] || { echo "brief-log.sh: no such log: $log" >&2; exit 2; }
	local text title acc seams
	text=$(tr -d '\r' <"$log")
	# The text of a "- **<label>:**" field: its first line after the label, then
	# the lines up to the next line that starts "- **".
	field() {
		printf '%s\n' "$text" | awk -v lab="- **$1:**" '
			on && index($0, "- **") == 1 { exit }
			index($0, lab) == 1 { on = 1; print substr($0, length(lab) + 1); next }
			on { print }'
	}
	title=$(printf '%s\n' "$text" | awk '
		index($0, "- **Seed:**") == 1 { t = substr($0, 12); sub(/^[ \t]+/, "", t); gsub(/"/, "", t); print t; exit }')
	if [ -z "$title" ]; then
		title=$(printf '%s\n' "$text" | awk '/^# / { t = substr($0, 3); sub(/^Focus Log: /, "", t); print t; exit }')
	fi
	title=$(printf '%s' "$title" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//')

	acc=$(field Acceptance | awk '
		{ n = split($0, q, "\""); if (n >= 3) for (i = 2; i < n; i += 2) { found = 1; print q[i] } }
		END { if (!found) exit 3 }' || true)
	if [ -z "$acc" ]; then
		acc=$(field Acceptance | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//')
	fi
	acc=$(printf '%s\n' "$acc" | sed -E 's/^[[:space:]]*(\(proposed\) )?//; s/[[:space:]]+$//' | awk 'NF')
	[ -n "$acc" ] || { echo "brief-log.sh: the log has no Acceptance items: $log" >&2; exit 1; }

	seams=$(field Seams | awk -v title="$title" '
		{
			s = index($0, "`"); if (s == 0) next
			rest = substr($0, s + 1); e = index(rest, "`"); if (e == 0) next
			path = substr(rest, 1, e - 1); after = substr(rest, e + 1)
			if (path == "") next
			sub(/:[0-9]+(-[0-9]+)?$/, "", path)
			verb = "change"
			if (match(after, /^[ \t]*\((new|change|delete)\)/)) {
				v = substr(after, RSTART, RLENGTH); gsub(/[ \t()]/, "", v); verb = v
			}
			p = index(after, ": "); purpose = (p ? substr(after, p + 2) : "")
			gsub(/^[ \t]+|[ \t]+$/, "", purpose)
			if (purpose == "") purpose = title
			if (path in seen) next
			seen[path] = 1
			printf "%s\t%s\t%s\n", verb, path, purpose
		}')

	mkdir -p "$(dirname "$out")" || exit 2
	local absdir tmp
	absdir=$(cd "$(dirname "$out")" && pwd)
	tmp="$absdir/.$(basename "$out").$$"
	{
		printf '# %s: Mini Plan\n\n' "$title"
		printf -- '- **Status:** Signed off (written from the Focus Log %s) · **Revision:** 1\n\n' "$(basename "$log")"
		printf '## Scope / Non-Goals\n- None recorded: this stand-in was made from a Focus Log.\n\n'
		printf '## Implementation Plan\n\n### §1. %s\n**Files:**\n' "$title"
		if [ -n "$seams" ]; then
			printf '%s\n' "$seams" | awk -F'\t' '{ printf "- %s `%s`: %s\n", $1, $2, $3 }'
		else
			printf -- '- none known (Seams unknown)\n'
		fi
		printf '\n**Done when:**\n'
		printf '%s\n' "$acc" | sed 's/^/- /'
		printf '\n## Affected Files\n| File | Status | Area |\n|---|---|---|\n'
		if [ -n "$seams" ]; then
			printf '%s\n' "$seams" | awk -F'\t' -v t="$title" '{ printf "| `%s` | %s | %s |\n", $2, $1, t }'
		fi
	} >"$tmp" && mv "$tmp" "$absdir/$(basename "$out")" || { rm -f "$tmp"; echo "brief-log.sh: could not write $out" >&2; exit 2; }
	[ -n "$seams" ] || echo "brief-log.sh: no files known: the Seams are unknown" >&2
	printf '%s\n' "$absdir/$(basename "$out")"
	exit 0
}
if [ "${1:-}" = mini-plan ]; then shift; mini_plan "$@"; fi

folder=""; prefix=""; from=""; text=""
pos=0
while [ $# -gt 0 ]; do
	case "$1" in
		-h | --help) usage ;;
		--from) [ $# -ge 2 ] || usage; from=$2; shift 2 ;;
		--text) [ $# -ge 2 ] || usage; text=$2; shift 2 ;;
		-*) usage ;;
		*)
			pos=$((pos + 1))
			case $pos in 1) folder=$1 ;; 2) prefix=$1 ;; *) usage ;; esac
			shift ;;
	esac
done
[ "$pos" -eq 2 ] || usage
case "$from" in plan | ticket) ;; *) usage ;; esac
[ -z "$text" ] || [ "$from" = ticket ] || usage

folder_arg=$folder
folder=$(cd "$folder" 2>/dev/null && pwd) || { echo "brief-log.sh: no such folder: $folder_arg" >&2; exit 1; }

# One line: newlines and runs of white space become one space, quotes become '.
oneline() { tr '\n' ' ' | sed -E "s/[[:space:]]+/ /g; s/^ //; s/ \$//; s/\"/'/g"; }
# The same text cut to <n> characters.
cut_to() { local s=$1 n=$2; printf '%s' "${s:0:$n}"; }

# ---- the source ------------------------------------------------------------
if [ "$from" = plan ]; then
	plan_doc "$folder" "$prefix"; src=$REPLY
	[ -n "$src" ] || { echo "brief-log.sh: no plan: $folder/$prefix - Tech Plan.md" >&2; exit 1; }
	st=$(tr -d '\r' <"$src" | head -30 | grep -m1 'Status:' || true)
	case "$st" in *Draft*) echo "brief-log.sh: the plan is not signed off" >&2; exit 1 ;; esac
	source_word="the plan"
	case $src in *" - Comprehensive Tech Plan.md") suffix=" - Comprehensive Tech Plan"; titlesuffix=": Comprehensive Tech Plan" ;;
	*) suffix=" - Tech Plan"; titlesuffix=": Tech Plan" ;; esac
else
	src="$folder/$prefix - Ticket.md"
	if [ ! -f "$src" ]; then
		[ -n "$text" ] && [ -f "$text" ] || { echo "brief-log.sh: no ticket: $src" >&2; exit 1; }
		src=$text
	fi
	source_word="the ticket"; suffix=" - Ticket"; titlesuffix=": Ticket"
fi
rd() { tr -d '\r' <"$src"; }

# ---- title -----------------------------------------------------------------
title=$(rd | grep -m1 '^# ' || true)
if [ -n "$title" ]; then
	title=${title#\# }; title=${title%"$titlesuffix"}
else
	title=$(basename "$src" .md); title=${title%"$suffix"}
fi
title=$(printf '%s' "$title" | oneline)

# ---- wanted change, acceptance, seams ---------------------------------------
accept=""; seams=""
if [ "$from" = plan ]; then
	wanted=$(rd | awk '
		hit == 0 { i = index($0, "**Context.**"); if (i) { hit = 1; print substr($0, i + 12); next } else next }
		/^[ \t]*$/ { exit }
		{ print }' | oneline)
	[ -n "$wanted" ] || { echo "brief-log.sh: the plan has no \"**Context.**\" paragraph" >&2; exit 1; }

	items=$(bash "$here/donewhen.sh" "$src" | cut -f3) ||
		{ echo "brief-log.sh: the plan has no \"Done when\" items" >&2; exit 1; }
	while IFS= read -r it; do
		[ -n "$it" ] || continue
		it=$(printf '%s' "$it" | sed -E 's/[[:space:]]*\([[:space:]]*(((CD|CH|NB|WU|[RASCPT])[0-9]+[a-z]?|§[0-9]+[a-z]?)([,;][[:space:]]*|[[:space:]]+)?)+\)//g' | oneline)
		accept="$accept  - \"$it\""$'\n'
	done <<<"$items"

	seams=$(rd | awk '
		/^(```|~~~)/ { fence = !fence; next }
		fence { next }
		/^#+[ \t]+§[0-9]+[a-z]?\./ {
			t = $0; sub(/^#+[ \t]+§[0-9]+[a-z]?\.[ \t]*/, "", t); title = t; infiles = 0; next }
		/^#/ { title = ""; infiles = 0; next }
		title == "" { next }
		/^\*\*Files:?\*\*/ { infiles = 1; next }
		infiles && /^[ \t]*$/ { infiles = 0; next }
		infiles && /^\*\*/ { infiles = 0; next }
		infiles && /^[ \t]*[-*+] / {
			b = $0; sub(/^[ \t]*[-*+] /, "", b)
			gsub(/"/, "\047", b)
			s = index(b, "`")
			if (s == 0) { print "  - " title ": " b; next }
			rest = substr(b, s + 1); e = index(rest, "`")
			if (e == 0) { print "  - " title ": " b; next }
			path = substr(rest, 1, e - 1); after = substr(rest, e + 1)
			split(b, w, " "); verb = (w[1] == "new" || w[1] == "change" || w[1] == "delete") ? w[1] : "change"
			p = index(after, ": "); purpose = (p ? substr(after, p + 2) : "")
			gsub(/[ \t]+$/, "", purpose)
			line = "  - " title ": `" path "` (" verb ")"
			if (purpose != "") line = line ": " purpose
			print line
		}')
else
	body=$(rd | awk 'BEGIN { seen = 0 } seen == 0 && /^# / { seen = 1; next } { print }')
	if ! rd | grep -q '^# '; then body=$(rd); fi
	wanted=$(printf '%s\n' "$body" | oneline); wanted=$(cut_to "$wanted" 2000)

	ac=$(printf '%s\n' "$body" | awk '
		!on && /^#+[ \t]/ { if (tolower($0) ~ /acceptance/) on = 1; next }
		on && /^#+[ \t]/ { exit }
		on && /^[ \t]*[-*+] / { b = $0; sub(/^[ \t]*[-*+] /, "", b); print b }')
	if [ -n "$ac" ]; then
		while IFS= read -r it; do
			it=$(printf '%s' "$it" | oneline)
			[ -n "$it" ] && accept="$accept  - \"$it\""$'\n'
		done <<<"$ac"
	fi
	if [ -z "$accept" ]; then
		para=$(printf '%s\n' "$body" | awk '
			!go && /^[ \t]*$/ { next }
			/^[ \t]*$/ { exit }
			{ go = 1; print }' | oneline)
		accept="  - (proposed) \"$(cut_to "$para" 300)\""$'\n'
	fi
fi

# ---- build / check -----------------------------------------------------------
build="unknown"
repo=$(git rev-parse --show-toplevel 2>/dev/null || true)
if [ -n "$repo" ]; then
	for f in AGENTS.md CLAUDE.md README.md; do
		[ -f "$repo/$f" ] || continue
		l=$(tr -d '\r' <"$repo/$f" | grep -i -E 'build|compile|test' | grep -m1 '`' || true)
		[ -n "$l" ] || continue
		cmd=$(printf '%s' "$l" | sed -E 's/^[^`]*`([^`]+)`.*/\1/')
		build="(proposed) \`$cmd\` (from $f)"
		break
	done
fi

# ---- write -------------------------------------------------------------------
today=$(date +%F)
logdir="$folder/.tt/$prefix - Familiarisation"
log="$logdir/focus-log.md"
if [ -f "$log" ]; then
	bash "$here/keep-earlier.sh" "$folder" ".tt/$prefix - Familiarisation/focus-log.md" >&2
fi
mkdir -p "$logdir"

focus=${wanted%%. *}; focus=${focus%.}; focus=$(cut_to "$focus" 200)

tmp="$log.$$"
# The layout is fixed here rather than read from the engineer template: it is
# the set of lines tt-lite-brief reads. Source: tt-familiarise/templates/focus-log.md
# (the base header and the lite "Change facts" appendix).
{
	printf '# Focus Log: %s\n\n' "$title"
	printf -- '- **Seed:** "%s"\n' "$title"
	printf -- '- **Purpose:** change: "%s"\n' "$wanted"
	printf -- '- **Folder:** `%s` · **Prefix:** %s\n' "$folder" "$prefix"
	printf -- '- **Base:** working tree\n'
	printf -- '- **Mode:** lite\n'
	printf -- '- **Pace:** quick\n'
	printf -- '- **Status:** Focus confirmed %s\n' "$today"
	[ ! -f "$folder/$prefix - Familiarisation.md" ] || printf -- '- **Background:** %s - Familiarisation.md\n' "$prefix"
	printf '\n## Focus statement\n%s (confirmed %s)\n\n' "$focus" "$today"
	printf '## Change facts\n'
	printf -- '- **Wanted change:** "%s"\n' "$wanted"
	printf -- '- **Acceptance:**\n%s' "$accept"
	if [ -n "$seams" ]; then printf -- '- **Seams:**\n%s\n' "$seams"; else printf -- '- **Seams:** unknown\n'; fi
	printf -- '- **Precedents:** none\n'
	printf -- '- **Tool-managed files:** unknown\n'
	printf -- '- **Build / check:** %s\n' "$build"
	printf -- '- **Constraints:** none\n'
	printf -- '- **Open choices:** none\n'
	printf '\n## Topics\nNone: this log was written by brief-log.sh from %s, not by an exploration.\n' "$source_word"
} >"$tmp" && mv "$tmp" "$log" || { rm -f "$tmp"; echo "brief-log.sh: could not write $log" >&2; exit 1; }

printf '%s\n' "$log"
