///|
/// Map a raw SEDP duration to the signed seconds and nanoseconds checked by
/// the shared QoS rule. A DDS fraction is scaled to nanoseconds the same way
/// `rmw_qos_from_sedp` scales it, and negative seconds stay negative so the
/// shared rule rejects them.
fn sedp_qos_duration_fields(
  seconds : Int32,
  fraction : UInt32,
) -> (Int64, Int64) {
  (
    seconds.to_int64(),
    ((fraction.to_uint64() * 1_000_000_000UL) >> 32).reinterpret_as_int64(),
  )
}

///|
/// Validate a ROS SEDP QoS value with the shared QoS rule.
///
/// The SEDP QoS parameters are mapped to the fields checked by
/// `rmw/spec.validate_qos`, so the topic, service, and internal endpoint
/// projections accept exactly the profiles that `rmw::Qos::validate` accepts.
fn validate_ros_sedp_qos(
  qos : @rtps_discovery.SedpQos,
) -> Result[Unit, @errors.RosError] {
  @rmw_spec.validate_qos(
    @rmw_spec.QosFields::new(
      reliability=qos.reliability(),
      durability=qos.durability(),
      history=qos.history(),
      depth=qos.depth(),
      liveliness=qos.liveliness(),
      deadline=sedp_qos_duration_fields(
        qos.deadline_seconds(),
        qos.deadline_fraction(),
      ),
      lifespan=sedp_qos_duration_fields(
        qos.lifespan_seconds(),
        qos.lifespan_fraction(),
      ),
      liveliness_lease=sedp_qos_duration_fields(
        qos.liveliness_lease_seconds(),
        qos.liveliness_lease_fraction(),
      ),
      data_representation=FixedArray::from_array(qos.data_representation()),
    ),
  )
}

///|
#warnings("-unused_default_value")
pub fn ros_topic_to_sedp(
  topic : @ros_endpoints.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  sedp_topic_endpoint(
    kind,
    endpoint_guid,
    topic.dds_name(),
    topic.dds_type_name(),
    qos,
    type_hash,
  )
}

///|
fn sedp_topic_endpoint(
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  topic_name : String,
  type_name : String,
  qos : @rtps_discovery.SedpQos,
  type_hash : String?,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  match validate_ros_sedp_qos(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  @rtps_discovery.SedpEndpointData::new(
    kind, endpoint_guid, topic_name, type_name,
  ).map(fn(endpoint) {
    endpoint.add_parameter(
      @rtps_discovery.qos_reliability(qos.reliability(), 0, 0),
    )
    endpoint.add_parameter(@rtps_discovery.qos_durability(qos.durability()))
    endpoint.add_parameter(
      @rtps_discovery.qos_history(qos.history(), qos.depth()),
    )
    endpoint.add_parameter(
      @rtps_discovery.qos_data_representation(qos.data_representation()),
    )
    endpoint.add_parameter(qos.deadline_parameter())
    endpoint.add_parameter(qos.liveliness_parameter())
    endpoint.add_parameter(qos.lifespan_parameter())
    match type_hash {
      Some(hash) if hash != "" =>
        endpoint.add_parameter(@rtps_discovery.qos_user_data_type_hash(hash))
      _ => ()
    }
    endpoint
  })
}

///|
#warnings("-unused_optional_argument-unused_default_value")
pub fn ros_service_request_to_sedp(
  service : @ros_endpoints.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
  related_endpoint? : @rtps_core.Guid,
  service_type_hash? : String,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  ros_service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    service.dds_request_name(),
    service.dds_request_type_name(),
    qos,
    type_hash,
    service_type_hash,
    related_endpoint,
  )
}

///|
#warnings("-unused_optional_argument-unused_default_value")
pub fn ros_service_response_to_sedp(
  service : @ros_endpoints.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
  related_endpoint? : @rtps_core.Guid,
  service_type_hash? : String,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  ros_service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    service.dds_response_name(),
    service.dds_response_type_name(),
    qos,
    type_hash,
    service_type_hash,
    related_endpoint,
  )
}

///|
fn ros_service_endpoint_to_sedp(
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  topic_name : String,
  type_name : String,
  qos : @rtps_discovery.SedpQos,
  type_hash : String?,
  service_type_hash : String?,
  related_endpoint_guid : @rtps_core.Guid?,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  if qos.reliability() != @rtps_discovery.RELIABILITY_RELIABLE {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service reliability QoS must be reliable",
      ),
    )
  }
  if qos.durability() != @rtps_discovery.DURABILITY_VOLATILE {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service durability QoS must be volatile",
      ),
    )
  }
  match validate_ros_sedp_qos(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if qos.history() != @rtps_discovery.HISTORY_KEEP_LAST || qos.depth() <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS service history must be positive KEEP_LAST",
      ),
    )
  }
  @rtps_discovery.SedpEndpointData::new(
    kind, endpoint_guid, topic_name, type_name,
  ).map(fn(endpoint) {
    endpoint.add_parameter(
      @rtps_discovery.qos_reliability(qos.reliability(), 0, 0),
    )
    endpoint.add_parameter(@rtps_discovery.qos_durability(qos.durability()))
    endpoint.add_parameter(
      @rtps_discovery.qos_history(qos.history(), qos.depth()),
    )
    endpoint.add_parameter(
      @rtps_discovery.qos_data_representation(qos.data_representation()),
    )
    endpoint.add_parameter(qos.deadline_parameter())
    endpoint.add_parameter(qos.liveliness_parameter())
    endpoint.add_parameter(qos.lifespan_parameter())
    match related_endpoint_guid {
      Some(guid) =>
        endpoint.add_parameter(
          @rtps_core.Parameter::new(
            @rtps_core.PID_RELATED_ENTITY_GUID,
            guid.to_bytes(),
          ),
        )
      None => ()
    }
    let type_hash = type_hash.unwrap_or("")
    let service_type_hash = service_type_hash.unwrap_or("")
    if type_hash != "" || service_type_hash != "" {
      endpoint.add_parameter(
        @rtps_discovery.qos_user_data_type_hashes(type_hash, service_type_hash),
      )
    }
    endpoint
  })
}
