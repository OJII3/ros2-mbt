///|
/// RIHS01 hash for `geometry_msgs/msg/Vector3`.
pub const Vector3_TYPE_HASH : String = "RIHS01_cc12fe83e4c02719f1ce8070bfd14aecd40f75a96696a67a2a1f37f7dbb0765d"

///|
/// RIHS01 hash for `geometry_msgs/msg/Twist`.
pub const Twist_TYPE_HASH : String = "RIHS01_9c45bf16fe0983d80e3cfe750d6835843d265a9a6c46bd2e609fcddde6fb8d2a"

///|
/// A geometry_msgs/msg/Vector3 value.
#derive(Eq, Debug)
pub struct Vector3 {
  x : Double
  y : Double
  z : Double
}

///|
/// Create a 3D vector.
pub fn Vector3::new(x : Double, y : Double, z : Double) -> Vector3 {
  { x, y, z, }
}

///|
/// Create a zero vector.
pub fn Vector3::default() -> Vector3 {
  Vector3::new(0.0, 0.0, 0.0)
}

///|
/// Return the vector x component.
pub fn Vector3::x(self : Vector3) -> Double {
  self.x
}

///|
/// Return the vector y component.
pub fn Vector3::y(self : Vector3) -> Double {
  self.y
}

///|
/// Return the vector z component.
pub fn Vector3::z(self : Vector3) -> Double {
  self.z
}

///|
/// Write a `geometry_msgs/msg/Vector3` value into an existing CDR stream.
pub fn Vector3::write_cdr(
  self : Vector3,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_f64(self.x)
  writer.write_f64(self.y)
  writer.write_f64(self.z)
  Ok(())
}

///|
/// Read a `geometry_msgs/msg/Vector3` value from an existing CDR stream.
pub fn Vector3::read_cdr(
  reader : @cdr.Reader,
) -> Result[Vector3, @errors.RosError] {
  let x = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let y = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let z = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Vector3::new(x, y, z))
}

///|
/// Serialize `geometry_msgs/msg/Vector3` using CDR little-endian encoding.
pub fn Vector3::to_cdr_bytes(self : Vector3) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(28 + 8 + 8 + 8)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a CDR little-endian `geometry_msgs/msg/Vector3` message.
pub fn Vector3::from_cdr_bytes(
  input : Bytes,
) -> Result[Vector3, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let vector = match Vector3::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after geometry_msgs/msg/Vector3",
      ),
    )
  }
  Ok(vector)
}

///|
/// A geometry_msgs/msg/Twist value.
#derive(Eq, Debug)
pub struct Twist {
  linear : Vector3
  angular : Vector3
}

///|
/// Create a twist from linear and angular vectors.
pub fn Twist::new(linear : Vector3, angular : Vector3) -> Twist {
  { linear, angular, }
}

///|
/// Create a zero twist.
pub fn Twist::default() -> Twist {
  Twist::new(Vector3::default(), Vector3::default())
}

///|
/// Return the linear velocity vector.
pub fn Twist::linear(self : Twist) -> Vector3 {
  self.linear
}

///|
/// Return the angular velocity vector.
pub fn Twist::angular(self : Twist) -> Vector3 {
  self.angular
}

///|
/// Write a `geometry_msgs/msg/Twist` value into an existing CDR stream.
pub fn Twist::write_cdr(
  self : Twist,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.linear.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  self.angular.write_cdr(writer)
}

///|
/// Read a `geometry_msgs/msg/Twist` value from an existing CDR stream.
pub fn Twist::read_cdr(reader : @cdr.Reader) -> Result[Twist, @errors.RosError] {
  let linear = match Vector3::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let angular = match Vector3::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Twist::new(linear, angular))
}

///|
/// Serialize `geometry_msgs/msg/Twist` using CDR little-endian encoding.
pub fn Twist::to_cdr_bytes(self : Twist) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a CDR little-endian `geometry_msgs/msg/Twist` message.
pub fn Twist::from_cdr_bytes(input : Bytes) -> Result[Twist, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let twist = match Twist::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after geometry_msgs/msg/Twist",
      ),
    )
  }
  Ok(twist)
}

///|
/// Generated from geometry_msgs/msg/Point.msg
#derive(Eq, Debug)
pub struct Point {
  x : Double
  y : Double
  z : Double
}

///|
/// Type hash for `geometry_msgs/msg/Point`.
pub const Point_TYPE_HASH : String = "RIHS01_6963084842a9b04494d6b2941d11444708d892da2f4b09843b9c43f42a7f6881"

///|
/// Create a 3D point.
pub fn Point::new(x : Double, y : Double, z : Double) -> Point {
  { x, y, z, }
}

///|
/// Create a point at the origin.
pub fn Point::default() -> Point {
  let x : Double = 0.0
  let y : Double = 0.0
  let z : Double = 0.0
  Point::new(x, y, z)
}

///|
/// Return the point x coordinate.
pub fn Point::x(self : Point) -> Double {
  self.x
}

///|
/// Return the point y coordinate.
pub fn Point::y(self : Point) -> Double {
  self.y
}

///|
/// Return the point z coordinate.
pub fn Point::z(self : Point) -> Double {
  self.z
}

///|
/// Serialize the point as ROS 2 CDR.
pub fn Point::write_cdr(
  self : Point,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_f64(self.x)
  writer.write_f64(self.y)
  writer.write_f64(self.z)
  Ok(())
}

///|
/// Parse a point from ROS 2 CDR.
pub fn Point::read_cdr(reader : @cdr.Reader) -> Result[Point, @errors.RosError] {
  let x = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let y = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let z = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Point::new(x, y, z))
}

///|
/// Serialize the point as CDR bytes.
pub fn Point::to_cdr_bytes(self : Point) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(28 + 8 + 8 + 8)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a point from CDR bytes.
pub fn Point::from_cdr_bytes(input : Bytes) -> Result[Point, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Point::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Generated from geometry_msgs/msg/Quaternion.msg
#derive(Eq, Debug)
pub struct Quaternion {
  x : Double
  y : Double
  z : Double
  w : Double
}

///|
/// Type hash for `geometry_msgs/msg/Quaternion`.
pub const Quaternion_TYPE_HASH : String = "RIHS01_8a765f66778c8ff7c8ab94afcc590a2ed5325a1d9a076ffff38fbce36f458684"

///|
/// Create a quaternion.
pub fn Quaternion::new(
  x : Double,
  y : Double,
  z : Double,
  w : Double,
) -> Quaternion {
  { x, y, z, w, }
}

///|
/// Create the identity quaternion.
pub fn Quaternion::default() -> Quaternion {
  let x : Double = 0.0
  let y : Double = 0.0
  let z : Double = 0.0
  let w : Double = 1.0
  Quaternion::new(x, y, z, w)
}

///|
/// Return the quaternion x component.
pub fn Quaternion::x(self : Quaternion) -> Double {
  self.x
}

///|
/// Return the quaternion y component.
pub fn Quaternion::y(self : Quaternion) -> Double {
  self.y
}

///|
/// Return the quaternion z component.
pub fn Quaternion::z(self : Quaternion) -> Double {
  self.z
}

///|
/// Return the quaternion w component.
pub fn Quaternion::w(self : Quaternion) -> Double {
  self.w
}

///|
/// Serialize the quaternion as ROS 2 CDR.
pub fn Quaternion::write_cdr(
  self : Quaternion,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  writer.write_f64(self.x)
  writer.write_f64(self.y)
  writer.write_f64(self.z)
  writer.write_f64(self.w)
  Ok(())
}

///|
/// Parse a quaternion from ROS 2 CDR.
pub fn Quaternion::read_cdr(
  reader : @cdr.Reader,
) -> Result[Quaternion, @errors.RosError] {
  let x = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let y = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let z = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let w = match reader.read_f64() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Quaternion::new(x, y, z, w))
}

///|
/// Serialize the quaternion as CDR bytes.
pub fn Quaternion::to_cdr_bytes(
  self : Quaternion,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(36 + 8 + 8 + 8 + 8)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a quaternion from CDR bytes.
pub fn Quaternion::from_cdr_bytes(
  input : Bytes,
) -> Result[Quaternion, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Quaternion::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Generated from geometry_msgs/msg/Pose.msg
#derive(Eq, Debug)
pub struct Pose {
  position : Point
  orientation : Quaternion
}

///|
/// Create a pose from a position and orientation.
pub fn Pose::new(position : Point, orientation : Quaternion) -> Pose {
  { position, orientation, }
}

///|
/// Create a pose at the origin with identity orientation.
pub fn Pose::default() -> Pose {
  let position : Point = Point::default()
  let orientation : Quaternion = Quaternion::default()
  Pose::new(position, orientation)
}

///|
/// Return the pose position.
pub fn Pose::position(self : Pose) -> Point {
  self.position
}

///|
/// Return the pose orientation.
pub fn Pose::orientation(self : Pose) -> Quaternion {
  self.orientation
}

///|
/// Serialize the pose as ROS 2 CDR.
pub fn Pose::write_cdr(
  self : Pose,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.position.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  if self.orientation.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Parse a pose from ROS 2 CDR.
pub fn Pose::read_cdr(reader : @cdr.Reader) -> Result[Pose, @errors.RosError] {
  let position = match Point::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let orientation = match Quaternion::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Pose::new(position, orientation))
}

///|
/// Serialize the pose as CDR bytes.
pub fn Pose::to_cdr_bytes(self : Pose) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a pose from CDR bytes.
pub fn Pose::from_cdr_bytes(input : Bytes) -> Result[Pose, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Pose::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/Pose`.
pub const Pose_TYPE_HASH : String = "RIHS01_d501954e9476cea2996984e812054b68026ae0bfae789d9a10b23daf35cc90fa"

///|
/// Generated from geometry_msgs/msg/Transform.msg
#derive(Eq, Debug)
pub struct Transform {
  translation : Vector3
  rotation : Quaternion
}

///|
/// Create a transform.
pub fn Transform::new(
  translation : Vector3,
  rotation : Quaternion,
) -> Transform {
  { translation, rotation, }
}

///|
/// Create the identity transform.
pub fn Transform::default() -> Transform {
  let translation : Vector3 = Vector3::default()
  let rotation : Quaternion = Quaternion::default()
  Transform::new(translation, rotation)
}

///|
/// Return the transform translation.
pub fn Transform::translation(self : Transform) -> Vector3 {
  self.translation
}

///|
/// Return the transform rotation.
pub fn Transform::rotation(self : Transform) -> Quaternion {
  self.rotation
}

///|
/// Serialize the transform as ROS 2 CDR.
pub fn Transform::write_cdr(
  self : Transform,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.translation.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  if self.rotation.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Parse a transform from ROS 2 CDR.
pub fn Transform::read_cdr(
  reader : @cdr.Reader,
) -> Result[Transform, @errors.RosError] {
  let translation = match Vector3::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let rotation = match Quaternion::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(Transform::new(translation, rotation))
}

///|
/// Serialize the transform as CDR bytes.
pub fn Transform::to_cdr_bytes(
  self : Transform,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a transform from CDR bytes.
pub fn Transform::from_cdr_bytes(
  input : Bytes,
) -> Result[Transform, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match Transform::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/Transform`.
pub const Transform_TYPE_HASH : String = "RIHS01_beb83fbe698636351461f6f35d1abb20010c43d55374d81bd041f1ba2581fddc"

///|
/// Generated from geometry_msgs/msg/TransformStamped.msg
#derive(Eq, Debug)
pub struct TransformStamped {
  header : @std_msgs.Header
  child_frame_id : String
  transform : Transform
}

///|
/// Create a stamped transform.
pub fn TransformStamped::new(
  header : @std_msgs.Header,
  child_frame_id : String,
  transform : Transform,
) -> TransformStamped {
  { header, child_frame_id, transform, }
}

///|
/// Create an empty stamped transform.
pub fn TransformStamped::default() -> TransformStamped {
  let header : @std_msgs.Header = @std_msgs.Header::default()
  let child_frame_id : String = ""
  let transform : Transform = Transform::default()
  TransformStamped::new(header, child_frame_id, transform)
}

///|
/// Return the stamped transform header.
pub fn TransformStamped::header(self : TransformStamped) -> @std_msgs.Header {
  self.header
}

///|
/// Return the child frame identifier.
pub fn TransformStamped::child_frame_id(self : TransformStamped) -> String {
  self.child_frame_id
}

///|
/// Return the stamped transform value.
pub fn TransformStamped::transform(self : TransformStamped) -> Transform {
  self.transform
}

///|
/// Serialize the stamped transform as ROS 2 CDR.
pub fn TransformStamped::write_cdr(
  self : TransformStamped,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.header.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_string(self.child_frame_id)
  if self.transform.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Parse a stamped transform from ROS 2 CDR.
pub fn TransformStamped::read_cdr(
  reader : @cdr.Reader,
) -> Result[TransformStamped, @errors.RosError] {
  let header = match @std_msgs.Header::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let child_frame_id = match reader.read_string() {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let transform = match Transform::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(TransformStamped::new(header, child_frame_id, transform))
}

///|
/// Serialize the stamped transform as CDR bytes.
pub fn TransformStamped::to_cdr_bytes(
  self : TransformStamped,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(
    28 + (5 + self.child_frame_id.length() * 3),
  )
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a stamped transform from CDR bytes.
pub fn TransformStamped::from_cdr_bytes(
  input : Bytes,
) -> Result[TransformStamped, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match TransformStamped::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/TransformStamped`.
pub const TransformStamped_TYPE_HASH : String = "RIHS01_0a241f87d04668d94099cbb5ba11691d5ad32c2f29682e4eb5653424bd275206"

///|
/// Generated from geometry_msgs/msg/PoseStamped.msg
#derive(Eq, Debug)
pub struct PoseStamped {
  header : @std_msgs.Header
  pose : Pose
}

///|
/// Create a stamped pose.
pub fn PoseStamped::new(header : @std_msgs.Header, pose : Pose) -> PoseStamped {
  { header, pose, }
}

///|
/// Create an empty stamped pose.
pub fn PoseStamped::default() -> PoseStamped {
  let header : @std_msgs.Header = @std_msgs.Header::default()
  let pose : Pose = Pose::default()
  PoseStamped::new(header, pose)
}

///|
/// Return the stamped pose header.
pub fn PoseStamped::header(self : PoseStamped) -> @std_msgs.Header {
  self.header
}

///|
/// Return the stamped pose value.
pub fn PoseStamped::pose(self : PoseStamped) -> Pose {
  self.pose
}

///|
/// Serialize the stamped pose as ROS 2 CDR.
pub fn PoseStamped::write_cdr(
  self : PoseStamped,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.header.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  if self.pose.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(())
}

///|
/// Parse a stamped pose from ROS 2 CDR.
pub fn PoseStamped::read_cdr(
  reader : @cdr.Reader,
) -> Result[PoseStamped, @errors.RosError] {
  let header = match @std_msgs.Header::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let pose = match Pose::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(PoseStamped::new(header, pose))
}

///|
/// Serialize the stamped pose as CDR bytes.
pub fn PoseStamped::to_cdr_bytes(
  self : PoseStamped,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a stamped pose from CDR bytes.
pub fn PoseStamped::from_cdr_bytes(
  input : Bytes,
) -> Result[PoseStamped, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match PoseStamped::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/PoseStamped`.
pub const PoseStamped_TYPE_HASH : String = "RIHS01_10f3786d7d40fd2b54367835614bff85d4ad3b5dab62bf8bca0cc232d73b4cd8"

///|
/// Generated from geometry_msgs/msg/PoseWithCovariance.msg
#derive(Eq, Debug)
pub struct PoseWithCovariance {
  pose : Pose
  covariance : Array[Double]
}

///|
/// Create a pose with covariance.
pub fn PoseWithCovariance::new(
  pose : Pose,
  covariance : Array[Double],
) -> PoseWithCovariance {
  { pose, covariance: covariance.copy(), }
}

///|
/// Create a pose with zero covariance.
pub fn PoseWithCovariance::default() -> PoseWithCovariance {
  let pose : Pose = Pose::default()
  let covariance : Array[Double] = Array::make(36, 0.0)
  { pose, covariance, }
}

///|
/// Return the pose component.
pub fn PoseWithCovariance::pose(self : PoseWithCovariance) -> Pose {
  self.pose
}

///|
/// Return the covariance values.
pub fn PoseWithCovariance::covariance(
  self : PoseWithCovariance,
) -> Array[Double] {
  self.covariance.copy()
}

///|
/// Serialize the pose with covariance as ROS 2 CDR.
pub fn PoseWithCovariance::write_cdr(
  self : PoseWithCovariance,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.covariance.length() != 36 {
    return Err(
      @errors.RosError::invalid_argument(
        "PoseWithCovariance covariance must contain exactly 36 values",
      ),
    )
  }
  if self.pose.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_f64_array(self.covariance)
  Ok(())
}

///|
/// Parse a pose with covariance from ROS 2 CDR.
pub fn PoseWithCovariance::read_cdr(
  reader : @cdr.Reader,
) -> Result[PoseWithCovariance, @errors.RosError] {
  let pose = match Pose::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let covariance = match reader.read_f64_array(36) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ pose, covariance, })
}

///|
/// Serialize the pose with covariance as CDR bytes.
pub fn PoseWithCovariance::to_cdr_bytes(
  self : PoseWithCovariance,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 288)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a pose with covariance from CDR bytes.
pub fn PoseWithCovariance::from_cdr_bytes(
  input : Bytes,
) -> Result[PoseWithCovariance, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match PoseWithCovariance::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/PoseWithCovariance`.
pub const PoseWithCovariance_TYPE_HASH : String = "RIHS01_9a7c0fd234b7f45c6098745ecccd773ca1085670e64107135397aee31c02e1bb"

///|
/// Generated from geometry_msgs/msg/TwistWithCovariance.msg
#derive(Eq, Debug)
pub struct TwistWithCovariance {
  twist : Twist
  covariance : Array[Double]
}

///|
pub extend Vector3 with Eq::{not_equal, equal}

///|
pub extend Vector3 with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Twist with Eq::{not_equal, equal}

///|
pub extend Twist with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Point with Eq::{not_equal, equal}

///|
pub extend Point with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Quaternion with Eq::{not_equal, equal}

///|
pub extend Quaternion with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Pose with Eq::{not_equal, equal}

///|
pub extend Pose with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Transform with Eq::{not_equal, equal}

///|
pub extend Transform with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TransformStamped with Eq::{not_equal, equal}

///|
pub extend TransformStamped with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend PoseStamped with Eq::{not_equal, equal}

///|
pub extend PoseStamped with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend PoseWithCovariance with Eq::{not_equal, equal}

///|
pub extend PoseWithCovariance with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend TwistWithCovariance with Eq::{not_equal, equal}

///|
pub extend TwistWithCovariance with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Create a twist with covariance.
pub fn TwistWithCovariance::new(
  twist : Twist,
  covariance : Array[Double],
) -> TwistWithCovariance {
  { twist, covariance: covariance.copy(), }
}

///|
/// Create a twist with zero covariance.
pub fn TwistWithCovariance::default() -> TwistWithCovariance {
  let twist : Twist = Twist::default()
  let covariance : Array[Double] = Array::make(36, 0.0)
  { twist, covariance, }
}

///|
/// Return the twist component.
pub fn TwistWithCovariance::twist(self : TwistWithCovariance) -> Twist {
  self.twist
}

///|
/// Return the covariance values.
pub fn TwistWithCovariance::covariance(
  self : TwistWithCovariance,
) -> Array[Double] {
  self.covariance.copy()
}

///|
/// Serialize the twist with covariance as ROS 2 CDR.
pub fn TwistWithCovariance::write_cdr(
  self : TwistWithCovariance,
  writer : @cdr.Writer,
) -> Result[Unit, @errors.RosError] {
  if self.covariance.length() != 36 {
    return Err(
      @errors.RosError::invalid_argument(
        "TwistWithCovariance covariance must contain exactly 36 values",
      ),
    )
  }
  if self.twist.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  writer.write_f64_array(self.covariance)
  Ok(())
}

///|
/// Parse a twist with covariance from ROS 2 CDR.
pub fn TwistWithCovariance::read_cdr(
  reader : @cdr.Reader,
) -> Result[TwistWithCovariance, @errors.RosError] {
  let twist = match Twist::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let covariance = match reader.read_f64_array(36) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({ twist, covariance, })
}

///|
/// Serialize the twist with covariance as CDR bytes.
pub fn TwistWithCovariance::to_cdr_bytes(
  self : TwistWithCovariance,
) -> Result[Bytes, @errors.RosError] {
  let writer = @cdr.Writer::with_capacity(20 + 288)
  if self.write_cdr(writer) is Err(message) {
    return Err(message)
  }
  Ok(writer.to_bytes())
}

///|
/// Parse a twist with covariance from CDR bytes.
pub fn TwistWithCovariance::from_cdr_bytes(
  input : Bytes,
) -> Result[TwistWithCovariance, @errors.RosError] {
  let reader = match @cdr.Reader::from_bytes(input) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let value = match TwistWithCovariance::read_cdr(reader) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !reader.remaining_is_zero_filled() {
    return Err(
      @errors.RosError::invalid_data(
        "trailing bytes after generated ROS message",
      ),
    )
  }
  Ok(value)
}

///|
/// Type hash for `geometry_msgs/msg/TwistWithCovariance`.
pub const TwistWithCovariance_TYPE_HASH : String = "RIHS01_49f574f033f095d8b6cd1beaca5ca7925e296e84af1716d16c89d38b059c8c18"
