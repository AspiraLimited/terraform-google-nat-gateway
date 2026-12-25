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

variable "module_enabled" {
  description = "To disable this module, set this to false"
  default     = true
}

variable "project" {
  description = "The project to deploy to, if not set the default provider project is used."
  default     = ""
}

variable "network" {
  description = "The network to deploy to"
  default     = "default"
}

variable "network_project" {
  description = "Name of the project for the network. Useful for shared VPC. Default is var.project."
  default     = ""
}

variable "subnetwork" {
  description = "The subnetwork to deploy to"
  default     = "default"
}

variable "region" {
  description = "The region to create the nat gateway instance in."
}

variable "zone" {
  description = "Override the zone used in the `region_params` map for the region."
  default     = ""
}

variable "name" {
  description = "Prefix added to the resource names, for example 'prod-'. By default, resources will be named in the form of '<name>nat-gateway-<zone>'"
  default     = ""
}

variable "ip_address_name" {
  description = "Name of an existing reserved external address to use."
  default     = ""
}

variable "disk_type" {
  description = "Boot disk type, can be either pd-ssd, local-ssd, pd-standard, pd-balanced, hyperdisk-balanced etc"
  type        = string
  default     = "pd-standard"
}

variable "tags" {
  description = "Additional compute instance network tags to apply route to."
  type        = list(string)
  default     = []
}

variable "use_target_tags" {
  description = "Weather or not to use tags to target the NAT Gateway route or use the entire network"
  type        = bool
  default     = true
}

variable "nat_ig_tags" {
  description = "Tags for all the NAT Gateway instances"
  type        = list(string)
  default     = []
}

variable "route_priority" {
  description = "The priority for the Compute Engine Route"
  default     = 800
}

variable "machine_type" {
  description = "The machine type for the NAT gateway instances"
  default     = "n1-standard-2"
}

variable "min_cpu_platform" {
  description = "Specifies a minimum CPU platform. Applicable values are the friendly names of CPU platforms, such as Intel Haswell or Intel Skylake. See the complete list: https://cloud.google.com/compute/docs/instances/specify-min-cpu-platform"
  default     = null
}

variable "compute_image" {
  description = "Image used for NAT compute VMs."
  default     = "ubuntu-2404-lts-amd64"
}

variable "compute_family" {
  description = "Image family used for NAT compute VMs."
  default     = "ubuntu-os-cloud"
}

variable "ip" {
  description = "Override the internal IP. If not provided, an internal IP will automatically be assigned."
  default     = ""
}

variable "squid_enabled" {
  description = "Enable squid3 proxy on port 3128."
  default     = "false"
}

variable "debug_utils_enabled" {
  description = "Install bind9-dnsutils and traceroute for debugging purposes"
  default     = "false"
}

variable "ops_agent_enabled" {
  description = "Enable ops agent"
  default     = "true"
}

variable "squid_config" {
  description = "The squid config file to use. If not specifed the module file config/squid.conf will be used."
  default     = ""
}

variable "metadata" {
  description = "Metadata to be attached to the NAT gateway instance"
  type        = map(any)
  default     = {}
}

variable "ssh_fw_rule" {
  description = "Whether or not the SSH Firewall Rule should be created"
  default     = true
}

variable "ssh_source_ranges" {
  description = "Network ranges to allow SSH from"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "labels" {
  description = "Labels added to instances."
  type        = map(any)
  default     = {}
}

variable "service_account_email" {
  description = "The email of the service account for the instance template."
  default     = "default"
}

variable "autohealing_enabled" {
  description = "Enable instance autohealing using http health check"
  default     = false
}

variable "sing_box_config" {
  description = "Content of the sing-box config file (JSON). If set, the startup script installs sing-box as a systemd service with low priority. If empty, nothing is installed and the instance template does not change. The module does not limit who can connect: do it in the config (source_ip_cidr) and in the firewall, otherwise it can become an open proxy. The systemd unit drops private and link-local addresses in both directions: clients from such addresses cannot connect, and such destinations, including the metadata server, are not reachable. It is only a second barrier: block the destinations you do not want in the config too. The value is readable in the instance metadata: no passwords or keys here."
  type        = string
  default     = ""

  validation {
    condition     = var.sing_box_config == "" || can(jsondecode(var.sing_box_config))
    error_message = "sing_box_config must be valid JSON."
  }
}

variable "sing_box_version" {
  description = "sing-box version, without the leading v. Change it together with sing_box_sha256."
  type        = string
  default     = "1.14.11"
}

variable "sing_box_sha256" {
  description = "sha256 of sing-box-<version>-linux-<arch>.tar.gz from the GitHub release, by architecture (dpkg --print-architecture)"
  type        = map(string)
  default = {
    amd64 = "4ee312005becc6cdb9315508f42238d2908eac62cde895d2000aa278ec7feeec"
    arm64 = "ec4d676f4f92b6f75065eb9b8e5ea9a3f4181d0624ba1517b5bebd4409bf4182"
  }
}

variable "sysctl" {
  description = "Extra kernel settings of the gateway, for example { \"net.netfilter.nf_conntrack_tcp_timeout_time_wait\" = \"60\" }. The startup script writes them to /etc/sysctl.d and applies them. A setting that the kernel does not accept is only reported. A setting of the module, for example net.netfilter.nf_conntrack_max, is replaced by the value given here. Forwarding settings are not allowed: the gateway needs forwarding."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name, value in var.sysctl : can(regex("^[A-Za-z0-9_./-]+$", name)) && can(regex("^[^\r\n]+$", value))])
    error_message = "sysctl must be a map of kernel setting names to one-line values."
  }

  validation {
    condition     = alltrue([for name in keys(var.sysctl) : !strcontains(name, "forward")])
    error_message = "sysctl must not change forwarding: without it NAT does not work."
  }
}

variable "update_policy_type" {
  description = "PROACTIVE: a changed instance template makes the MIG recreate the instance. OPPORTUNISTIC: a changed template does not touch the running instance or the route to it. The new template is used when you recreate the instance by hand and when the MIG repairs it. Going back to PROACTIVE replaces the route in the same apply, and recreates the instance if it is not on the latest template: do it for one gateway at a time."
  type        = string
  default     = "PROACTIVE"

  validation {
    condition     = contains(["PROACTIVE", "OPPORTUNISTIC"], var.update_policy_type)
    error_message = "update_policy_type must be PROACTIVE or OPPORTUNISTIC."
  }
}

variable "region_params" {
  description = "Map of default zones and IPs for each region. Can be overridden using the `zone` and `ip` variables."
  type        = map(any)

  default = {
    asia-east1 = {
      zone = "asia-east1-b"
    }

    asia-east2 = {
      zone = "asia-east2-b"
    }

    asia-northeast1 = {
      zone = "asia-northeast1-b"
    }

    asia-south1 = {
      zone = "asia-south1-b"
    }

    asia-southeast1 = {
      zone = "asia-southeast1-b"
    }

    australia-southeast1 = {
      zone = "australia-southeast1-b"
    }

    europe-north1 = {
      zone = "europe-north1-b"
    }

    europe-west1 = {
      zone = "europe-west1-b"
    }

    europe-west2 = {
      zone = "europe-west2-b"
    }

    europe-west3 = {
      zone = "europe-west3-b"
    }

    europe-west4 = {
      zone = "europe-west4-b"
    }

    northamerica-northeast1 = {
      zone = "northamerica-northeast1-b"
    }

    southamerica-east1 = {
      zone = "southamerica-east1-b"
    }

    us-central1 = {
      zone = "us-central1-f"
    }

    us-east1 = {
      zone = "us-east1-b"
    }

    us-east4 = {
      zone = "us-east4-b"
    }

    us-west1 = {
      zone = "us-west1-b"
    }

    us-west2 = {
      zone = "us-west2-b"
    }
  }
}

variable "dest_ranges" {
  description = "The destination IPv4 address range that this route applies to"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_exporter_enabled" {
  description = "Enable node exporter"
  type        = string
  default     = "true"
}

variable "node_exporter_version" {
  description = "Node exporter version"
  type        = string
  default     = "1.9.1"
}

variable "gvnic_version" {
  description = "Deprecated, has no effect: the instance runs the network driver of its kernel. Kept only for callers that set it."
  type        = string
  default     = "1.4.5"
}

variable "stateful_internal_ip" {
  description = "Keep the internal IP of the NAT instance across recreates, autohealing and updates (stateful internal IP on the MIG, delete_rule NEVER). Everything keyed on the internal address (Endpoints, probe peers) then survives a recreate. Setting it also sets instance_redistribution_type to NONE, which a regional MIG with a stateful policy requires (the MIG is single-zone anyway). On an existing MIG GCP promotes the in-use ephemeral address to a static one. The reserved address outlives a permanent deletion of the MIG and must then be released by hand. Does not change the instance template."
  type        = bool
  default     = false
}
