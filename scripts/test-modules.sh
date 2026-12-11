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
#   scripts/test-modules.sh --sanitize               under Thread Sanitizer, with
#                                                    UBSan on for any C code
#   scripts/test-modules.sh --limit=10               minutes per package (default 15)
#   scripts/test-modules.sh --allow-failure=TidyWatch
#       a package whose failure or hang is reported but does not fail the run
#
# On a Mac without Apple Intelligence or Vision's text recognition — a hosted
# CI runner — set SORTBOT_SKIP_ON_DEVICE_AI=1. TidyIntelligence's tests that
# need them then skip, and the rest of the package, its compile included, still
# has to pass. CI used to let the whole package fail instead, which hid a
# compile error or a broken piece of plain logic as well as the missing model.
#
set -euo pipefail
cd "$(dirname "$0")/.."

MODULES=(
    TidyDomain TidyApplication TidyFileSystem TidyIntelligence
    TidyLoginItem TidyNotifications TidyPersistence TidyUI TidyWatch TidyWorkflow
)

LIMIT_MINUTES=15
SANITIZE=()
ALLOWED=()

for arg in "$@"; do
    case "$arg" in
        # SwiftPM hands -sanitize=undefined to clang alone, so UBSan checks C
        # code, which no package has yet, and Swift is Thread Sanitizer's.
        --sanitize) SANITIZE=(--sanitize=thread --sanitize=undefined) ;;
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

# Runs a command in a process group of its own, and stops everything it
# started once it has run longer than the limit — politely, then not. Exits 124
# for a command that ran out of time, as GNU timeout does, and otherwise with
# the command's own status. Perl because it is on every Mac, which `timeout` is
# not.
#
# Stopping swift test takes more than stopping its group. SwiftPM runs the
# tests in swiftpm-testing-helper, in a process group of its own, and cancels
# it only when it is itself sent SIGINT: sent TERM or KILL, it dies and leaves
# the helper running beside every package after it, holding .build/.lock. So
# the group is sent SIGINT first, and every process under the command is
# written down while its parent is still there to say whose it is — once the
# parent has gone the helper belongs to launchd — and whatever of those is
# still running after the grace period is killed.
#
# The group of its own also takes the tests out of the terminal's foreground
# group, so a Ctrl-C reaches only this script and the wrapper. The wrapper
# passes INT and TERM on to the group, stops the tree the same way, and then
# dies of the same signal, so the shell that started it stops too. A second
# Ctrl-C stops waiting and kills at once.
run_limited() {
    local seconds="$1"
    shift
    perl -e '
        use strict;
        use warnings;
        use POSIX ();

        my $limit = shift @ARGV;
        my $pid = fork() // die "fork: $!";
        if ($pid == 0) {
            # A shell starts a background job with SIGINT ignored, and an
            # ignored signal stays ignored across exec; the stop below needs
            # swift test to hear it.
            $SIG{$_} = "DEFAULT" for qw(INT TERM);
            setpgrp(0, 0);
            exec(@ARGV) or die "exec: $!";
        }

        # pid => ppid and name, for every process on the Mac: one snapshot,
        # rather than a pgrep per generation that could miss one being born.
        sub processes {
            my %table;
            open(my $ps, "-|", "ps", "-A", "-o", "pid=", "-o", "ppid=", "-o", "comm=")
                or return %table;
            while (my $line = <$ps>) {
                $table{$1} = [$2, $3] if $line =~ /^\s*(\d+)\s+(\d+)\s+(.*?)\s*$/;
            }
            close($ps);
            return %table;
        }

        # Every process ever seen under the command, by pid, with its name.
        my %family;
        sub remember {
            my %table = processes();
            my @parents = ($pid);
            while (defined(my $parent = shift @parents)) {
                for my $child (grep { $table{$_}[0] == $parent } keys %table) {
                    next if exists $family{$child};
                    $family{$child} = $table{$child}[1];
                    push @parents, $child;
                }
            }
        }

        my ($reaped, $status) = (0, 0);
        sub reap {
            my ($flags) = @_;
            if (!$reaped && waitpid($pid, $flags) == $pid) {
                ($reaped, $status) = (1, $?);
            }
            return $reaped;
        }

        sub anything_left {
            return 1 unless reap(POSIX::WNOHANG());
            return 1 if kill(0, -$pid);
            return scalar grep { kill(0, $_) } keys %family;
        }

        # Why the command is being stopped — ALRM, INT or TERM — and whether a
        # second signal has said not to wait for it. The handlers only take
        # note: Perl blocks a signal while its own handler runs, so a second
        # Ctrl-C could not reach a stop that ran inside the first one.
        my ($reason, $hurry);
        for my $signal (qw(ALRM INT TERM)) {
            $SIG{$signal} = sub {
                if (defined $reason) { $hurry = 1 } else { $reason = $signal }
            };
        }

        sub stop {
            my ($signal) = @_;
            remember();
            # The command itself too, in case it has not made its group yet.
            kill($signal, -$pid) or kill($signal, $pid);
            # Up to fifteen seconds for SwiftPM to cancel its helper and go,
            # watching for anything it starts meanwhile, then no more asking.
            for (1 .. 60) {
                last if $hurry;
                remember() unless $reaped;
                last unless anything_left();
                select(undef, undef, undef, 0.25);
            }
            kill("KILL", -$pid);
            kill("KILL", $pid) unless $reaped;
            # By pid and name, so a pid the system has since given to some
            # other process is left alone.
            my %now = processes();
            my @left = grep { $now{$_} && $now{$_}[1] eq $family{$_} } keys %family;
            kill("KILL", @left) if @left;
            reap(0);
        }

        # Polled rather than a blocking wait, which Perl would resume after
        # each handler instead of returning to act on it.
        alarm($limit);
        until (reap(POSIX::WNOHANG()) || defined $reason) {
            select(undef, undef, undef, 0.5);
        }
        alarm(0);

        if (defined $reason) {
            # Out of time: SIGINT, the one signal SwiftPM cleans up after.
            stop($reason eq "ALRM" ? "INT" : $reason);
            exit(124) if $reason eq "ALRM";
            $SIG{$reason} = "DEFAULT";
            kill($reason, $$);
            sleep(1);
        }
        exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
    ' "$seconds" "$@"
}

# The tests run in a process group of their own (see run_limited), so a Ctrl-C
# reaches only this script and the wrapper. The wrapper stops the tests; this
# stops the run, by dying of the same signal, so that whatever started the
# script — a terminal, test-sanitised.sh — stops too rather than going on as
# if one package had failed.
trap 'trap - INT; kill -INT $$' INT
trap 'trap - TERM; kill -TERM $$' TERM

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
