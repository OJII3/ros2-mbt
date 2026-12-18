///|
/// A typed ROS 2 service pairing a service descriptor with request and
/// response message codecs.
pub struct RosServiceType[Req, Res] {
  service : RosService
  request_type : RosMessageType[Req]
  response_type : RosMessageType[Res]
}

///|
/// Create a typed service descriptor and check its wire identities against
/// `service`.
pub fn[Req, Res] RosServiceType::new(
  service : RosService,
  request_type : RosMessageType[Req],
  response_type : RosMessageType[Res],
) -> Result[RosServiceType[Req, Res], @errors.RosError] {
  let request_type_name = match
    @names.ros_type_to_dds(
      request_type.package_name(),
      request_type.interface_namespace(),
      request_type.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if request_type_name != service.dds_request_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service request message type does not match the service descriptor",
      ),
    )
  }
  let response_type_name = match
    @names.ros_type_to_dds(
      response_type.package_name(),
      response_type.interface_namespace(),
      response_type.type_name(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if response_type_name != service.dds_response_type_name() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service response message type does not match the service descriptor",
      ),
    )
  }
  Ok({ service, request_type, response_type, })
}

///|
/// Create a typed service descriptor from a ROS service name and package
/// identity.
pub fn[Req, Res] RosServiceType::from_name(
  ros_name : String,
  package_name : String,
  service_name : String,
  request_type : RosMessageType[Req],
  response_type : RosMessageType[Res],
  interface_namespace~ : String = "srv",
) -> Result[RosServiceType[Req, Res], @errors.RosError] {
  let service = match
    RosService::new(ros_name, package_name, service_name, interface_namespace~) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosServiceType::new(service, request_type, response_type)
}

///|
/// Return the underlying service descriptor.
pub fn[Req, Res] RosServiceType::service(
  self : RosServiceType[Req, Res],
) -> RosService {
  self.service
}

///|
/// Return the request message codec descriptor.
pub fn[Req, Res] RosServiceType::request_type(
  self : RosServiceType[Req, Res],
) -> RosMessageType[Req] {
  self.request_type
}

///|
/// Return the response message codec descriptor.
pub fn[Req, Res] RosServiceType::response_type(
  self : RosServiceType[Req, Res],
) -> RosMessageType[Res] {
  self.response_type
}

///|
/// Encode a service request.
pub fn[Req, Res] RosServiceType::encode_request(
  self : RosServiceType[Req, Res],
  request : Req,
) -> Result[Bytes, @errors.RosError] {
  self.request_type.encode(request)
}

///|
/// Decode a service request.
pub fn[Req, Res] RosServiceType::decode_request(
  self : RosServiceType[Req, Res],
  payload : Bytes,
) -> Result[Req, @errors.RosError] {
  self.request_type.decode(payload)
}

///|
/// Encode a service response.
pub fn[Req, Res] RosServiceType::encode_response(
  self : RosServiceType[Req, Res],
  response : Res,
) -> Result[Bytes, @errors.RosError] {
  self.response_type.encode(response)
}

///|
/// Decode a service response.
pub fn[Req, Res] RosServiceType::decode_response(
  self : RosServiceType[Req, Res],
  payload : Bytes,
) -> Result[Res, @errors.RosError] {
  self.response_type.decode(payload)
}
