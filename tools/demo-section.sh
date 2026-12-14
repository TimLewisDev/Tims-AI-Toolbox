#!/usr/bin/env bash
# demo-section.sh: builds a practice project for walking, by hand, the behaviour of a skill
# started for one section (it stops at its own end and records that it finished). It makes a small
# git repository, two copies of the demo plan, breakdown and status, and two empty exploration
# folders, then prints the commands that start each walk. It never starts Claude Code. Needs bash
# and git only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: demo-section.sh <folder>

Builds the practice project in <folder>, which must not exist or must be empty:
  repo/   a git repository on branch feature/demo with one commit
  feat/   the demo plan, breakdown and status, pointing at repo/
  feat2/  a second copy of the same
  fam/    an empty folder for the first exploration walk
  fam2/   an empty folder for the second exploration walk
then prints the commands to start each of the four walks.

Exit: 0 ok, 1 folder not empty, 2 usage or environment error.
EOF
}

die() { echo "demo-section.sh: $1" >&2; exit "${2:-1}"; }

if [ $# -eq 1 ] && [ "$1" = "-h" ]; then
	usage 2>&1
	exit 0
fi
if [ $# -ne 1 ]; then
	usage
	exit 2
fi

# An absolute path with forward slashes, as git bash on Windows can give it (pwd -W).
abs() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || die "cannot find the script folder" 2
fixtures="$here/fixtures/demo"
toolbox=$(abs "$here/..") || die "cannot find the toolbox folder" 2

for name in "Demo - Comprehensive Tech Plan.md" "Demo - Task Breakdown.md" "Demo - Task Status.md"; do
	[ -f "$fixtures/$name" ] || die "missing fixture: $fixtures/$name" 2
done
command -v git >/dev/null 2>&1 || die "git is not installed" 2

target=$1
if [ -e "$target" ]; then
	[ -d "$target" ] || die "$target is not empty"
	[ -z "$(ls -A "$target")" ] || die "$target is not empty"
fi
mkdir -p "$target" || die "cannot create $target" 2
dir=$(abs "$target") || die "cannot resolve $target" 2

mkdir -p "$dir/repo/src" "$dir/fam" "$dir/fam2" "$dir/feat" "$dir/feat2" || die "cannot build the folders" 2

echo "exit 0" >"$dir/repo/build.sh"
printf 'echo hi\n# DEBUG\n' >"$dir/repo/src/store.sh"
echo "echo hello" >"$dir/repo/src/greet.sh"
(
	cd "$dir/repo" || exit 2
	git init -q -b feature/demo 2>/dev/null || exit 2
	git add . 2>/dev/null
	git -c user.email=t@t -c user.name=t -c core.safecrlf=false commit -qm init 2>/dev/null
) || die "cannot build the git repository" 2

for f in feat feat2; do
	for src in "$fixtures"/*.md; do
		text=$(cat "$src"; printf x)
		text=${text%x}
		printf '%s' "${text//REPO/$dir/repo}" >"$dir/$f/$(basename "$src")"
	done
done

plugins="--plugin-dir $toolbox/plugins/core --plugin-dir $toolbox/plugins/engineering"

walk() {
	# $1 heading, $2 folder, $3 set or unset, $4 TT_SECTION value, $5 slash command, $6 expectation
	echo
	echo "$1"
	echo "  PowerShell:"
	echo "    cd \"$2\""
	if [ "$3" = set ]; then
		echo "    \$env:TT_SECTION='$4'; \$env:TT_SECTION_RUN='test'"
	else
		echo "    Remove-Item Env:TT_SECTION, Env:TT_SECTION_RUN -ErrorAction SilentlyContinue"
	fi
	echo "    claude $plugins"
	echo "  bash:"
	echo "    cd \"$2\""
	if [ "$3" = set ]; then
		echo "    export TT_SECTION=$4 TT_SECTION_RUN=test"
	else
		echo "    unset TT_SECTION TT_SECTION_RUN"
	fi
	echo "    claude $plugins"
	echo "  then in the session: $5"
	echo "  expect: $6"
}

echo "Practice project: $dir"

walk "Walk 1: exploration started for one section" "$dir/fam" set explore \
	"/tt-familiarise on any small topic; answer \"Yes, that's the focus\" when it asks to confirm" \
	"after the confirmation the skill says in one line what it finished and where the log is, then stops with no \"write it up now / write it up in a new session / stop here\" question; $dir/fam/.tt/section-finished.tsv holds one line: a number, explore, test, tt-familiarise (tab-separated)."

walk "Walk 2: the same exploration with no section set" "$dir/fam2" unset "" \
	"/tt-familiarise on any small topic; answer \"Yes, that's the focus\" when it asks to confirm" \
	"the \"write it up now / write it up in a new session / stop here\" question exactly as before, and no .tt/section-finished.tsv in that folder."

walk "Walk 3: build started for one section" "$dir/repo" set build \
	"/tt-execute \"$dir/feat/Demo - Task Status.md\" confirmed (carry the first unit through, answering its validation checklist)" \
	"when the first unit (Save settings) is done the skill reports it, names the second unit (See a greeting) as next, asks no \"Start WU2\" question and stops; $dir/feat/.tt/section-finished.tsv has a line ending build, test, tt-execute; the Task Status shows the first unit Done and the second Todo."

walk "Walk 4: the same build with no section set" "$dir/repo" unset "" \
	"/tt-execute \"$dir/feat2/Demo - Task Status.md\" confirmed (carry the first unit through)" \
	"after the first unit the skill asks \"Start WU2 / Continue in a new session / Not now\" as it does today, and no .tt note is written."
