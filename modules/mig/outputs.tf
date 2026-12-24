output "instance_group" {
  description = "URL of the instance group"
  value       = google_compute_region_instance_group_manager.mig.instance_group
}
