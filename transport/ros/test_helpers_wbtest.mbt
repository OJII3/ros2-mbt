///|
const TEST_RECEIVE_TIMEOUT_MS : Int32 = 5_000

///|
/// A valid RIHS01 type hash for tests that do not exercise type matching.
const TEST_TYPE_HASH : String = "RIHS01_1111111111111111111111111111111111111111111111111111111111111111"

///|
async fn test_wait_until_with_timeout(
  predicate : () -> Bool,
  timeout_ms : Int32,
) -> Bool {
  let deadline = @async.now() + timeout_ms.to_int64()
  while @async.now() < deadline {
    if predicate() {
      return true
    }
    @async.sleep(1)
  }
  predicate()
}

///|
async fn test_wait_until(predicate : () -> Bool) -> Bool {
  test_wait_until_with_timeout(predicate, TEST_RECEIVE_TIMEOUT_MS)
}

///|
async fn test_wait_executor_running(executor : Executor) -> Unit {
  while !executor.is_running() {
    @async.sleep(1)
  }
}

///|
/// Return whether the subscription has matched at least one remote
/// publication. Tests wait for both sides of a match before publishing so a
/// publish is never sent before the subscriber endpoint is discovered.
fn test_subscription_matched(subscription : RosSubscriptionHandle) -> Bool {
  match subscription.state.handle.matched_publication_count() {
    Ok(count) => count > 0
    Err(_) => false
  }
}

///|
async fn test_node(
  domain_id : UInt32,
  node_namespace : String,
  name : String,
) -> RosNode {
  match create_ddsi_node(node_namespace, name, domain_id~) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
}

///|
fn test_action_hashes() -> @ros_endpoints.RosActionTypeHashes {
  @ros_endpoints.RosActionTypeHashes::from_parts(
    "RIHS01_1111111111111111111111111111111111111111111111111111111111111111", "RIHS01_2222222222222222222222222222222222222222222222222222222222222222",
    "RIHS01_3333333333333333333333333333333333333333333333333333333333333333", "RIHS01_4444444444444444444444444444444444444444444444444444444444444444",
    "RIHS01_5555555555555555555555555555555555555555555555555555555555555555", "RIHS01_6666666666666666666666666666666666666666666666666666666666666666",
    "RIHS01_7777777777777777777777777777777777777777777777777777777777777777", "RIHS01_8888888888888888888888888888888888888888888888888888888888888888",
  ).unwrap()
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
fn test_add_two_ints_service_type() -> @ros_endpoints.RosServiceType[
  TestAddTwoIntsRequest,
  TestAddTwoIntsResponse,
] {
  let request_type : @message_type.RosMessageType[TestAddTwoIntsRequest] = @message_type.RosMessageType::from_parts(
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
  let response_type : @message_type.RosMessageType[TestAddTwoIntsResponse] = @message_type.RosMessageType::from_parts(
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
  @ros_endpoints.RosServiceType::from_name(
    "/add_two_ints", "example_interfaces", "AddTwoInts", request_type, response_type,
  ).unwrap()
}
