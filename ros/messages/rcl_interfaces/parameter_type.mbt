///|
/// `rcl_interfaces/msg/ParameterType` ids.
pub const ROS_PARAMETER_TYPE_NOT_SET : Int32 = 0

///|
pub const ROS_PARAMETER_TYPE_BOOL : Int32 = 1

///|
pub const ROS_PARAMETER_TYPE_INTEGER : Int32 = 2

///|
pub const ROS_PARAMETER_TYPE_DOUBLE : Int32 = 3

///|
pub const ROS_PARAMETER_TYPE_STRING : Int32 = 4

///|
pub const ROS_PARAMETER_TYPE_BYTE_ARRAY : Int32 = 5

///|
pub const ROS_PARAMETER_TYPE_BOOL_ARRAY : Int32 = 6

///|
pub const ROS_PARAMETER_TYPE_INTEGER_ARRAY : Int32 = 7

///|
pub const ROS_PARAMETER_TYPE_DOUBLE_ARRAY : Int32 = 8

///|
pub const ROS_PARAMETER_TYPE_STRING_ARRAY : Int32 = 9

///|
pub fn ros_parameter_type_is_valid(parameter_type : Int32) -> Bool {
  parameter_type >= ROS_PARAMETER_TYPE_NOT_SET &&
  parameter_type <= ROS_PARAMETER_TYPE_STRING_ARRAY
}
