provider "oci" {
  config_file_profile = var.oci_profile
  region              = var.region
}

data "oci_identity_availability_domain" "ad1" {
  compartment_id = var.tenancy_ocid
  ad_number      = 1
}

data "oci_core_images" "controller" {
  compartment_id           = var.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04 Minimal"
  shape                    = "VM.Standard.E2.1.Micro"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

data "oci_core_images" "a1" {
  compartment_id           = var.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04 Minimal aarch64"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

locals {
  controller_image_id   = data.oci_core_images.controller.images[0].id
  controller_image_name = data.oci_core_images.controller.images[0].display_name
  a1_image_id           = data.oci_core_images.a1.images[0].id
  a1_image_name         = data.oci_core_images.a1.images[0].display_name

  controller_env = join("\n", [
    "SKIP_TERRAFORM=1",
    "OCI_AUTH_MODE=instance_principal",
    "OCI_REGION=${var.region}",
    "TENANCY_OCID=${var.tenancy_ocid}",
    "COMPARTMENT_OCID=${var.compartment_ocid}",
    "RESOURCE_PREFIX=${var.resource_prefix}",
    "INSTANCE_NAME=${var.instance_name}",
    "PUBLIC_SUBNET_ID=${oci_core_subnet.public.id}",
    "IMAGE_OCID=${local.a1_image_id}",
    "IMAGE_NAME=${local.a1_image_name}",
    "SSH_PUBLIC_KEY_PATH=/opt/a1-provisioner/ssh_authorized_key.pub",
    "SSH_PRIVATE_KEY_PATH=${var.ssh_private_key_path}",
    "A1_OCPUS=${var.a1_ocpus}",
    "A1_MEMORY_GBS=${var.a1_memory_gbs}",
    "BOOT_VOLUME_GBS=${var.a1_boot_volume_gbs}",
    "RETRY_DELAY_SECONDS=${var.retry_delay_seconds}",
    "MAX_RETRY_DELAY_SECONDS=${var.max_retry_delay_seconds}",
    "OCI_CONNECTION_TIMEOUT=${var.oci_connection_timeout}",
    "OCI_READ_TIMEOUT=${var.oci_read_timeout}",
  ])

  controller_service_unit = <<-EOT
  [Unit]
  Description=OCI A1 Provisioner
  Wants=network-online.target
  After=network-online.target

  [Service]
  Type=simple
  User=root
  WorkingDirectory=/opt/a1-provisioner
  EnvironmentFile=/etc/a1-provisioner.env
  ExecStart=/bin/bash -lc 'export PATH=$PATH:/root/bin:/usr/local/bin:/usr/bin:/bin; /opt/a1-provisioner/provision_a1_instance.sh'
  Restart=always
  RestartSec=30

  [Install]
  WantedBy=multi-user.target
  EOT

  controller_cloud_init = templatefile("${path.module}/templates/controller-cloud-init.yaml.tftpl", {
    provision_script_b64 = filebase64("${path.module}/../scripts/provision_a1_instance.sh")
    ssh_public_key_b64   = filebase64(var.ssh_public_key_path)
    env_file_b64         = base64encode(local.controller_env)
    service_unit_b64     = base64encode(local.controller_service_unit)
  })
}

resource "oci_core_vcn" "main" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = [var.vcn_cidr]
  display_name   = "${var.resource_prefix}-vcn"
  dns_label      = "a1vcn"

  freeform_tags = {
    managed_by = "terraform"
    owner      = "automation"
  }
}

resource "oci_core_internet_gateway" "main" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.resource_prefix}-igw"
  enabled        = true

  freeform_tags = {
    managed_by = "terraform"
    owner      = "automation"
  }
}

resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.resource_prefix}-public-rt"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.main.id
  }
}

resource "oci_core_security_list" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${var.resource_prefix}-public-sl"

  egress_security_rules {
    destination      = "0.0.0.0/0"
    destination_type = "CIDR_BLOCK"
    protocol         = "all"
    stateless        = false
  }

  ingress_security_rules {
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    protocol    = "6"
    stateless   = false

    tcp_options {
      min = 22
      max = 22
    }
  }

  ingress_security_rules {
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    protocol    = "6"
    stateless   = false

    tcp_options {
      min = 80
      max = 80
    }
  }

  ingress_security_rules {
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    protocol    = "6"
    stateless   = false

    tcp_options {
      min = 443
      max = 443
    }
  }

  ingress_security_rules {
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    protocol    = "1"
    stateless   = false

    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "public" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.main.id
  cidr_block                 = var.public_subnet_cidr
  display_name               = "${var.resource_prefix}-public-subnet"
  dns_label                  = "a1pub"
  route_table_id             = oci_core_route_table.public.id
  security_list_ids          = [oci_core_security_list.public.id]
  prohibit_public_ip_on_vnic = false

  freeform_tags = {
    managed_by = "terraform"
    owner      = "automation"
  }
}

resource "oci_core_instance" "controller" {
  availability_domain = data.oci_identity_availability_domain.ad1.name
  compartment_id      = var.compartment_ocid
  display_name        = var.controller_instance_name
  shape               = "VM.Standard.E2.1.Micro"

  create_vnic_details {
    subnet_id        = oci_core_subnet.public.id
    assign_public_ip = true
  }

  source_details {
    source_type             = "image"
    source_id               = local.controller_image_id
    boot_volume_size_in_gbs = var.controller_boot_volume_gbs
  }

  metadata = {
    ssh_authorized_keys = file(var.ssh_public_key_path)
    user_data           = base64encode(local.controller_cloud_init)
  }

  freeform_tags = {
    managed_by = "terraform"
    owner      = "automation"
    role       = "controller"
  }
}

resource "oci_identity_dynamic_group" "controller" {
  compartment_id = var.tenancy_ocid
  name           = "${var.resource_prefix}-controller-dg"
  description    = "Dynamic group for the ${var.controller_instance_name} controller instance."
  matching_rule  = "instance.id = '${oci_core_instance.controller.id}'"
}

resource "oci_identity_policy" "controller" {
  compartment_id = var.tenancy_ocid
  name           = "${var.resource_prefix}-controller-policy"
  description    = "Allow the controller instance principal to provision A1 instances in the target compartment."
  statements = [
    "Allow dynamic-group ${oci_identity_dynamic_group.controller.name} to manage instance-family in compartment id ${var.compartment_ocid}",
    "Allow dynamic-group ${oci_identity_dynamic_group.controller.name} to use virtual-network-family in compartment id ${var.compartment_ocid}",
  ]
}
