#!/bin/bash
# Runs every package's tests, each against a time limit of its own.
#
# The first CI run lost forty-three minutes to one package: TidyIntelligence's
# test process sat silent from the moment it started until the job was killed,
# and every package after it went unrun — so a hang cost the whole job and said
# nothing about where it was. Here a package that runs past its limit is
# stopped, its whole process tree with it (swift test hands the tests to a
# helper process, and stopping only swift test left that running), named, and
# the run goes on to the next.
#
#   scripts/test-modules.sh                          every package
#   scripts/test-modules.sh --sanitize               under Thread Sanitizer
#   scripts/test-modules.sh --limit=10               minutes per package (default 15)
#   scripts/test-modules.sh --allow-failure=TidyIntelligence
#       a package whose failure or hang is reported but does not fail the run:
#       TidyIntelligence needs Apple Intelligence and Vision's text recognition,
#       which a hosted CI runner does not have.
#
set -euo pipefail
cd "$(dirname "$0")/.."

MODULES=(
    TidyDomain TidyApplication TidyFileSystem TidyIntelligence
    TidyLoginItem TidyNotifications TidyPersistence TidyUI TidyWatch
)

LIMIT_MINUTES=15
SANITIZE=()
ALLOWED=()

for arg in "$@"; do
    case "$arg" in
        --sanitize) SANITIZE=(--sanitize=thread) ;;
        --limit=*) LIMIT_MINUTES="${arg#*=}" ;;
        --allow-failure=*) ALLOWED+=("${arg#*=}") ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

# Zero would be no limit at all — alarm(0) cancels the alarm.
if ! [[ "$LIMIT_MINUTES" =~ ^[1-9][0-9]*$ ]]; then
    echo "--limit needs a whole number of minutes, 1 or more" >&2
    exit 64
fi

# Runs a command in a process group of its own, and stops the whole group once
# it has run longer than the limit — politely, then not. Exits 124 for a
# command that ran out of time, as GNU timeout does, and otherwise with the
# command's own status. Perl because it is on every Mac, which `timeout` is not.
run_limited() {
    local seconds="$1"
    shift
    perl -e '
        my $limit = shift @ARGV;
        my $pid = fork() // die "fork: $!";
        if ($pid == 0) {
            setpgrp(0, 0);
            exec(@ARGV) or die "exec: $!";
        }
        local $SIG{ALRM} = sub {
            kill("TERM", -$pid);
            # Up to ten seconds for the group to go, then no more asking.
            for (1 .. 10) {
                last unless kill(0, -$pid);
                sleep(1);
            }
            kill("KILL", -$pid);
            waitpid($pid, 0);
            exit(124);
        };
        alarm($limit);
        waitpid($pid, 0);
        alarm(0);
        exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
    ' "$seconds" "$@"
}

is_allowed() {
    local module="$1"
    for allowed in "${ALLOWED[@]+"${ALLOWED[@]}"}"; do
        [[ "$allowed" == "$module" ]] && return 0
    done
    return 1
}

failed=()
tolerated=()
for module in "${MODULES[@]}"; do
    printf '==> %s\n' "$module"
    status=0
    run_limited $((LIMIT_MINUTES * 60)) \
        xcrun swift test --package-path "Modules/$module" "${SANITIZE[@]+"${SANITIZE[@]}"}" || status=$?

    case "$status" in
        0) continue ;;
        124) outcome="ran past ${LIMIT_MINUTES} minutes and was stopped" ;;
        *) outcome="failed (exit $status)" ;;
    esac
    echo "==> $module $outcome"
    if is_allowed "$module"; then
        tolerated+=("$module: $outcome")
    else
        failed+=("$module: $outcome")
    fi
done

if [[ ${#tolerated[@]} -gt 0 ]]; then
    echo "Allowed to fail here:"
    printf '  %s\n' "${tolerated[@]}"
fi
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "FAIL:"
    printf '  %s\n' "${failed[@]}"
    exit 1
fi
echo "PASS: every package's tests"
