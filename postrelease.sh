#!/bin/bash
# This script performs the tasks that must be done AFTER a weekly release has been published.
#
# Currently it updates the Moodle Design System package on the development branches. It is done here, and not
# in prerelease.sh, so that the packages are never changed in the middle of a release, once CI has validated it.
# The changes are committed locally only. The commands to push them are printed at the end.

# Include lib.sh to get access to shared stuff..
if [ -f "$(dirname "${0}")"/lib.sh ]; then
    source "$(dirname "${0}")"/lib.sh
else
    echo "Unable to include lib.sh"
    exit 1
fi

_verbose=true # Make lots of noise.

# The branches to push to integration.
integrationpush=""

show_help() {
    echo ""
    echo "${bold}Moodle release - postrelease.sh script${normal}"
    echo ""
    echo "Performs the post-release tasks of a weekly release: updates the Moodle Design System"
    echo "package on the development branches and commits it locally."
    echo "It doesn't push anything, the commands to do so are printed at the end."
    echo ""
    echo "${bold}Usage:${normal} ./postrelease.sh [-h|--help] [-q|--quiet]"
    echo ""
    exit 0
}

while test $# -gt 0;
do
    case "$1" in
        -q | --quiet)
            _verbose=false
            shift
            ;;
        -h | --help)
            show_help
            ;;
        *)
            echo "${R}* Invalid option $1 given.${N}"
            show_help
    esac
done

# Runs a command capturing its output, showing it only if it fails.
# Argument 1: description of the step. Remaining arguments: the command.
run_step() {
    local description="$1"
    shift
    local tmpfile
    tmpfile=$(mktemp) || { output "    ${R}Failed to create temp file.${N}"; exit 1; }
    output "    - ${description}"
    "$@" > "${tmpfile}" 2>&1 || \
        { output "      ${R}Error running ${description}. Details:${N} $(<"${tmpfile}")"; rm -f "${tmpfile}"; exit 1; }
    rm -f "${tmpfile}"
}

if [[ ! -d ${mydir}/gitmirror ]] ; then
    output "Directory ${mydir}/gitmirror not found. You may need to create it with install.sh"
    exit 1
fi
cd "${mydir}/gitmirror"

output "${G}Starting post-release processing.${N}"

all_clean
output "  - Git repository clean"
output "  - Fetching remotes"
git fetch --all --prune --quiet || { output "${R}Failed to fetch updates from the remote repositories${N}"; exit 1; }

for branch in "${DEVBRANCHES[@]}"; do
    output "${G}Processing ${branch}${N}"

    if git show-ref --verify --quiet "refs/heads/${branch}"; then
        git checkout --quiet "${branch}" || { output "${R}Failed to checkout ${branch}.${N}"; exit 1; }
        git reset --quiet --hard "origin/${branch}" || { output "${R}Failed to reset ${branch}.${N}"; exit 1; }
    else
        git checkout --quiet -b "${branch}" "refs/remotes/origin/${branch}" || \
            { output "${R}Failed to create ${branch}.${N}"; exit 1; }
    fi

    # We don't want any untracked files (vendor, node_modules, etc) before starting.
    git clean -Xdf --quiet

    output "  - Updating Moodle Design System package..."
    run_step "nvm use" nvm use
    run_step "npm ci" npm ci --no-progress
    run_step "updating @moodlehq/design-system" npm update @moodlehq/design-system --no-audit --no-fund
    run_step "npm run update-packages" npm run update-packages

    # npm may touch files without changing their content, which makes diff-files report false
    # positives until the index stat info is refreshed.
    git update-index -q --refresh
    if git_unstaged_changes ; then
        # Rebuild CSS/JS assets affected by design system changes.
        run_step "grunt css" ./node_modules/.bin/grunt css

        git add -A
        if git_staged_changes ; then
            git commit --quiet -m "NOBUG: Update Moodle Design System package"
            output "    ${Y}Package updated as required.${N}"
            integrationpush="${integrationpush} ${branch}"
        fi
        all_clean
    else
        output "    ${Y}Package already up to date, nothing to commit.${N}"
    fi

    # Leave the working tree clean of node_modules and friends.
    git clean -Xdf --quiet
    output "  + ${C}${branch} done!${N}"
done

echo ""
echo "${G}Post-release processing has been completed.${N}"
echo ""
if [ -n "${integrationpush}" ]; then
    echo "Changes have ${R}not${N} been propagated to the integration repository. Review them and, if they are fine, run the following:"
    echo ""
    echo "${C}  git push origin${integrationpush}${N}"
else
    echo "There is nothing to push to the integration repository."
fi
echo ""
