///|
/// Convenience facade re-exporting every public ROS data-model, message,
/// introspection, and dynamic-message API from the canonical `ros/*`
/// subpackages. Canonical subpackages remain importable directly when a
/// narrower dependency is preferred.

///|
pub using @names {
  RIHS01_PREFIX,
  TYPE_HASH_HEX_LENGTH,
  dds_topic_to_ros_name,
  dds_type_to_ros_type,
  ros_name_to_dds,
  ros_service_request_to_dds,
  ros_service_response_to_dds,
  ros_topic_to_dds,
  ros_type_hash_is_valid,
  ros_type_path_to_dds,
  ros_type_to_dds,
  type DdsTopicKind,
  type RosName,
  type RosTypeHash,
  type RosTypeIdentity,
  type RosTypeReference,
}

///|
pub using @message_type {type RosMessageType}

///|
pub using @endpoints {
  ros_service_payload_from_cdr,
  type RosAction,
  type RosActionType,
  type RosActionTypeHashes,
  type RosService,
  type RosServicePayloadHeader,
  type RosServiceType,
  type RosTopic,
  type RosTopicType,
}

///|
pub using @discovery {
  ROS_DISCOVERY_INFO_TOPIC_NAME,
  ROS_DISCOVERY_INFO_TYPE_HASH,
  ROS_DISCOVERY_INFO_TYPE_NAME,
  ROS_GRAPH_PUBLICATION_ENTITY_KIND,
  ROS_GRAPH_SUBSCRIPTION_ENTITY_KIND,
  gid_from_guid,
  ros_discovery_info_to_sedp,
  validate_ros_discovery_info_endpoint,
}

///|
pub using @introspection {
  load_message_schema,
  load_message_schema_for,
  type MessageSchema,
  type SchemaCollection,
  type SchemaField,
  type SchemaMessage,
}

///|
pub using @dynamic {decode, to_yaml, type Value}

///|
pub using @std_msgs {
  Header_TYPE_HASH,
  STD_MSGS_STRING_TYPE_HASH,
  type Header,
  type StringMessage,
}

///|
pub using @builtin_interfaces {
  Duration_TYPE_HASH,
  Time_TYPE_HASH,
  type Duration,
  type Time,
}

///|
pub using @geometry_msgs {
  Point_TYPE_HASH,
  PoseStamped_TYPE_HASH,
  PoseWithCovariance_TYPE_HASH,
  Pose_TYPE_HASH,
  Quaternion_TYPE_HASH,
  TransformStamped_TYPE_HASH,
  Transform_TYPE_HASH,
  TwistWithCovariance_TYPE_HASH,
  Twist_TYPE_HASH,
  Vector3_TYPE_HASH,
  type Point,
  type Pose,
  type PoseStamped,
  type PoseWithCovariance,
  type Quaternion,
  type Transform,
  type TransformStamped,
  type Twist,
  type TwistWithCovariance,
  type Vector3,
}

///|
pub using @sensor_msgs {
  COVARIANCE_TYPE_APPROXIMATED,
  COVARIANCE_TYPE_DIAGONAL_KNOWN,
  COVARIANCE_TYPE_KNOWN,
  COVARIANCE_TYPE_UNKNOWN,
  CameraInfo_TYPE_HASH,
  CompressedImage_TYPE_HASH,
  FLOAT32,
  FLOAT64,
  INT16,
  INT32,
  INT8,
  Image_TYPE_HASH,
  Imu_TYPE_HASH,
  JointState_TYPE_HASH,
  LaserScan_TYPE_HASH,
  NavSatFix_TYPE_HASH,
  NavSatStatus_TYPE_HASH,
  PointCloud2_TYPE_HASH,
  PointField_TYPE_HASH,
  RegionOfInterest_TYPE_HASH,
  SERVICE_COMPASS,
  SERVICE_GALILEO,
  SERVICE_GLONASS,
  SERVICE_GPS,
  SERVICE_UNKNOWN,
  STATUS_FIX,
  STATUS_GBAS_FIX,
  STATUS_NO_FIX,
  STATUS_SBAS_FIX,
  STATUS_UNKNOWN,
  UINT16,
  UINT32,
  UINT8,
  type CameraInfo,
  type CompressedImage,
  type Image,
  type Imu,
  type JointState,
  type LaserScan,
  type NavSatFix,
  type NavSatStatus,
  type PointCloud2,
  type PointField,
  type RegionOfInterest,
}

///|
pub using @nav_msgs {
  MapMetaData_TYPE_HASH,
  OccupancyGrid_TYPE_HASH,
  Odometry_TYPE_HASH,
  Path_TYPE_HASH,
  type MapMetaData,
  type OccupancyGrid,
  type Odometry,
  type Path,
}

///|
pub using @action_msgs {
  ROS_ACTION_GOAL_STATUS_ABORTED,
  ROS_ACTION_GOAL_STATUS_ACCEPTED,
  ROS_ACTION_GOAL_STATUS_CANCELED,
  ROS_ACTION_GOAL_STATUS_CANCELING,
  ROS_ACTION_GOAL_STATUS_EXECUTING,
  ROS_ACTION_GOAL_STATUS_SUCCEEDED,
  ROS_ACTION_GOAL_STATUS_UNKNOWN,
  type RosActionGoalInfo,
  type RosActionGoalStatus,
  type RosActionGoalStatusArray,
  type RosCancelGoalRequest,
  type RosCancelGoalResponse,
}

///|
pub using @rcl_interfaces {
  ROS_PARAMETER_TYPE_BOOL,
  ROS_PARAMETER_TYPE_BOOL_ARRAY,
  ROS_PARAMETER_TYPE_BYTE_ARRAY,
  ROS_PARAMETER_TYPE_DOUBLE,
  ROS_PARAMETER_TYPE_DOUBLE_ARRAY,
  ROS_PARAMETER_TYPE_INTEGER,
  ROS_PARAMETER_TYPE_INTEGER_ARRAY,
  ROS_PARAMETER_TYPE_NOT_SET,
  ROS_PARAMETER_TYPE_STRING,
  ROS_PARAMETER_TYPE_STRING_ARRAY,
  ros_parameter_type_is_valid,
  type RosParameterDescriptor,
  type RosParameterFloatingPointRange,
  type RosParameterIntegerRange,
  type RosParameterListResult,
  type RosParameterSetResult,
  type RosParameterValue,
}

///|
pub using @rmw_dds_common {
  type Gid,
  type NodeEntitiesInfo,
  type ParticipantEntitiesInfo,
}
