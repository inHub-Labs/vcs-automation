# VCS Automation (GitHub Organization Management)

This repository manages GitHub Organization governance with Terraform:
- projects and their repositories;
- repository-level branch strategy and rulesets;
- auto-generated project teams, team memberships and repository access;
- `CODEOWNERS` generated from the project review team;
- organization members.

Projects and repositories are declared in `repositories.yaml`; organization-level inputs use `*.auto.tfvars` files.

## What Is Active Now

Enabled in root `main.tf`:
- `module.repositories`
- `module.members`
- `module.teams`

Currently commented out (not applied, require a paid GitHub plan):
- `module.org_roles`
- `module.org_settings`
- `module.organization_rulesets`

## Quick Workflow

1. Create a branch from `main`.
2. Update one or more input files:
- `repositories.yaml`
- `organization_members.auto.tfvars`
- `role_assignments.auto.tfvars` (future use, module is disabled now)
- `organization_settings.auto.tfvars` (future use, module is disabled now)
3. Open a PR to `main`.
4. Wait for successful `fmt/init/validate/plan` in PR checks.
5. After merge to `main`, workflow runs `terraform apply`.

## Full Configuration Reference

### 1) `repositories.yaml`

Each top-level key is a **project**. A project declares its members grouped by permission level and the repositories it owns:

```yaml
inhub-labs:
  members:
    read: []
    write:
      - NarMadat
    review:
      - gnersisyann
  repositories:
    - id: sample-repo
      name: sample-repo
      description: Sample description
      topics: [service]
      branch_strategy: github_flow
      visibility: public
```

Project keys must be slugs: lowercase letters, numbers and hyphens.

Project `members` groups:
- `read`, `write`, `review` (`list`, optional, default: `[]`)
- an entry is a username string or an object `{ username, role }` with `role` = `member|maintainer` (default `member`)
- organization admins are always added with the `maintainer` role, matching GitHub behaviour

Repository fields:
- `id` (`string`, required, slug, unique; immutable Terraform identity of the repository)
- `name` (`string`, required, non-empty; the actual GitHub repository name, may change)
- `description` (`string`, required, non-empty)
- `topics` (`list(string)`, optional)
- `branch_strategy` (`github_flow|simplified_gitflow|gitflow`, optional, default: `null`)
- `visibility` (`public|private|internal`, optional, default: `private`)
- `archived` (`bool`, optional, default: `false`; `archive` is accepted as an alias)
- `strategy_configurable` (`object`, optional, default: `{}`)

Normalization and defaults:
- `branch_strategy` is normalized to lower case with `-` and spaces converted to `_`.
- `visibility` defaults to `private` when omitted or empty.
- `topics` are trimmed and normalized to lower case.
- the project slug and the `terraform-managed` topic are always added.

### Project Teams and Access Model

For every project Terraform always generates three teams, even when a group is empty, so they stay stable owners:

| Team | Members from | Repository permission |
|---|---|---|
| `<project>-read` | `members.read` | `pull` |
| `<project>-write` | `members.write` | `push` |
| `<project>-review` | `members.review` | `push` |

Each repository of the project receives access for all three teams. Access is granted only through these teams; direct user collaborators are not supported.

`CODEOWNERS` of each repository is generated as `* @<organization>/<project>-review`. Every branch strategy preset requires Code Owner review on protected branches, so the review team must approve changes. The review team gets `push` access because GitHub accepts only teams with write access as code owners.

### Configuration Invariants

Besides the repository invariants enforced on GitHub (protected branches, CODEOWNERS, topics), the declaration itself is checked during `terraform plan` by preconditions in [`validation.tf`](./validation.tf). A violation stops the plan before any change reaches GitHub, and the pull request check fails with a message that names the offending entries.

| ID | Invariant |
|---|---|
| CI1 | Project keys in `repositories.yaml` are slugs (`^[a-z0-9-]+$`). |
| CI2 | Project member groups are only `read`, `write`, `review`. |
| CI3 | Every repository declares an explicit `id`. |
| CI4 | Repository `id` values are slugs. |
| CI5 | Repository `id` values are unique. |
| CI6 | Repository names are unique (case-insensitive, like GitHub). |
| CI7 | Each username is declared once in `organization_members.auto.tfvars` (case-insensitive). |
| CI8 | Every project team member is a declared organization member. |
| CI9 | Every CODEOWNERS team is a managed, visible (`closed`) team with `push`, `maintain` or `admin` access to the repository. |

All modules depend on `terraform_data.validate_configuration`, so nothing is applied while an invariant is violated. Field-level checks (allowed values, non-empty strings, `strategy_configurable` keys) remain as variable validations and module preconditions.

### Repository Lifecycle

- **Identity.** Repositories are keyed by `id`, not by `name`. Keep `id` unchanged for the whole life of the repository.
- **Rename.** Change only `name`. Terraform renames the GitHub repository in place; history, issues and pull requests are preserved. Dependent per-repository resources (collaborators, bootstrap files, default branch) may be re-created for the new name.
- **Retire.** Set `archived: true` and keep the entry in `repositories.yaml`. The repository becomes read-only but is not deleted.
- **Deletion protection.** `github_repository` has `prevent_destroy = true`. Removing a repository entry or changing its `id` makes `terraform plan` fail instead of deleting the repository. To recover, restore the entry with the same `id` and `name`, then archive it if needed.

### Branch Strategy Presets

`github_flow`:
- protected branches: `main`
- allowed branch names: `main`, `feature/*`
- default merge methods for `main`: `["squash"]`

`simplified_gitflow`:
- creates `develop` branch
- protected branches: `main`, `develop`
- allowed branch names: `main`, `develop`, `feature/*`, `hot-fix/*`
- default merge methods:
  - `main`: `["squash"]`
  - `develop`: `["merge", "squash"]`

`gitflow`:
- creates `develop` branch
- protected branches: `main`, `develop`, `release/*`
- allowed branch names: `main`, `develop`, `feature/*`, `release/*`, `hot-fix/*`
- default merge methods:
  - `main`: `["merge", "squash"]`
  - `develop`: `["merge", "squash"]`
  - `release/*`: `["merge"]`

Baseline protection behavior:
- PR required before merge;
- force push blocked;
- delete restricted for `main`;
- required approvals:
  - `gitflow.main` = `2`
  - all other protected branches = `1`;
- stale approvals dismissed;
- Code Owner review required (project review team);
- review conversation resolution required;
- required status checks are enabled only when non-empty checks are provided for a branch.

### `strategy_configurable` (allowed overrides)

```yaml
strategy_configurable:
  required_approvals:
    main: 2
  status_checks:
    main: [ci/build, ci/test]
  require_linear_history:
    main: true
  require_code_owner_review:
    main: true
  require_approval_of_most_recent_push:
    main: true
  allowed_merge_methods:
    main: [squash, rebase]
```

Rules:
- `required_approvals`: `0..10`
- `allowed_merge_methods`: only `merge|squash|rebase`, list must be non-empty
- keys in `strategy_configurable` must match protected branches of the selected strategy:
  - `github_flow`: `main`
  - `simplified_gitflow`: `main`, `develop`
  - `gitflow`: `main`, `develop`, `release/*`
- invalid keys cause Terraform precondition error.

If `branch_strategy` is omitted or `null`:
- no strategy branches are created;
- no repository branch rulesets are created;
- default branch stays at `repository_init_branch` (`main` by default).

### 2) `organization_members.auto.tfvars`

```hcl
organization_members = [
  {
    username = "some-user"
    role     = "member"
  }
]
```

Fields:
- `username` (`string`, required, non-empty)
- `role` (`member|admin`, optional, default: `member`)

Resource used: `github_membership`.

Declare organization owners with `role = "admin"`: their team memberships are generated with the `maintainer` role.

### 3) `role_assignments.auto.tfvars` (module currently disabled)

```hcl
role_assignment = {
  pull      = ["platform-team"]
  cicdadmin = ["devops-team"]
}
```

Supported aliases:
- `pull`
- `push`
- `triage`
- `maintain`
- `admin`
- `cicdadmin`
- `securitymanager`
- `appmanager`

Alias mapping:
- `pull -> all_repo_read`
- `push -> all_repo_write`
- `triage -> all_repo_triage`
- `maintain -> all_repo_maintain`
- `admin -> all_repo_admin`
- `cicdadmin -> ci_cd_admin`
- `securitymanager -> security_manager`
- `appmanager -> app_manager`

Behavior:
- module queries available org roles via `data.github_organization_roles`;
- unknown requested role key causes Terraform precondition error;
- assignments are created via `github_organization_role_team`;
- direct user role assignments are not supported by the input model.
- while `module.org_roles` is disabled, the resolved assignments are exposed as the `planned_organization_role_assignments` output, so the input is still validated and visible in `terraform plan`.

### 4) `organization_settings.auto.tfvars` (module currently disabled)

File exists, but `module.org_settings` is commented in root.

Example:

```hcl
organization_settings = {
  billing_email                   = "finance@example.com"
  default_repository_permission   = "read"
  members_can_create_repositories = false
}
```

When module is enabled, supported fields are:
- `billing_email`
- `has_organization_projects`
- `has_repository_projects`
- `default_repository_permission`
- `members_can_create_repositories`
- `members_can_create_public_repositories`
- `members_can_create_private_repositories`
- `members_can_create_internal_repositories`
- `members_can_create_pages`
- `members_can_create_public_pages`
- `members_can_create_private_pages`
- `members_can_fork_private_repositories`
- `web_commit_signoff_required`
- `advanced_security_enabled_for_new_repositories`
- `dependabot_alerts_enabled_for_new_repositories`
- `dependabot_security_updates_enabled_for_new_repositories`
- `dependency_graph_enabled_for_new_repositories`
- `secret_scanning_enabled_for_new_repositories`
- `secret_scanning_push_protection_enabled_for_new_repositories`

## Examples (Collapsible)

<details>
<summary>Example: repository without branch strategy</summary>

```yaml
platform:
  members:
    write: [Samvel27]
    review: [gnersisyann]
  repositories:
    - id: service-no-strategy
      name: service-no-strategy
      description: Repository without strategy rulesets
      topics: [service]
```

Effect:
- repository is created with `platform-read/write/review` team access;
- `README.md` and `CODEOWNERS` (`* @<org>/platform-review`) are created;
- strategy branches/rulesets are not created.

</details>

<details>
<summary>Example: github_flow with custom required checks</summary>

```yaml
platform:
  members:
    write: [Samvel27]
    review: [gnersisyann]
  repositories:
    - id: service-github-flow
      name: service-github-flow
      description: GitHub flow with checks
      topics: [service, api]
      branch_strategy: github_flow
      strategy_configurable:
        status_checks:
          main: [ci/build, ci/test]
```

</details>

<details>
<summary>Example: gitflow with release/* overrides</summary>

```yaml
platform:
  members:
    review: [gnersisyann]
  repositories:
    - id: service-gitflow
      name: service-gitflow
      description: Full gitflow profile
      branch_strategy: gitflow
      strategy_configurable:
        required_approvals:
          main: 2
          develop: 1
          release/*: 1
        allowed_merge_methods:
          main: [merge, squash]
          develop: [merge, squash]
          release/*: [merge]
```

</details>

<details>
<summary>Example: rename and archive</summary>

```yaml
    - id: service-gitflow          # unchanged
      name: service-gitflow-v2     # renamed in place
      description: Full gitflow profile
      archived: true               # retired, read-only, not deleted
```

</details>

<details>
<summary>Example: organization_members.auto.tfvars</summary>

```hcl
organization_members = [
  { username = "Samvel27", role = "member" },
  { username = "gnersisyann", role = "admin" }
]
```

</details>

<details>
<summary>Example: role_assignments.auto.tfvars (full)</summary>

```hcl
role_assignment = {
  pull            = ["platform-team"]
  push            = ["release-team"]
  triage          = ["support-team"]
  maintain        = ["maintainers-team"]
  admin           = ["org-admin-team"]
  cicdadmin       = ["devops-team"]
  securitymanager = ["security-team"]
  appmanager      = ["github-apps-team"]
}
```

</details>

<details>
<summary>Example: organization_settings.auto.tfvars (future use)</summary>

```hcl
organization_settings = {
  billing_email                                                = "finance@example.com"
  default_repository_permission                                = "read"
  members_can_create_repositories                              = false
  members_can_fork_private_repositories                        = false
  advanced_security_enabled_for_new_repositories               = true
  dependabot_alerts_enabled_for_new_repositories               = true
  dependabot_security_updates_enabled_for_new_repositories     = true
  dependency_graph_enabled_for_new_repositories                = true
  secret_scanning_enabled_for_new_repositories                 = true
  secret_scanning_push_protection_enabled_for_new_repositories = true
}
```

</details>

## Auto-Generated in Each Managed Repository

- `README.md` bootstrap file with link to `vcs-automation` (created once, later edits are not overwritten)
- `CODEOWNERS` generated from the project review team (`* @<organization>/<project>-review`)
- default branch behavior:
  - without strategy: `repository_init_branch` (`main`)
  - with strategy: `main` and `develop` when strategy requires it

## Important Edge Cases

- empty usernames in project groups are filtered during normalization.
- if `strategy_configurable` contains unsupported branch keys for selected strategy, `terraform plan` fails with precondition error.
- an archived repository is read-only on GitHub; archive it as the last change to that repository.
- root variables for advanced repository toggles (`has_wiki`, merge settings, etc.) are currently not passed from root module call, so repository module defaults are used.

## Architecture

- [`locals.tf`](./locals.tf): input loading and normalization.
- [`main.tf`](./main.tf): module orchestration.
- [`validation.tf`](./validation.tf): configuration invariants checked before apply.
- [`modules/repository`](./modules/repository): repositories, branches, rulesets, collaborators, bootstrap files.
- [`modules/organization/team`](./modules/organization/team): generated project teams and memberships.
- [`modules/organization/membership`](./modules/organization/membership): org memberships.
- [`modules/organization/org_roles`](./modules/organization/org_roles): organization role assignments (implemented, disabled in root).
- [`modules/organization/org_settings`](./modules/organization/org_settings): org settings (implemented, disabled in root).
- [`modules/organization/rulesets`](./modules/organization/rulesets): org-wide rulesets (implemented, disabled in root).

## Automation Identity

Terraform authenticates to GitHub as a GitHub App (`TF_GITHUB_APP_ID`, `TF_GITHUB_APP_INSTALLATION_ID`, `TF_GITHUB_APP_PRIVATE_KEY` repository secrets).

The app ID is also passed to Terraform as `TF_VAR_github_app_id`. Every managed repository ruleset lists this app as its only bypass actor (`actor_type = "Integration"`, `bypass_mode = "always"`), so Terraform can keep bootstrap files such as `CODEOWNERS` up to date on protected branches. People never bypass rulesets: every human change still goes through a pull request. If `github_app_id` is not set, no bypass is configured.

## CI/CD

- [`terraform-pr-validation.yml`](./.github/workflows/terraform-pr-validation.yml) (every pull request to `main`):
  - `terraform fmt -check`, `init`, `validate`, `plan` (configuration invariants are checked here)
  - destroy guard in report-only mode
  - PR comment with results and the destroy guard report; Terraform errors (for example, violated configuration invariants or `prevent_destroy`) are included and expanded
  - newer pushes to the same PR cancel the previous run
- [`terraform.yml`](./.github/workflows/terraform.yml) (push to `main` that changes Terraform inputs, or manual run):
  - `terraform init/validate/plan`
  - destroy guard (blocking), then `terraform apply` on `main`
  - plan, apply and metrics are uploaded as artifacts
- [`drift-check.yml`](./.github/workflows/drift-check.yml) (daily at 06:00 UTC and on demand):
  - `terraform plan -detailed-exitcode` against the live organization
  - opens or updates an issue labelled `drift` when GitHub differs from the configuration, and closes it once the drift is gone
- [`linter.yml`](./.github/workflows/linter.yml):
  - Super-Linter run (TFLint, YAML, GitHub Actions)
  - PR comment with result

### Pipeline Safeguards

- **Destroy guard.** [`terraform-destroy-guard.sh`](./.github/scripts/terraform-destroy-guard.sh) reads the plan and lists every resource that will be destroyed or replaced. Team and organization membership removals and the re-binding of per-repository resources after a repository rename are expected; anything else is risky. Risky actions fail the apply job before `terraform apply`. To apply an intentional destruction, run **Terraform Governance** manually (`workflow_dispatch`) from `main` with `allow_destroy: true`.
- **Serialized applies.** All runs that use the shared state share the `terraform-state` concurrency group and are queued, never cancelled mid-apply.
- **Path filters.** The apply workflow runs only when Terraform code, inputs, the lock file, the workflow or its scripts change; documentation-only merges do not touch GitHub.
- **No persisted credentials.** `actions/checkout` runs with `persist-credentials: false`, so the job token is not left in the working copy used by Terraform.

### Drift Detection

Manual changes in the GitHub UI (for example, weakening a ruleset) make the live state differ from the configuration. The drift check runs every day and on demand:

- exit code `0`: no drift; an open `drift` issue, if any, is closed with a comment;
- exit code `2`: drift; the `Configuration drift detected` issue is opened (or commented) with the list of affected resources and the full plan;
- exit code `1`: the plan failed; the job fails.

To resolve drift, either re-run **Terraform Governance** to restore the declared state, or change the configuration through a pull request. GitHub pauses scheduled workflows in repositories without activity for 60 days; any commit re-enables them.
