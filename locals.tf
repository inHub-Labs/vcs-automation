locals {
  organization_role_catalog = {
    pull            = "all_repo_read"
    push            = "all_repo_write"
    triage          = "all_repo_triage"
    maintain        = "all_repo_maintain"
    admin           = "all_repo_admin"
    cicdadmin       = "ci_cd_admin"
    securitymanager = "security_manager"
    appmanager      = "app_manager"
  }

  repository_config_file = "repositories.yaml"
  projects_raw           = yamldecode(file("${path.module}/${local.repository_config_file}"))

  # Project permission groups and the repository permission each generated team receives.
  # The review team is the CODEOWNERS team, so it needs write access to be a valid code owner.
  project_permission_levels = ["read", "write", "review"]
  repository_permission_by_level = {
    read   = "pull"
    write  = "push"
    review = "push"
  }

  # Organization members (organization_members.auto.tfvars)

  # Grouping (`...`) tolerates duplicate keys, so the configuration invariants
  # below can report them with a clear message instead of a generic error.
  members_grouped = {
    for m in var.organization_members : trimspace(m.username) => {
      username = trimspace(m.username)
      role     = lower(trimspace(try(m.role, "member")))
    }...
  }
  members = { for username, entries in local.members_grouped : username => entries[0] }

  # GitHub always gives organization owners the maintainer role in teams;
  # declaring it explicitly avoids a permanent diff.
  organization_admin_usernames = toset([
    for member in local.members : lower(member.username)
    if member.role == "admin"
  ])

  # Projects (repositories.yaml)

  projects = [
    for project_key, project in local.projects_raw : {
      slug         = lower(trimspace(project_key))
      members      = try(project.members, {})
      repositories = try(project.repositories, [])
    }
  ]

  # Every project always gets the full set of read/write/review teams,
  # even when a group is empty, so the teams are stable owners.
  teams = {
    for team in flatten([
      for project in local.projects : [
        for level in local.project_permission_levels : {
          name        = "${project.slug}-${level}"
          description = "Auto-generated ${level} team for project ${project.slug}."
          privacy     = "closed"
          members = [
            for raw_member in try(project.members[level], []) : {
              username = trimspace(try(raw_member.username, tostring(raw_member)))
              role = contains(
                local.organization_admin_usernames,
                lower(trimspace(try(raw_member.username, tostring(raw_member))))
              ) ? "maintainer" : lower(trimspace(try(raw_member.role, "member")))
            }
            if length(trimspace(try(raw_member.username, tostring(raw_member), ""))) > 0
          ]
        }
      ]
    ]) : team.name => team
  }

  repository_entries = flatten([
    for project in local.projects : [
      for repo in project.repositories : {
        project_slug = project.slug
        definition   = repo
      }
    ]
  ])

  # Repositories are keyed by the immutable `id`, so changing `name` renames the
  # GitHub repository in place instead of destroying and recreating it.
  repositories_grouped = {
    for entry in local.repository_entries : trimspace(try(entry.definition.id, entry.definition.name)) => {
      id                    = trimspace(try(entry.definition.id, entry.definition.name))
      name                  = trimspace(entry.definition.name)
      project_slug          = entry.project_slug
      description           = trimspace(try(entry.definition.description, ""))
      archived              = try(entry.definition.archived, try(entry.definition.archive, false))
      branch_strategy       = length(trimspace(try(entry.definition.branch_strategy, ""))) > 0 ? lower(replace(replace(trimspace(entry.definition.branch_strategy), "-", "_"), " ", "_")) : null
      visibility            = length(trimspace(try(entry.definition.visibility, ""))) > 0 ? lower(trimspace(entry.definition.visibility)) : "private"
      strategy_configurable = try(entry.definition.strategy_configurable, {})
      owner_teams           = ["${entry.project_slug}-review"]
      team_access = [
        for level in local.project_permission_levels : {
          team_slug  = "${entry.project_slug}-${level}"
          permission = local.repository_permission_by_level[level]
        }
      ]
      topics = distinct(concat(
        [
          for topic in try(entry.definition.topics, []) :
          lower(trimspace(topic))
          if length(trimspace(topic)) > 0
        ],
        [entry.project_slug, "terraform-managed"]
      ))
    }...
  }
  repositories = { for id, entries in local.repositories_grouped : id => entries[0] }

  role_assignments_by_alias = {
    for role_alias, teams in var.role_assignment :
    lower(trimspace(role_alias)) => try(tolist(teams), [])
    if length(trimspace(role_alias)) > 0
  }

  org_role_team_pairs = flatten([
    for role_alias, teams in local.role_assignments_by_alias : [
      for team_slug in try(tolist(teams), []) : {
        role_key  = lower(local.organization_role_catalog[role_alias])
        role_name = local.organization_role_catalog[role_alias]
        team_slug = trimspace(team_slug)
      }
      if length(trimspace(team_slug)) > 0
    ]
  ])

  org_role_team_assignments = {
    for assignment in local.org_role_team_pairs :
    "${assignment.role_key}::${lower(assignment.team_slug)}" => assignment
  }

  # org_settings = {
  #   for key, value in var.organization_settings :
  #   key => value
  #   if value != null
  # }
}
