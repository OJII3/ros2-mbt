///|
priv struct RosParameterService {
  service : @ros_types.RosService
  request_type_hash : String
  response_type_hash : String
}

///|
priv struct RosParameterServices {
  get : RosParameterService
  get_parameter_types : RosParameterService
  set : RosParameterService
  set_atomically : RosParameterService
  list : RosParameterService
  describe : RosParameterService
}

///|
fn ros_parameter_service(
  prefix : String,
  suffix : String,
  type_name : String,
  request_type_hash : String,
  response_type_hash : String,
) -> Result[RosParameterService, @errors.RosError] {
  let service = match
    @ros_types.RosService::from_name(
      prefix + "/" + suffix,
      "rcl_interfaces",
      type_name,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ service, request_type_hash, response_type_hash, })
}

///|
fn ros_parameter_services(
  target : String,
) -> Result[RosParameterServices, @errors.RosError] {
  if target.length() == 0 || target[target.length() - 1] == '/' {
    return Err(
      @errors.RosError::invalid_argument(
        "a parameter target node or service prefix must be non-empty and must not end with '/'",
      ),
    )
  }
  let get = match
    ros_parameter_service(
      target, "get_parameters", "GetParameters", "RIHS01_135a9e1c3d7cebef792f6687d7ddf99949b21a0bd9a320d863a9110a3f5cf4d6",
      "RIHS01_9fa773b46e39cc5d02db6224d8fd520bb9caeeffc2b27c96c1e59431baba9f2a",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_parameter_types = match
    ros_parameter_service(
      target, "get_parameter_types", "GetParameterTypes", "RIHS01_87d7ec5ef545d4daa289d500025d31fb2437bc8b8365ca367161c4dac4be33fd",
      "RIHS01_ac1335dce67c478e669434f6ac2fbff34fcd529580f272d3006785ba8b54e47f",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let set = match
    ros_parameter_service(
      target, "set_parameters", "SetParameters", "RIHS01_130d46386b7e84ea9ecf60608a4d83cbe5e5cb7c6cc5b712b7a4e3a6c254e932",
      "RIHS01_7a0e8140a0b8d98308fa81a5403a766e610af29a239caf54b7553227906fc266",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let set_atomically = match
    ros_parameter_service(
      target, "set_parameters_atomically", "SetParametersAtomically", "RIHS01_db0bd950ed5ed867a0e90b225e44dea382d762c0762ff3e0ee842190042a59e5",
      "RIHS01_31b1a38c5b0b9d893ee24da45f69638f4561c78461d82d52750f429b534502b8",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let list = match
    ros_parameter_service(
      target, "list_parameters", "ListParameters", "RIHS01_a1b0b5d6b967a5b8ac5bc8563c3ea678f349e312a6a4967227c5a96bc5ce38df",
      "RIHS01_31b937b82de3612426be79f231e386259f97e8dc843e3f2845288b4bfa296bdd",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let describe = match
    ros_parameter_service(
      target, "describe_parameters", "DescribeParameters", "RIHS01_05dd1c2bc87dec2627105c8070d6f9725c781a4f2ab852975bf105462b82b644",
      "RIHS01_ad6747319613c6131589e062e095b469a46cc764f7d0f12a001a49e6cd893995",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ get, get_parameter_types, set, set_atomically, list, describe, })
}

///|
fn parameter_service_prefix(
  ros_name : String,
  expected_suffix : String,
) -> Result[String, @errors.RosError] {
  let parts = ros_name.split("/").collect()
  if parts.length() < 2 || parts[parts.length() - 1] != expected_suffix {
    return Err(
      @errors.RosError::invalid_argument(
        "expected a parameter service ending in /" +
        expected_suffix +
        ", got " +
        ros_name,
      ),
    )
  }
  Ok(parts[:parts.length() - 1].join("/"))
}

///|
/// A ROS 2 parameter client composed from the six `rcl_interfaces`
/// parameter runtime service clients of one node.
///
/// The generic operations exchange `RosParameterValue` values covering all
/// parameter value variants, as well as set results, descriptors, and list
/// results. The `*_integer_*` helpers remain as thin convenience wrappers.
///
/// Creation only allocates the six runtime service client handles; it does
/// not wait for discovery or a running participant driver. Every operation
/// waits (bounded by `timeout_ms`) until its target service has a
/// bidirectional client/server match before sending a request.
pub struct RosParameterClient {
  priv participant : @runtime.DdsParticipant
  priv timeout_ms : Int32
  priv get_client : @runtime.ClientHandle
  priv get_parameter_types_client : @runtime.ClientHandle
  priv set_client : @runtime.ClientHandle
  priv set_atomically_client : @runtime.ClientHandle
  priv list_client : @runtime.ClientHandle
  priv describe_client : @runtime.ClientHandle
  priv mut closed : Bool
}

///|
fn create_parameter_service_client(
  participant : @runtime.DdsParticipant,
  service : RosParameterService,
) -> Result[@runtime.ClientHandle, @errors.RosError] {
  participant.create_client(
    ros_service_options(
      service.service,
      service.request_type_hash,
      service.response_type_hash,
    ),
  )
}

///|
/// Create a parameter client for the six parameter services of `target`.
///
/// The handles are created immediately without waiting for discovery, so this
/// works before a participant driver is started. `timeout_ms` is validated
/// here because it is stored and used by every operation's match wait.
fn RosParameterClient::create(
  participant : @runtime.DdsParticipant,
  target : String,
  timeout_ms : Int32,
) -> Result[RosParameterClient, @errors.RosError] {
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let services = match ros_parameter_services(target) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let prefix = match
    parameter_service_prefix(services.get.service.ros_name(), "get_parameters") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let others = [
    (services.get_parameter_types, "get_parameter_types"),
    (services.set, "set_parameters"),
    (services.set_atomically, "set_parameters_atomically"),
    (services.list, "list_parameters"),
    (services.describe, "describe_parameters"),
  ]
  for entry in others {
    let (service, suffix) = entry
    let other_prefix = match
      parameter_service_prefix(service.service.ros_name(), suffix) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if other_prefix != prefix {
      return Err(
        @errors.RosError::invalid_argument(
          "the parameter service clients belong to different nodes",
        ),
      )
    }
  }
  let get_client = match
    create_parameter_service_client(participant, services.get) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let get_parameter_types_client = match
    create_parameter_service_client(participant, services.get_parameter_types) {
    Ok(value) => value
    Err(message) => {
      ignore(get_client.close())
      return Err(message)
    }
  }
  let set_client = match
    create_parameter_service_client(participant, services.set) {
    Ok(value) => value
    Err(message) => {
      ignore(get_client.close())
      ignore(get_parameter_types_client.close())
      return Err(message)
    }
  }
  let set_atomically_client = match
    create_parameter_service_client(participant, services.set_atomically) {
    Ok(value) => value
    Err(message) => {
      ignore(get_client.close())
      ignore(get_parameter_types_client.close())
      ignore(set_client.close())
      return Err(message)
    }
  }
  let list_client = match
    create_parameter_service_client(participant, services.list) {
    Ok(value) => value
    Err(message) => {
      ignore(get_client.close())
      ignore(get_parameter_types_client.close())
      ignore(set_client.close())
      ignore(set_atomically_client.close())
      return Err(message)
    }
  }
  let describe_client = match
    create_parameter_service_client(participant, services.describe) {
    Ok(value) => value
    Err(message) => {
      ignore(get_client.close())
      ignore(get_parameter_types_client.close())
      ignore(set_client.close())
      ignore(set_atomically_client.close())
      ignore(list_client.close())
      return Err(message)
    }
  }
  Ok({
    participant,
    timeout_ms,
    get_client,
    get_parameter_types_client,
    set_client,
    set_atomically_client,
    list_client,
    describe_client,
    closed: false,
  })
}

///|
fn RosParameterClient::ensure_open(
  self : RosParameterClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed ||
    !self.get_client.is_active() ||
    !self.get_parameter_types_client.is_active() ||
    !self.set_client.is_active() ||
    !self.set_atomically_client.is_active() ||
    !self.list_client.is_active() ||
    !self.describe_client.is_active() {
    Err(@errors.RosError::invalid_state("the ROS parameter client is closed"))
  } else {
    Ok(())
  }
}

///|
/// Close all runtime service clients owned by the parameter client. Idempotent.
pub fn RosParameterClient::close(
  self : RosParameterClient,
) -> Result[Unit, @errors.RosError] {
  if self.closed {
    return Ok(())
  }
  self.closed = true
  let mut first_error : @errors.RosError? = None
  let results = [
    self.get_client.close(),
    self.get_parameter_types_client.close(),
    self.set_client.close(),
    self.set_atomically_client.close(),
    self.list_client.close(),
    self.describe_client.close(),
  ]
  for result in results {
    match result {
      Ok(_) => ()
      Err(message) =>
        match first_error {
          None => first_error = Some(message)
          Some(_) => ()
        }
    }
  }
  match first_error {
    Some(message) => Err(message)
    None => Ok(())
  }
}

///|
fn RosParameterClient::shutdown_with_node(self : RosParameterClient) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  ignore(self.get_client.close())
  ignore(self.get_parameter_types_client.close())
  ignore(self.set_client.close())
  ignore(self.set_atomically_client.close())
  ignore(self.list_client.close())
  ignore(self.describe_client.close())
}
