///|
/// The kind of endpoint announced by an SEDP sample.
#derive(Eq, Debug)
pub(all) enum SedpEndpointKind {
  Publication
  Subscription
}

///|
/// Entity ID suffix for the SEDP publications writer.
pub const ENTITYID_SEDP_PUBLICATIONS_WRITER : Byte = 0xC2

///|
/// Entity ID suffix for the SEDP publications reader.
pub const ENTITYID_SEDP_PUBLICATIONS_READER : Byte = 0xC7

///|
/// Entity ID suffix for the SEDP subscriptions writer.
pub const ENTITYID_SEDP_SUBSCRIPTIONS_WRITER : Byte = 0xC2

///|
/// Entity ID suffix for the SEDP subscriptions reader.
pub const ENTITYID_SEDP_SUBSCRIPTIONS_READER : Byte = 0xC7

///|
/// Return the builtin SEDP reader used by the remote participant.
pub fn SedpEndpointKind::builtin_reader_id(
  self : SedpEndpointKind,
) -> @core.EntityId {
  match self {
    Publication =>
      @core.EntityId::new(b"\x00\x00\x03", ENTITYID_SEDP_PUBLICATIONS_READER).unwrap()
    Subscription =>
      @core.EntityId::new(b"\x00\x00\x04", ENTITYID_SEDP_SUBSCRIPTIONS_READER).unwrap()
  }
}

///|
/// Return the builtin SEDP writer used by the local participant.
pub fn SedpEndpointKind::builtin_writer_id(
  self : SedpEndpointKind,
) -> @core.EntityId {
  match self {
    Publication =>
      @core.EntityId::new(b"\x00\x00\x03", ENTITYID_SEDP_PUBLICATIONS_WRITER).unwrap()
    Subscription =>
      @core.EntityId::new(b"\x00\x00\x04", ENTITYID_SEDP_SUBSCRIPTIONS_WRITER).unwrap()
  }
}

///|
/// The publications and subscriptions writers use entity keys 0x000003 and
/// 0x000004 respectively. The entity kind is the ordinary writer kind 0xC2.
pub fn SedpEndpointKind::from_builtin_writer_id(
  writer_id : @core.EntityId,
) -> Result[SedpEndpointKind, @errors.RosError] {
  if writer_id.kind() != ENTITYID_SEDP_PUBLICATIONS_WRITER {
    return Err(
      @errors.RosError::invalid_argument("the entity is not an SEDP writer"),
    )
  }
  if writer_id.key() == b"\x00\x00\x03" {
    return Ok(Publication)
  }
  if writer_id.key() == b"\x00\x00\x04" {
    return Ok(Subscription)
  }
  Err(
    @errors.RosError::invalid_argument(
      "the entity is not a predefined SEDP writer",
    ),
  )
}

///|
/// A common SEDP publication/subscription endpoint sample.
#derive(Eq, Debug)
pub struct SedpEndpointData {
  priv kind : SedpEndpointKind
  priv endpoint_guid : @core.Guid
  priv participant_guid : @core.Guid
  priv topic_name : String
  priv type_name : String
  priv unicast_locators : Array[@core.Locator]
  priv multicast_locators : Array[@core.Locator]
  priv extra_parameters : Array[@core.Parameter]
}

///|
/// DDS QoS policies needed for endpoint compatibility checks.
#derive(Eq, Debug)
pub struct SedpQos {
  priv reliability : UInt32
  priv durability : UInt32
  priv history : UInt32
  priv depth : Int32
  priv data_representation : Array[UInt16]
  priv deadline_seconds : Int32
  priv deadline_fraction : UInt32
  priv deadline_unspecified : Bool
  priv lifespan_seconds : Int32
  priv lifespan_fraction : UInt32
  priv liveliness : UInt32
  priv liveliness_lease_seconds : Int32
  priv liveliness_lease_fraction : UInt32
  priv liveliness_lease_unspecified : Bool
}

///|
pub extend SedpEndpointKind with Eq::{not_equal, equal}

///|
pub extend SedpEndpointKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SedpEndpointData with Eq::{not_equal, equal}

///|
pub extend SedpEndpointData with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SedpQos with Eq::{not_equal, equal}

///|
pub extend SedpQos with @moonbitlang/core/debug.Debug::{to_repr}

///|
const SEDP_QOS_DURATION_INFINITE_SECONDS : Int32 = 0x7FFFFFFF

///|
const SEDP_QOS_DURATION_INFINITE_FRACTION : UInt32 = 0xFFFFFFFFU

///|
/// Create an SEDP QoS value.
pub fn SedpQos::new(
  reliability : UInt32,
  durability : UInt32,
  history : UInt32,
  depth : Int32,
) -> SedpQos {
  {
    reliability,
    durability,
    history,
    depth,
    data_representation: [DATA_REPRESENTATION_XCDR1],
    deadline_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    deadline_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    deadline_unspecified: false,
    lifespan_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    lifespan_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    liveliness: LIVELINESS_AUTOMATIC,
    liveliness_lease_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    liveliness_lease_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    liveliness_lease_unspecified: false,
  }
}

///|
/// Create a QoS value with an explicit offered/requested data representation set.
pub fn SedpQos::with_data_representation(
  self : SedpQos,
  representations : Array[UInt16],
) -> SedpQos {
  { ..self, data_representation: representations.copy(), }
}

///|
/// Return a deep copy that shares no mutable data representation array.
pub fn SedpQos::copy(self : SedpQos) -> SedpQos {
  { ..self, data_representation: self.data_representation.copy(), }
}

///|
/// Set the offered/requested deadline in seconds and nanoseconds.
pub fn SedpQos::with_deadline(
  self : SedpQos,
  seconds : Int32,
  nanoseconds : UInt32,
) -> Result[SedpQos, @errors.RosError] {
  if !sedp_duration_is_valid(seconds, nanoseconds) {
    return Err(@errors.RosError::protocol("SEDP deadline duration is invalid"))
  }
  Ok({
    ..self.copy(),
    deadline_seconds: seconds,
    deadline_fraction: qos_nanoseconds_to_fraction(nanoseconds),
    deadline_unspecified: false,
  })
}

///|
/// Mark the offered/requested deadline as unspecified.
///
/// The DDS wire value remains the infinite sentinel for interoperability,
/// while the unspecified state is kept for compatibility decisions before the
/// value is serialized.
pub fn SedpQos::with_deadline_unspecified(self : SedpQos) -> SedpQos {
  {
    ..self.copy(),
    deadline_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    deadline_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    deadline_unspecified: true,
  }
}

///|
/// Set the offered/requested lifespan in seconds and nanoseconds.
///
/// The default lifespan is the DDS infinite sentinel, matching the DDS default.
/// Finite durations and the infinite sentinel are preserved.
pub fn SedpQos::with_lifespan(
  self : SedpQos,
  seconds : Int32,
  nanoseconds : UInt32,
) -> Result[SedpQos, @errors.RosError] {
  if !sedp_duration_is_valid(seconds, nanoseconds) {
    return Err(@errors.RosError::protocol("SEDP lifespan duration is invalid"))
  }
  Ok({
    ..self.copy(),
    lifespan_seconds: seconds,
    lifespan_fraction: qos_nanoseconds_to_fraction(nanoseconds),
  })
}

///|
/// Set the liveliness policy and lease duration in seconds and nanoseconds.
pub fn SedpQos::with_liveliness(
  self : SedpQos,
  kind : UInt32,
  lease_seconds : Int32,
  lease_nanoseconds : UInt32,
) -> Result[SedpQos, @errors.RosError] {
  if kind > LIVELINESS_MANUAL_BY_TOPIC {
    return Err(@errors.RosError::protocol("SEDP liveliness kind is invalid"))
  }
  if !sedp_duration_is_valid(lease_seconds, lease_nanoseconds) {
    return Err(
      @errors.RosError::protocol("SEDP liveliness lease duration is invalid"),
    )
  }
  Ok({
    ..self.copy(),
    liveliness: kind,
    liveliness_lease_seconds: lease_seconds,
    liveliness_lease_fraction: qos_nanoseconds_to_fraction(lease_nanoseconds),
    liveliness_lease_unspecified: false,
  })
}

///|
/// Set the liveliness policy while keeping the infinite lease duration.
pub fn SedpQos::with_liveliness_infinite_lease(
  self : SedpQos,
  kind : UInt32,
) -> Result[SedpQos, @errors.RosError] {
  if kind > LIVELINESS_MANUAL_BY_TOPIC {
    return Err(@errors.RosError::protocol("SEDP liveliness kind is invalid"))
  }
  Ok({
    ..self.copy(),
    liveliness: kind,
    liveliness_lease_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    liveliness_lease_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    liveliness_lease_unspecified: false,
  })
}

///|
/// Mark the liveliness lease duration as unspecified while keeping the wire
/// value at the DDS infinite sentinel.
pub fn SedpQos::with_liveliness_unspecified_lease(
  self : SedpQos,
  kind : UInt32,
) -> Result[SedpQos, @errors.RosError] {
  if kind > LIVELINESS_MANUAL_BY_TOPIC {
    return Err(@errors.RosError::protocol("SEDP liveliness kind is invalid"))
  }
  Ok({
    ..self.copy(),
    liveliness: kind,
    liveliness_lease_seconds: SEDP_QOS_DURATION_INFINITE_SECONDS,
    liveliness_lease_fraction: SEDP_QOS_DURATION_INFINITE_FRACTION,
    liveliness_lease_unspecified: true,
  })
}

///|
fn sedp_duration_is_valid(seconds : Int32, nanoseconds : UInt32) -> Bool {
  @spec.duration_is_valid(seconds, nanoseconds)
}

///|
/// Return the reliability kind.
pub fn SedpQos::reliability(self : SedpQos) -> UInt32 {
  self.reliability
}

///|
/// Return the durability kind.
pub fn SedpQos::durability(self : SedpQos) -> UInt32 {
  self.durability
}

///|
/// Return the history kind.
pub fn SedpQos::history(self : SedpQos) -> UInt32 {
  self.history
}

///|
/// Return the history depth.
pub fn SedpQos::depth(self : SedpQos) -> Int32 {
  self.depth
}

///|
/// Return the CDR data representations supported by this endpoint.
pub fn SedpQos::data_representation(self : SedpQos) -> Array[UInt16] {
  self.data_representation.copy()
}

///|
/// Return the deadline seconds component.
pub fn SedpQos::deadline_seconds(self : SedpQos) -> Int32 {
  self.deadline_seconds
}

///|
/// Return the raw RTPS 2^-32 seconds fraction of the deadline.
pub fn SedpQos::deadline_fraction(self : SedpQos) -> UInt32 {
  self.deadline_fraction
}

///|
/// Return the lifespan seconds component.
///
/// The default is the DDS infinite sentinel.
pub fn SedpQos::lifespan_seconds(self : SedpQos) -> Int32 {
  self.lifespan_seconds
}

///|
/// Return the raw RTPS 2^-32 seconds fraction of the lifespan.
pub fn SedpQos::lifespan_fraction(self : SedpQos) -> UInt32 {
  self.lifespan_fraction
}

///|
/// Return the liveliness kind.
pub fn SedpQos::liveliness(self : SedpQos) -> UInt32 {
  self.liveliness
}

///|
/// Return the liveliness lease seconds component.
pub fn SedpQos::liveliness_lease_seconds(self : SedpQos) -> Int32 {
  self.liveliness_lease_seconds
}

///|
/// Return the raw RTPS 2^-32 seconds fraction of the liveliness lease.
pub fn SedpQos::liveliness_lease_fraction(self : SedpQos) -> UInt32 {
  self.liveliness_lease_fraction
}

///|
/// Return whether the deadline is in the unspecified state.
///
/// The explicit flag preserves a local ROS unspecified duration through the
/// SEDP projection; a raw DDS `(0, 0)` duration is also treated as unspecified.
pub fn SedpQos::deadline_unspecified(self : SedpQos) -> Bool {
  self.deadline_unspecified ||
  (self.deadline_seconds == 0 && self.deadline_fraction == 0U)
}

///|
/// Return whether the liveliness lease duration is in the unspecified state.
pub fn SedpQos::liveliness_lease_unspecified(self : SedpQos) -> Bool {
  self.liveliness_lease_unspecified ||
  (self.liveliness_lease_seconds == 0 && self.liveliness_lease_fraction == 0U)
}

///|
/// Return the deadline QoS parameter.
pub fn SedpQos::deadline_parameter(self : SedpQos) -> @core.Parameter {
  qos_deadline_fraction(self.deadline_seconds, self.deadline_fraction)
}

///|
/// Return the lifespan QoS parameter.
pub fn SedpQos::lifespan_parameter(self : SedpQos) -> @core.Parameter {
  qos_lifespan_fraction(self.lifespan_seconds, self.lifespan_fraction)
}

///|
/// Return the liveliness QoS parameter.
pub fn SedpQos::liveliness_parameter(self : SedpQos) -> @core.Parameter {
  qos_liveliness_fraction(
    self.liveliness,
    self.liveliness_lease_seconds,
    self.liveliness_lease_fraction,
  )
}

///|
/// Create a reliable, volatile keep-last QoS preset.
pub fn SedpQos::reliable(depth~ : Int32 = 10) -> SedpQos {
  SedpQos::new(
    RELIABILITY_RELIABLE,
    DURABILITY_VOLATILE,
    HISTORY_KEEP_LAST,
    depth,
  )
}

///|
/// Create a best-effort, volatile keep-last QoS preset.
pub fn SedpQos::best_effort(depth~ : Int32 = 10) -> SedpQos {
  SedpQos::new(
    RELIABILITY_BEST_EFFORT,
    DURABILITY_VOLATILE,
    HISTORY_KEEP_LAST,
    depth,
  )
}

///|
/// Base QoS applied to omitted SEDP endpoint parameters: best-effort
/// reliability, volatile durability, and keep-last history depth 1.
/// `SedpEndpointData::qos` overrides reliability to Reliable for publications.
pub fn SedpQos::default() -> SedpQos {
  SedpQos::new(
    RELIABILITY_BEST_EFFORT,
    DURABILITY_VOLATILE,
    HISTORY_KEEP_LAST,
    1,
  )
}

///|
/// Create an SEDP endpoint sample with the three required identity fields.
pub fn SedpEndpointData::new(
  kind : SedpEndpointKind,
  endpoint_guid : @core.Guid,
  topic_name : String,
  type_name : String,
) -> Result[SedpEndpointData, @errors.RosError] {
  if topic_name.length() == 0 || type_name.length() == 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "SEDP topic and type names must not be empty",
      ),
    )
  }
  Ok({
    kind,
    endpoint_guid,
    participant_guid: @core.Guid::new(
      endpoint_guid.prefix(),
      @core.EntityId::new(b"\x00\x00\x01", 0xC1).unwrap(),
    ),
    topic_name,
    type_name,
    unicast_locators: [],
    multicast_locators: [],
    extra_parameters: [],
  })
}

///|
/// Return a deep copy that shares no mutable locator or parameter arrays.
pub fn SedpEndpointData::copy(self : SedpEndpointData) -> SedpEndpointData {
  {
    ..self,
    unicast_locators: self.unicast_locators.copy(),
    multicast_locators: self.multicast_locators.copy(),
    extra_parameters: self.extra_parameters.copy(),
  }
}

///|
/// Return an endpoint with a replacement participant GUID.
pub fn SedpEndpointData::with_participant_guid(
  self : SedpEndpointData,
  participant_guid : @core.Guid,
) -> SedpEndpointData {
  { ..self.copy(), participant_guid, }
}

///|
/// Return an endpoint with a replacement list of unicast locators.
pub fn SedpEndpointData::with_unicast_locators(
  self : SedpEndpointData,
  unicast_locators : Array[@core.Locator],
) -> SedpEndpointData {
  { ..self.copy(), unicast_locators: unicast_locators.copy(), }
}

///|
/// Return the endpoint kind.
pub fn SedpEndpointData::kind(self : SedpEndpointData) -> SedpEndpointKind {
  self.kind
}

///|
/// Return the endpoint GUID.
pub fn SedpEndpointData::endpoint_guid(self : SedpEndpointData) -> @core.Guid {
  self.endpoint_guid
}

///|
/// Return the participant GUID.
pub fn SedpEndpointData::participant_guid(
  self : SedpEndpointData,
) -> @core.Guid {
  self.participant_guid
}

///|
/// Return the topic name.
pub fn SedpEndpointData::topic_name(self : SedpEndpointData) -> String {
  self.topic_name
}

///|
/// Return the type name.
pub fn SedpEndpointData::type_name(self : SedpEndpointData) -> String {
  self.type_name
}

///|
/// Return the unicast locators.
pub fn SedpEndpointData::unicast_locators(
  self : SedpEndpointData,
) -> Array[@core.Locator] {
  self.unicast_locators.copy()
}

///|
/// Return the multicast locators.
pub fn SedpEndpointData::multicast_locators(
  self : SedpEndpointData,
) -> Array[@core.Locator] {
  self.multicast_locators.copy()
}

///|
/// Return the additional parameters.
pub fn SedpEndpointData::extra_parameters(
  self : SedpEndpointData,
) -> Array[@core.Parameter] {
  self.extra_parameters.copy()
}

///|
/// Return the type hash advertised in USER_DATA, if any.
///
/// A missing USER_DATA or typehash key is represented as `None` so endpoints
/// from ROS 2 implementations predating type-hash advertisement remain usable.
/// USER_DATA entries are parsed as bytes so an unrelated non-UTF-8 entry does
/// not turn an absent typehash into a malformed one. Only a `typehash` entry
/// with a missing, non-UTF-8, or otherwise malformed value is an error.
pub fn SedpEndpointData::type_hash(
  self : SedpEndpointData,
) -> Result[String?, @errors.RosError] {
  for parameter in self.extra_parameters {
    if parameter.id() != @core.PID_USER_DATA {
      continue
    }
    let value = parameter.value()
    let mut entry_start = 0
    while entry_start <= value.length() {
      let mut entry_end = entry_start
      while entry_end < value.length() && value[entry_end] != b';' {
        entry_end += 1
      }
      let mut equals_index = entry_start
      while equals_index < entry_end && value[equals_index] != b'=' {
        equals_index += 1
      }
      if value[entry_start:equals_index] == b"typehash" {
        if equals_index == entry_end {
          return Err(
            @errors.RosError::protocol(
              "SEDP USER_DATA contains an invalid typehash value",
            ),
          )
        }
        let raw_value = value[equals_index + 1:entry_end]
        if raw_value.length() == 0 {
          return Err(
            @errors.RosError::protocol(
              "SEDP USER_DATA contains an invalid typehash value",
            ),
          )
        }
        let mut has_extra_equals = false
        for index in 0..<raw_value.length() {
          if raw_value[index] == b'=' {
            has_extra_equals = true
          }
        }
        if has_extra_equals {
          return Err(
            @errors.RosError::protocol(
              "SEDP USER_DATA contains an invalid typehash value",
            ),
          )
        }
        let text = @utf8.decode(raw_value) catch {
          _ =>
            return Err(
              @errors.RosError::protocol(
                "SEDP USER_DATA typehash value is not valid UTF-8",
              ),
            )
        }
        return Ok(Some(text))
      }
      if entry_end >= value.length() {
        break
      }
      entry_start = entry_end + 1
    }
  }
  Ok(None)
}

///|
fn sedp_qos_u32(
  value : Bytes,
  label : String,
) -> Result[UInt32, @errors.RosError] {
  if value.length() < 4 {
    return Err(
      @errors.RosError::protocol("SEDP " + label + " parameter is truncated"),
    )
  }
  match value[0:4] {
    [u32le(result)] => Ok(result)
    _ => Err(@errors.RosError::protocol("invalid SEDP " + label + " parameter"))
  }
}

///|
fn sedp_qos_i32(
  value : Bytes,
  label : String,
) -> Result[Int32, @errors.RosError] {
  match sedp_qos_u32(value, label) {
    Ok(result) => Ok(result.reinterpret_as_int())
    Err(message) => Err(message)
  }
}

///|
fn sedp_qos_u32_at(
  value : Bytes,
  offset : Int32,
  label : String,
) -> Result[UInt32, @errors.RosError] {
  if offset < 0 || value.length() < offset + 4 {
    return Err(
      @errors.RosError::protocol("SEDP " + label + " parameter is truncated"),
    )
  }
  sedp_qos_u32(
    Bytes::from_array([
      value[offset],
      value[offset + 1],
      value[offset + 2],
      value[offset + 3],
    ]),
    label,
  )
}

///|
fn sedp_qos_i32_at(
  value : Bytes,
  offset : Int32,
  label : String,
) -> Result[Int32, @errors.RosError] {
  match sedp_qos_u32_at(value, offset, label) {
    Ok(result) => Ok(result.reinterpret_as_int())
    Err(message) => Err(message)
  }
}

///|
fn sedp_qos_duration(
  value : Bytes,
  offset : Int32,
  label : String,
) -> Result[(Int32, UInt32), @errors.RosError] {
  if offset < 0 || value.length() < offset + 8 {
    return Err(
      @errors.RosError::protocol("SEDP " + label + " duration is truncated"),
    )
  }
  let seconds = match sedp_qos_i32_at(value, offset, label + " seconds") {
    Ok(result) => result
    Err(message) => return Err(message)
  }
  if seconds < 0 {
    return Err(
      @errors.RosError::protocol(
        "SEDP " + label + " duration has negative seconds",
      ),
    )
  }
  let fraction = match sedp_qos_u32_at(value, offset + 4, label + " fraction") {
    Ok(result) => result
    Err(message) => return Err(message)
  }
  Ok((seconds, fraction))
}

///|
fn sedp_qos_data_representation(
  value : Bytes,
) -> Result[Array[UInt16], @errors.RosError] {
  if value.length() < 4 {
    return Err(
      @errors.RosError::protocol(
        "SEDP data representation parameter is truncated",
      ),
    )
  }
  let length = match value[0:4] {
    [u32le(result)] => result.reinterpret_as_int()
    _ =>
      return Err(
        @errors.RosError::protocol("invalid SEDP data representation parameter"),
      )
  }
  if length < 0 || length > (value.length() - 4) / 2 {
    return Err(
      @errors.RosError::protocol(
        "invalid SEDP data representation sequence length",
      ),
    )
  }
  let representations : Array[UInt16] = []
  for index in 0..<length {
    let offset = 4 + index * 2
    let representation = (value[offset].to_int() |
    (value[offset + 1].to_int() << 8)).to_uint16()
    representations.push(representation)
  }
  if representations.length() == 0 {
    return Err(
      @errors.RosError::protocol(
        "SEDP data representation sequence must not be empty",
      ),
    )
  }
  Ok(representations)
}

///|
/// Read the reliability, durability, and history policies from SEDP.
pub fn SedpEndpointData::qos(
  self : SedpEndpointData,
) -> Result[SedpQos, @errors.RosError] {
  let defaults = SedpQos::default()
  let mut reliability = match self.kind {
    // DDSI/RTPS defaults publications to Reliable and subscriptions to Best
    // Effort. Fast DDS may omit PID_RELIABILITY, so a publication without the
    // parameter must still be treated as Reliable.
    Publication => RELIABILITY_RELIABLE
    Subscription => defaults.reliability
  }
  let mut durability = defaults.durability
  let mut history = defaults.history
  let mut depth = defaults.depth
  let mut data_representation = defaults.data_representation
  let mut deadline_seconds = defaults.deadline_seconds
  let mut deadline_fraction = defaults.deadline_fraction
  let mut lifespan_seconds = defaults.lifespan_seconds
  let mut lifespan_fraction = defaults.lifespan_fraction
  let mut liveliness = defaults.liveliness
  let mut liveliness_lease_seconds = defaults.liveliness_lease_seconds
  let mut liveliness_lease_fraction = defaults.liveliness_lease_fraction
  for parameter in self.extra_parameters {
    match parameter.id() {
      @core.PID_RELIABILITY => {
        let value = parameter.value()
        if value.length() < 12 {
          return Err(
            @errors.RosError::protocol(
              "SEDP reliability parameter is truncated",
            ),
          )
        }
        reliability = match sedp_qos_u32(value, "reliability") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if sedp_qos_duration(value, 4, "reliability max blocking time")
          is Err(message) {
          return Err(message)
        }
      }
      @core.PID_DURABILITY =>
        durability = match sedp_qos_u32(parameter.value(), "durability") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
      @core.PID_HISTORY => {
        if parameter.value().length() < 8 {
          return Err(
            @errors.RosError::protocol("SEDP history parameter is truncated"),
          )
        }
        history = match sedp_qos_u32(parameter.value(), "history") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        let value = parameter.value()
        let depth_bytes = Bytes::from_array([
          value[4],
          value[5],
          value[6],
          value[7],
        ])
        depth = match sedp_qos_i32(depth_bytes, "history depth") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
      }
      @core.PID_DEADLINE => {
        let (seconds, fraction) = match
          sedp_qos_duration(parameter.value(), 0, "deadline") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        deadline_seconds = seconds
        deadline_fraction = fraction
      }
      @core.PID_LIFESPAN => {
        let (seconds, fraction) = match
          sedp_qos_duration(parameter.value(), 0, "lifespan") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        lifespan_seconds = seconds
        lifespan_fraction = fraction
      }
      @core.PID_LIVELINESS => {
        let value = parameter.value()
        if value.length() < 12 {
          return Err(
            @errors.RosError::protocol("SEDP liveliness parameter is truncated"),
          )
        }
        liveliness = match sedp_qos_u32_at(value, 0, "liveliness") {
          Ok(value) if value <= LIVELINESS_MANUAL_BY_TOPIC => value
          Ok(_) =>
            return Err(
              @errors.RosError::protocol("SEDP liveliness kind is invalid"),
            )
          Err(message) => return Err(message)
        }
        let (lease_seconds, lease_fraction) = match
          sedp_qos_duration(value, 4, "liveliness lease") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        liveliness_lease_seconds = lease_seconds
        liveliness_lease_fraction = lease_fraction
      }
      @core.PID_DATA_REPRESENTATION =>
        data_representation = match
          sedp_qos_data_representation(parameter.value()) {
          Ok(value) => value
          Err(message) => return Err(message)
        }
      _ => ()
    }
  }
  if reliability != RELIABILITY_BEST_EFFORT &&
    reliability != RELIABILITY_RELIABLE {
    return Err(@errors.RosError::protocol("SEDP reliability kind is invalid"))
  }
  if durability > DURABILITY_PERSISTENT {
    return Err(@errors.RosError::protocol("SEDP durability kind is invalid"))
  }
  if history != HISTORY_KEEP_LAST && history != HISTORY_KEEP_ALL {
    return Err(@errors.RosError::protocol("SEDP history kind is invalid"))
  }
  if history == HISTORY_KEEP_LAST && depth <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "SEDP keep-last history depth must be positive",
      ),
    )
  }
  let qos = SedpQos::new(reliability, durability, history, depth).with_data_representation(
    data_representation,
  )
  Ok({
    ..qos,
    deadline_seconds,
    deadline_fraction,
    lifespan_seconds,
    lifespan_fraction,
    liveliness,
    liveliness_lease_seconds,
    liveliness_lease_fraction,
  })
}

///|
/// Classify a SEDP deadline or liveliness lease duration into the shared
/// three-state model. A local unspecified flag and a raw DDS `(0, 0)` both map
/// to unspecified; the DDS infinite sentinel maps to infinite.
fn sedp_duration_state(
  unspecified : Bool,
  seconds : Int32,
  fraction : UInt32,
) -> @duration_spec.DurationState {
  if unspecified || (seconds == 0 && fraction == 0U) {
    Unspecified
  } else if seconds == SEDP_QOS_DURATION_INFINITE_SECONDS &&
    fraction == SEDP_QOS_DURATION_INFINITE_FRACTION {
    Infinite
  } else {
    Finite
  }
}

///|
/// Whether a SEDP QoS profile was produced locally or received from a remote
/// peer.
///
/// A local profile keeps its exact unspecified or explicit infinite state. A
/// remote profile carries the DDS wire value, where the infinite sentinel is
/// ambiguous because ROS 2 also encodes an unspecified duration as that
/// sentinel.
#derive(Eq, Debug)
pub(all) enum SedpQosOrigin {
  Local
  Remote
}

///|
/// Map a SEDP reliability kind to the neutral QoS spec kind.
fn sedp_reliability(value : UInt32) -> @qos_spec.QosReliability {
  if value == RELIABILITY_RELIABLE {
    Reliable
  } else {
    BestEffort
  }
}

///|
/// Map a SEDP durability kind to the neutral QoS spec kind.
fn sedp_durability(value : UInt32) -> @qos_spec.QosDurability {
  if value == DURABILITY_PERSISTENT {
    Persistent
  } else if value == DURABILITY_TRANSIENT {
    Transient
  } else if value == DURABILITY_TRANSIENT_LOCAL {
    TransientLocal
  } else {
    Volatile
  }
}

///|
/// Map a SEDP liveliness kind to the neutral QoS spec kind.
fn sedp_liveliness(value : UInt32) -> @qos_spec.QosLiveliness {
  if value == LIVELINESS_MANUAL_BY_TOPIC {
    ManualByTopic
  } else if value == LIVELINESS_MANUAL_BY_PARTICIPANT {
    ManualByParticipant
  } else {
    Automatic
  }
}

///|
/// Build the shared duration match for a SEDP deadline or liveliness lease.
fn sedp_duration_match(
  unspecified : Bool,
  seconds : Int32,
  fraction : UInt32,
  origin : SedpQosOrigin,
) -> @duration_spec.DurationMatch {
  let state = sedp_duration_state(unspecified, seconds, fraction)
  match origin {
    Local =>
      @duration_spec.DurationMatch::from_state(
        state,
        seconds.to_uint64(),
        fraction.to_uint64(),
      )
    Remote =>
      @duration_spec.DurationMatch::from_remote_state(
        state,
        seconds.to_uint64(),
        fraction.to_uint64(),
      )
  }
}

///|
/// Return whether a SEDP QoS profile contains only known, matchable values.
///
/// Unknown kinds would otherwise be rounded down to the weakest kind and could
/// make an invalid endpoint match. Invalid profiles are rejected fail-closed.
fn sedp_qos_matchable(self : SedpQos) -> Bool {
  (
    self.reliability == RELIABILITY_BEST_EFFORT ||
    self.reliability == RELIABILITY_RELIABLE
  ) &&
  self.durability <= DURABILITY_PERSISTENT &&
  self.liveliness <= LIVELINESS_MANUAL_BY_TOPIC &&
  @qos_spec.data_representation_is_valid(
    FixedArray::from_array(self.data_representation),
  )
}

///|
/// Build the neutral QoS match profile for a SEDP QoS profile.
fn sedp_qos_match_profile(
  self : SedpQos,
  origin : SedpQosOrigin,
) -> @qos_spec.QosMatchProfile {
  @qos_spec.QosMatchProfile::new(
    sedp_reliability(self.reliability),
    sedp_durability(self.durability),
    sedp_liveliness(self.liveliness),
    FixedArray::from_array(self.data_representation),
    sedp_duration_match(
      self.deadline_unspecified,
      self.deadline_seconds,
      self.deadline_fraction,
      origin,
    ),
    sedp_duration_match(
      self.liveliness_lease_unspecified,
      self.liveliness_lease_seconds,
      self.liveliness_lease_fraction,
      origin,
    ),
  )
}

///|
/// Check whether an offered QoS is compatible with a requested subscription QoS.
///
/// This is the single QoS matching function: reliability, durability, and
/// liveliness use the DDS offered/requested total order, deadline and
/// liveliness lease use the shared duration match rule in `duration/spec`, and
/// the data representations must intersect. Lifespan is not compared.
///
/// The origin of each profile decides how an infinite wire value is treated. A
/// local unspecified deadline or liveliness lease keeps its exact state through
/// the SEDP projection, while the wire value remains the DDS infinite
/// sentinel. A remote infinite wire value is ambiguous, so the pair is
/// compatible when some resolution of the ambiguous states is compatible.
pub fn SedpQos::compatible_with_peer(
  self : SedpQos,
  requested : SedpQos,
  offered_origin : SedpQosOrigin,
  requested_origin : SedpQosOrigin,
) -> Bool {
  if !sedp_qos_matchable(self) || !sedp_qos_matchable(requested) {
    return false
  }
  sedp_qos_match_profile(self, offered_origin).compatible_with(
    sedp_qos_match_profile(requested, requested_origin),
  )
}

///|
/// Check whether an offered QoS is compatible with a requested QoS when both
/// profiles are local.
///
/// Equivalent to `compatible_with_peer(self, requested, Local, Local)`. Prefer
/// `compatible_with_peer` with explicit origins at local/remote boundaries.
pub fn SedpQos::compatible_with(self : SedpQos, requested : SedpQos) -> Bool {
  self.compatible_with_peer(requested, Local, Local)
}

///|
/// Check the exact local/local QoS compatibility of a publication and
/// subscription endpoint.
///
/// Both profiles are treated as local, so an unspecified duration is not
/// confused with an explicit infinite duration. This is not the full endpoint
/// matcher: it ignores topic/type identity, type hashes, and locators. The core
/// uses `SedpQos::compatible_with_peer` with explicit local/remote origins.
pub fn SedpEndpointData::qos_compatible_with(
  self : SedpEndpointData,
  reader : SedpEndpointData,
) -> Result[Bool, @errors.RosError] {
  if self.kind != Publication {
    return Err(
      @errors.RosError::invalid_argument(
        "the offered endpoint must be an SEDP publication",
      ),
    )
  }
  if reader.kind != Subscription {
    return Err(
      @errors.RosError::invalid_argument(
        "the requested endpoint must be an SEDP subscription",
      ),
    )
  }
  let offered = match self.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let requested = match reader.qos() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(offered.compatible_with(requested))
}

///|
/// Add a unicast locator to the endpoint.
pub fn SedpEndpointData::add_unicast_locator(
  self : SedpEndpointData,
  locator : @core.Locator,
) -> Unit {
  self.unicast_locators.push(locator)
}

///|
/// Add a multicast locator to the endpoint.
pub fn SedpEndpointData::add_multicast_locator(
  self : SedpEndpointData,
  locator : @core.Locator,
) -> Unit {
  self.multicast_locators.push(locator)
}

///|
/// Preserve an arbitrary QoS or vendor-specific parameter.
pub fn SedpEndpointData::add_parameter(
  self : SedpEndpointData,
  parameter : @core.Parameter,
) -> Unit {
  self.extra_parameters.push(parameter)
}

///|
fn sedp_string(value : String) -> Result[Bytes, @errors.RosError] {
  let encoded = @utf8.encode(value)
  let length = encoded.length() + 1
  if length > 0xFFFF - 4 {
    return Err(
      @errors.RosError::capacity_exceeded(
        "an SEDP string parameter is too long",
      ),
    )
  }
  let bytes : Array[Byte] = []
  let length_bytes = qos_u32_le(length.reinterpret_as_uint())
  bytes.push_iter(length_bytes[:4].iter())
  for byte in encoded {
    bytes.push(byte)
  }
  bytes.push(0)
  Ok(Bytes::from_array(bytes))
}

///|
fn sedp_octet_sequence(value : Bytes) -> Bytes {
  let bytes : Array[Byte] = []
  let length = qos_u32_le(value.length().reinterpret_as_uint())
  for byte in length {
    bytes.push(byte)
  }
  for byte in value {
    bytes.push(byte)
  }
  Bytes::from_array(bytes)
}

///|
fn sedp_read_octet_sequence(value : Bytes) -> Result[Bytes, @errors.RosError] {
  if value.length() < 4 {
    return Err(
      @errors.RosError::protocol("SEDP USER_DATA is missing its length"),
    )
  }
  let length = match value[0:4] {
    [u32le(result)] => result.reinterpret_as_int()
    _ =>
      return Err(
        @errors.RosError::protocol("SEDP USER_DATA has an invalid length"),
      )
  }
  if length < 0 || length > value.length() - 4 {
    return Err(
      @errors.RosError::protocol(
        "SEDP USER_DATA length is outside the parameter",
      ),
    )
  }
  let bytes : Array[Byte] = []
  for byte in value[4:4 + length] {
    bytes.push(byte)
  }
  Ok(Bytes::from_array(bytes))
}

///|
fn sedp_required(
  parameters : @core.ParameterList,
  id : UInt16,
  label : String,
) -> Result[Bytes, @errors.RosError] {
  for parameter in parameters.values() {
    if parameter.id() == id {
      return Ok(parameter.value())
    }
  }
  Err(@errors.RosError::protocol("SEDP is missing " + label))
}

///|
fn sedp_read_string(
  value : Bytes,
  label : String,
) -> Result[String, @errors.RosError] {
  if value.length() < 5 {
    return Err(@errors.RosError::protocol("SEDP " + label + " is truncated"))
  }
  let length = match value[0:4] {
    [u32le(result)] => result.reinterpret_as_int()
    _ =>
      return Err(
        @errors.RosError::protocol("invalid SEDP " + label + " length"),
      )
  }
  if length <= 0 || length > value.length() - 4 {
    return Err(@errors.RosError::protocol("invalid SEDP " + label + " length"))
  }
  if value[4 + length - 1] != 0 {
    return Err(
      @errors.RosError::protocol("SEDP " + label + " is not NUL terminated"),
    )
  }
  Ok(@utf8.decode(value[4:4 + length - 1])) catch {
    _ => Err(@errors.RosError::protocol("invalid UTF-8 in SEDP " + label))
  }
}

///|
fn sedp_is_identity_parameter(id : UInt16) -> Bool {
  id == @core.PID_ENDPOINT_GUID ||
  id == @core.PID_PARTICIPANT_GUID ||
  id == @core.PID_KEY_HASH ||
  id == @core.PID_PROTOCOL_VERSION ||
  id == @core.PID_VENDOR_ID ||
  id == @core.PID_TOPIC_NAME ||
  id == @core.PID_TYPE_NAME ||
  id == @core.PID_UNICAST_LOCATOR ||
  id == @core.PID_MULTICAST_LOCATOR
}

///|
fn sedp_has_parameter(parameters : Array[@core.Parameter], id : UInt16) -> Bool {
  for parameter in parameters {
    if parameter.id() == id {
      return true
    }
  }
  false
}

///|
/// Serialize this endpoint sample as a discovery parameter list.
pub fn SedpEndpointData::to_parameter_list(
  self : SedpEndpointData,
  vendor_id? : @core.VendorId,
) -> Result[@core.ParameterList, @errors.RosError] {
  let parameters = @core.ParameterList::new()
  parameters.add(
    @core.Parameter::new(@core.PID_ENDPOINT_GUID, self.endpoint_guid.to_bytes()),
  )
  parameters.add(
    @core.Parameter::new(
      @core.PID_PARTICIPANT_GUID,
      self.participant_guid.to_bytes(),
    ),
  )
  parameters.add(
    @core.Parameter::new(
      @core.PID_TOPIC_NAME,
      match sedp_string(self.topic_name) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    ),
  )
  parameters.add(
    @core.Parameter::new(
      @core.PID_TYPE_NAME,
      match sedp_string(self.type_name) {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    ),
  )
  parameters.add(
    @core.Parameter::new(@core.PID_KEY_HASH, self.endpoint_guid.to_bytes()),
  )
  for locator in self.unicast_locators {
    parameters.add(
      @core.Parameter::new(@core.PID_UNICAST_LOCATOR, locator.to_bytes()),
    )
  }
  for locator in self.multicast_locators {
    parameters.add(
      @core.Parameter::new(@core.PID_MULTICAST_LOCATOR, locator.to_bytes()),
    )
  }
  if self.kind == Publication &&
    !sedp_has_parameter(
      self.extra_parameters,
      @core.PID_TYPE_MAX_SIZE_SERIALIZED,
    ) {
    parameters.add(qos_type_max_size_serialized(0))
  }
  if self.kind == Subscription &&
    !sedp_has_parameter(self.extra_parameters, @core.PID_EXPECTS_INLINE_QOS) {
    parameters.add(qos_expects_inline_qos(false))
  }
  for parameter in self.extra_parameters {
    if parameter.id() == @core.PID_USER_DATA {
      parameters.add(
        @core.Parameter::new(
          @core.PID_USER_DATA,
          sedp_octet_sequence(parameter.value()),
        ),
      )
    } else {
      parameters.add(parameter)
    }
  }
  match vendor_id {
    Some(vendor) => {
      parameters.add(
        @core.Parameter::new(
          @core.PID_PROTOCOL_VERSION,
          Bytes::from_array([
            @core.PROTOCOL_VERSION_MAJOR,
            @core.PROTOCOL_VERSION_MINOR,
            0,
            0,
          ]),
        ),
      )
      parameters.add(
        @core.Parameter::new(
          @core.PID_VENDOR_ID,
          Bytes::from_array([vendor.major, vendor.minor, 0, 0]),
        ),
      )
    }
    None => ()
  }
  Ok(parameters)
}

///|
/// Serialize this endpoint sample as a CDR little-endian payload.
///
/// When `vendor_id` is supplied, the payload also includes the protocol and
/// vendor identity parameters emitted by the local RTPS implementation.
pub fn SedpEndpointData::to_cdr_bytes(
  self : SedpEndpointData,
  vendor_id? : @core.VendorId,
) -> Result[Bytes, @errors.RosError] {
  let parameters = match self.to_parameter_list(vendor_id?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(parameters.to_cdr_bytes())
}

///|
/// Build a DATA submessage carrying this SEDP endpoint sample.
///
/// When `vendor_id` is supplied, the payload includes protocol and vendor
/// identity parameters.
pub fn SedpEndpointData::to_data_submessage(
  self : SedpEndpointData,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
  vendor_id? : @core.VendorId,
) -> Result[@core.DataSubmessage, @errors.RosError] {
  let payload = match self.to_cdr_bytes(vendor_id?) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    @core.DataSubmessage::new(
      reader_id, writer_id, writer_sequence_number, payload,
    ),
  )
}

///|
/// Build a key-only SEDP DATA sample that removes this endpoint.
pub fn SedpEndpointData::to_dispose_data_submessage(
  self : SedpEndpointData,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
) -> @core.DataSubmessage {
  @core.DataSubmessage::new(reader_id, writer_id, writer_sequence_number, b"")
  .with_key(self.endpoint_guid.to_bytes())
  .with_status_info(@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)
}

///|
/// Parse an SEDP endpoint sample from a DATA submessage.
pub fn SedpEndpointData::from_data_submessage(
  kind : SedpEndpointKind,
  data : @core.DataSubmessage,
) -> Result[SedpEndpointData, @errors.RosError] {
  let parameters = match
    @core.ParameterList::from_data_bytes(data.serialized_payload()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  SedpEndpointData::from_parameter_list(kind, parameters)
}

///|
/// Parse the endpoint GUID from a key-only SEDP DATA submessage.
pub fn SedpEndpointData::endpoint_guid_from_key_data(
  data : @core.DataSubmessage,
) -> Result[@core.Guid, @errors.RosError] {
  if (data.flags() & @core.DATA_FLAG_KEY) == 0 {
    return Err(
      @errors.RosError::protocol(
        "the SEDP DATA submessage does not contain a key",
      ),
    )
  }
  @core.Guid::from_bytes(data.serialized_payload())
}

///|
/// Build an RTPS message containing this SEDP endpoint announcement.
pub fn SedpEndpointData::to_message(
  self : SedpEndpointData,
  vendor_id : @core.VendorId,
  reader_id : @core.EntityId,
  writer_id : @core.EntityId,
  writer_sequence_number : Int64,
) -> Result[@core.Message, @errors.RosError] {
  let data = match
    self.to_data_submessage(
      reader_id,
      writer_id,
      writer_sequence_number,
      vendor_id~,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let message = @core.Message::new(
    @core.Header::new(self.participant_guid.prefix(), vendor_id),
  )
  message.add(data.to_submessage())
  Ok(message)
}

///|
/// Parse an SEDP endpoint sample from a parameter list.
pub fn SedpEndpointData::from_parameter_list(
  kind : SedpEndpointKind,
  parameters : @core.ParameterList,
) -> Result[SedpEndpointData, @errors.RosError] {
  let endpoint_guid = match
    @core.Guid::from_bytes(
      match
        sedp_required(parameters, @core.PID_ENDPOINT_GUID, "PID_ENDPOINT_GUID") {
        Ok(value) => value
        Err(message) => return Err(message)
      },
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let topic_name = match
    sedp_read_string(
      match sedp_required(parameters, @core.PID_TOPIC_NAME, "PID_TOPIC_NAME") {
        Ok(value) => value
        Err(message) => return Err(message)
      },
      "topic name",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_name = match
    sedp_read_string(
      match sedp_required(parameters, @core.PID_TYPE_NAME, "PID_TYPE_NAME") {
        Ok(value) => value
        Err(message) => return Err(message)
      },
      "type name",
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let participant_guid = match
    sedp_required(
      parameters,
      @core.PID_PARTICIPANT_GUID,
      "PID_PARTICIPANT_GUID",
    ) {
    Ok(value) =>
      match @core.Guid::from_bytes(value) {
        Ok(guid) => guid
        Err(message) => return Err(message)
      }
    Err(_) =>
      @core.Guid::new(
        endpoint_guid.prefix(),
        @core.EntityId::new(b"\x00\x00\x01", 0xC1).unwrap(),
      )
  }
  let result = match
    SedpEndpointData::new(kind, endpoint_guid, topic_name, type_name) {
    Ok(value) => value.with_participant_guid(participant_guid)
    Err(message) => return Err(message)
  }
  for parameter in parameters.values() {
    match parameter.id() {
      @core.PID_UNICAST_LOCATOR =>
        result.unicast_locators.push(
          match @core.Locator::from_bytes(parameter.value()) {
            Ok(value) => value
            Err(message) => return Err(message)
          },
        )
      @core.PID_MULTICAST_LOCATOR =>
        result.multicast_locators.push(
          match @core.Locator::from_bytes(parameter.value()) {
            Ok(value) => value
            Err(message) => return Err(message)
          },
        )
      @core.PID_USER_DATA =>
        result.extra_parameters.push(
          @core.Parameter::new(
            @core.PID_USER_DATA,
            match sedp_read_octet_sequence(parameter.value()) {
              Ok(value) => value
              Err(message) => return Err(message)
            },
          ),
        )
      _ if !sedp_is_identity_parameter(parameter.id()) =>
        result.extra_parameters.push(parameter)
      _ => ()
    }
  }
  Ok(result)
}

///|
/// Parse a CDR little-endian SEDP endpoint sample.
pub fn SedpEndpointData::from_cdr_bytes(
  kind : SedpEndpointKind,
  input : Bytes,
) -> Result[SedpEndpointData, @errors.RosError] {
  let parameters = match @core.ParameterList::from_cdr_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  SedpEndpointData::from_parameter_list(kind, parameters)
}
