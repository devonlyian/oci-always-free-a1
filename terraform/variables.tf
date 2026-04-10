variable "oci_profile" {
  description = "OCI CLI config profile name."
  type        = string
  default     = "DEFAULT"
}

variable "region" {
  description = "OCI region identifier."
  type        = string
}

variable "compartment_ocid" {
  description = "Compartment OCID for networking resources. Root compartment uses the tenancy OCID."
  type        = string
}

variable "tenancy_ocid" {
  description = "Tenancy OCID used for tenancy-scoped resources and platform image lookup."
  type        = string
}

variable "resource_prefix" {
  description = "Prefix for OCI resource names."
  type        = string
  default     = "a1"
}

variable "vcn_cidr" {
  description = "CIDR block for the VCN."
  type        = string
  default     = "10.42.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for the public subnet."
  type        = string
  default     = "10.42.0.0/24"
}

variable "ssh_public_key_path" {
  description = "SSH public key file path used for the controller instance and the target A1 instance."
  type        = string
}

variable "ssh_private_key_path" {
  description = "SSH private key path printed in connection hints."
  type        = string
  default     = "~/.ssh/oracle_a1"
}

variable "controller_instance_name" {
  description = "Display name for the Always Free controller instance."
  type        = string
  default     = "a1-controller"
}

variable "instance_name" {
  description = "Display name for the target A1 instance."
  type        = string
  default     = "a1-instance"
}

variable "controller_boot_volume_gbs" {
  description = "Boot volume size for the controller instance."
  type        = number
  default     = 50
}

variable "a1_boot_volume_gbs" {
  description = "Boot volume size for the target A1 instance."
  type        = number
  default     = 50
}

variable "a1_ocpus" {
  description = "Target A1 OCPU count."
  type        = number
  default     = 4
}

variable "a1_memory_gbs" {
  description = "Target A1 memory size in GB."
  type        = number
  default     = 24
}

variable "retry_delay_seconds" {
  description = "Initial retry delay for the controller worker."
  type        = number
  default     = 120
}

variable "max_retry_delay_seconds" {
  description = "Maximum retry delay for the controller worker."
  type        = number
  default     = 120
}

variable "oci_connection_timeout" {
  description = "OCI CLI connection timeout in seconds."
  type        = number
  default     = 10
}

variable "oci_read_timeout" {
  description = "OCI CLI read timeout in seconds."
  type        = number
  default     = 120
}
