///|
/// Public interface for this example message helper.
pub struct FibonacciGoal {
  priv order : Int32
}

///|
/// Public interface for this example message helper.
pub fn FibonacciGoal::new(order : Int32) -> FibonacciGoal {
  { order, }
}

///|
/// Public interface for this example message helper.
pub fn FibonacciGoal::order(self : FibonacciGoal) -> Int32 {
  self.order
}

///|
/// Public interface for this example message helper.
pub struct FibonacciResult {
  priv sequence : Array[Int32]
}

///|
/// Public interface for this example message helper.
pub fn FibonacciResult::new(sequence : Array[Int32]) -> FibonacciResult {
  { sequence: sequence.copy(), }
}

///|
/// Public interface for this example message helper.
pub fn FibonacciResult::sequence(self : FibonacciResult) -> Array[Int32] {
  self.sequence.copy()
}

///|
/// Public interface for this example message helper.
pub struct FibonacciFeedback {
  priv sequence : Array[Int32]
}

///|
/// Public interface for this example message helper.
pub fn FibonacciFeedback::new(sequence : Array[Int32]) -> FibonacciFeedback {
  { sequence: sequence.copy(), }
}

///|
/// Public interface for this example message helper.
pub fn FibonacciFeedback::sequence(self : FibonacciFeedback) -> Array[Int32] {
  self.sequence.copy()
}

///|
fn fibonacci_goal_write_cdr(
  goal : FibonacciGoal,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_i32(goal.order)
  Ok(())
}

///|
fn fibonacci_goal_read_cdr(
  reader : @cdr.Reader,
) -> Result[FibonacciGoal, @errors.RosError] {
  let order = match reader.read_i32() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(FibonacciGoal::new(order))
}

///|
fn fibonacci_goal_to_cdr_bytes(
  goal : FibonacciGoal,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match fibonacci_goal_write_cdr(goal, writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
fn fibonacci_goal_from_cdr_bytes(
  input : Bytes,
) -> Result[FibonacciGoal, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let goal = match fibonacci_goal_read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after Fibonacci goal"),
    )
  }
  Ok(goal)
}

///|
fn fibonacci_sequence_write_cdr(
  sequence : Array[Int32],
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_u32(sequence.length().reinterpret_as_uint())
  for value in sequence {
    writer.write_i32(value)
  }
  Ok(())
}

///|
fn fibonacci_sequence_read_cdr(
  reader : @cdr.Reader,
) -> Result[Array[Int32], @errors.RosError] {
  let length = match reader.read_u32() {
    Ok(value) => value.reinterpret_as_int()
    Err(message) => return Err(message)
  }
  if length < 0 || length > reader.remaining() / 4 {
    return Err(
      @errors.RosError::invalid_data("invalid Fibonacci int32 sequence length"),
    )
  }
  let sequence : Array[Int32] = []
  for _ in 0..<length {
    match reader.read_i32() {
      Ok(value) => sequence.push(value)
      Err(message) => return Err(message)
    }
  }
  Ok(sequence)
}

///|
fn fibonacci_result_write_cdr(
  result : FibonacciResult,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  fibonacci_sequence_write_cdr(result.sequence, writer)
}

///|
fn fibonacci_result_read_cdr(
  reader : @cdr.Reader,
) -> Result[FibonacciResult, @errors.RosError] {
  let sequence = match fibonacci_sequence_read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(FibonacciResult::new(sequence))
}

///|
fn fibonacci_result_to_cdr_bytes(
  result : FibonacciResult,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match fibonacci_result_write_cdr(result, writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
fn fibonacci_result_from_cdr_bytes(
  input : Bytes,
) -> Result[FibonacciResult, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result = match fibonacci_result_read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after Fibonacci result"),
    )
  }
  Ok(result)
}

///|
fn fibonacci_feedback_write_cdr(
  feedback : FibonacciFeedback,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  fibonacci_sequence_write_cdr(feedback.sequence, writer)
}

///|
fn fibonacci_feedback_read_cdr(
  reader : @cdr.Reader,
) -> Result[FibonacciFeedback, @errors.RosError] {
  let sequence = match fibonacci_sequence_read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(FibonacciFeedback::new(sequence))
}

///|
fn fibonacci_feedback_to_cdr_bytes(
  feedback : FibonacciFeedback,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::new()
  match fibonacci_feedback_write_cdr(feedback, writer) {
    Ok(_) => Ok(writer.to_bytes())
    Err(message) => Err(message)
  }
}

///|
fn fibonacci_feedback_from_cdr_bytes(
  input : Bytes,
) -> Result[FibonacciFeedback, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback = match fibonacci_feedback_read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data("trailing bytes after Fibonacci feedback"),
    )
  }
  Ok(feedback)
}

///|
/// Public interface for this example message helper.
pub fn fibonacci_action_type(
  package_name : String,
) -> Result[
  @ros.RosActionType[FibonacciGoal, FibonacciResult, FibonacciFeedback],
  @errors.RosError,
] {
  let (goal_hash, result_hash, feedback_hash) = match package_name {
    "example_interfaces" =>
      (
        "RIHS01_226cb437e4355dcd3e914f930382a3b0cc1da81545bd319ed554e95a03255f51",
        "RIHS01_fea81394f25aa4502217953f1a021fb750e79c10bbd43f13dd94632da6569649",
        "RIHS01_2b12e37361da6f408d4c85bc24a18de64333f29082f2ca34b5ee33dc4c8b42a9",
      )
    "action_tutorials_interfaces" =>
      (
        "RIHS01_1777164fa0531c60597c89fa7f70d22944bb360df049a77689100b1360c43960",
        "RIHS01_6158c1af5630cccfabec7f0c4b75a11fa39e313a4231d8eae6e5ce921c739ab0",
        "RIHS01_e852234f7e7085fc3e14da27175b5b56a59463eea51e9146e8da58a5115f5f3d",
      )
    _ =>
      return Err(
        @errors.RosError::invalid_argument(
          "unsupported ROS action package: " + package_name,
        ),
      )
  }
  let goal_type = match
    @ros.RosMessageType::from_parts(
      package_name, "action", "Fibonacci_Goal", goal_hash, fibonacci_goal_to_cdr_bytes,
      fibonacci_goal_from_cdr_bytes, fibonacci_goal_write_cdr, fibonacci_goal_read_cdr,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result_type = match
    @ros.RosMessageType::from_parts(
      package_name, "action", "Fibonacci_Result", result_hash, fibonacci_result_to_cdr_bytes,
      fibonacci_result_from_cdr_bytes, fibonacci_result_write_cdr, fibonacci_result_read_cdr,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let feedback_type = match
    @ros.RosMessageType::from_parts(
      package_name, "action", "Fibonacci_Feedback", feedback_hash, fibonacci_feedback_to_cdr_bytes,
      fibonacci_feedback_from_cdr_bytes, fibonacci_feedback_write_cdr, fibonacci_feedback_read_cdr,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  @ros.RosActionType::from_name(
    "/fibonacci", package_name, "Fibonacci", goal_type, result_type, feedback_type,
  )
}

///|
/// Public interface for this example message helper.
pub fn fibonacci_action_hashes(
  package_name : String,
) -> Result[@ros.RosActionTypeHashes, @errors.RosError] {
  match package_name {
    "example_interfaces" =>
      @ros.RosActionTypeHashes::from_parts(
        "RIHS01_3d088942b413247db536576f0286768c6be8fcd5d0c9a5d544f359fba090a238",
        "RIHS01_d8c07bb3d5b766fe4b43159c9a5222af5214e2fcc29229b991d826166c512be1",
        "RIHS01_c8a4f5e7d13b81286ee1043e2ecd084281cecf1ff06aaa799464f5f15479f003",
        "RIHS01_6021dc98ab9b4bbe395e48aa4de81ee5f68eb570f88358affcc648146668b24f",
        "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
        "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
        "RIHS01_c1de71afd52e49a89c53d8262366884185bc0a02f78ce051c4e46b0a7fe59bb2",
        "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
      )
    "action_tutorials_interfaces" =>
      @ros.RosActionTypeHashes::from_parts(
        "RIHS01_cf867fa8462d62fc5436ec5605ff7894053a03a856d4bbaaef97808389ded602",
        "RIHS01_7fbc4b8abac3cd2a14e146c4b635ecee917cb7ffcad38868d8afa4a31115b542",
        "RIHS01_b200a8bd0b94170de44d257a5147443fb863c3e608fcda16399e090018b1af0d",
        "RIHS01_b3385a6fc65e215c75cd72821baaf303335df6ead7c7be343d2f2ff94bdf29b6",
        "RIHS01_3d3c84653c1f96918086887e1dcb236faec88b81a5b14fd4cf4840065bcdf8af",
        "RIHS01_35e682cf3f510e83c70a82a4aac888496dedee56773bf9d8e5e0aa81f9e1c960",
        "RIHS01_50fc26b9cac313652ecbeab3adf9b5414d59fd4d4d5f9058ddcc7525169927f1",
        "RIHS01_6c1684b00f177d37438febe6e709fc4e2b0d4248dca4854946f9ed8b30cda83e",
      )
    _ =>
      Err(
        @errors.RosError::invalid_argument(
          "unsupported ROS action package: " + package_name,
        ),
      )
  }
}
