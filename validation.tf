# Configuration invariants.
#
# Repository invariants (protected branches, CODEOWNERS, topics, ...) describe the
# desired state of GitHub. The invariants below describe the declaration itself and
# are checked during `terraform plan`, before any change reaches GitHub.

locals {
  allowed_member_groups = toset(local.project_permission_levels)
  declared_usernames    = toset([for m in var.organization_members : lower(trimspace(m.username))])

  # CI1: project keys are slugs.
  invalid_project_slugs = sort([
    for project_key in keys(local.projects_raw) : project_key
    if !can(regex("^[a-z0-9-]+$", project_key))
  ])

  # CI2: project member groups are only read, write and review.
  unknown_member_groups = sort(flatten([
    for project in local.projects : [
      for group in keys(project.members) : "${project.slug}.${group}"
      if !contains(local.allowed_member_groups, group)
    ]
  ]))

  # CI3: every repository declares an explicit id.
  repositories_missing_ids = sort([
    for entry in local.repository_entries : trimspace(entry.definition.name)
    if length(trimspace(try(entry.definition.id, ""))) == 0
  ])

  # CI4: repository ids are slugs.
  invalid_repository_ids = sort([
    for id in keys(local.repositories_grouped) : id
    if !can(regex("^[a-z0-9-]+$", id))
  ])

  # CI5: repository ids are unique.
  duplicate_repository_ids = sort([
    for id, entries in local.repositories_grouped : id
    if length(entries) > 1
  ])

  # CI6: repository names are unique (GitHub names are case-insensitive).
  repository_names_by_lower = {
    for entry in local.repository_entries : lower(trimspace(entry.definition.name)) => entry.definition.name...
  }
  duplicate_repository_names = sort([
    for name, entries in local.repository_names_by_lower : name
    if length(entries) > 1
  ])

  # CI7: organization members are declared once (case-insensitive).
  member_usernames_by_lower = {
    for m in var.organization_members : lower(trimspace(m.username)) => m.username...
  }
  duplicate_member_usernames = sort([
    for username, entries in local.member_usernames_by_lower : username
    if length(entries) > 1
  ])

  # CI8: every project team member is a declared organization member.
  undeclared_team_members = sort(distinct(flatten([
    for team in values(local.teams) : [
      for member in team.members : "${team.name}/${member.username}"
      if !contains(local.declared_usernames, lower(member.username))
    ]
  ])))

  # CI9: every CODEOWNERS team is a managed, visible team with write access to the repository.
  invalid_owner_teams = sort(flatten([
    for id, repo in local.repositories : [
      for team in repo.owner_teams : "${id} -> ${team}"
      if !contains(keys(local.teams), team)
      || try(local.teams[team].privacy, "") != "closed"
      || !contains([for access in repo.team_access : access.team_slug if contains(["push", "maintain", "admin"], access.permission)], team)
    ]
  ]))
}

resource "terraform_data" "validate_configuration" {
  lifecycle {
    precondition {
      condition     = length(local.invalid_project_slugs) == 0
      error_message = "CI1: project keys in repositories.yaml must be slugs (lowercase letters, numbers, hyphens). Invalid: ${join(", ", local.invalid_project_slugs)}"
    }
    precondition {
      condition     = length(local.unknown_member_groups) == 0
      error_message = "CI2: project member groups must be read, write or review. Unknown: ${join(", ", local.unknown_member_groups)}"
    }
    precondition {
      condition     = length(local.repositories_missing_ids) == 0
      error_message = "CI3: every repository must declare an immutable id. Missing for: ${join(", ", local.repositories_missing_ids)}"
    }
    precondition {
      condition     = length(local.invalid_repository_ids) == 0
      error_message = "CI4: repository ids must be slugs (lowercase letters, numbers, hyphens). Invalid: ${join(", ", local.invalid_repository_ids)}"
    }
    precondition {
      condition     = length(local.duplicate_repository_ids) == 0
      error_message = "CI5: repository ids must be unique. Duplicates: ${join(", ", local.duplicate_repository_ids)}"
    }
    precondition {
      condition     = length(local.duplicate_repository_names) == 0
      error_message = "CI6: repository names must be unique (case-insensitive). Duplicates: ${join(", ", local.duplicate_repository_names)}"
    }
    precondition {
      condition     = length(local.duplicate_member_usernames) == 0
      error_message = "CI7: organization_members.auto.tfvars must declare each username once (case-insensitive). Duplicates: ${join(", ", local.duplicate_member_usernames)}"
    }
    precondition {
      condition     = length(local.undeclared_team_members) == 0
      error_message = "CI8: project members must be declared in organization_members.auto.tfvars. Undeclared (team/user): ${join(", ", local.undeclared_team_members)}"
    }
    precondition {
      condition     = length(local.invalid_owner_teams) == 0
      error_message = "CI9: CODEOWNERS teams must be managed, visible (closed) and have push, maintain or admin access. Invalid (repository -> team): ${join(", ", local.invalid_owner_teams)}"
    }
  }
}
