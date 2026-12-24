///|
/// RMW type-support metadata contract implemented for ROS message descriptors.
///
/// MoonBit traits in this toolchain cannot be parameterized by the message
/// value type, so typed encoding and decoding remain the inherent
/// `RosMessageType::encode` and `RosMessageType::decode` methods.
pub impl[T] @rmw.TypeSupport for RosMessageType[T] with fn type_path(self) {
  self.identity.to_type_path()
}

///|
pub impl[T] @rmw.TypeSupport for RosMessageType[T] with fn type_hash(self) {
  self.type_hash.value()
}
