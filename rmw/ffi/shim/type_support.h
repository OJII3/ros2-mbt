/*
 * C API for converting between ROS message pointers and plain CDR bytes.
 *
 * rclcpp and rclpy hand the RMW a generic rosidl type support handle. This
 * module resolves the Fast RTPS specific handle behind it (preferring the C
 * typesupport, then the C++ one) and exposes serialization, deserialization,
 * normalized type names, and RIHS type hashes to the C ABI shim.
 *
 * Handles returned through mbt_ts_message_t and mbt_ts_service_t are backed by
 * process-lifetime caches; they stay valid until the process exits and must
 * not be freed by the caller. Failures return a non-zero int / false and set
 * an rcutils error string, readable with rcutils_get_error_string().
 */

#ifndef RMW_SHIM_TYPE_SUPPORT_H_
#define RMW_SHIM_TYPE_SUPPORT_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <rosidl_runtime_c/message_type_support_struct.h>
#include <rosidl_runtime_c/service_type_support_struct.h>

#ifdef __cplusplus
extern "C"
{
#endif

typedef struct mbt_ts_message_s
{
  const void * impl;
} mbt_ts_message_t;

typedef struct mbt_ts_service_s
{
  const void * impl;
} mbt_ts_service_t;

/// Resolve the Fast RTPS handle behind `ts` and fill `out`.
/// Returns 0 on success and -1 on failure.
int mbt_ts_message_init(const rosidl_message_type_support_t * ts, mbt_ts_message_t * out);

/// Serialized size in bytes including the 4-byte encapsulation header.
/// Returns 0 for invalid arguments. Empty plain messages report 5 bytes
/// (encapsulation plus the dummy byte).
uint32_t mbt_ts_get_serialized_size(const mbt_ts_message_t * handle, const void * ros_msg);

/// Serialize `ros_msg` into `buf` (capacity `cap`) with encapsulation.
/// `out_len` receives the number of bytes written. Returns false on failure.
bool mbt_ts_serialize(
  const mbt_ts_message_t * handle,
  const void * ros_msg,
  uint8_t * buf,
  size_t cap,
  size_t * out_len);

/// Deserialize `len` bytes from `data` into `ros_msg`. Returns false on failure.
bool mbt_ts_deserialize(
  const mbt_ts_message_t * handle,
  const uint8_t * data,
  size_t len,
  void * ros_msg);

/// Normalized type name such as "std_msgs/msg/String". Returns NULL on error.
const char * mbt_ts_type_name(const mbt_ts_message_t * handle);

/// RIHS01 type hash string for the resolved message handle, or NULL.
const char * mbt_ts_message_type_hash(const mbt_ts_message_t * handle);

/// RIHS01 type hash string for a generic or concrete message type support
/// handle. Returns NULL when no hash is available.
const char * mbt_ts_type_hash(const rosidl_message_type_support_t * ts);

/// Resolve the Fast RTPS service handle behind `ts` and fill `out`.
/// Returns 0 on success and -1 on failure.
int mbt_ts_service_init(const rosidl_service_type_support_t * ts, mbt_ts_service_t * out);

/// Normalized service type name such as "example_interfaces/srv/AddTwoInts".
const char * mbt_ts_service_type_name(const mbt_ts_service_t * handle);

/// RIHS01 type hash string for the resolved service handle, or NULL.
const char * mbt_ts_service_type_hash(const mbt_ts_service_t * handle);

/// Message handles for the request and response of a resolved service.
/// Returns 0 on success and -1 on failure.
int mbt_ts_service_request(const mbt_ts_service_t * handle, mbt_ts_message_t * out);
int mbt_ts_service_response(const mbt_ts_service_t * handle, mbt_ts_message_t * out);

#ifdef __cplusplus
}
#endif

#endif  // RMW_SHIM_TYPE_SUPPORT_H_
