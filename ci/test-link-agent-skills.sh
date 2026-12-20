#!/bin/sh
# Exercises bin/link-agent-skills: linking the skills an image ships into the extra directories
# agents search. Run by hand or from CI (.github/workflows/gh-token.yml).
#
# POSIX sh on purpose, as with test-gh-token.sh: the images are Alpine (busybox ash) and Debian
# (dash). The script decides whether a directory belongs to the host by comparing device numbers,
# so the mount case is exercised through /dev/shm, the one filesystem a test can rely on being
# separate from $HOME without being root: ~/.claude is made a symlink into it, and stat follows
# symlinks, so the device differs exactly as it would for a bind mount.
set -eu

linker=$(realpath "$(dirname "$0")/../bin/link-agent-skills")
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT INT TERM

failures=0
pass() { printf 'ok   %s\n' "$1"; }
fail() {
    printf 'FAIL %s\n' "$1"
    printf '     %s\n' "${2:-}"
    failures=$((failures + 1))
}
expect() { # expect <name> <expected> <actual>
    if [ "$2" = "$3" ]; then
        pass "$1"
    else
        fail "$1" "expected [${2}], got [${3}]"
    fi
}
contains() { # contains <name> <needle> <haystack>
    case $3 in
    *"$2"*) pass "$1" ;;
    *) fail "$1" "no [${2}] in [${3}]" ;;
    esac
}
skip() { printf 'skip %s\n' "$1"; }

# A home directory holding the two skills an image would ship, and nothing else.
home=${work}/home
mkdir -p "${home}/.agents/skills/alpha" "${home}/.agents/skills/beta"
printf 'alpha\n' >"${home}/.agents/skills/alpha/SKILL.md"
printf 'beta\n' >"${home}/.agents/skills/beta/SKILL.md"
claude=${home}/.claude/skills

run() { # run <home> -> stdout+stderr
    HOME=$1 "${linker}" 2>&1
}

# 1. Nothing there yet: the directory is created and both skills are linked.
out=$(run "${home}")
expect "link: quiet on success" "" "${out}"
expect "link: alpha target" "${home}/.agents/skills/alpha" "$(readlink "${claude}/alpha")"
expect "link: beta target" "${home}/.agents/skills/beta" "$(readlink "${claude}/beta")"
expect "link: follows through" "alpha" "$(cat "${claude}/alpha/SKILL.md")"

# 2. Idempotent, and quiet about it: this runs at every container start.
out=$(run "${home}")
expect "re-run: quiet" "" "${out}"
expect "re-run: alpha unchanged" "${home}/.agents/skills/alpha" "$(readlink "${claude}/alpha")"

# 3. A stale link of ours, from an image whose skills moved, or of a skill no longer shipped.
rm -f "${claude}/beta"
ln -s "${home}/.agents/skills/beta-older" "${claude}/beta"
out=$(run "${home}")
expect "stale link: quiet" "" "${out}"
expect "stale link: retargeted" "${home}/.agents/skills/beta" "$(readlink "${claude}/beta")"

# 4. Whatever else is under that name is left alone, and quietly: it is provided, whether it is a
# directory of the person's own, a link of theirs to a skill, or a file that is not a skill at all.
rm -f "${claude}/alpha"
mkdir -p "${claude}/alpha"
printf 'mine\n' >"${claude}/alpha/SKILL.md"
mkdir -p "${work}/elsewhere/delta"
printf 'theirs\n' >"${work}/elsewhere/delta/SKILL.md"
rm -f "${claude}/beta"
ln -s "${work}/elsewhere/delta" "${claude}/beta"
out=$(run "${home}")
expect "provided: quiet" "" "${out}"
expect "own directory: content kept" "mine" "$(cat "${claude}/alpha/SKILL.md")"
expect "foreign link: kept" "${work}/elsewhere/delta" "$(readlink "${claude}/beta")"
rm -rf "${claude}/alpha"
rm -f "${claude}/beta"
# A link to something that is not there any more cannot be defended: whether it was ours from an
# earlier image or somebody's since moved, nothing is lost by pointing it at the skill.
ln -s "${work}/elsewhere/gone" "${claude}/beta"
out=$(run "${home}")
expect "broken link: quiet" "" "${out}"
expect "broken link: reclaimed" "${home}/.agents/skills/beta" "$(readlink "${claude}/beta")"
rm -f "${claude}/beta"
ln -s "${home}/.agents/skills/beta" "${claude}/beta"

# 5. A directory coming from the host is a mount, and a container must not write in it. A skill it
# already holds is passed over without a word; one it lacks is reported, not added.
if [ -d /dev/shm ] && [ "$(stat -c '%d' /dev/shm)" != "$(stat -c '%d' "${home}")" ]; then
    # A bind mount always exists by the time a start hook runs, so the stand-in exists too.
    mounted=/dev/shm/link-agent-skills-test.$$/claude
    mkdir -p "${mounted}/skills"
    home2=${work}/home2
    mkdir -p "${home2}/.agents/skills/alpha" "${home2}/.agents/skills/beta"
    printf 'alpha\n' >"${home2}/.agents/skills/alpha/SKILL.md"
    printf 'beta\n' >"${home2}/.agents/skills/beta/SKILL.md"
    ln -s "${mounted}" "${home2}/.claude"
    out=$(run "${home2}")
    contains "host mount: reported" "is a mount from the host" "${out}"
    if [ -e "${mounted}/alpha" ] || [ -e "${mounted}/beta" ]; then
        fail "host mount: linked into it" "${mounted}"
    else
        pass "host mount: nothing linked"
    fi
    # The person's ~/.claude, carrying this very skill already: nothing to say about it, and still
    # nothing written there for the one it lacks.
    mkdir -p "${mounted}/skills/alpha"
    printf 'theirs\n' >"${mounted}/skills/alpha/SKILL.md"
    out=$(run "${home2}")
    contains "host mount with its own: names the missing one" "beta" "${out}"
    case ${out} in
    *alpha*) fail "host mount with its own: spoke of alpha" "${out}" ;;
    *) pass "host mount with its own: alpha passed over" ;;
    esac
    if [ -e "${mounted}/skills/beta" ]; then
        fail "host mount with its own: linked into it" "${mounted}"
    else
        pass "host mount with its own: still nothing written"
    fi
    # And with no skills directory inside the mount at all, it must not be created through it.
    rm -rf "${mounted}/skills"
    out=$(run "${home2}")
    contains "host mount, no skills dir: reported" "is a mount from the host" "${out}"
    if [ -e "${mounted}/skills" ]; then
        fail "host mount, no skills dir: created one" "${mounted}/skills"
    else
        pass "host mount, no skills dir: nothing created"
    fi
    rm -rf "/dev/shm/link-agent-skills-test.$$"
else
    skip "host mount: no separate filesystem to test with"
fi

# 6. No skills in the image: nothing to do, and no complaint.
out=$(run "${work}/emptyhome")
expect "no skills: quiet" "" "${out}"
if [ -e "${work}/emptyhome/.claude" ]; then
    fail "no skills: created a link directory" ""
else
    pass "no skills: creates nothing"
fi

if [ "${failures}" -ne 0 ]; then
    printf '\n%d link-agent-skills check(s) failed\n' "${failures}"
    exit 1
fi
printf '\nall link-agent-skills checks passed\n'
