#!/usr/bin/env bash
# Terraform destroy guard.
#
# Reads a human-readable Terraform plan and classifies every destroy or replace
# action. Membership changes (people leaving teams or the organization) and
# collaborator re-binding caused by a repository rename are expected; any other
# destroy or replace is risky. With FAIL_ON_DESTROY=true the script exits with
# a non-zero status when a risky action is found, which stops the apply.
#
# Usage: terraform-destroy-guard.sh [plan.txt] [report.md]

set -euo pipefail

plan_file="${1:-plan.txt}"
report_file="${2:-destroy-report.md}"
fail_on_destroy="${FAIL_ON_DESTROY:-false}"

if [[ ! -f "${plan_file}" ]]; then
  echo "Terraform plan file not found: ${plan_file}" >&2
  exit 1
fi

summary_line="$(grep -E '^Plan: [0-9]+ to add, [0-9]+ to change, [0-9]+ to destroy\.$' "${plan_file}" | tail -n 1 || true)"

declare -a risky_resources=()
declare -a allowed_resources=()
declare -A renamed_repositories=()

is_membership_resource() {
  [[ "$1" =~ ^module\.teams\[\"[^\"]+\"\]\.github_team_membership\.members\[\"[^\"]+\"\]$ ]] ||
    [[ "$1" =~ ^module\.members\[\"[^\"]+\"\]\.github_membership\.this$ ]]
}

# Per-repository resources whose `repository` argument forces replacement on rename.
is_rebound_by_rename() {
  local address="$1"
  if [[ "${address}" =~ ^(module\.repositories\[\"[^\"]+\"\])\.(github_repository_collaborators\.this|github_branch_default\.this|github_repository_file\.(readme|codeowners))$ ]]; then
    [[ "${renamed_repositories[${BASH_REMATCH[1]}]:-false}" == "true" ]]
    return
  fi
  return 1
}

# Pass 1: find repositories whose name changes in place.
current_repository=""
while IFS= read -r line; do
  if [[ "${line}" =~ ^\ \ \#\ (module\.repositories\[\"[^\"]+\"\])\.github_repository\.this\ will\ be\ updated\ in-place$ ]]; then
    current_repository="${BASH_REMATCH[1]}"
    continue
  fi
  if [[ "${line}" =~ ^\ \ \#\  ]]; then
    current_repository=""
    continue
  fi
  if [[ -n "${current_repository}" && "${line}" =~ ^[[:space:]]*~\ name[[:space:]]*=.*\ -\> ]]; then
    renamed_repositories["${current_repository}"]=true
  fi
done < "${plan_file}"

# Pass 2: classify destroy and replace actions.
while IFS= read -r line; do
  if [[ "${line}" =~ ^\ \ \#\ (.+)\ (will\ be\ destroyed|must\ be\ replaced)$ ]]; then
    address="${BASH_REMATCH[1]}"
    if is_membership_resource "${address}" || is_rebound_by_rename "${address}"; then
      allowed_resources+=("${address}")
    else
      risky_resources+=("${address}")
    fi
  fi
done < "${plan_file}"

{
  if (( ${#risky_resources[@]} > 0 )); then
    echo "### :warning: Terraform destroy guard: risky changes detected"
    echo
    echo "The plan destroys or replaces resources that are not expected to be removed automatically:"
    printf -- "- \`%s\`\n" "${risky_resources[@]}"
    echo
    echo "Review the plan. If the destruction is intentional, run the **Terraform Governance** workflow manually with \`allow_destroy: true\`."
  else
    echo "### Terraform destroy guard: no risky changes"
  fi
  if (( ${#allowed_resources[@]} > 0 )); then
    echo
    echo "Expected changes (membership updates or rename re-binding):"
    printf -- "- \`%s\`\n" "${allowed_resources[@]}"
  fi
  if [[ -n "${summary_line}" ]]; then
    echo
    echo "${summary_line}"
  fi
} > "${report_file}"

cat "${report_file}"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  cat "${report_file}" >> "${GITHUB_STEP_SUMMARY}"
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "risky_count=${#risky_resources[@]}" >> "${GITHUB_OUTPUT}"
fi

if (( ${#risky_resources[@]} > 0 )) && [[ "${fail_on_destroy}" == "true" ]]; then
  echo "Destroy guard failed: ${#risky_resources[@]} risky change(s)." >&2
  exit 1
fi
