/**
 * Copyright 2019 Google LLC
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

# The managed instance group of the gateway. A cut-down copy of modules/mig 13.6.0 from
# terraform-google-modules/vm/google, because that one has no input for instance_lifecycle_policy.
# The resource names are the same as there, so existing gateways keep their addresses in the state.

resource "google_compute_region_instance_group_manager" "mig" {
  provider           = google-beta # min_ready_sec
  project            = var.project
  region             = var.region
  name               = "${var.name}-mig"
  base_instance_name = var.name
  target_size        = 1
  wait_for_instances = true

  version {
    name              = "${var.name}-mig-version-0"
    instance_template = var.instance_template
  }

  distribution_policy_zones = [var.zone]

  update_policy {
    type                         = var.update_policy_type
    minimal_action               = "REPLACE"
    replacement_method           = "RECREATE"
    max_surge_fixed              = 0
    max_unavailable_fixed        = 3
    min_ready_sec                = 30
    instance_redistribution_type = "PROACTIVE"
  }

  # With OPPORTUNISTIC the running instance can be older than the template, and a repair would bring the
  # old version back. With PROACTIVE the flag is not managed: the instance is on the latest template
  # anyway, and any change of the MIG replaces the route to it.
  dynamic "instance_lifecycle_policy" {
    for_each = var.update_policy_type == "OPPORTUNISTIC" ? [1] : []
    content {
      force_update_on_repair = "YES"
    }
  }

  dynamic "auto_healing_policies" {
    for_each = google_compute_health_check.http
    content {
      health_check      = auto_healing_policies.value.self_link
      initial_delay_sec = 30
    }
  }

  all_instances_config {
    labels = var.labels
  }

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [distribution_policy_zones]
  }

  timeouts {
    create = "5m"
    update = "5m"
    delete = "15m"
  }
}

resource "google_compute_health_check" "http" {
  count               = var.autohealing_enabled ? 1 : 0
  project             = var.project
  name                = "${var.name}-http-healthcheck"
  check_interval_sec  = 30
  healthy_threshold   = 1
  timeout_sec         = 10
  unhealthy_threshold = 5

  http_health_check {
    port         = 80
    request_path = "/"
    proxy_header = "NONE"
  }

  log_config {
    enable = false
  }
}
