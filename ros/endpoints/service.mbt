///|
/// A ROS 2 service mapped to its request and response DDS topics.
#derive(Eq, Debug)
pub struct RosService {
  priv ros_name : @names.RosName
  priv service_identity : @names.RosTypeIdentity
  priv request_identity : @names.RosTypeIdentity
  priv response_identity : @names.RosTypeIdentity
  priv dds_request_name : String
  priv dds_response_name : String
  priv dds_request_type_name : String
  priv dds_response_type_name : String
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
) -> Result[Bytes, @errors.RosError] {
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
) -> Result[(RosServicePayloadHeader, Bytes), @errors.RosError] {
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
/// Create a service descriptor from validated ROS service name and interface
/// identity.
pub fn RosService::new(
  ros_name : @names.RosName,
  service_identity : @names.RosTypeIdentity,
) -> Result[RosService, @errors.RosError] {
  let interface_namespace = service_identity.interface_namespace()
  if interface_namespace != "srv" && interface_namespace != "action" {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS service interface namespace must be srv or action",
      ),
    )
  }
  let request_identity = match
    service_identity.with_type_name(service_identity.type_name() + "_Request") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_identity = match
    service_identity.with_type_name(service_identity.type_name() + "_Response") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    ros_name,
    service_identity,
    request_identity,
    response_identity,
    dds_request_name: ros_name.to_dds_service_request_name(),
    dds_response_name: ros_name.to_dds_service_response_name(),
    dds_request_type_name: request_identity.to_dds_type_name(),
    dds_response_type_name: response_identity.to_dds_type_name(),
  })
}

///|
/// Validate a `ros_name`, package, and service name and create a descriptor.
pub fn RosService::from_name(
  ros_name : String,
  package_name : String,
  service_name : String,
  interface_namespace~ : String = "srv",
) -> Result[RosService, @errors.RosError] {
  let ros_name = match @names.RosName::new(ros_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let service_identity = match
    @names.RosTypeIdentity::new(package_name, interface_namespace, service_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosService::new(ros_name, service_identity)
}

///|
/// Return the ROS service name.
pub fn RosService::ros_name(self : RosService) -> String {
  self.ros_name.value()
}

///|
/// Return the validated ROS service name.
pub fn RosService::name(self : RosService) -> @names.RosName {
  self.ros_name
}

///|
/// Return the service's interface identity.
pub fn RosService::service_identity(
  self : RosService,
) -> @names.RosTypeIdentity {
  self.service_identity
}

///|
/// Return the request message interface identity.
pub fn RosService::request_identity(
  self : RosService,
) -> @names.RosTypeIdentity {
  self.request_identity
}

///|
/// Return the response message interface identity.
pub fn RosService::response_identity(
  self : RosService,
) -> @names.RosTypeIdentity {
  self.response_identity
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
