#!/usr/bin/env bash
# coder-mode.sh: how the coder that builds a feature behaves, set by the program that started the
# session through two environment variables. This script knows nothing of that program. Needs bash only.
set -u

usage() {
	cat >&2 <<'EOF'
usage: coder-mode.sh verify
       coder-mode.sh critics
       coder-mode.sh unit-pause [--engineer-pending N] [--agent-failed N] [--files N] [--scope-flag 0|1] [--max-files N]

verify   prints how the engineer verifies a work unit: per-unit (stop after every unit for the
         engineer's checks), off (agent checks only, then carry on) or agent (the agent decides
         per unit, see unit-pause). Read from TT_VERIFY; unset or anything else prints per-unit.
critics  prints what happens with the critic agents' findings: none (no critics run), auto (the
         coder applies them), choose (the engineer chooses) or end (reviewed once the build is
         finished). Read from TT_CRITICS; unset or anything else prints none.
unit-pause  for verify=agent: prints "go" or "pause: <reason>" from facts the skill gathered.
         Pauses when any engineer check is pending, any agent check failed, a scope check found
         something off the card, or more than --max-files (default 15) files changed.

Exit: 0 ok, 2 usage error.
EOF
}

cmd=${1:-}
[ $# -gt 0 ] && shift

case $cmd in
-h | --help) usage; exit 0 ;;
verify)
	[ $# -eq 0 ] || { usage; exit 2; }
	case ${TT_VERIFY:-} in
	off | agent) printf '%s\n' "$TT_VERIFY" ;;
	*) echo per-unit ;;
	esac
	exit 0 ;;
critics)
	[ $# -eq 0 ] || { usage; exit 2; }
	case ${TT_CRITICS:-} in
	auto | choose | end) printf '%s\n' "$TT_CRITICS" ;;
	*) echo none ;;
	esac
	exit 0 ;;
unit-pause)
	eng=0 fail=0 files=0 scope=0 max=15
	while [ $# -gt 0 ]; do
		case $1 in
		--engineer-pending) eng=${2:-}; shift 2 || { usage; exit 2; } ;;
		--agent-failed) fail=${2:-}; shift 2 || { usage; exit 2; } ;;
		--files) files=${2:-}; shift 2 || { usage; exit 2; } ;;
		--scope-flag) scope=${2:-}; shift 2 || { usage; exit 2; } ;;
		--max-files) max=${2:-}; shift 2 || { usage; exit 2; } ;;
		*) usage; exit 2 ;;
		esac
	done
	for n in "$eng" "$fail" "$files" "$scope" "$max"; do
		case $n in '' | *[!0-9]*) usage; exit 2 ;; esac
	done
	if [ "$fail" -gt 0 ]; then echo "pause: $fail agent check(s) failed"
	elif [ "$eng" -gt 0 ]; then echo "pause: $eng check(s) need the engineer"
	elif [ "$scope" -gt 0 ]; then echo "pause: a task changed files its card does not list"
	elif [ "$files" -gt "$max" ]; then echo "pause: $files files changed (more than $max)"
	else echo go; fi
	exit 0 ;;
*) usage; exit 2 ;;
esac
