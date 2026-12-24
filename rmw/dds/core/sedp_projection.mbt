///|
/// Project a ROS topic descriptor into its RTPS SEDP endpoint metadata.
#warnings("-unused_default_value")
pub fn ros_topic_to_sedp(
  topic : @ros_types.RosTopic,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  if qos.reliability() != @rtps_discovery.RELIABILITY_BEST_EFFORT &&
    qos.reliability() != @rtps_discovery.RELIABILITY_RELIABLE {
    return Err(
      @errors.RosError::invalid_argument("ROS topic reliability QoS is invalid"),
    )
  }
  if qos.durability() > @rtps_discovery.DURABILITY_PERSISTENT {
    return Err(
      @errors.RosError::invalid_argument("ROS topic durability QoS is invalid"),
    )
  }
  if qos.history() != @rtps_discovery.HISTORY_KEEP_LAST &&
    qos.history() != @rtps_discovery.HISTORY_KEEP_ALL {
    return Err(
      @errors.RosError::invalid_argument("ROS topic history QoS is invalid"),
    )
  }
  if qos.history() == @rtps_discovery.HISTORY_KEEP_LAST && qos.depth() <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS topic KEEP_LAST history depth must be positive",
      ),
    )
  }
  if qos.depth() < 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS topic history depth must not be negative",
      ),
    )
  }
  let data_representations = qos.data_representation()
  if data_representations.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "ROS topic data representation must not be empty",
      ),
    )
  }
  for representation in data_representations {
    if representation != @rtps_discovery.DATA_REPRESENTATION_XCDR1 {
      return Err(
        @errors.RosError::unsupported(
          "ROS topic CDR serialization currently supports only XCDR1",
        ),
      )
    }
  }
  @rtps_discovery.SedpEndpointData::new(
    kind,
    endpoint_guid,
    topic.dds_name(),
    topic.dds_type_name(),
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
    match type_hash {
      Some(hash) =>
        endpoint.add_parameter(@rtps_discovery.qos_user_data_type_hash(hash))
      None => ()
    }
    endpoint
  })
}

///|
/// Project a ROS service request topic into its RTPS SEDP endpoint metadata.
#warnings("-unused_optional_argument-unused_default_value")
pub fn ros_service_request_to_sedp(
  service : @ros_types.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
  related_endpoint? : @rtps_core.Guid,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  ros_service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    service.dds_request_name(),
    service.dds_request_type_name(),
    qos,
    type_hash,
    related_endpoint,
  )
}

///|
/// Project a ROS service response topic into its RTPS SEDP endpoint metadata.
#warnings("-unused_optional_argument-unused_default_value")
pub fn ros_service_response_to_sedp(
  service : @ros_types.RosService,
  kind : @rtps_discovery.SedpEndpointKind,
  endpoint_guid : @rtps_core.Guid,
  qos~ : @rtps_discovery.SedpQos = @rtps_discovery.SedpQos::reliable(),
  type_hash? : String,
  related_endpoint? : @rtps_core.Guid,
) -> Result[@rtps_discovery.SedpEndpointData, @errors.RosError] {
  ros_service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    service.dds_response_name(),
    service.dds_response_type_name(),
    qos,
    type_hash,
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
    match type_hash {
      Some(hash) =>
        endpoint.add_parameter(@rtps_discovery.qos_user_data_type_hash(hash))
      None => ()
    }
    endpoint
  })
}
