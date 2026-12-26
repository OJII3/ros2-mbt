///|
pub struct RosServiceType[Req, Res] {
  priv service : RosService
  priv request_type : @message_type.RosMessageType[Req]
  priv response_type : @message_type.RosMessageType[Res]
}

///|
pub fn[Req, Res] RosServiceType::new(
  service : RosService,
  request_type : @message_type.RosMessageType[Req],
  response_type : @message_type.RosMessageType[Res],
) -> Result[RosServiceType[Req, Res], @errors.RosError] {
  if request_type.identity() != service.request_identity() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service request message type does not match the service descriptor",
      ),
    )
  }
  if response_type.identity() != service.response_identity() {
    return Err(
      @errors.RosError::invalid_argument(
        "the service response message type does not match the service descriptor",
      ),
    )
  }
  Ok({ service, request_type, response_type, })
}

///|
pub fn[Req, Res] RosServiceType::from_name(
  ros_name : String,
  package_name : String,
  service_name : String,
  request_type : @message_type.RosMessageType[Req],
  response_type : @message_type.RosMessageType[Res],
  interface_namespace~ : String = "srv",
) -> Result[RosServiceType[Req, Res], @errors.RosError] {
  let service = match
    RosService::from_name(
      ros_name,
      package_name,
      service_name,
      interface_namespace~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosServiceType::new(service, request_type, response_type)
}

///|
pub fn[Req, Res] RosServiceType::service(
  self : RosServiceType[Req, Res],
) -> RosService {
  self.service
}

///|
pub fn[Req, Res] RosServiceType::request_type(
  self : RosServiceType[Req, Res],
) -> @message_type.RosMessageType[Req] {
  self.request_type
}

///|
pub fn[Req, Res] RosServiceType::response_type(
  self : RosServiceType[Req, Res],
) -> @message_type.RosMessageType[Res] {
  self.response_type
}

///|
pub fn[Req, Res] RosServiceType::encode_request(
  self : RosServiceType[Req, Res],
  request : Req,
) -> Result[Bytes, @errors.RosError] {
  self.request_type.encode(request)
}

///|
pub fn[Req, Res] RosServiceType::decode_request(
  self : RosServiceType[Req, Res],
  payload : Bytes,
) -> Result[Req, @errors.RosError] {
  self.request_type.decode(payload)
}

///|
pub fn[Req, Res] RosServiceType::encode_response(
  self : RosServiceType[Req, Res],
  response : Res,
) -> Result[Bytes, @errors.RosError] {
  self.response_type.encode(response)
}

///|
pub fn[Req, Res] RosServiceType::decode_response(
  self : RosServiceType[Req, Res],
  payload : Bytes,
) -> Result[Res, @errors.RosError] {
  self.response_type.decode(payload)
}
