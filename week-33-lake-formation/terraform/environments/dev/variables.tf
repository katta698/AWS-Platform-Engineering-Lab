variable "region" {
  type    = string
  default = "us-east-1"
}

# The role a human (and the screenshot tooling) uses in the console. It must be
# a Lake Formation administrator or the grants cannot be made or photographed.
variable "console_role_name" {
  type    = string
  default = "OrganizationAccountAccessRole"
}
