#!/usr/bin/env bash
#
# gates-check — a gate nobody runs is a gate that finds nothing.
#
# This repository's gates are make targets, and there are three places a target has
# to appear before it protects anything: the makefile that defines it, `LINUX_GATES`
# that names the board, and the workflow that runs the board on every push. Adding a
# gate touches the first one and it is easy to stop there — the target works, `make x`
# is green, and nothing ever runs it again.
#
# That is not hypothetical. When this was written, SEVEN targets on `LINUX_GATES` were
# absent from the workflow — `lint`, `lint-check`, `fmt-corpus`, `grammar-keywords`,
# `install-check`, `test`, `layering` — and two more, `cache-key-check` and
# `error-codes-check`, were on no list at all. Nine gates, each green whenever somebody
# thought to type it.
#
# So: every gate the makefiles define is on the board, and everything on the board is
# run by CI. What a gate ASSERTS is its own business; this is only about whether anyone
# asks it.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/ledger.sh
. "$ROOT/scripts/lib/ledger.sh"

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

MAKEFILE=${MAKEFILE:-Makefile}
GATES_MK=${GATES_MK:-mk/gates.mk}
WORKFLOW=${WORKFLOW:-.github/workflows/ci.yml}

fail=0
MAKE_BIN=${MAKE_BIN:-make}

note() {
	printf 'gates: %s\n' "$1" >&2
	fail=1
}

for f in "$MAKEFILE" "$WORKFLOW"; do
	[ -f "$f" ] || {
		printf 'gates-check: %s is not there — nothing was checked\n' "$f" >&2
		exit 1
	}
done

# WHICH FILES THE GATES ARE WRITTEN IN. Not necessarily one: the root Makefile may keep
# the verbs and `include` the file the gates live in, and a check that went on reading
# `Makefile` alone would then find a dozen targets, no LINUX_GATES at all, and either
# report a complete board while looking at the verbs or fall over on the extraction
# below. A gate that guards the board's completeness must not be blinded by the board
# being reorganised.
#
# It follows the root's own `include` lines rather than being handed a path, so whatever
# make parses is what this reads. An include that names a file which is not there is an
# error and not a shorter list — the same standard the loop above holds $MAKEFILE to.
MAKEFILES=$MAKEFILE
for inc in $(sed -n 's/^include  *//p' "$MAKEFILE"); do
	# `include $(GATES_MK)` is a path make expands and this script does not, because it
	# reads the makefile as text. One simple reference is resolved against the `NAME :=
	# value` in the same file — enough for a path named once and used twice, and anything
	# more elaborate is caught below as a file that is not there rather than skipped.
	case $inc in
	'$('*')' | '${'*'}')
		name=${inc#??}
		name=${name%?}
		inc=$(sed -n "s/^$name *:\{0,1\}= *//p" "$MAKEFILE" | head -1)
		;;
	esac
	[ -f "$inc" ] || {
		printf 'gates-check: %s includes %s and it is not there — nothing was checked\n' \
			"$MAKEFILE" "$inc" >&2
		exit 1
	}
	MAKEFILES="$MAKEFILES $inc"
done

# NOT A GATE. Each of these is a command rather than an assertion, and the reason is
# per-entry rather than a pattern — which is why it is a LEDGER and not a pattern: a name
# with the sentence that earned it, held in both directions by scripts/lib/ledger.sh.
#
# THE SECOND DIRECTION IS THE NEW HALF. This was a space-separated list with its reasons in
# the prose above it, so a name could outlive the target it excused: delete `release-smoke`
# and its exemption sits here forever, silently excusing the next target somebody gives that
# name. Three lists in this file had that shape and none of them had a stale clause.
ledger_self_test || exit 1

cat >"$tmp/not-a-gate" <<'LEDGER'
all	an ordinary verb of a Makefile
clean	an ordinary verb of a Makefile
run	an ordinary verb of a Makefile
help	an ordinary verb of a Makefile
upgrade	an ordinary verb of a Makefile
install	it CHANGES the machine; `install-check` is the gate
uninstall	it CHANGES the machine; `install-check` is the gate
fmt	it rewrites sources; `fmt-self` is the gate
test	it IS the board, and a board on the board recurses
linux-ci	it IS the board, and a board on the board recurses
release	it BUILDS an artifact, and the board builds nothing to keep
release-tarball	it BUILDS an artifact, and the board builds nothing to keep
release-smoke	it asks about a tarball on a machine that has no repository, which is a question only a release can put; `make release` runs it, so a tarball cannot be produced without it, and there is no tarball on every commit
build-deps	DATA, not a question: it prints the prerequisite list `bin/zerg` is rebuilt for, one file per line, so `build-deps-check` can hold the rule to it without a second copy
install-editors	the half of an install that belongs to a PERSON rather than to a prefix — nvim's syntax and LSP client, and the cloc definition — and a board that ran it would rewrite the editor configuration of whoever is running the board
uninstall-editors	the other half of that, and the same reason
precheck	it is a SUBSET of the board, asked before a push; every name in it is on the board already, and clause 6 holds it to the workflow
LEDGER

# shellcheck disable=SC2086 # $MAKEFILES is a list of paths and is meant to split
targets=$(grep -hoE '^[a-z][a-z0-9-]*:' $MAKEFILES | tr -d ':' | sort -u)
# shellcheck disable=SC2086 # ditto
board=$(grep -hoE '^LINUX_GATES \?= .*' $MAKEFILES | sed 's/^LINUX_GATES ?= //' | tr ' ' '\n' | grep -v '^$' | sort -u)

if [ "$(printf '%s\n' "$board" | wc -l)" -lt 20 ]; then
	note "LINUX_GATES did not extract — $(printf '%s\n' "$board" | wc -l) entries found"
	printf 'gates-check: the board could not be read\n' >&2
	exit 1
fi

# 1. every gate the Makefile defines is on the board.
for t in $targets; do
	ledger_lookup "$t" "$tmp/not-a-gate" >/dev/null && continue
	printf '%s\n' "$board" | grep -qx "$t" ||
		note "\`make $t\` is a gate the board does not name — add it to LINUX_GATES, or to the not-a-gate list with its reason"
done

# 1b. AND THE OTHER DIRECTION: a name excused from the board still names a target. Without
#     this the exemption outlives the thing it excused, and the next target given that name
#     inherits an excuse nobody wrote for it.
printf '%s\n' "$targets" | sed 's/$/\tdefined/' >"$tmp/targets"
while IFS="$(printf '\t')" read -r name reason; do
	note "\`$name\` is excused from the board — \"$reason\" — and no makefile defines it any more"
done < <(ledger_stale "$tmp/targets" - "$tmp/not-a-gate")

# 2. everything on the board is run by CI. The workflow spells a gate as its own step,
#    `run: make <target>`, so that a failure names the gate rather than the board.
#
#    WHAT THIS CANNOT SEE: it asserts the step is PRESENT, and the property wanted is that
#    the step RUNS. Board gates sit behind `if: steps.corpus_fetch.outputs.available ==
#    'true'` because they need the private submodule, and a skipped step is green — which is
#    the exact failure the header above recounts, one level up. Closing it means the board
#    being single-sourced (CI running `make test`, or its steps generated from a matrix) rather
#    than a third copy of the list this script compares against; until then the conditional
#    ones are trusted, and that is the declared limit of clause 2.
#
#    HOW MANY THEY ARE IS COUNTED, not written down. This paragraph said six and the workflow
#    header said nine about the same set, which was thirteen: a prose count of a list drifts
#    the moment a step joins it, and a limit whose SIZE is wrong reads as a smaller limit than
#    it is. The tagline names them, so the trusted set is in front of whoever reads the run.
#    A leading `VAR=value` is allowed on the run line. A gate may need one — `treesitter`
#    takes `REQUIRE=1` so that a runner without node FAILS rather than skipping — and the
#    alternative was a target that reads the variable itself, which would hide from a reader
#    of the workflow the fact that CI asks a stricter question than a developer does.
for t in $board; do
	grep -qE "run: ([A-Z_]+=[^ ]+ )*make (-j[0-9]+ )?$t\$" "$WORKFLOW" ||
		note "\`make $t\` is on the board and the workflow never runs it"
done

# CLAUSE 3 — a name on the board has a RECIPE behind it.
#
# Clauses 1 and 2 compare three lists of names against each other, and three lists can agree
# perfectly about a gate that does not exist. Delete a target while its name stays on
# LINUX_GATES and in the workflow: this script counted it, `make <gate>` answered `Nothing to
# be done` and exited 0, and the board printed it OK. A gate that measures nothing looks
# exactly like a gate that finds nothing, which is the failure this whole script is against.
#
# It only reads that way because the name is `.PHONY` — make has no file to look for, so it
# has nothing to complain about. Without `.PHONY` the same deletion is a loud `No rule to
# make target`, so for a while the three gates that had fallen off the `.PHONY` line were
# the only ones protected here, by an omission.
#
# `make -n` prints the commands a target WOULD run; a target with no recipe prints none.
for t in $board; do
	# `make -n` prints the commands, but it also prints its OWN lines to stdout — `Nothing to
	# be done for X` is the very case being caught here, so both `make: ` and `make[n]: ` go.
	[ -n "$($MAKE_BIN -n "$t" 2>/dev/null | grep -vE '^make(\[[0-9]+\])?: ')" ] ||
		note "\`make $t\` is on the board and has no recipe — the board would report it OK"
done

# CLAUSE 2b — every gate on the board runs in exactly one CI TIER.
#
# The board stopped being one serial job: a pull request runs the PR tier, and the gates that
# cost minutes a run wait for the release tier — the tag, a `workflow_dispatch`, the nightly
# run. Clause 2 asks only that a step EXISTS, so a gate moved into a job that never runs, or
# behind a condition nobody triggers, would still pass it. This asks which tier each step is in.
#
# A JOB'S TIER IS ITS `if:`. No job-level `if:` is the PR tier; exactly RELEASE_IF is the
# release tier; anything else is a tier this script does not know, and a gate there is in none.
# The tier belongs to the job and not the step, so a step-level condition on the event or the
# tier input is a finding too: it would move one gate out of its job's tier without saying so.
RELEASE_IF="\${{ inputs.tier == 'release' || github.event_name == 'schedule' }}"

# One line per job (`J<TAB>job<TAB>tier<TAB>ubuntu?`), per setup-go (`S<TAB>job`), per gate
# step (`G<TAB>job<TAB>gate`) and per step that conditions on the tier (`X<TAB>job<TAB>line`).
awk -v rel="$RELEASE_IF" '
	function flush() { if (job != "") print "J\t" job "\t" tier "\t" ubu }
	/^jobs:/ { on = 1; next }
	!on { next }
	/^  [a-z][a-z0-9-]*:[ \t]*$/ { flush(); job = $1; sub(/:$/, "", job); tier = "pr"; ubu = "no"; next }
	/^    if:/ { v = $0; sub(/^    if:[ \t]*/, "", v); tier = (v == rel) ? "release" : "unknown"; next }
	/ubuntu-/ { ubu = "yes" }
	/^      [ -] *if:.*(inputs\.tier|github\.event_name)/ { print "X\t" job "\t" $0; next }
	/^        if:.*(inputs\.tier|github\.event_name)/ { print "X\t" job "\t" $0; next }
	/uses: actions\/setup-go/ { print "S\t" job; next }
	/run: ([A-Z_]+=[^ ]+ )*make (-j[0-9]+ )?[a-z][a-z0-9-]*[ \t]*$/ {
		g = $0; sub(/.*make (-j[0-9]+ )?/, "", g); sub(/[ \t]*$/, "", g); print "G\t" job "\t" g
	}
	END { flush() }
' "$WORKFLOW" >"$tmp/tiers"

# gate<TAB>tier<TAB>ubuntu?, one line per step that runs it
awk -F '\t' '
	$1 == "J" { tier[$2] = $3; ubu[$2] = $4; next }
	$1 == "G" { n++; job[n] = $2; gate[n] = $3 }
	END { for (i = 1; i <= n; i++) print gate[i] "\t" tier[job[i]] "\t" ubu[job[i]] }
' "$tmp/tiers" | sort -u >"$tmp/gate-tiers"

n_rel_jobs=$(awk -F '\t' '$1 == "J" && $3 == "release"' "$tmp/tiers" | grep -c . || true)
n_pr_jobs=$(awk -F '\t' '$1 == "J" && $3 == "pr"' "$tmp/tiers" | grep -c . || true)
# A FLOOR on the reading: a workflow whose jobs stopped parsing has no tiers, and every gate
# would then be reported missing — loud, but about the wrong thing.
if [ "$n_pr_jobs" -eq 0 ] || [ "$n_rel_jobs" -eq 0 ]; then
	note "the workflow's tiers did not extract — $n_pr_jobs PR-tier jobs, $n_rel_jobs release-tier jobs"
fi

while IFS="$(printf '\t')" read -r _ job line; do
	note "job \`$job\` conditions a step on the event or the tier ($(printf '%s' "$line" | sed 's/^ *//')) — a gate's tier is its job's \`if:\`, never a step's"
done < <(grep '^X' "$tmp/tiers")

awk -F '\t' '$1 == "J" && $3 == "unknown" { print $2 }' "$tmp/tiers" >"$tmp/unknown-jobs"
while read -r job; do
	note "job \`$job\` has an \`if:\` that is neither the PR tier (none) nor the release tier ($RELEASE_IF) — its gates are in no tier"
done <"$tmp/unknown-jobs"

# `build` is the exception, and the only one: it is the step every toolchain job opens with,
# in both tiers, because a job is a fresh machine. It is still held to the PR tier below.
for t in $board; do
	[ "$t" = build ] && continue
	tiers=$(awk -F '\t' -v g="$t" '$1 == g && $2 != "unknown" { print $2 }' "$tmp/gate-tiers" | sort -u | paste -sd ' ' -)
	case $tiers in
	'') note "\`make $t\` is on the board and runs in no CI tier — put its step in a PR-tier job, or in a release-tier one and on RELEASE_GATES" ;;
	*' '*) note "\`make $t\` runs in both tiers — the release tier runs beside the PR tier, so the second step asks it twice" ;;
	esac
done

# THE LIST A READER IS GIVEN. RELEASE_GATES names the gates a pull request does not wait for,
# and it is held to the release-tier jobs in both directions, so the list in the makefile is
# the tier rather than a description of it.
# shellcheck disable=SC2086 # $MAKEFILES is a list of paths and is meant to split
release_list=$(grep -hoE '^RELEASE_GATES \?= .*' $MAKEFILES | sed 's/^RELEASE_GATES ?= //' | tr ' ' '\n' | grep -v '^$' | sort -u)
release_tier=$(awk -F '\t' '$2 == "release" && $1 != "build" { print $1 }' "$tmp/gate-tiers" | sort -u)
for t in $release_tier; do
	printf '%s\n' "$release_list" | grep -qx "$t" ||
		note "\`make $t\` runs in the release tier and RELEASE_GATES does not name it"
done
for t in $release_list; do
	printf '%s\n' "$release_tier" | grep -qx "$t" ||
		note "\`make $t\` is on RELEASE_GATES and no release-tier job runs it"
done

# AND WHAT A PULL REQUEST MAY NOT GO WITHOUT: the two verbs every commit must pass and the
# gates `make precheck` asks are in the PR tier, on Linux — where glibc's feature-test macros
# and LeakSanitizer have teeth and macOS shows nothing.
# shellcheck disable=SC2086 # $MAKEFILES is a list of paths and is meant to split
for t in build lint $(grep -hoE '^PRECHECK_GATES \?= .*' $MAKEFILES | sed 's/^PRECHECK_GATES ?= //'); do
	awk -F '\t' -v g="$t" '$1 == g && $2 == "pr" && $3 == "yes" { f = 1 } END { exit !f }' "$tmp/gate-tiers" ||
		note "\`make $t\` must run in the PR tier on ubuntu, and no PR-tier ubuntu job runs it"
done

if [ "$fail" -ne 0 ]; then
	printf 'gates-check: a gate is defined, or listed, but not run\n' >&2
	exit 1
fi

# The conditional set, derived from the workflow rather than remembered. `grep -A2` is the
# same window clause 2 reads the step through: the `if:` line, then the `run:` line under it.
conditional=$(grep -A 2 "if: steps.corpus_fetch.outputs.available == 'true'" "$WORKFLOW" |
	grep -oE 'run: ([A-Z_]+=[^ ]+ )*make [a-z-]+' | sed 's/.*make //' | sort -u)
n_cond=$(printf '%s\n' "$conditional" | grep -c . || true)

printf 'gates-check: %s gates — each on the board, each run by CI\n' \
	"$(printf '%s\n' "$board" | wc -l | tr -d ' ')"
# CLAUSE 4 — a gate that READS the private corpus is either guarded or says it tolerates the
# absence.
#
# The derived set above was printed and compared to nothing, and this file's own doctrine is
# that a printed number asserts nothing. What it costs was measured the hard way: `examples`
# reads `test-data/examples` and is NOT behind the fetch, so every CI job that does not fetch
# the corpus answered `NO-OUT` for a file that was there, one repository over — and the fix
# went into the recipe rather than into the rule.
#
# THE RULE IS NOT "reads it ⇒ must be conditional". Several gates read the corpus and work
# without it, by design. So the ones that tolerate the absence are a LEDGER, with the reason
# per entry, and anything else that reads it must be behind the fetch. A gate added tomorrow
# is in one of the two sets or it is a finding — and a name here that no longer reads the
# corpus, or that has since moved behind the fetch, is a finding too, which is the direction
# a bare list could not be asked.
cat >"$tmp/tolerates" <<'LEDGER'
entry-path	it reads the corpus and skips when the file is not there
examples	every example builds, is checked and is run without the corpus; only the comparison is missing
gates	the only `test-data/` in gates-check.sh is the pattern this clause matches WITH, and a rule must not find itself
grammar-cited	it reads `test-data/counterexamples/INVENTORY` and SKIPS when the file is not there
lsp	the examples alone clear every floor it sets and its one-walk case reads only src/compiler; the corpus only widens the buffers
oracle	it compares the two compilers over whatever programs it is handed
treesitter	it parses the sources it is given, and the corpus only widens the set
LEDGER

# READS IT THROUGH ITS SCRIPT, TOO. The recipe was the whole window, and a gate whose recipe
# is one `./scripts/x.sh` line reads the corpus INSIDE that script — ten of them do, and this
# clause saw none. A rule that only looks where the reading happens to be spelled is the shape
# this file exists to catch, one level down.
reads_corpus() {
	body=$(awk -v pat="^$1:" '$0 ~ pat { on = 1; next } on && /^[a-z-]+:/ { exit } on' "$GATES_MK" "$MAKEFILE" 2>/dev/null)
	printf '%s' "$body" | grep -q 'test-data' && return 0

	# A MENTION IS NOT A READ. Three scripts name `test-data/...` in a COMMENT — where a case
	# lives, why one is written here instead — and counting those made the clause report gates
	# that touch nothing. Comment lines are dropped, and what is left has to look like access:
	# a path under `test-data/` that is not preceded by a word character.
	for sc in $(printf '%s' "$body" | grep -oE '\./scripts/[a-z0-9-]+\.sh'); do
		[ -f "${sc#./}" ] || continue
		grep -v '^[[:space:]]*#' "${sc#./}" | grep -qE '(^|[^[:alnum:]_/])test-data/' && return 0
	done
	return 1
}

: >"$tmp/unguarded"
for t in $board; do
	reads_corpus "$t" || continue

	case " $(printf '%s ' $conditional) " in *" $t "*) continue ;; esac
	printf '%s\tunguarded\n' "$t" >>"$tmp/unguarded"

	ledger_lookup "$t" "$tmp/tolerates" >/dev/null && continue

	note "\`make $t\` reads the private corpus, is not behind the fetch, and is not named as tolerating its absence"
done

while IFS="$(printf '\t')" read -r name reason; do
	note "\`make $name\` is named as tolerating an absent corpus — \"$reason\" — and it no longer reads the corpus outside the fetch"
done < <(ledger_stale "$tmp/unguarded" - "$tmp/tolerates")

# AND THE OTHER DIRECTION, which nothing asked. A gate behind the fetch that reads nothing from
# the corpus is held back by a guard it does not need — the reverse assertion `CORPUS_SKIP`
# added for itself, here for the set beside it.
for t in $conditional; do
	reads_corpus "$t" && continue

	note "\`make $t\` is behind the corpus fetch and reads nothing from the corpus — the guard costs it every job that does not fetch"
done

# CLAUSE 5 — a gate that SWEEPS a discovered set declares a floor.
#
# "A gate that measures nothing looks exactly like a gate that found nothing" is written out in
# prose at seven sites and checked at none. The doctrine belongs here, where the board is
# already read.
#
# NOT EVERY GATE OWES ONE, and forcing a number onto the ones that do not is how a floor
# becomes decoration. They are a LEDGER with the reason each, like the two above, and held the
# same way: a name that has left the board is excusing nothing and says so.
cat >"$tmp/no-floor" <<'LEDGER'
cache-key-check	it asserts that two keys DIFFER, and sweeps no set that could come back empty
cross	it asserts one binary's architecture and two refusals, and sweeps no set either
install-check	it asserts that named files are where `make install` put them, and sweeps no set either
build	the script its recipe reaches is `gen-version.sh`, a GENERATOR rather than a check, and a generator has nothing to measure
LEDGER

printf '%s\n' "$board" | sed 's/$/\ton the board/' >"$tmp/board"
while IFS="$(printf '\t')" read -r name reason; do
	note "\`make $name\` is excused from declaring a floor — \"$reason\" — and it is not on the board any more"
done < <(ledger_stale "$tmp/board" - "$tmp/no-floor")

for t in $board; do
	ledger_lookup "$t" "$tmp/no-floor" >/dev/null && continue

	body=$(awk -v pat="^$t:" '$0 ~ pat { on = 1; next } on && /^[a-z-]+:/ { exit } on' "$GATES_MK" "$MAKEFILE" 2>/dev/null)
	gscript=$(printf '%s' "$body" | grep -oE '\./scripts/[a-z0-9-]+\.sh' | head -1)
	[ -n "$gscript" ] || continue
	[ -f "${gscript#./}" ] || continue

	grep -qE 'MIN|floor|-lt [0-9]+|-ge [0-9]+|self_test' "${gscript#./}" ||
		note "\`make $t\` sweeps through ${gscript#./} and that script declares no floor — a walk that stops matching would report success"
done

# --- a gate that runs an external tool shows that tool's output --------------------------
#
# A GATE IS A DIAGNOSTIC ABOUT THIS REPOSITORY, and the standing rule for a diagnostic is that
# it is either true or absent. Two of them were neither: `treesitter-check` swallowed the
# `tree-sitter` output and reported "grammar.js does not generate" — a CAUSE — when what had
# happened was that the runner could not fetch the tool, and `ci-fetch-testdata.sh` reported
# that the fetch failed WITH credentials when the runner's DNS was down. Each sent a reader
# after the wrong thing, on `main`, inside one day (#181).
#
# WHAT IS CHECKED IS THE SHAPE, because the sentence is prose and the shape is not: the command
# runs with its output CAPTURED rather than discarded, and the failure branch PRINTS what it
# captured. A gate that does both cannot assert a cause it did not establish, whatever its
# wording says, and one that stops doing either is a finding here.
#
# IT IS A NAMED PAIR AND NOT A SWEEP. "Which gates run an external tool" is not a question this
# script can answer — a tool is any command — so the honest scope is the two that were wrong,
# and a third joins them when somebody decides it should.
cat >"$tmp/shows-output" <<'LEDGER'
scripts/treesitter-check.sh	runs `tree-sitter generate`, whose failure and whose absence look nothing alike
scripts/ci-fetch-testdata.sh	runs `git submodule update`, where a bad token, an unpushed commit and no network all land
LEDGER

: >"$tmp/shows-not"
while IFS="$(printf '\t')" read -r sc why; do
	[ -n "$sc" ] || continue
	if [ ! -f "$sc" ]; then
		printf '%s\tthe file is gone\n' "$sc" >>"$tmp/shows-not"
		continue
	fi

	# captured into a variable, and printed back out on the failing path
	grep -qE '^[[:space:]]*[a-z_]+=\$\(.*2>&1' "$sc" && grep -qE 'printf .*"\$(gen|fetch)"' "$sc" && continue

	printf '%s\tit runs a tool and does not show what the tool said\n' "$sc" >>"$tmp/shows-not"
done < <(ledger_read "$tmp/shows-output")

while IFS="$(printf '\t')" read -r sc why; do
	note "$sc runs an external tool and its failure does not carry the tool's own output — \"$why\""
done <"$tmp/shows-not"

# CLAUSE 6 — `make precheck` asks what CI's toolchain-free PR-tier jobs ask.
#
# It is the list a change is checked against before it is pushed, and a list that is a copy of
# the workflow drifts the day a step is added to it. So the set is DERIVED: every gate the
# workflow runs in a PR-tier job that sets up no Go toolchain. Each one is on PRECHECK_GATES or
# is named below with the reason it is left to CI — and each name on PRECHECK_GATES is on the
# board, so the precheck can never ask a question the board does not. A release-tier job is
# not read: what a pull request does not wait for, a push does not either.
#
# The ledger is empty while every such gate is on the list; a line here is a decision to leave
# one to CI, with its reason. (`mem-peak` had one, and left for the release tier instead.)
: >"$tmp/not-precheck"

# shellcheck disable=SC2086 # $MAKEFILES is a list of paths and is meant to split
precheck=$(grep -hoE '^PRECHECK_GATES \?= .*' $MAKEFILES | sed 's/^PRECHECK_GATES ?= //' | tr ' ' '\n' | grep -v '^$' | sort -u)

# Read from the same extraction clause 2b classified the jobs with.
cheap=$(awk -F '\t' '
	$1 == "J" { tier[$2] = $3; next }
	$1 == "S" { go[$2] = 1; next }
	$1 == "G" { n++; job[n] = $2; gate[n] = $3 }
	END { for (i = 1; i <= n; i++) if (tier[job[i]] == "pr" && !(job[i] in go)) print gate[i] }
' "$tmp/tiers" | sort -u)
n_go=$(grep -c '^S' "$tmp/tiers" || true)

# A FLOOR, on both halves of the reading: an extraction that stops matching finds no cheap
# gate, which PRECHECK_GATES covers trivially, and one that stops seeing setup-go counts every
# gate as cheap.
if [ "$(printf '%s\n' "$cheap" | grep -c .)" -lt 10 ] || [ "$n_go" -eq 0 ]; then
	note "the workflow's toolchain-free gates did not extract — $(printf '%s\n' "$cheap" | grep -c .) found, $n_go jobs setting up Go"
fi

: >"$tmp/left-to-ci"
for t in $cheap; do
	printf '%s\n' "$precheck" | grep -qx "$t" && continue
	printf '%s\tnot on PRECHECK_GATES\n' "$t" >>"$tmp/left-to-ci"
	ledger_lookup "$t" "$tmp/not-precheck" >/dev/null && continue
	note "\`make $t\` runs in a CI job that needs no toolchain and \`make precheck\` does not ask it — add it to PRECHECK_GATES, or to the not-precheck list with its reason"
done

while IFS="$(printf '\t')" read -r name reason; do
	note "\`make $name\` is excused from \`make precheck\` — \"$reason\" — and it is no longer a toolchain-free CI gate left out of it"
done < <(ledger_stale "$tmp/left-to-ci" - "$tmp/not-precheck")

for t in $precheck; do
	printf '%s\n' "$board" | grep -qx "$t" ||
		note "\`make $t\` is on PRECHECK_GATES and not on the board — the precheck asks a question CI does not"
done

left=$(ledger_read "$tmp/not-precheck" | cut -f1 | paste -sd ' ' -)
printf 'gates-check: make precheck asks %s gates — every toolchain-free PR-tier CI gate%s\n' \
	"$(printf '%s\n' "$precheck" | grep -c .)" "${left:+ but $left}"
printf 'gates-check: the release tier alone runs %s — %s\n' \
	"$(printf '%s\n' "$release_tier" | grep -c .)" "$(printf '%s\n' "$release_tier" | paste -sd ' ' -)"

printf 'gates-check: %s of them run only when the private corpus was fetched — %s\n' \
	"$n_cond" "$(printf '%s\n' "$conditional" | tr '\n' ' ')"

# AND THE LAST WORD IS THE EXIT STATUS. There was a `$fail` check in the middle of this script
# and none at the end, so clauses 4 and 5 — and every ledger clause added since — wrote their
# findings to stderr and left with 0. Two clauses that report and cannot fail are two clauses
# nobody would have noticed were wrong, which is the failure this whole script is against, in
# the script itself.
if [ "$fail" -ne 0 ]; then
	printf 'gates-check: a gate is defined, or listed, but not run\n' >&2
	exit 1
fi
