///|
/// `rcl_interfaces/msg/ParameterType` ids.
pub const ROS_PARAMETER_TYPE_NOT_SET : Int32 = 0

///|
/// Boolean parameter value type id.
pub const ROS_PARAMETER_TYPE_BOOL : Int32 = 1

///|
/// Integer parameter value type id.
pub const ROS_PARAMETER_TYPE_INTEGER : Int32 = 2

///|
/// Double parameter value type id.
pub const ROS_PARAMETER_TYPE_DOUBLE : Int32 = 3

///|
/// String parameter value type id.
pub const ROS_PARAMETER_TYPE_STRING : Int32 = 4

///|
/// Byte array parameter value type id.
pub const ROS_PARAMETER_TYPE_BYTE_ARRAY : Int32 = 5

///|
/// Boolean parameter value type id.
/// Boolean array parameter value type id.
pub const ROS_PARAMETER_TYPE_BOOL_ARRAY : Int32 = 6

///|
/// Integer parameter value type id.
/// Integer array parameter value type id.
pub const ROS_PARAMETER_TYPE_INTEGER_ARRAY : Int32 = 7

///|
/// Double parameter value type id.
/// Double array parameter value type id.
pub const ROS_PARAMETER_TYPE_DOUBLE_ARRAY : Int32 = 8

///|
/// String parameter value type id.
/// String array parameter value type id.
pub const ROS_PARAMETER_TYPE_STRING_ARRAY : Int32 = 9

///|
/// Return whether an `rcl_interfaces` parameter type id is known.
pub fn ros_parameter_type_is_valid(parameter_type : Int32) -> Bool {
  parameter_type >= ROS_PARAMETER_TYPE_NOT_SET &&
  parameter_type <= ROS_PARAMETER_TYPE_STRING_ARRAY
}
