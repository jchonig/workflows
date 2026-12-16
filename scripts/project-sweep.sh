#!/bin/sh
# Sync a GitHub Project with the owner's open pull requests, open issues
# and failing vulnerability scans. Archived repositories are skipped.
#
# - Adds every open pull request in the owner's repositories to the
#   project, and archives pull request items that are no longer open.
# - For each repository with a workflow named ${SCAN_WORKFLOW}, keeps a
#   draft item "Vulnerability scan failing: <repo>" on the project while
#   its latest completed run on the default branch failed, and deletes
#   it once a run passes.
# - Sets each item's "Source" single-select field (Renovate, Own PR,
#   Contributor PR or Vulnerability scan), so the board can be grouped
#   by source. The field must exist on the project.
# - Adds every open issue in the owner's repositories, except Renovate's
#   dependency dashboards, and archives issue items that are no longer
#   open. A newly added issue's "Issue status" single-select field is
#   Bug or Enhancement when it has that label, and New otherwise. An
#   issue still in New moves to Bug or Enhancement once it gets that
#   label; the sweep never changes any other status, so moves made on
#   the board stick. The field must exist on the project, with those
#   options.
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
project field-list --limit 100 --format json > "${tmp}/fields.json"
project_id=$(project view --format json --jq .id)
source_field=$(jq -r '.fields[] | select(.name == "Source") | .id' \
                  "${tmp}/fields.json")
[ -n "${source_field}" ] || { echo "No Source field on the project" >&2; exit 1; }

# Set an item's Source field unless it already has that value:
# set_source <item id> <source>
set_source () {
    current=$(jq -r --arg id "$1" '.items[] | select(.id == $id)
                  | .source // ""' "${tmp}/items.json")
    if [ "${current}" != "$2" ]; then
        option=$(jq -r --arg n "$2" '.fields[] | select(.name == "Source")
                     | .options[] | select(.name == $n) | .id' \
                    "${tmp}/fields.json")
        [ -n "${option}" ] || { echo "No Source option '$2'" >&2; exit 1; }
        gh project item-edit --id "$1" --project-id "${project_id}" \
           --field-id "${source_field}" \
           --single-select-option-id "${option}" > /dev/null
    fi
}

# Open pull requests
gh search prs --owner "${OWNER}" --state open --archived=false --limit 1000 \
   --json url,author --jq '.[] | [.url, .author.login] | @tsv' |
    sort > "${tmp}/open-prs"
cut -f 1 "${tmp}/open-prs" > "${tmp}/open"
added=0
while IFS="$(printf '\t')" read -r url author; do
    case "${author}" in
        renovate\[bot\]) source="Renovate" ;;
        "${OWNER}") source="Own PR" ;;
        *) source="Contributor PR" ;;
    esac
    id=$(project item-add --url "${url}" --format json --jq .id)
    set_source "${id}" "${source}"
    added=$((added + 1))
done < "${tmp}/open-prs"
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
                    item=$(project item-create --title "${title}" \
                               --body "The latest scan of ${repo} failed: ${url}" \
                               --format json --jq .id)
                fi
                set_source "${item}" "Vulnerability scan"
                ;;
        esac
    done

# Open issues
status_field=$(jq -r '.fields[] | select(.name == "Issue status") | .id' \
                  "${tmp}/fields.json")
[ -n "${status_field}" ] || { echo "No Issue status field on the project" >&2; exit 1; }
status_option () {
    option=$(jq -r --arg n "$1" '.fields[] | select(.name == "Issue status")
                 | .options[] | select(.name == $n) | .id' \
                "${tmp}/fields.json")
    [ -n "${option}" ] || { echo "No Issue status option '$1'" >&2; exit 1; }
    echo "${option}"
}

gh search issues --owner "${OWNER}" --state open --archived=false --limit 1000 \
   --json url,author,labels \
   --jq '.[] | select(.author.login != "renovate[bot]")
         | [.url, ([.labels[].name | ascii_downcase] | join(","))] | @tsv' |
    sort > "${tmp}/open-issues"
cut -f 1 "${tmp}/open-issues" > "${tmp}/open-issue-urls"
jq -r '.items[] | select(.content.type == "Issue")
       | [.content.url, .id, (.["issue status"] // "")] | @tsv' \
   "${tmp}/items.json" | sort > "${tmp}/issue-items"

issues=0
while IFS="$(printf '\t')" read -r url labels; do
    issues=$((issues + 1))
    case ",${labels}," in
        *,bug,*) status="Bug" ;;
        *,enhancement,*) status="Enhancement" ;;
        *) status="New" ;;
    esac
    item=$(awk -F '\t' -v u="${url}" '$1 == u { print $2 "\t" $3; exit }' \
               "${tmp}/issue-items")
    if [ -n "${item}" ]; then
        # Already on the project: only promote it out of New
        current=${item#*"$(printf '\t')"}
        [ "${current}" = "New" ] && [ "${status}" != "New" ] || continue
        id=${item%%"$(printf '\t')"*}
        echo "Moving issue ${url} from New to ${status}"
    else
        echo "Adding issue ${url} as ${status}"
        id=$(project item-add --url "${url}" --format json --jq .id)
    fi
    gh project item-edit --id "${id}" --project-id "${project_id}" \
       --field-id "${status_field}" \
       --single-select-option-id "$(status_option "${status}")" > /dev/null
done < "${tmp}/open-issues"
echo "Open issues on the project: ${issues}"

# Archive issue items that are no longer open
cut -f 1,2 "${tmp}/issue-items" |
    join -t "$(printf '\t')" -v 1 - "${tmp}/open-issue-urls" |
    while IFS="$(printf '\t')" read -r url id; do
        echo "Archiving closed issue ${url}"
        project item-archive --id "${id}" > /dev/null
    done
