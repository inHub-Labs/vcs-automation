output "repositories" {
  value = {
    for repo_id, repo_module in module.repositories : repo_id => {
      name     = repo_module.name
      html_url = repo_module.html_url
      repo_id  = repo_module.repo_id
    }
  }
}

output "teams" {
  description = "All managed GitHub teams."
  value = {
    for team_name, team_module in module.teams : team_name => {
      name = team_module.name
      slug = team_module.slug
      id   = team_module.id
    }
  }
}

output "members" {
  description = "All managed org members and their roles."
  value = {
    for username, member_module in module.members : username => {
      username = member_module.username
      role     = member_module.role
    }
  }
}

output "planned_organization_role_assignments" {
  description = "Organization role assignments declared in role_assignments.auto.tfvars. They are applied only when module.org_roles is enabled (requires a paid GitHub plan)."
  value       = local.org_role_team_assignments
}

# output "organization_role_assignments" {
#   description = "Managed organization role assignments."
#   value       = module.org_roles.assignments
# }
