#!/usr/bin/env bash
# plan-doc.sh: finds a feature's plan. Needs bash only; reads, writes nothing.
#
# The plan is "<Prefix> - Tech Plan.md". A folder written before the rename holds
# "<Prefix> - Comprehensive Tech Plan.md" instead and, once signed off, a short
# summary under the new name. That summary has a "**Mirrors revision:**" line in
# its header and is never the plan, so the old name is used when it is there.
#
#   plan-doc.sh <folder> <prefix>   prints the plan's path
#   . plan-doc.sh                   (sourced by the other scripts, so no process is
#                                   started) defines plan_doc and plan_summary

usage() {
	cat >&2 <<'EOF'
usage: plan-doc.sh <folder> <prefix>

Prints the path of the feature's plan: "<prefix> - Tech Plan.md", or the older
"<prefix> - Comprehensive Tech Plan.md" in a folder written before the rename
(where "<prefix> - Tech Plan.md", if there is one, is the old short summary).

Exit: 0 found (the path is printed), 1 the feature has no plan, 2 usage error.
EOF
}

# plan_summary <file>: true when the file is the old short summary of a plan (a
# "**Mirrors revision:**" line in its first 40 lines)
plan_summary() {
	local l n=0
	while IFS= read -r l || [ -n "$l" ]; do
		case $l in *'**Mirrors revision:**'*) return 0 ;; esac
		n=$((n + 1))
		[ "$n" -ge 40 ] && break
	done <"$1"
	return 1
}

# plan_doc <folder> <prefix>: sets REPLY to the plan's path, or to "" when there is none
plan_doc() {
	local new="$1/$2 - Tech Plan.md" old="$1/$2 - Comprehensive Tech Plan.md"
	REPLY=""
	if [ -f "$new" ] && ! plan_summary "$new"; then
		REPLY=$new
	elif [ -f "$old" ]; then
		REPLY=$old
	fi
	return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	case ${1:-} in -h | --help) usage; exit 0 ;; esac
	[ $# -eq 2 ] || { usage; exit 2; }
	d=$1; [ "${d%/}" != "" ] && d=${d%/}
	[ -d "$d" ] || { echo "plan-doc.sh: no such folder: $d" >&2; exit 2; }
	plan_doc "$d" "$2"
	[ -n "$REPLY" ] || exit 1
	printf '%s\n' "$REPLY"
fi
