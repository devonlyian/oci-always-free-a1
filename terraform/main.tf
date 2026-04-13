removed {
  from = oci_core_vcn.main

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_core_internet_gateway.main

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_core_route_table.public

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_core_security_list.public

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_core_subnet.public

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_core_instance.controller

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_identity_dynamic_group.controller

  lifecycle {
    destroy = false
  }
}

removed {
  from = oci_identity_policy.controller

  lifecycle {
    destroy = false
  }
}
