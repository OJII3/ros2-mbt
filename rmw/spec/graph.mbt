///|
/// Return whether a ROS graph endpoint GID byte length is valid.
pub fn gid_is_valid(
  length : Int32,
) -> Bool where {
  proof_ensure: result => result == gid_valid_model(length),
} {
  length == 16
}

///|
/// Return whether a ROS 2 service endpoint carries a valid number of GIDs and
/// one QoS profile per GID.
pub fn service_endpoint_shape_valid(
  gid_count : Int32,
  qos_count : Int32,
) -> Bool where {
  proof_ensure: result => {
    result == service_endpoint_shape_valid_model(gid_count, qos_count)
  },
} {
  1 <= gid_count && gid_count <= 2 && qos_count == gid_count
}
