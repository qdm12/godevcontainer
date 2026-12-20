#!/bin/sh
# Exercises bin/gh-token: rendering gh's hosts.yml from gh-tokens.ini, profile selection, and the
# cases that must be fatal. Run by hand or from CI (.github/workflows/gh-token.yml).
#
# POSIX sh on purpose: the images are Alpine (busybox ash) and Debian (dash), so a test that needs
# bash would only ever run on a developer machine. Two things to remember when editing:
#  - gh has no --config-dir flag, only the GH_CONFIG_DIR variable, hence ghcfg below.
#  - Every gh call scrubs GH_TOKEN and GITHUB_TOKEN: gh prefers either over hosts.yml, and a
#    runner that happens to export one would decide the assertions instead of the helper. The
#    scrubbing stays scoped to those calls, never to the whole script.
set -eu

gh_token=$(realpath "$(dirname "$0")/../bin/gh-token")
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT INT TERM

have_gh=0
command -v gh >/dev/null 2>&1 && have_gh=1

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
refuses() { # refuses <name> <needle> <haystack>
    case $3 in
    *"$2"*) fail "$1" "unexpected [${2}] in [${3}]" ;;
    *) pass "$1" ;;
    esac
}
ghcfg() { # ghcfg <gh config dir> <gh args...>
    dir=$1
    shift
    env -u GH_TOKEN -u GITHUB_TOKEN GH_CONFIG_DIR=${dir} gh "$@"
}
# The paths gh-token uses come from its two documented variables, so a test can point them
# anywhere. Nothing here writes to the real ~/.config.
render() { # render <config file> <gh config dir> -> stdout+stderr, status kept
    GH_TOKENS_FILE=$1 GH_CONFIG_DIR=$2 "${gh_token}" render 2>&1
}
new_config() { # new_config <name> -> path, two profiles, primary the default
    dir=${work}/$1
    mkdir -p "${dir}"
    cat >"${dir}/gh-tokens.ini" <<'EOF'
[profile "primary"]
        token = github_pat_default
        description = token for acme/widgets: issues + pull requests, read/write

[profile "docs"]
        token = ghp_docstoken
        description = acme-corp/widgets-docs: contents write

[gh]
        default = primary
EOF
    chmod 600 "${dir}/gh-tokens.ini"
    printf '%s' "${dir}/gh-tokens.ini"
}
config() { printf '%s' "${work}/$1/gh-tokens.ini"; }
token_of() { sed -n 's/^ *oauth_token: //p' "$1" | head -1; }

CONFIG_DEFAULT=$(config default)
mkdir -p "$(dirname "${CONFIG_DEFAULT}")"
new_config default >/dev/null

# 1. No config file at all: the container has to start, so this is a note and exit 0.
out=$(render "${work}/absent.ini" "${work}/gh1")
expect "no config: exit 0" "0" "$?"
contains "no config: names the path" "absent.ini" "${out}"
if [ -e "${work}/gh1/hosts.yml" ]; then
    fail "no config: wrote a hosts.yml" ""
else
    pass "no config: writes no hosts.yml"
fi

# 1b. A missing host file is worse than nothing: docker creates the source of a bind mount as a
# directory when it does not exist, so the path arrives as an empty directory. Same treatment.
mkdir -p "${work}/asdir"
out=$(render "${work}/asdir" "${work}/gh1b")
expect "directory source: exit 0" "0" "$?"
contains "directory source: names the path" "asdir" "${out}"
if [ -e "${work}/gh1b/hosts.yml" ]; then
    fail "directory source: wrote a hosts.yml" ""
else
    pass "directory source: writes no hosts.yml"
fi

# 2. render writes the entry gh needs, and gh resolves it offline.
mkdir -p "${work}/gh2"
out=$(render "${CONFIG_DEFAULT}" "${work}/gh2")
expect "render: quiet on success" "" "${out}"
expect "render: default profile is active" "github_pat_default" "$(token_of "${work}/gh2/hosts.yml")"
expect "render: account name from the profile name" "primary" "$(sed -n 's/^ *user: //p' "${work}/gh2/hosts.yml")"
expect "render: hosts.yml is 0600" "600" "$(stat -c '%a' "${work}/gh2/hosts.yml")"
if [ "${have_gh}" = 1 ]; then
    expect "gh reads it back" "github_pat_default" "$(ghcfg "${work}/gh2" auth token 2>&1)"
    # A profile name is not a GitHub login, and that is fine: it only labels the account.
    contains "gh auth status names the account" "primary" "$(ghcfg "${work}/gh2" auth status 2>&1 || true)"
else
    printf 'skip gh assertions (gh not installed)\n'
fi

# 2b. A later [gh] section re-declares the default, last value wins, as with any git config file.
cfg=$(new_config explicit)
printf '\n[gh]\n        default = docs\n' >>"${cfg}"
mkdir -p "${work}/gh2b"
render "${cfg}" "${work}/gh2b" >/dev/null
expect "explicit default wins" "ghp_docstoken" "$(token_of "${work}/gh2b/hosts.yml")"

# 2c. A single profile needs no default at all.
cfg=$(new_config solo)
cat >"${cfg}" <<'EOF'
[profile "solo"]
        token = ghp_solo
        description = the only one
EOF
mkdir -p "${work}/gh2c"
render "${cfg}" "${work}/gh2c" >/dev/null
expect "single profile is active" "ghp_solo" "$(token_of "${work}/gh2c/hosts.yml")"

# 3. The wrapper exports the token without putting it in argv.
expect "wrapper: second profile" "ghp_docstoken" "$(
    GH_TOKENS_FILE=${CONFIG_DEFAULT} "${gh_token}" docs -- printenv GH_TOKEN
)"
expect "wrapper: -- is optional" "github_pat_default" "$(
    GH_TOKENS_FILE=${CONFIG_DEFAULT} "${gh_token}" primary printenv GH_TOKEN
)"
# In `sh -c script name args...`, "$@" leaves out the command name itself, hence "$0" first.
out=$(GH_TOKENS_FILE=${CONFIG_DEFAULT} "${gh_token}" docs -- sh -c 'printf "%s %s" "$0" "$*"' gh pr create)
expect "wrapper: command and args pass through" "gh pr create" "${out}"

# 4. Unknown profile is fatal and lists what exists.
if out=$(GH_TOKENS_FILE="${CONFIG_DEFAULT}" "${gh_token}" nope -- true 2>&1); then
    fail "unknown profile: should exit non-zero" "got success"
else
    expect "unknown profile: exit 1" "1" "$?"
fi
contains "unknown profile: lists profiles" "primary" "${out}"
contains "unknown profile: lists profiles too" docs "${out}"

# 5. A dot in a profile name would make `git config` subsection lookups ambiguous.
printf '[profile "a.b"]\n        token = x\n' >"${work}/dot.ini"
if out=$(GH_TOKENS_FILE="${work}/dot.ini" "${gh_token}" a.b -- true 2>&1); then
    fail "dotted profile: should exit non-zero" "got success"
else
    expect "dotted profile: exit 1" "1" "$?"
fi

# 6. An ambiguous configuration is fatal: guessing which account to act as is worse than failing.
cfg=$(new_config ambiguous)
sed -i '/^ *default = /d' "${cfg}"
if out=$(render "${cfg}" "${work}/gh6a"); then
    fail "ambiguous default: should exit non-zero" "got success: ${out}"
else
    contains "ambiguous default: explains it" "no default" "${out}"
fi

# 6b. A profile without a token is fatal too, and says which one.
cfg=$(new_config notoken)
sed -i '/token = ghp_docstoken/d' "${cfg}"
printf '\n[gh]\n        default = docs\n' >>"${cfg}"
if out=$(render "${cfg}" "${work}/gh6b"); then
    fail "profile without token: should exit non-zero" "got success"
else
    contains "profile without token: names it" docs "${out}"
fi

# 7. A foreign github.com entry is displaced, not discarded, and the other hosts survive.
mkdir -p "${work}/gh7"
cat >"${work}/gh7/hosts.yml" <<'EOF'
github.com:
    oauth_token: somebodyelses_token
    user: somehuman
    git_protocol: ssh
    users:
        somehuman:
            oauth_token: somebodyelses_token
ghe.example.com:
    oauth_token: ghe_token
    user: somehuman
EOF
out=$(render "${CONFIG_DEFAULT}" "${work}/gh7")
contains "displace: warns" "warning" "${out}"
contains "displace: names the old login" "somehuman" "${out}"
expect "displace: ours is active" "github_pat_default" "$(token_of "${work}/gh7/hosts.yml")"
contains "displace: old token kept" "somebodyelses_token" "$(cat "${work}/gh7/hosts.yml")"
contains "displace: old login kept" "somehuman" "$(cat "${work}/gh7/hosts.yml")"
contains "displace: parked under previous" "previous:" "$(cat "${work}/gh7/hosts.yml")"
contains "displace: other host kept" "ghe.example.com" "$(cat "${work}/gh7/hosts.yml")"
contains "displace: other host token kept" "ghe_token" "$(cat "${work}/gh7/hosts.yml")"
if [ "${have_gh}" = 1 ]; then
    # The parked key must stay invisible to gh: it is a sub-key of github.com, not a host.
    refuses "displace: gh ignores the parked key" "previous" "$(ghcfg "${work}/gh7" auth status 2>&1 || true)"
    expect "displace: gh still uses ours" "github_pat_default" "$(ghcfg "${work}/gh7" auth token 2>&1)"
fi

# 8. Idempotent: a second render changes nothing and says nothing.
before=$(cat "${work}/gh7/hosts.yml")
out=$(render "${CONFIG_DEFAULT}" "${work}/gh7")
expect "re-render: silent" "" "${out}"
expect "re-render: file unchanged" "${before}" "$(cat "${work}/gh7/hosts.yml")"

# 8b. gh adds its own keys to hosts.yml, so a rewrite that keeps our token must not warn, and the
#     key gh added survives next to ours.
cat >"${work}/gh7/hosts.yml" <<'EOF'
github.com:
    oauth_token: github_pat_default
    user: primary
    git_protocol: ssh
EOF
out=$(render "${CONFIG_DEFAULT}" "${work}/gh7")
expect "re-render after gh rewrote it: no warning" "" "${out}"
expect "re-render after gh rewrote it: token" "github_pat_default" "$(token_of "${work}/gh7/hosts.yml")"
contains "re-render keeps gh's own keys" "git_protocol" "$(cat "${work}/gh7/hosts.yml")"

printf '\n%s\n' "$([ "${failures}" -eq 0 ] && echo 'all gh-token checks passed' || echo "${failures} gh-token check(s) failed")"
exit "${failures}"
