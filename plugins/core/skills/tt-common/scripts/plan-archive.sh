#!/usr/bin/env bash
# plan-archive.sh: puts a feature's superseded plan set aside so a new plan can
# be started under the same name. Everything is moved (never deleted) into
# <folder>/.tt/<prefix> - Earlier versions/<stamp>/, with a manifest and a copy
# of the profile's plan-stage rows. Needs bash only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: plan-archive.sh <folder> <prefix> [--dry-run]

Moves the plan set of the feature in <folder> named <prefix> into
<folder>/.tt/<prefix> - Earlier versions/<stamp>/, where <stamp> is the local
time as YYYY-MM-DD-HHMMSS (-2, -3 and so on are added when that folder already
exists, so nothing is ever overwritten). The moved items, where they exist:
  documents: Tech Plan, Comprehensive Tech Plan (an older plan's name), Tech
             Proposals, Challenges, Future Iterations, Task Breakdown, Task
             Status, Lite Brief
  folders in .tt: <prefix> - Plan, - Task Breakdown, - Questions,
             - Task Status, - Review
  the file .tt/break (the recorded wait at a break)
The Ticket, the Familiarisation document and any Debug Report or Debug Log stay.

MANIFEST.tsv in the archive lists each moved item as "<name><TAB>file|folder".
The profile's plan-stage lines are copied to workflow-stages.tsv there, and
each of those stages that was off is turned back on through stages.sh (the only
writer of the profile). A row stages.sh refuses is left as it was and
reported; the exit code stays 0. If a move fails, everything already moved is
put back and nothing is changed.

--dry-run prints one "<name><TAB>file|folder" line per item and changes nothing.
On success the archive folder's path is printed.

Refuses (exit 1) when the feature has neither a plan (plan-doc.sh) nor a
"<prefix> - Lite Brief.md" in <folder>.

Exit: 0 ok, 1 refused or failed, 2 usage error.
EOF
}

here=${0%[/\\]*}
[ "$here" = "$0" ] && here=.

folder=""
prefix=""
have_prefix=0
dry=0
npos=0
for a in "$@"; do
	case $a in
	-h | --help) usage; exit 0 ;;
	--dry-run) dry=1 ;;
	-*) usage; exit 2 ;;
	*)
		npos=$((npos + 1))
		case $npos in
		1) folder=$a ;;
		2) prefix=$a; have_prefix=1 ;;
		*) usage; exit 2 ;;
		esac ;;
	esac
done
[ "$npos" -eq 2 ] && [ "$have_prefix" = 1 ] && [ -n "$prefix" ] && [ -n "$folder" ] || { usage; exit 2; }
[ "${folder%/}" != "" ] && folder=${folder%/}
[ -d "$folder" ] || { echo "plan-archive.sh: no such folder: $folder" >&2; exit 2; }

. "$here/plan-doc.sh"
plan_doc "$folder" "$prefix"
if [ -z "$REPLY" ] && [ ! -f "$folder/$prefix - Lite Brief.md" ]; then
	echo "plan-archive.sh: nothing to archive: no plan or Lite Brief named \"$prefix\" in $folder" >&2
	exit 1
fi

# The items to move, as parallel arrays: source path, name in the archive, kind.
SRC=()
NAME=()
KIND=()
add() {
	SRC+=("$1")
	NAME+=("$2")
	KIND+=("$3")
}
for d in "Tech Plan" "Comprehensive Tech Plan" "Tech Proposals" "Challenges" "Future Iterations" "Task Breakdown" "Task Status" "Lite Brief"; do
	[ -f "$folder/$prefix - $d.md" ] && add "$folder/$prefix - $d.md" "$prefix - $d.md" file
done
for d in "Plan" "Task Breakdown" "Questions" "Task Status" "Review"; do
	[ -d "$folder/.tt/$prefix - $d" ] && add "$folder/.tt/$prefix - $d" "$prefix - $d" folder
done
[ -f "$folder/.tt/break" ] && add "$folder/.tt/break" "break" file

if [ "$dry" = 1 ]; then
	i=0
	while [ "$i" -lt "${#SRC[@]}" ]; do
		printf '%s\t%s\n' "${NAME[$i]}" "${KIND[$i]}"
		i=$((i + 1))
	done
	exit 0
fi

# Claim the archive folder. mkdir without -p on the stamp folder, so an
# existing one is never reused.
stamp=$(date +%Y-%m-%d-%H%M%S)
base="$folder/.tt/$prefix - Earlier versions"
mkdir -p "$base" || { echo "plan-archive.sh: cannot create $base" >&2; exit 1; }
arch="$base/$stamp"
n=1
until mkdir "$arch" 2>/dev/null; do
	n=$((n + 1))
	[ "$n" -le 99 ] || { echo "plan-archive.sh: no free archive folder under $base" >&2; exit 1; }
	arch="$base/$stamp-$n"
done
stamp=${arch##*/}

# undo <count>: put back the first <count> moved items, last first, and remove
# what this run wrote and claimed.
undo() {
	rm -f "$arch/workflow-stages.tsv" "$arch/MANIFEST.tsv"
	j=$1
	while [ "$j" -gt 0 ]; do
		j=$((j - 1))
		mv -- "$arch/${NAME[$j]}" "${SRC[$j]}"
	done
	rmdir "$arch" "$base" 2>/dev/null
}

i=0
while [ "$i" -lt "${#SRC[@]}" ]; do
	if ! mv -- "${SRC[$i]}" "$arch/${NAME[$i]}"; then
		undo "$i"
		echo "plan-archive.sh: could not move ${NAME[$i]}; nothing was changed" >&2
		exit 1
	fi
	i=$((i + 1))
done

# The profile's plan-stage lines, copied unchanged.
profile="$folder/.tt/workflow-stages.tsv"
if [ -f "$profile" ]; then
	cfail=0
	while IFS= read -r l || [ -n "$l" ]; do
		l=${l%$'\r'}
		case ${l%%$'\t'*} in
		plan | breakdown | requirements | scope | approach | design | whole-plan | signoff)
			printf '%s\n' "$l" >>"$arch/workflow-stages.tsv" || cfail=1
			;;
		esac
	done <"$profile"
	if [ "$cfail" = 1 ]; then
		undo "${#SRC[@]}"
		echo "plan-archive.sh: could not write the profile copy; nothing was changed" >&2
		exit 1
	fi
fi

# The manifest: the same lines --dry-run prints.
i=0
ok=1
while [ "$i" -lt "${#SRC[@]}" ]; do
	printf '%s\t%s\n' "${NAME[$i]}" "${KIND[$i]}" >>"$arch/MANIFEST.tsv" || ok=0
	i=$((i + 1))
done
if [ "$ok" = 0 ]; then
	undo "${#SRC[@]}"
	echo "plan-archive.sh: could not write the manifest; nothing was changed" >&2
	exit 1
fi

# Restore the profile through stages.sh. plan goes first: while it is off,
# stages.sh treats the other planning rows as off.
if [ -f "$arch/workflow-stages.tsv" ]; then
	for key in plan breakdown scope approach whole-plan requirements design signoff; do
		off=0
		while IFS= read -r l || [ -n "$l" ]; do
			l=${l%$'\r'}
			case $l in
			"$key"$'\t'*)
				rest=${l#*$'\t'}
				[ "${rest%%$'\t'*}" = off ] && off=1
				;;
			esac
		done <"$arch/workflow-stages.tsv"
		[ "$off" = 1 ] || continue
		if ! err=$(bash "$here/stages.sh" set "$folder" "$key" on 2>&1 >/dev/null); then
			[ -n "$err" ] && printf '%s\n' "$err" >&2
			echo "plan-archive.sh: profile row $key left as it was" >&2
		fi
	done
fi

# Best effort and silent; the qualifier is the claimed folder's name.
bash "$here/tt-event.sh" emit plan.archived --prefix "$prefix" --folder "$folder" --qualifier "$stamp" >/dev/null 2>&1 || true

printf '%s\n' "$arch"
exit 0
