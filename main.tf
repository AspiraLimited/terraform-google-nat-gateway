/*
 * Copyright 2017 Google Inc.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *   http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

data "google_compute_network" "network" {
  name    = var.network
  project = var.network_project == "" ? var.project : var.network_project
}

data "google_compute_address" "default" {
  count   = var.ip_address_name == "" ? 0 : 1
  name    = var.ip_address_name
  project = var.network_project == "" ? var.project : var.network_project
  region  = var.region
}

data "google_compute_region_instance_group" "nat-group" {
  count     = local.opportunistic ? 0 : 1
  project   = var.project
  region    = var.region
  self_link = module.nat-gateway.instance_group
  # blocks defers reading of the data source until after all changes to the dependencies have been applied.
  depends_on = [module.nat-gateway]
}

data "google_compute_instance" "nat-server" {
  count     = local.opportunistic ? 0 : 1
  self_link = data.google_compute_region_instance_group.nat-group[0].instances[0].instance
}

# The same two for OPPORTUNISTIC, without depends_on: the instance does not change during the apply, so it is read during
# the plan. Otherwise every change of the MIG makes next_hop_instance and the outputs unknown, and Terraform deletes and
# creates the route while the instance keeps running. They are separate, because a reference to nat-group, or a
# precondition or postcondition here, would defer the read to the apply again.
data "google_compute_region_instance_group" "nat-group-opportunistic" {
  count     = local.opportunistic ? 1 : 0
  project   = var.project
  region    = var.region
  self_link = module.nat-gateway.instance_group
}

data "google_compute_instance" "nat-server-opportunistic" {
  count     = local.opportunistic ? 1 : 0
  self_link = data.google_compute_region_instance_group.nat-group-opportunistic[0].instances[0].instance # empty: the MIG is repairing the instance, run the plan again later
}

locals {
  opportunistic = var.update_policy_type == "OPPORTUNISTIC"
  nat_group     = concat(data.google_compute_region_instance_group.nat-group, data.google_compute_region_instance_group.nat-group-opportunistic)[0]
  nat_server    = concat(data.google_compute_instance.nat-server, data.google_compute_instance.nat-server-opportunistic)[0]
  zone          = var.zone == "" ? lookup(var.region_params[var.region], "zone") : var.zone
  name          = "${var.name}nat-gateway-${local.zone}"
  instance_tags = ["inst-${local.zonal_tag}", "inst-${local.regional_tag}"]
  zonal_tag     = "${var.name}nat-${local.zone}"
  regional_tag  = "${var.name}nat-${var.region}"
}

module "instance_template" {
  source             = "terraform-google-modules/vm/google//modules/instance_template"
  version            = "13.6.0"
  project_id         = var.project
  region             = var.region
  subnetwork         = var.subnetwork
  subnetwork_project = var.project
  can_ip_forward     = true
  tags               = compact(concat(local.instance_tags, var.nat_ig_tags))
  labels             = var.labels
  disk_labels        = var.labels
  disk_type          = var.disk_type
  service_account = {
    email  = var.service_account_email
    scopes = ["cloud-platform"]
  }
  machine_type         = var.machine_type
  min_cpu_platform     = var.min_cpu_platform
  name_prefix          = local.name
  source_image_family  = var.compute_image
  source_image_project = var.compute_family
  metadata             = var.metadata
  startup_script = templatefile(
    "${path.module}/config/startup.sh",
    {
      squid_enabled         = var.squid_enabled
      squid_config          = var.squid_config
      module_path           = path.module
      debug_utils_enabled   = var.debug_utils_enabled
      ops_agent_enabled     = var.ops_agent_enabled
      node_exporter_enabled = var.node_exporter_enabled
      node_exporter_version = var.node_exporter_version
      sysctl                = var.sysctl
      sing_box_config       = var.sing_box_config
      sing_box_version      = var.sing_box_version
      sing_box_sha256       = var.sing_box_sha256
    }
  )
  access_config = [{
    nat_ip       = try(google_compute_address.default.0.address, data.google_compute_address.default.0.address)
    network_tier = "PREMIUM"
  }]
}

# A fork of terraform-google-modules/vm/google, tag v15.4.1-lifecycle.1: the upstream module has no
# input for instance_lifecycle_policy. Go back to the registry when a release has it.
module "nat-gateway" {
  source             = "github.com/kam1kaze/terraform-google-vm//modules/mig?ref=dc57f2db3934bbea7463e4185992e01a01f59bd4"
  project_id         = var.project
  region             = var.region
  hostname           = local.name
  instance_template  = module.instance_template.self_link
  target_size        = 1
  wait_for_instances = "true"
  labels             = var.labels
  # With OPPORTUNISTIC the running instance can be older than the template, and a repair would bring the
  # old version back. With PROACTIVE the flag is not managed and keeps its value: the instance is on the
  # latest template anyway, and a planned change of the MIG replaces the route to it.
  instance_lifecycle_policy = local.opportunistic ? { force_update_on_repair = "YES" } : null
  update_policy = [{
    type                         = var.update_policy_type
    minimal_action               = "REPLACE"
    max_surge_fixed              = 0
    max_surge_percent            = null
    max_unavailable_fixed        = 3
    max_unavailable_percent      = null
    replacement_method           = "RECREATE"
    min_ready_sec                = 30
    instance_redistribution_type = var.stateful_internal_ip ? "NONE" : "PROACTIVE"
  }]
  stateful_ips = var.stateful_internal_ip ? [{
    interface_name = "nic0"
    delete_rule    = "NEVER"
    is_external    = false
  }] : []
  health_check = {
    type                = var.autohealing_enabled ? "http" : ""
    initial_delay_sec   = 30
    check_interval_sec  = 30
    healthy_threshold   = 1
    timeout_sec         = 10
    unhealthy_threshold = 5
    response            = ""
    proxy_header        = "NONE"
    port                = 80
    request             = ""
    request_path        = "/"
    host                = ""
    enable_logging      = false
  }
  distribution_policy_zones = [local.zone]
}

resource "google_compute_route" "nat-gateway" {
  for_each = toset(var.dest_ranges)
  name = format(
    "%v-route-%v",
    local.zonal_tag,
    replace(split("/", each.key)[0], ".", "-")
  )
  project                = var.project
  dest_range             = each.value
  network                = data.google_compute_network.network.self_link
  next_hop_instance      = local.nat_server.self_link
  next_hop_instance_zone = local.zone
  tags                   = var.use_target_tags ? compact(concat(tolist([local.regional_tag, local.zonal_tag]), var.tags)) : []
  priority               = var.route_priority
}

resource "google_compute_firewall" "nat-gateway" {
  count   = var.module_enabled ? 1 : 0
  name    = local.zonal_tag
  network = var.network
  project = var.project

  allow {
    protocol = "all"
  }

  source_tags = var.use_target_tags ? compact(concat(tolist([local.regional_tag, local.zonal_tag]), var.tags)) : []
  target_tags = compact(concat(local.instance_tags, var.tags))
}

resource "google_compute_address" "default" {
  count   = var.module_enabled && var.ip_address_name == "" ? 1 : 0
  name    = local.zonal_tag
  project = var.project
  region  = var.region
  labels  = var.labels
}
