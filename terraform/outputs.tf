output "vcn_id" {
  value       = oci_core_vcn.main.id
  description = "VCN OCID."
}

output "public_subnet_id" {
  value       = oci_core_subnet.public.id
  description = "Public subnet OCID used by the launcher script."
}

output "public_subnet_cidr" {
  value       = oci_core_subnet.public.cidr_block
  description = "Public subnet CIDR block."
}

output "controller_instance_id" {
  value       = oci_core_instance.controller.id
  description = "Controller instance OCID."
}

output "controller_instance_name" {
  value       = oci_core_instance.controller.display_name
  description = "Controller instance display name."
}

output "controller_image_name" {
  value       = local.controller_image_name
  description = "Controller image selected by Terraform."
}

output "a1_image_name" {
  value       = local.a1_image_name
  description = "Target A1 image selected by Terraform."
}
