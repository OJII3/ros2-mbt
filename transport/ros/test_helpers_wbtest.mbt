///|
const TEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
/// A valid RIHS01 type hash for tests that do not exercise type matching.
const TEST_TYPE_HASH : String = "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"

///|
async fn[T] test_receive(receive : async () -> T) -> T {
  @async.with_timeout(TEST_RECEIVE_TIMEOUT_MS, receive)
}

///|
async fn send_message(
  socket : @rmw_dds.Udp,
  message : @rmw_dds.Message,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  @rmw_dds.send_rtps_message(socket, message, destination)
}

///|
async fn send_data(
  socket : @rmw_dds.Udp,
  data : @rmw_dds.DataSubmessage,
  guid_prefix : @rmw_dds.GuidPrefix,
  vendor_id : @rmw_dds.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, data.to_message(guid_prefix, vendor_id), destination)
}

///|
#derive(Eq, Debug)
struct TestAddTwoIntsRequest {
  a : Int64
  b : Int64
}

///|
#derive(Eq, Debug)
struct TestAddTwoIntsResponse {
  sum : Int64
}

///|
fn test_add_two_ints_service_type() -> @ros_types.RosServiceType[
  TestAddTwoIntsRequest,
  TestAddTwoIntsResponse,
] {
  let request_type : @ros_types.RosMessageType[TestAddTwoIntsRequest] = @ros_types.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Request",
    "RIHS01_1111111111111111111111111111111111111111111111111111111111111111",
    fn(request : TestAddTwoIntsRequest) {
      let writer = @cdr.Writer::new()
      writer.write_i64(request.a)
      writer.write_i64(request.b)
      Ok(writer.to_bytes())
    },
    fn(payload : Bytes) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let a = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let b = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing bytes after test request"),
        )
      }
      Ok({ a, b, })
    },
    fn(request : TestAddTwoIntsRequest, writer : @cdr.Writer) {
      writer.write_i64(request.a)
      writer.write_i64(request.b)
      Ok(())
    },
    fn(reader : @cdr.Reader) {
      let a = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let b = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      Ok({ a, b, })
    },
  ).unwrap()
  let response_type : @ros_types.RosMessageType[TestAddTwoIntsResponse] = @ros_types.RosMessageType::from_parts(
    "example_interfaces",
    "srv",
    "AddTwoInts_Response",
    "RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
    fn(response : TestAddTwoIntsResponse) {
      let writer = @cdr.Writer::new()
      writer.write_i64(response.sum)
      Ok(writer.to_bytes())
    },
    fn(payload : Bytes) {
      let reader = match @cdr.Reader::from_bytes(payload) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let sum = match reader.read_i64() {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if !reader.remaining_is_zero_filled() {
        return Err(
          @errors.RosError::invalid_data("trailing bytes after test response"),
        )
      }
      Ok({ sum, })
    },
    fn(response : TestAddTwoIntsResponse, writer : @cdr.Writer) {
      writer.write_i64(response.sum)
      Ok(())
    },
    fn(reader : @cdr.Reader) { reader.read_i64().map(fn(sum) { { sum, } }) },
  ).unwrap()
  @ros_types.RosServiceType::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts", request_type, response_type,
  ).unwrap()
}

///|
fn dispatch_test_prefix(first : Byte, second : Byte) -> @rmw_dds.GuidPrefix {
  @rmw_dds.GuidPrefix::from_array([
    first, second, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
}

///|
fn dispatch_test_vendor() -> @rmw_dds.VendorId {
  @rmw_dds.VendorId::new(1, 15)
}

///|
priv struct DispatchTestParticipant {
  participant : @rmw_dds.RosParticipant
  discovery_socket : @rmw_dds.Udp
  user_socket : @rmw_dds.Udp
}

///|
async fn dispatch_test_participant() -> DispatchTestParticipant {
  let prefix = dispatch_test_prefix(0, 1)
  let data = @rmw_dds.new_ddsi_participant({
    guid_prefix: prefix,
    vendor_id: dispatch_test_vendor(),
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @rmw_dds.Udp::bind(
    @rmw_dds.udp_ipv4_addr(0x7F000001U, 0),
  ).unwrap()
  let user_socket = @rmw_dds.Udp::bind(@rmw_dds.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  let participant = @rmw_dds.RosParticipant::from_sockets(
    @rmw_dds.RosParticipantSocketConfig::new(
      discovery_socket~,
      user_socket~,
      participant=data,
      domain_id=0,
      first_sequence_number=1L,
    ),
  ).unwrap()
  { participant, discovery_socket, user_socket, }
}

///|
fn DispatchTestParticipant::close(self : DispatchTestParticipant) -> Unit {
  self.participant.close()
  self.discovery_socket.close()
  self.user_socket.close()
}

///|
/// Create a managed action client bound to the participant dispatcher.
async fn ros_participant_create_action_client(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms : Int32,
) -> Result[RosActionClient, @errors.RosError] {
  create_action_client_with_dispatch(
    self,
    action,
    type_hashes,
    None,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Create a managed action server bound to the participant dispatcher.
async fn ros_participant_create_action_server(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  timeout_ms : Int32,
) -> Result[RosActionServer, @errors.RosError] {
  create_action_server_with_dispatch(
    self,
    action,
    type_hashes,
    None,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Create a managed parameter client for the six standard parameter services
/// of `target` (a fully qualified node name or parameter service prefix).
async fn ros_participant_create_parameter_client(
  self : @rmw_dds.RosParticipant,
  target : String,
  timeout_ms : Int32,
) -> Result[RosParameterClient, @errors.RosError] {
  create_parameter_client_with_dispatch(
    self,
    target,
    timeout_ms,
    self.dispatch_ownership(),
  )
}
