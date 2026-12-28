///|
/// ROS 2 CDR data representation identifiers.
pub const DATA_REPRESENTATION_XCDR1 : UInt16 = 0

///|
/// ROS 2 CDR data representation identifiers.
pub const DATA_REPRESENTATION_XCDR2 : UInt16 = 2

///|
/// The default ROS 2 deadline, lifespan, and liveliness lease duration.
///
/// Mirrors `RMW_DURATION_UNSPECIFIED`. QoS compatibility follows
/// `rmw_dds_common`.
pub const DURATION_UNSPECIFIED_SECONDS : UInt64 = 0UL

///|
pub const DURATION_UNSPECIFIED_NANOSECONDS : UInt64 = 0UL

///|
/// The infinite duration sentinel, mirroring `RMW_DURATION_INFINITE`.
pub const DURATION_INFINITE_SECONDS : UInt64 = 9223372036UL

///|
pub const DURATION_INFINITE_NANOSECONDS : UInt64 = 854775807UL

///|
/// A ROS 2 rmw time duration (`rmw_time_t`).
#derive(Eq, Debug)
pub struct Duration {
  priv sec : UInt64
  priv nsec : UInt64
}

///|
/// Create a duration from seconds and nanoseconds.
///
/// Use `Duration::is_valid` to reject invalid durations. Constructors keep
/// the raw components so that malformed values can be represented and
/// diagnosed by validation.
pub fn Duration::new(sec : UInt64, nsec : UInt64) -> Duration {
  { sec, nsec, }
}

///|
pub fn Duration::from_seconds(seconds : UInt64) -> Duration {
  { sec: seconds, nsec: 0UL, }
}

///|
/// Return the zero/unspecified duration (`RMW_DURATION_UNSPECIFIED`).
pub fn Duration::unspecified() -> Duration {
  { sec: DURATION_UNSPECIFIED_SECONDS, nsec: DURATION_UNSPECIFIED_NANOSECONDS, }
}

///|
/// Return the infinite duration (`RMW_DURATION_INFINITE`).
pub fn Duration::infinite() -> Duration {
  { sec: DURATION_INFINITE_SECONDS, nsec: DURATION_INFINITE_NANOSECONDS, }
}

///|
pub fn Duration::sec(self : Duration) -> UInt64 {
  self.sec
}

///|
pub fn Duration::nsec(self : Duration) -> UInt64 {
  self.nsec
}

///|
pub fn Duration::is_unspecified(self : Duration) -> Bool {
  self.sec == 0UL && self.nsec == 0UL
}

///|
pub fn Duration::is_infinite(self : Duration) -> Bool {
  self.sec == DURATION_INFINITE_SECONDS &&
  self.nsec == DURATION_INFINITE_NANOSECONDS
}

///|
pub fn Duration::is_valid(self : Duration) -> Bool {
  @spec.duration_is_valid(self.sec, self.nsec)
}

///|
/// QoS reliability policy (`rmw_qos_reliability_policy_t`).
#derive(Eq, Debug)
pub(all) enum Reliability {
  BestEffort
  Reliable
}

///|
/// QoS durability policy (`rmw_qos_durability_policy_t`).
#derive(Eq, Debug)
pub(all) enum Durability {
  Volatile
  TransientLocal
}

///|
/// QoS history policy (`rmw_qos_history_policy_t`).
#derive(Eq, Debug)
pub(all) enum History {
  KeepLast
  KeepAll
}

///|
/// QoS liveliness policy (`rmw_qos_liveliness_policy_t`).
#derive(Eq, Debug)
pub(all) enum Liveliness {
  Automatic
  ManualByNode
  ManualByTopic
}

///|
/// A ROS 2 QoS profile.
///
/// Mirrors `rmw_qos_profile_t`. `data_representation` is carried as an
/// extension for middleware endpoint metadata.
#derive(Eq, Debug)
pub struct Qos {
  priv reliability : Reliability
  priv durability : Durability
  priv history : History
  priv depth : Int32
  priv deadline : Duration
  priv lifespan : Duration
  priv liveliness : Liveliness
  priv liveliness_lease_duration : Duration
  priv data_representation : Array[UInt16]
  priv avoid_ros_namespace_conventions : Bool
}

///|
/// Create a QoS profile with the ROS 2 defaults for duration and data
/// representation fields.
pub fn Qos::new(
  reliability : Reliability,
  durability : Durability,
  history : History,
  depth : Int32,
) -> Qos {
  {
    reliability,
    durability,
    history,
    depth,
    deadline: Duration::unspecified(),
    lifespan: Duration::unspecified(),
    liveliness: Automatic,
    liveliness_lease_duration: Duration::unspecified(),
    data_representation: [DATA_REPRESENTATION_XCDR1],
    avoid_ros_namespace_conventions: false,
  }
}

///|
pub fn Qos::with_deadline(self : Qos, deadline : Duration) -> Qos {
  { ..self, deadline, }
}

///|
pub fn Qos::with_reliability(self : Qos, reliability : Reliability) -> Qos {
  { ..self, reliability, }
}

///|
pub fn Qos::with_durability(self : Qos, durability : Durability) -> Qos {
  { ..self, durability, }
}

///|
pub fn Qos::with_history(self : Qos, history : History) -> Qos {
  { ..self, history, }
}

///|
pub fn Qos::with_depth(self : Qos, depth : Int32) -> Qos {
  { ..self, depth, }
}

///|
pub fn Qos::with_lifespan(self : Qos, lifespan : Duration) -> Qos {
  { ..self, lifespan, }
}

///|
pub fn Qos::with_liveliness(self : Qos, liveliness : Liveliness) -> Qos {
  { ..self, liveliness, }
}

///|
pub fn Qos::with_liveliness_lease_duration(
  self : Qos,
  liveliness_lease_duration : Duration,
) -> Qos {
  { ..self, liveliness_lease_duration, }
}

///|
pub fn Qos::with_data_representation(
  self : Qos,
  data_representation : Array[UInt16],
) -> Qos {
  { ..self, data_representation: data_representation.copy(), }
}

///|
pub fn Qos::with_avoid_ros_namespace_conventions(
  self : Qos,
  avoid_ros_namespace_conventions : Bool,
) -> Qos {
  { ..self, avoid_ros_namespace_conventions, }
}

///|
pub fn Qos::reliability(self : Qos) -> Reliability {
  self.reliability
}

///|
pub fn Qos::durability(self : Qos) -> Durability {
  self.durability
}

///|
pub fn Qos::history(self : Qos) -> History {
  self.history
}

///|
pub fn Qos::depth(self : Qos) -> Int32 {
  self.depth
}

///|
pub fn Qos::deadline(self : Qos) -> Duration {
  self.deadline
}

///|
pub fn Qos::lifespan(self : Qos) -> Duration {
  self.lifespan
}

///|
pub fn Qos::liveliness(self : Qos) -> Liveliness {
  self.liveliness
}

///|
pub fn Qos::liveliness_lease_duration(self : Qos) -> Duration {
  self.liveliness_lease_duration
}

///|
pub fn Qos::data_representation(self : Qos) -> Array[UInt16] {
  self.data_representation.copy()
}

///|
pub fn Qos::avoid_ros_namespace_conventions(self : Qos) -> Bool {
  self.avoid_ros_namespace_conventions
}

///|
/// Validate a QoS profile.
///
/// The rules are defined once in `rmw/spec` and are shared with the DDS SEDP
/// projection, so a profile accepted here is accepted by the DDS backend.
/// KEEP_LAST requires a positive depth, durations must be finite or the
/// infinite sentinel, and the data representation set must be non-empty and
/// contain only representations this library implements. Only XCDR1 is
/// implemented; XCDR2 is a known representation rejected as unsupported.
pub fn Qos::validate(self : Qos) -> Result[Unit, @errors.RosError] {
  let reliability : UInt32 = match self.reliability {
    BestEffort => @qos_spec.QOS_RELIABILITY_BEST_EFFORT
    Reliable => @qos_spec.QOS_RELIABILITY_RELIABLE
  }
  let durability : UInt32 = match self.durability {
    Volatile => @qos_spec.QOS_DURABILITY_VOLATILE
    TransientLocal => @qos_spec.QOS_DURABILITY_TRANSIENT_LOCAL
  }
  let history : UInt32 = match self.history {
    KeepLast => @qos_spec.QOS_HISTORY_KEEP_LAST
    KeepAll => @qos_spec.QOS_HISTORY_KEEP_ALL
  }
  let liveliness : UInt32 = match self.liveliness {
    Automatic => @qos_spec.QOS_LIVELINESS_AUTOMATIC
    ManualByNode => @qos_spec.QOS_LIVELINESS_MANUAL_BY_PARTICIPANT
    ManualByTopic => @qos_spec.QOS_LIVELINESS_MANUAL_BY_TOPIC
  }
  @spec.validate_qos(
    @spec.QosFields::new(
      reliability~,
      durability~,
      history~,
      depth=self.depth,
      liveliness~,
      deadline=(
        self.deadline.sec().reinterpret_as_int64(),
        self.deadline.nsec().reinterpret_as_int64(),
      ),
      lifespan=(
        self.lifespan.sec().reinterpret_as_int64(),
        self.lifespan.nsec().reinterpret_as_int64(),
      ),
      liveliness_lease=(
        self.liveliness_lease_duration.sec().reinterpret_as_int64(),
        self.liveliness_lease_duration.nsec().reinterpret_as_int64(),
      ),
      data_representation=FixedArray::from_array(self.data_representation),
    ),
  )
}

///|
pub fn Qos::default() -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, 10)
}

///|
/// The ROS 2 system default profile.
///
/// ROS 2's actual `SYSTEM_DEFAULT` QoS profile is implementation-defined.
pub fn Qos::system_default() -> Qos {
  Qos::default()
}

///|
pub fn Qos::reliable(depth~ : Int32 = 10) -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, depth)
}

///|
pub fn Qos::best_effort(depth~ : Int32 = 10) -> Qos {
  Qos::new(BestEffort, Volatile, KeepLast, depth)
}

///|
pub fn Qos::transient_local(depth~ : Int32 = 10) -> Qos {
  Qos::new(Reliable, TransientLocal, KeepLast, depth)
}

///|
pub fn Qos::sensor_data() -> Qos {
  Qos::best_effort(depth=5)
}

///|
pub fn Qos::services_default() -> Qos {
  Qos::new(Reliable, Volatile, KeepLast, 10)
}

///|
fn qos_match_profile(qos : Qos) -> @qos_spec.QosMatchProfile {
  let reliability : @qos_spec.QosReliability = match qos.reliability {
    BestEffort => BestEffort
    Reliable => Reliable
  }
  let durability : @qos_spec.QosDurability = match qos.durability {
    Volatile => Volatile
    TransientLocal => TransientLocal
  }
  let liveliness : @qos_spec.QosLiveliness = match qos.liveliness {
    Automatic => Automatic
    ManualByNode => ManualByParticipant
    ManualByTopic => ManualByTopic
  }
  @qos_spec.QosMatchProfile::new(
    reliability,
    durability,
    liveliness,
    FixedArray::from_array(qos.data_representation),
    @spec.duration_match(qos.deadline.sec(), qos.deadline.nsec()),
    @spec.duration_match(
      qos.liveliness_lease_duration.sec(),
      qos.liveliness_lease_duration.nsec(),
    ),
  )
}

///|
/// Check whether this offered QoS satisfies a requested QoS.
///
/// The offered/requested predicates are defined once in `qos/spec`: the
/// reliability, durability, and liveliness kinds use the DDS total order
/// (offered must be at least as strong as requested), and the data
/// representation sets must intersect. Deadline and liveliness lease durations
/// use the shared duration match rule: an offered unspecified duration only
/// satisfies an unspecified request, a requested unspecified duration accepts
/// any valid offered duration, and the infinite sentinel is ordered after
/// every finite duration. Lifespan is not part of QoS compatibility and is not
/// compared. Both profiles must pass `Qos::validate`; malformed, unknown, or
/// unsupported profiles are never compatible.
pub fn Qos::compatible_with(self : Qos, requested : Qos) -> Bool {
  match self.validate() {
    Ok(_) => ()
    Err(_) => return false
  }
  match requested.validate() {
    Ok(_) => ()
    Err(_) => return false
  }
  qos_match_profile(self).compatible_with(qos_match_profile(requested))
}
