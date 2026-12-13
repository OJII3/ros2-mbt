///|
/// A ROS 2 service mapped to its request and response DDS topics.
#derive(Eq, Debug)
pub struct RosService {
  ros_name : String
  dds_request_name : String
  dds_response_name : String
  dds_request_type_name : String
  dds_response_type_name : String
}

///|
/// The request identity wrapper used by rmw_cyclonedds_cpp service topics.
#derive(Eq, Debug)
pub struct RosServicePayloadHeader {
  client_id : UInt64
  sequence_number : Int64
}

///|
pub extend RosService with Eq::{not_equal, equal}

///|
pub extend RosService with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RosServicePayloadHeader with Eq::{not_equal, equal}

///|
pub extend RosServicePayloadHeader with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a service payload header.
pub fn RosServicePayloadHeader::new(
  client_id : UInt64,
  sequence_number : Int64,
) -> RosServicePayloadHeader {
  { client_id, sequence_number, }
}

///|
/// Return the service client identifier.
pub fn RosServicePayloadHeader::client_id(
  self : RosServicePayloadHeader,
) -> UInt64 {
  self.client_id
}

///|
/// Return the service request sequence number.
pub fn RosServicePayloadHeader::sequence_number(
  self : RosServicePayloadHeader,
) -> Int64 {
  self.sequence_number
}

///|
/// Serialize a service payload with the Cyclone DDS request identity header.
pub fn RosServicePayloadHeader::to_cdr_payload(
  self : RosServicePayloadHeader,
  payload : Bytes,
) -> Result[Bytes, String] {
  match @cdr.Reader::from_bytes(payload) {
    Err(message) => Err(message)
    Ok(_) => {
      let writer = @cdr.Writer::new()
      writer.write_u64(self.client_id)
      writer.write_i64(self.sequence_number)
      writer.write_byte_array(payload[4:].to_owned())
      Ok(writer.to_bytes())
    }
  }
}

///|
/// Deserialize a Cyclone DDS service identity header and restore the payload
/// to the ordinary ROS 2 CDR shape expected by the application.
pub fn ros_service_payload_from_cdr(
  payload : Bytes,
) -> Result[(RosServicePayloadHeader, Bytes), String] {
  let reader = match @cdr.Reader::from_bytes(payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let client_id = match reader.read_u64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let sequence_number = match reader.read_i64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let body = match reader.read_byte_array(reader.remaining()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let body_writer = @cdr.Writer::new()
  body_writer.write_byte_array(body)
  Ok(
    (
      RosServicePayloadHeader::new(client_id, sequence_number),
      body_writer.to_bytes(),
    ),
  )
}

///|
/// Create a service descriptor for a `package/srv/Service` interface.
pub fn RosService::new(
  ros_name : String,
  package_name : String,
  service_name : String,
) -> Result[RosService, String] {
  RosService::new_with_interface_namespace(
    ros_name, package_name, "srv", service_name,
  )
}

///|
/// Create a service descriptor using an explicit ROS interface namespace.
/// This is also used by ROS actions, whose generated services use `action`.
pub fn RosService::new_with_interface_namespace(
  ros_name : String,
  package_name : String,
  interface_namespace : String,
  service_name : String,
) -> Result[RosService, String] {
  let dds_request_name = match @names.ros_service_request_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dds_response_name = match @names.ros_service_response_to_dds(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dds_request_type_name = match
    @names.ros_type_to_dds(
      package_name,
      interface_namespace,
      service_name + "_Request",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dds_response_type_name = match
    @names.ros_type_to_dds(
      package_name,
      interface_namespace,
      service_name + "_Response",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ros_name,
    dds_request_name,
    dds_response_name,
    dds_request_type_name,
    dds_response_type_name,
  })
}

///|
/// Return the ROS service name.
pub fn RosService::ros_name(self : RosService) -> String {
  self.ros_name
}

///|
/// Return the DDS request topic name.
pub fn RosService::dds_request_name(self : RosService) -> String {
  self.dds_request_name
}

///|
/// Return the DDS response topic name.
pub fn RosService::dds_response_name(self : RosService) -> String {
  self.dds_response_name
}

///|
/// Return the DDS request type name.
pub fn RosService::dds_request_type_name(self : RosService) -> String {
  self.dds_request_type_name
}

///|
/// Return the DDS response type name.
pub fn RosService::dds_response_type_name(self : RosService) -> String {
  self.dds_response_type_name
}

///|
/// Build the SEDP endpoint identity for a service request endpoint.
pub fn RosService::request_to_sedp(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_request_name,
    self.dds_request_type_name,
    @discovery.SedpQos::new(
      @discovery.RELIABILITY_RELIABLE,
      @discovery.DURABILITY_VOLATILE,
      @discovery.HISTORY_KEEP_LAST,
      10,
    ),
    None,
  )
}

///|
/// Build a service request SEDP endpoint with explicit DDS QoS.
pub fn RosService::request_to_sedp_with_qos(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  qos : @discovery.SedpQos,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_request_name,
    self.dds_request_type_name,
    qos,
    None,
  )
}

///|
/// Build a service request SEDP endpoint and advertise its ROS type hash.
pub fn RosService::request_to_sedp_with_qos_and_type_hash(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  qos : @discovery.SedpQos,
  type_hash : String,
) -> Result[@discovery.SedpEndpointData, String] {
  self
  .request_to_sedp_with_qos(kind, endpoint_guid, qos)
  .map(fn(endpoint) {
    endpoint.add_parameter(@discovery.qos_user_data_type_hash(type_hash))
    endpoint
  })
}

///|
/// Build a service request SEDP endpoint linked to its response endpoint.
pub fn RosService::request_to_sedp_with_related_endpoint(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  related_endpoint_guid : @core.Guid,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_request_name,
    self.dds_request_type_name,
    @discovery.SedpQos::new(
      @discovery.RELIABILITY_RELIABLE,
      @discovery.DURABILITY_VOLATILE,
      @discovery.HISTORY_KEEP_LAST,
      10,
    ),
    Some(related_endpoint_guid),
  )
}

///|
/// Build the SEDP endpoint identity for a service response endpoint.
pub fn RosService::response_to_sedp(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_response_name,
    self.dds_response_type_name,
    @discovery.SedpQos::new(
      @discovery.RELIABILITY_RELIABLE,
      @discovery.DURABILITY_VOLATILE,
      @discovery.HISTORY_KEEP_LAST,
      10,
    ),
    None,
  )
}

///|
/// Build a service response SEDP endpoint with explicit DDS QoS.
pub fn RosService::response_to_sedp_with_qos(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  qos : @discovery.SedpQos,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_response_name,
    self.dds_response_type_name,
    qos,
    None,
  )
}

///|
/// Build a service response SEDP endpoint and advertise its ROS type hash.
pub fn RosService::response_to_sedp_with_qos_and_type_hash(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  qos : @discovery.SedpQos,
  type_hash : String,
) -> Result[@discovery.SedpEndpointData, String] {
  self
  .response_to_sedp_with_qos(kind, endpoint_guid, qos)
  .map(fn(endpoint) {
    endpoint.add_parameter(@discovery.qos_user_data_type_hash(type_hash))
    endpoint
  })
}

///|
/// Build a service response SEDP endpoint linked to its request endpoint.
pub fn RosService::response_to_sedp_with_related_endpoint(
  self : RosService,
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  related_endpoint_guid : @core.Guid,
) -> Result[@discovery.SedpEndpointData, String] {
  service_endpoint_to_sedp(
    kind,
    endpoint_guid,
    self.dds_response_name,
    self.dds_response_type_name,
    @discovery.SedpQos::new(
      @discovery.RELIABILITY_RELIABLE,
      @discovery.DURABILITY_VOLATILE,
      @discovery.HISTORY_KEEP_LAST,
      10,
    ),
    Some(related_endpoint_guid),
  )
}

///|
fn service_endpoint_to_sedp(
  kind : @discovery.SedpEndpointKind,
  endpoint_guid : @core.Guid,
  topic_name : String,
  type_name : String,
  qos : @discovery.SedpQos,
  related_endpoint_guid : @core.Guid?,
) -> Result[@discovery.SedpEndpointData, String] {
  if qos.reliability() != @discovery.RELIABILITY_RELIABLE {
    return Err("ROS service reliability QoS must be reliable")
  }
  if qos.durability() != @discovery.DURABILITY_VOLATILE {
    return Err("ROS service durability QoS must be volatile")
  }
  if qos.history() != @discovery.HISTORY_KEEP_LAST || qos.depth() <= 0 {
    return Err("ROS service history must be positive KEEP_LAST")
  }
  @discovery.SedpEndpointData::new(kind, endpoint_guid, topic_name, type_name).map(fn(
      endpoint,
    ) {
      endpoint.add_parameter(
        @discovery.qos_reliability(qos.reliability(), 0, 0),
      )
      endpoint.add_parameter(@discovery.qos_durability(qos.durability()))
      endpoint.add_parameter(@discovery.qos_history(qos.history(), qos.depth()))
      endpoint.add_parameter(
        @discovery.qos_data_representation(qos.data_representation()),
      )
      endpoint.add_parameter(qos.deadline_parameter())
      endpoint.add_parameter(qos.liveliness_parameter())
      match related_endpoint_guid {
        Some(guid) =>
          endpoint.add_parameter(
            @core.Parameter::new(@core.PID_RELATED_ENTITY_GUID, guid.to_bytes()),
          )
        None => ()
      }
      endpoint
    },
  )
}
