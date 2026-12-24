///|
const TEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
async fn[T] test_receive(receive : async () -> T) -> T {
  @async.with_timeout(TEST_RECEIVE_TIMEOUT_MS, receive)
}

///|
async fn send_message(
  socket : @wire.Udp,
  message : @core.Message,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  @wire.send_rtps_message(socket, message, destination)
}

///|
async fn receive_message(
  socket : @wire.Udp,
) -> Result[(@core.Message, @socket.Addr), @errors.RosError] {
  @wire.receive_rtps_message(socket)
}

///|
async fn send_data(
  socket : @wire.Udp,
  data : @core.DataSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, data.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn send_acknack(
  socket : @wire.Udp,
  acknack : @core.AckNackSubmessage,
  guid_prefix : @core.GuidPrefix,
  vendor_id : @core.VendorId,
  destination : @socket.Addr,
) -> Result[Unit, @errors.RosError] {
  send_message(socket, acknack.to_message(guid_prefix, vendor_id), destination)
}

///|
async fn receive_heartbeat(
  socket : @wire.Udp,
) -> Result[(@core.HeartbeatSubmessage, @socket.Addr), @errors.RosError] {
  let (message, source) = match receive_message(socket) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for submessage in message.submessages() {
    if submessage.id() != Heartbeat {
      continue
    }
    let heartbeat = match
      @core.HeartbeatSubmessage::from_submessage(submessage) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    return Ok((heartbeat, source))
  }
  Err(
    @errors.RosError::not_found(
      "RTPS datagram does not contain a HEARTBEAT submessage",
    ),
  )
}

///|
async fn receive_discovery(
  socket : @wire.Udp,
) -> Result[(@rtps_discovery.DiscoveryEvent, @socket.Addr), @errors.RosError] {
  while true {
    let (message, source) = match receive_message(socket) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    for submessage in message.submessages() {
      if submessage.id() != Data {
        continue
      }
      let data = match @core.DataSubmessage::from_submessage(submessage) {
        Ok(value) => value
        Err(_) => continue
      }
      match
        @rtps_discovery.SedpEndpointKind::from_builtin_writer_id(
          data.writer_id(),
        ) {
        Ok(kind) => {
          let status = match data.status_info() {
            Ok(value) => value
            Err(_) => continue
          }
          match status {
            Some(value) if (
                value &
                (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
                continue
              }
              let endpoint_guid = match
                @rtps_discovery.SedpEndpointData::endpoint_guid_from_key_data(
                  data,
                ) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((EndpointRemoved(kind, endpoint_guid), source))
            }
            _ => ()
          }
          let endpoint = match
            @rtps_discovery.SedpEndpointData::from_data_submessage(kind, data) {
            Ok(value) => value
            Err(_) => continue
          }
          match kind {
            Publication => return Ok((Publication(endpoint), source))
            Subscription => return Ok((Subscription(endpoint), source))
          }
        }
        Err(_) => {
          let status = match data.status_info() {
            Ok(value) => value
            Err(_) => continue
          }
          match status {
            Some(value) if (
                value &
                (@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
              ) !=
              0U => {
              if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
                continue
              }
              let participant_guid = match
                @rtps_discovery.SpdpParticipantData::participant_guid_from_key_data(
                  data,
                ) {
                Ok(value) => value
                Err(_) => continue
              }
              return Ok((ParticipantRemoved(participant_guid), source))
            }
            _ => ()
          }
        }
      }
      match @rtps_discovery.SpdpParticipantData::from_data_submessage(data) {
        Ok(participant) => return Ok((Participant(participant), source))
        Err(_) => continue
      }
    }
  } nobreak {
    Err(@errors.RosError::invalid_state("discovery receive loop stopped"))
  }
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
