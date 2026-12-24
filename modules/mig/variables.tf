variable "project" {
  description = "The project of the instance group"
  type        = string
}

variable "region" {
  description = "The region of the instance group"
  type        = string
}

variable "zone" {
  description = "The zone of the instance"
  type        = string
}

variable "name" {
  description = "Base name of the instance, also the prefix of the MIG and health check names"
  type        = string
}

variable "instance_template" {
  description = "Self link of the instance template"
  type        = string
}

variable "update_policy_type" {
  description = "PROACTIVE or OPPORTUNISTIC, see the variable of the root module"
  type        = string
}

variable "autohealing_enabled" {
  description = "Recreate the instance when the HTTP health check fails"
  type        = bool
}

variable "labels" {
  description = "Labels added to the instance"
  type        = map(string)
}
