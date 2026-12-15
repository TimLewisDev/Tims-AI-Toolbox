#!/usr/bin/env bash
# stages.sh: which stages a feature's workflow includes. Keeps a small profile in
# the feature folder and is the only writer of it. Needs bash and awk only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: stages.sh show [--tsv] <folder>
       stages.sh set <folder> <stage> on|off
       stages.sh check <folder>
       stages.sh skip-challenge [--check] <folder> <stage> [reason]

The profile is <folder>/.tt/workflow-stages.tsv: one "<stage><TAB>off" line per
stage left out; no file means every stage is included.

Stages (key, in workflow order):
  explore       Explore (Familiarisation)      can be left out
  debug         Debug                          can be left out
  plan          Plan                           can be left out; the Breakdown is a separate stage
  requirements  Requirements                   always included inside a plan
  scope         Scope & Constraints            can be left out
  approach      Approach                       can be left out
  design        Technical Design               always included inside a plan
  whole-plan    Whole plan challenge           can be left out
  signoff       Sign-off                       always included inside a plan
  breakdown     Task Breakdown                 can be left out
  build         Build                          can be left out
  review        Review                         can be left out
  merge         Merge                          can be left out

Any stage can be left out, or put back, at any time, except Requirements,
Technical Design and Sign-off, which stay on inside a plan. set refuses
those, or an unknown stage (exit 1; the reason on stderr).

skip-challenge closes a stage of the draft plan whose adversary challenge is
pending (explore, requirements, scope, approach, design, whole-plan) without
running it: its Stages row becomes "Closed (challenge skipped: <reason>)". Only
for the engineer's own choice. --check says whether it could (exit 0), changing
nothing; exit 1 with the reason when the challenge isn't pending.

show --tsv prints, per stage: key label level on locked why
  level: top, or plan for the planning stages (their parent is Plan)
  on: on or off (the planning stages are off while Plan is off); locked: 1 or 0; why: the reason if locked

Exit: 0 ok, 1 refused or findings, 2 usage error.
EOF
}

KEYS="explore debug plan requirements scope approach design whole-plan signoff breakdown build review merge"

# The lookups below set a global (LABEL, TITLE, LEVEL) rather than print, so the
# show loop starts no process.
label_of() {
	LABEL=""
	case $1 in
	explore) LABEL="Familiarisation" ;;
	debug) LABEL="Debug" ;;
	plan) LABEL="Plan" ;;
	requirements) LABEL="Requirements" ;;
	scope) LABEL="Scope & Constraints" ;;
	approach) LABEL="Approach" ;;
	design) LABEL="Technical Design" ;;
	whole-plan) LABEL="Whole plan" ;;
	signoff) LABEL="Sign-off" ;;
	breakdown) LABEL="Task Breakdown" ;;
	build) LABEL="Build" ;;
	review) LABEL="Review" ;;
	merge) LABEL="Merge" ;;
	esac
}
# the name shown to a person for a top-level row
title_of() { case $1 in explore) TITLE="Explore" ;; *) label_of "$1"; TITLE=$LABEL ;; esac; }
level_of() { case $1 in requirements | scope | approach | design | whole-plan | signoff) LEVEL=plan ;; *) LEVEL=top ;; esac; }
valid_key() { case " $KEYS " in *" $1 "*) return 0 ;; esac; return 1; }

cmd=${1:-}
[ $# -gt 0 ] && shift
tsv=0
# --tsv comes right after show; on any other command it is a positional argument, as it always was.
if [ "$cmd" = show ]; then
	while [ $# -gt 0 ]; do
		case $1 in
		--tsv)
			[ $tsv = 0 ] || { usage; exit 2; }
			tsv=1; shift ;;
		*) break ;;
		esac
	done
fi
CHECK=0
if [ "$cmd" = skip-challenge ] && [ "${1:-}" = --check ]; then CHECK=1; shift; fi
case $cmd in -h | --help) usage; exit 0 ;; show | check) [ $# -eq 1 ] || { usage; exit 2; } ;; set) [ $# -eq 3 ] || { usage; exit 2; } ;; skip-challenge) { [ $# -eq 2 ] || [ $# -eq 3 ]; } || { usage; exit 2; } ;; *) usage; exit 2 ;; esac
dir=$1; [ "${dir%/}" != "" ] && dir=${dir%/}
[ -d "$dir" ] || { echo "stages.sh: no such folder: $dir" >&2; exit 2; }
profile="$dir/.tt/workflow-stages.tsv"

# The profile, read once: OFF holds a tab-wrapped list of the stages left out.
OFF=""
if [ -f "$profile" ]; then
	while IFS= read -r l || [ -n "$l" ]; do
		l=${l%$'\r'}
		case $l in *$'\t'*) ;; *) continue ;; esac
		first=${l%%$'\t'*}
		rest=${l#*$'\t'}
		second=${rest%%$'\t'*}
		[ "$second" = off ] && OFF="$OFF"$'\t'"$first"$'\t'
	done <"$profile"
fi

# is_off <key>: the profile leaves the stage out
is_off() { case $OFF in *$'\t'"$1"$'\t'*) return 0 ;; esac; return 1; }


# the draft plan, if there is one (under its name, or the older "Comprehensive Tech Plan";
# a "Tech Plan" that is the old short summary has no Status line and is passed over)
draft=""
for f in "$dir"/*" - Tech Plan.md" "$dir"/*" - Comprehensive Tech Plan.md"; do
	[ -f "$f" ] || continue
	while IFS= read -r l || [ -n "$l" ]; do
		l=${l%$'\r'}
		case $l in
		*Status:*)
			case $l in *Draft*) draft=$f ;; esac
			break ;;
		esac
	done <"$f"
	[ -n "$draft" ] && break
done

# the draft plan's Stages table, read once
ST_N=0
if [ -n "$draft" ]; then
	on=0
	while IFS= read -r l || [ -n "$l" ]; do
		l=${l%$'\r'}
		case $l in
		'**Stages**'*) on=1; continue ;;
		'|'*)
			[ $on = 1 ] || continue
			rest=${l#'|'}
			s=${rest%%'|'*}
			t=""
			case $rest in *'|'*) r2=${rest#*'|'}; t=${r2%%'|'*} ;; esac
			s=${s#"${s%%[! ]*}"}; s=${s%"${s##*[! ]}"}
			t=${t#"${t%%[! ]*}"}; t=${t%"${t##*[! ]}"}
			ST_LABEL[$ST_N]=$s
			ST_STATUS[$ST_N]=$t
			ST_N=$((ST_N + 1)) ;;
		'') ;;
		*) [ $on = 1 ] && break ;;
		esac
	done <"$draft"
fi

# row_status <stage name>: sets ROWST to the Status cell of that Stages row in the draft plan
row_status() {
	local i=0
	ROWST=""
	while [ $i -lt $ST_N ]; do
		if [ "${ST_LABEL[$i]}" = "$1" ]; then ROWST=${ST_STATUS[$i]}; return 0; fi
		i=$((i + 1))
	done
}

plan_off() { is_off plan; }

# lock_of <key>: sets WHY to the reason the stage cannot change now; empty when it can
lock_of() {
	WHY=""
	case $1 in
	requirements | design | signoff) WHY="Always included: the breakdown depends on what this stage writes." ;;
	esac
}

# effective <key>: sets EFF to on or off as the workflow will treat it
effective() {
	case $1 in
	requirements | scope | approach | design | whole-plan | signoff) plan_off && { EFF=off; return; } ;;
	esac
	case $1 in requirements | design | signoff) EFF=on; return ;; esac
	if is_off "$1"; then EFF=off; else EFF=on; fi
}

case $cmd in
show)
	for k in $KEYS; do
		lock_of "$k"; title_of "$k"; level_of "$k"; effective "$k"
		lock=0; [ -n "$WHY" ] && lock=1
		if [ "$tsv" = 1 ]; then
			printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$k" "$TITLE" "$LEVEL" "$EFF" "$lock" "$WHY"
		else
			mark="[x]"; [ "$EFF" = off ] && mark="[ ]"
			ind=""; [ "$LEVEL" = plan ] && ind="    "
			printf '%s%s %s%s\n' "$ind" "$mark" "$TITLE" "${WHY:+  ($WHY)}"
		fi
	done ;;
check)
	bad=0
	if [ -f "$profile" ]; then
		while IFS=$'\t' read -r k v; do
			k=${k%$'\r'}; v=${v%$'\r'}
			[ -n "$k" ] || continue
			if ! valid_key "$k"; then echo "unknown stage: $k"; bad=1; continue; fi
			case $v in on | off) ;; *) echo "$k: value must be on or off, not '$v'"; bad=1; continue ;; esac
			case $k in
			requirements | design | signoff) [ "$v" = off ] && { echo "$k cannot be left out"; bad=1; } ;;
			esac
		done <"$profile"
	fi
	[ $bad = 0 ] && echo "ok" || exit 1 ;;
set)
	k=$2; want=$3
	valid_key "$k" || { echo "stages.sh: unknown stage: $k" >&2; exit 1; }
	case $want in on | off) ;; *) usage; exit 2 ;; esac
	effective "$k"; cur=$EFF
	if [ "$cur" = "$want" ]; then echo "$k is already $want"; exit 0; fi
	lock_of "$k"; why=$WHY
	if [ -n "$why" ]; then echo "stages.sh: cannot turn $k $want: $why" >&2; exit 1; fi

	mkdir -p "$dir/.tt" || exit 1
	tmp="$profile.tmp.$$"
	{
		[ -f "$profile" ] && awk -F'\t' -v a="$k" '{ sub(/\r$/, "") } NF && $1 != a { print }' "$profile"
		if [ "$want" = off ]; then
			printf '%s\toff\n' "$k"
		fi
	} >"$tmp"
	if [ -s "$tmp" ]; then mv "$tmp" "$profile"; else rm -f "$tmp" "$profile"; fi

	# keep the draft plan's Stages table in step (only the rows that can be left out)
	rowname=""
	case $k in explore | scope | approach | whole-plan) label_of "$k"; rowname=$LABEL ;; esac
	if [ -n "$rowname" ] && [ -n "$draft" ]; then
		if [ "$want" = off ]; then from="Not started"; to="Skipped: not selected"; else from="Skipped: not selected"; to="Not started"; fi
		tmp="$draft.tmp.$$"
		# Some awks drop the CR on reading, so note once whether the file is CRLF.
		crlf=0; [ "$(tr -cd '\r' <"$draft" | wc -c | tr -d ' ')" -gt 0 ] && crlf=1
		awk -F'|' -v OFS='|' -v want="$rowname" -v from="$from" -v to="$to" -v on_="$want" -v cr="$crlf" '
			{ sub(/\r$/, "") }
			/^\*\*Stages\*\*/ { on = 1 }
			on && /^\|/ {
				s = $2; t = $3; gsub(/^ +| +$/, "", s); gsub(/^ +| +$/, "", t)
				if (s == want && (t == from || (on_ == "on" && t ~ /^Skipped/))) $3 = " " to " "
			}
			on && NF && !/^\|/ && !/^\*\*Stages\*\*/ { on = 0 }
			{ print $0 (cr ? "\r" : "") }' "$draft" >"$tmp" && cat "$tmp" >"$draft"
		rm -f "$tmp"
	fi
	echo "$k is now $want" ;;
skip-challenge)
	# Close a stage whose adversary challenge is pending without running it, on the engineer's say-so:
	# its Stages row becomes "Closed (challenge skipped: <reason>)", as tt-adversarial-plan records it.
	k=$2
	reason=$(printf '%s' "${3:-skipped by the engineer}" | tr -d '|\r\n')
	case $k in
	explore | requirements | scope | approach | design | whole-plan) ;;
	*) echo "stages.sh: $k has no challenge to skip" >&2; exit 1 ;;
	esac
	[ -n "$draft" ] || { echo "stages.sh: there is no draft plan: only a plan being drafted has challenges" >&2; exit 1; }
	label_of "$k"; rowname=$LABEL
	row_status "$rowname"
	[ "$ROWST" = "Challenge pending" ] || { echo "stages.sh: the challenge of $rowname is not pending (its row says: ${ROWST:-no such row})" >&2; exit 1; }
	if [ $CHECK = 1 ]; then echo "ok"; exit 0; fi
	tmp="$draft.tmp.$$"
	crlf=0; [ "$(tr -cd '\r' <"$draft" | wc -c | tr -d ' ')" -gt 0 ] && crlf=1
	awk -F'|' -v OFS='|' -v want="$rowname" -v to="Closed (challenge skipped: $reason)" -v cr="$crlf" '
		{ sub(/\r$/, "") }
		/^\*\*Stages\*\*/ { on = 1 }
		on && /^\|/ {
			s = $2; t = $3; gsub(/^ +| +$/, "", s); gsub(/^ +| +$/, "", t)
			if (s == want && t == "Challenge pending") $3 = " " to " "
		}
		on && NF && !/^\|/ && !/^\*\*Stages\*\*/ { on = 0 }
		{ print $0 (cr ? "\r" : "") }' "$draft" >"$tmp" && cat "$tmp" >"$draft"
	rm -f "$tmp"
	echo "$k: challenge skipped" ;;
esac
