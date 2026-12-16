#!/bin/sh
# Sync a GitHub Project with the owner's open pull requests and failing
# vulnerability scans.
#
# - Adds every open pull request in the owner's repositories to the
#   project, and archives pull request items that are no longer open.
# - For each repository with a workflow named ${SCAN_WORKFLOW}, keeps a
#   draft item "Vulnerability scan failing: <repo>" on the project while
#   its latest completed run on the default branch failed, and deletes
#   it once a run passes.
#
# Environment:
#   OWNER          user whose repositories are swept
#   PROJECT        project number
#   SCAN_WORKFLOW  scan workflow name (default: Vulnerability Scan)
#   GH_TOKEN       classic token with the project, read:org and
#                  read:discussion scopes; without the repo scope only
#                  public repositories are seen. The project belongs to
#                  the token's owner.

set -eu

: "${OWNER:?OWNER is not set}"
: "${PROJECT:?PROJECT is not set}"
SCAN_WORKFLOW=${SCAN_WORKFLOW:-Vulnerability Scan}
SCAN_PREFIX="Vulnerability scan failing: "

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

# The project is addressed as @me: given a login, gh also looks it up
# as an organization, and with a token that has only the project scope
# that failed with "unknown owner type".
project () {
    gh project "$@" "${PROJECT}" --owner @me
}

project item-list --limit 10000 --format json > "${tmp}/items.json"

# Open pull requests
gh search prs --owner "${OWNER}" --state open --limit 1000 \
   --json url --jq '.[].url' | sort > "${tmp}/open"
added=0
while read -r url; do
    project item-add --url "${url}" > /dev/null
    added=$((added + 1))
done < "${tmp}/open"
echo "Open pull requests on the project: ${added}"

# Archive pull request items that are no longer open
jq -r '.items[] | select(.content.type == "PullRequest")
       | [.content.url, .id] | @tsv' "${tmp}/items.json" |
    sort > "${tmp}/pr-items"
join -t "$(printf '\t')" -v 1 "${tmp}/pr-items" "${tmp}/open" |
    while IFS="$(printf '\t')" read -r url id; do
        echo "Archiving closed pull request ${url}"
        project item-archive --id "${id}" > /dev/null
    done

# Failing scans
gh repo list "${OWNER}" --no-archived --limit 1000 \
   --json nameWithOwner,defaultBranchRef \
   --jq '.[] | [.nameWithOwner, .defaultBranchRef.name] | @tsv' |
    while IFS="$(printf '\t')" read -r repo branch; do
        [ -n "${branch}" ] || continue
        workflow=$(gh api "repos/${repo}/actions/workflows" --paginate \
                      --jq ".workflows[] | select(.name == \"${SCAN_WORKFLOW}\")
                            | .id" | head -n 1)
        [ -n "${workflow}" ] || continue
        run=$(gh run list --repo "${repo}" --workflow "${workflow}" \
                 --branch "${branch}" --status completed --limit 1 \
                 --json conclusion,url \
                 --jq '.[0] | select(.) | [.conclusion, .url] | @tsv')
        [ -n "${run}" ] || continue
        conclusion=${run%%"$(printf '\t')"*}
        url=${run#*"$(printf '\t')"}
        title="${SCAN_PREFIX}${repo#*/}"
        item=$(jq -r --arg t "${title}" '.items[]
                  | select(.content.type == "DraftIssue" and .title == $t)
                  | .id' "${tmp}/items.json" | head -n 1)
        case "${conclusion}" in
            success)
                if [ -n "${item}" ]; then
                    echo "Scan passing again: ${repo}"
                    project item-delete --id "${item}" > /dev/null
                fi
                ;;
            failure)
                if [ -z "${item}" ]; then
                    echo "Scan failing: ${repo}"
                    project item-create --title "${title}" \
                            --body "The latest scan of ${repo} failed: ${url}" \
                            > /dev/null
                fi
                ;;
        esac
    done
