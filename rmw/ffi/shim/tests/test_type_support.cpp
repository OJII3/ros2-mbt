// Unit tests for the FastCDR typesupport glue.
//
// Build and run with scripts/test_rmw_type_support.sh (enters the ros2 shell
// when needed).

#include "type_support.h"

#include <cstdio>
#include <cstring>
#include <string>

#include <rcutils/error_handling.h>
#include <rosidl_runtime_c/primitives_sequence_functions.h>
#include <rosidl_runtime_c/string_functions.h>

#include <std_msgs/msg/empty.h>
#include <std_msgs/msg/int32_multi_array.h>
#include <std_msgs/msg/string.h>
#include <example_interfaces/srv/add_two_ints.h>

#include <std_msgs/msg/empty.hpp>
#include <std_msgs/msg/int32_multi_array.hpp>
#include <std_msgs/msg/string.hpp>
#include <example_interfaces/srv/add_two_ints.hpp>

namespace
{

constexpr const char * kStringTypeHash =
  "RIHS01_df668c740482bbd48fb39d76a70dfd4bd59db1288021743503259e948f6b1a18";

int failures = 0;

void check(bool condition, const char * expression, int line)
{
  if (!condition) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expression);
    ++failures;
  }
}

#define CHECK(condition) check((condition), #condition, __LINE__)

void check_init_ok(int result, const char * what, int line)
{
  if (result != 0) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "FAIL line %d: %s: %s\n", line, what, error.str);
    rcutils_reset_error();
    ++failures;
  }
}

void check_bytes(
  const char * label,
  const uint8_t * actual,
  size_t actual_len,
  const uint8_t * expected,
  size_t expected_len)
{
  if (actual_len != expected_len || std::memcmp(actual, expected, expected_len) != 0) {
    std::fprintf(stderr, "FAIL %s: serialized bytes differ (got %zu bytes)\n", label, actual_len);
    ++failures;
    return;
  }
  std::printf("ok: %s (%zu bytes)\n", label, actual_len);
}

void check_hash_prefix(const char * hash, const char * label)
{
  CHECK(hash != nullptr);
  if (hash == nullptr) {
    std::fprintf(stderr, "FAIL %s: missing type hash\n", label);
    ++failures;
    return;
  }
  CHECK(std::strncmp(hash, "RIHS01_", 7) == 0);
  CHECK(std::strlen(hash) == 71);
  std::printf("ok: %s hash %s\n", label, hash);
}

// A generic handle that is not backed by any Fast RTPS typesupport.
const rosidl_message_type_support_t * reject_message_typesupport(
  const rosidl_message_type_support_t *, const char *)
{
  return nullptr;
}

void test_c_string()
{
  const rosidl_message_type_support_t * ts =
    ROSIDL_GET_MSG_TYPE_SUPPORT(std_msgs, msg, String);
  mbt_ts_message_t handle{};
  check_init_ok(mbt_ts_message_init(ts, &handle), "C String init", __LINE__);
  if (handle.impl == nullptr) {
    return;
  }
  CHECK(std::strcmp(mbt_ts_type_name(&handle), "std_msgs/msg/String") == 0);
  CHECK(std::strcmp(mbt_ts_type_hash(ts), kStringTypeHash) == 0);
  CHECK(std::strcmp(mbt_ts_message_type_hash(&handle), kStringTypeHash) == 0);

  std_msgs__msg__String msg;
  std_msgs__msg__String__init(&msg);
  rosidl_runtime_c__String__assign(&msg.data, "abc");

  CHECK(mbt_ts_get_serialized_size(&handle, &msg) == 12);

  uint8_t buffer[64] = {};
  size_t length = 0;
  if (!mbt_ts_serialize(&handle, &msg, buffer, sizeof(buffer), &length)) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "FAIL C String serialize: %s\n", error.str);
    rcutils_reset_error();
    ++failures;
  } else {
    const uint8_t expected[] = {
      0x00, 0x01, 0x00, 0x00,
      0x04, 0x00, 0x00, 0x00,
      'a', 'b', 'c', 0x00,
    };
    check_bytes("C std_msgs/msg/String \"abc\"", buffer, length, expected, sizeof(expected));

    std_msgs__msg__String restored;
    std_msgs__msg__String__init(&restored);
    CHECK(mbt_ts_deserialize(&handle, buffer, length, &restored));
    CHECK(restored.data.size == 3);
    CHECK(std::strcmp(restored.data.data, "abc") == 0);
    std_msgs__msg__String__fini(&restored);

    // A short buffer must fail without reporting a truncated length.
    size_t short_length = 1234;
    CHECK(!mbt_ts_serialize(&handle, &msg, buffer, 11, &short_length));
    CHECK(short_length == 1234);
    rcutils_reset_error();
  }
  std_msgs__msg__String__fini(&msg);
}

void test_cpp_string()
{
  const rosidl_message_type_support_t * ts =
    ROSIDL_TYPESUPPORT_INTERFACE__MESSAGE_SYMBOL_NAME(
    rosidl_typesupport_cpp, std_msgs, msg, String)();
  CHECK(ts != nullptr);
  CHECK(ts != nullptr && std::strcmp(ts->typesupport_identifier, "rosidl_typesupport_cpp") == 0);
  mbt_ts_message_t handle{};
  check_init_ok(mbt_ts_message_init(ts, &handle), "C++ String init", __LINE__);
  if (handle.impl == nullptr) {
    return;
  }
  CHECK(std::strcmp(mbt_ts_type_name(&handle), "std_msgs/msg/String") == 0);
  CHECK(std::strcmp(mbt_ts_type_hash(ts), kStringTypeHash) == 0);
  CHECK(std::strcmp(mbt_ts_message_type_hash(&handle), kStringTypeHash) == 0);

  std_msgs::msg::String msg;
  msg.data = "abc";
  CHECK(mbt_ts_get_serialized_size(&handle, &msg) == 12);

  uint8_t buffer[64] = {};
  size_t length = 0;
  if (!mbt_ts_serialize(&handle, &msg, buffer, sizeof(buffer), &length)) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "FAIL C++ String serialize: %s\n", error.str);
    rcutils_reset_error();
    ++failures;
  } else {
    const uint8_t expected[] = {
      0x00, 0x01, 0x00, 0x00,
      0x04, 0x00, 0x00, 0x00,
      'a', 'b', 'c', 0x00,
    };
    check_bytes("C++ std_msgs/msg/String \"abc\"", buffer, length, expected, sizeof(expected));

    std_msgs::msg::String restored;
    CHECK(mbt_ts_deserialize(&handle, buffer, length, &restored));
    CHECK(restored.data == "abc");
  }
}

void test_int32_multi_array()
{
  const rosidl_message_type_support_t * ts =
    ROSIDL_GET_MSG_TYPE_SUPPORT(std_msgs, msg, Int32MultiArray);
  mbt_ts_message_t handle{};
  check_init_ok(mbt_ts_message_init(ts, &handle), "Int32MultiArray init", __LINE__);
  if (handle.impl == nullptr) {
    return;
  }
  CHECK(std::strcmp(mbt_ts_type_name(&handle), "std_msgs/msg/Int32MultiArray") == 0);
  check_hash_prefix(mbt_ts_message_type_hash(&handle), "std_msgs/msg/Int32MultiArray");

  std_msgs__msg__Int32MultiArray msg;
  std_msgs__msg__Int32MultiArray__init(&msg);
  CHECK(rosidl_runtime_c__int32__Sequence__init(&msg.data, 3));
  msg.data.data[0] = 1;
  msg.data.data[1] = -2;
  msg.data.data[2] = 300;

  const uint32_t size = mbt_ts_get_serialized_size(&handle, &msg);
  CHECK(size > 4);

  uint8_t buffer[256] = {};
  size_t length = 0;
  CHECK(mbt_ts_serialize(&handle, &msg, buffer, sizeof(buffer), &length));
  CHECK(length == size);

  std_msgs__msg__Int32MultiArray restored;
  std_msgs__msg__Int32MultiArray__init(&restored);
  CHECK(mbt_ts_deserialize(&handle, buffer, length, &restored));
  CHECK(restored.data.size == 3);
  CHECK(restored.data.data[0] == 1);
  CHECK(restored.data.data[1] == -2);
  CHECK(restored.data.data[2] == 300);
  CHECK(restored.layout.dim.size == 0);
  std_msgs__msg__Int32MultiArray__fini(&restored);
  std_msgs__msg__Int32MultiArray__fini(&msg);
  std::printf("ok: C std_msgs/msg/Int32MultiArray round-trip (%zu bytes)\n", length);

  const rosidl_message_type_support_t * cpp_ts =
    ROSIDL_TYPESUPPORT_INTERFACE__MESSAGE_SYMBOL_NAME(
    rosidl_typesupport_cpp, std_msgs, msg, Int32MultiArray)();
  mbt_ts_message_t cpp_handle{};
  check_init_ok(mbt_ts_message_init(cpp_ts, &cpp_handle), "C++ Int32MultiArray init", __LINE__);
  if (cpp_handle.impl != nullptr) {
    CHECK(std::strcmp(mbt_ts_type_name(&cpp_handle), "std_msgs/msg/Int32MultiArray") == 0);
    std_msgs::msg::Int32MultiArray cpp_msg;
    cpp_msg.data = {1, -2, 300};
    uint8_t cpp_buffer[256] = {};
    size_t cpp_length = 0;
    CHECK(mbt_ts_serialize(&cpp_handle, &cpp_msg, cpp_buffer, sizeof(cpp_buffer), &cpp_length));
    CHECK(cpp_length == length);
    CHECK(std::memcmp(cpp_buffer, buffer, length) == 0);
    std_msgs::msg::Int32MultiArray cpp_restored;
    CHECK(mbt_ts_deserialize(&cpp_handle, cpp_buffer, cpp_length, &cpp_restored));
    CHECK(cpp_restored.data.size() == 3);
    CHECK(cpp_restored.data[0] == 1);
    CHECK(cpp_restored.data[1] == -2);
    CHECK(cpp_restored.data[2] == 300);
    std::printf("ok: C++ std_msgs/msg/Int32MultiArray matches C encoding\n");
  }
}

void test_empty_message()
{
  const rosidl_message_type_support_t * ts =
    ROSIDL_GET_MSG_TYPE_SUPPORT(std_msgs, msg, Empty);
  mbt_ts_message_t handle{};
  check_init_ok(mbt_ts_message_init(ts, &handle), "Empty init", __LINE__);
  if (handle.impl == nullptr) {
    return;
  }
  CHECK(std::strcmp(mbt_ts_type_name(&handle), "std_msgs/msg/Empty") == 0);

  std_msgs__msg__Empty msg;
  std_msgs__msg__Empty__init(&msg);
  CHECK(mbt_ts_get_serialized_size(&handle, &msg) == 5);

  uint8_t buffer[8] = {};
  size_t length = 0;
  CHECK(mbt_ts_serialize(&handle, &msg, buffer, sizeof(buffer), &length));
  const uint8_t expected[] = {0x00, 0x01, 0x00, 0x00, 0x00};
  check_bytes("C std_msgs/msg/Empty dummy byte", buffer, length, expected, sizeof(expected));

  std_msgs__msg__Empty restored;
  std_msgs__msg__Empty__init(&restored);
  CHECK(mbt_ts_deserialize(&handle, buffer, length, &restored));
  std_msgs__msg__Empty__fini(&restored);
  std_msgs__msg__Empty__fini(&msg);
}

void test_service()
{
  const rosidl_service_type_support_t * ts =
    ROSIDL_GET_SRV_TYPE_SUPPORT(example_interfaces, srv, AddTwoInts);
  mbt_ts_service_t service{};
  check_init_ok(mbt_ts_service_init(ts, &service), "C service init", __LINE__);
  if (service.impl == nullptr) {
    return;
  }
  CHECK(
    std::strcmp(mbt_ts_service_type_name(&service), "example_interfaces/srv/AddTwoInts") == 0);
  const char * service_hash = mbt_ts_service_type_hash(&service);
  check_hash_prefix(service_hash, "example_interfaces/srv/AddTwoInts");

  mbt_ts_message_t request_handle{};
  mbt_ts_message_t response_handle{};
  check_init_ok(
    mbt_ts_service_request(&service, &request_handle), "C service request", __LINE__);
  check_init_ok(
    mbt_ts_service_response(&service, &response_handle), "C service response", __LINE__);
  CHECK(
    std::strcmp(
      mbt_ts_type_name(&request_handle),
      "example_interfaces/srv/AddTwoInts_Request") == 0);
  CHECK(
    std::strcmp(
      mbt_ts_type_name(&response_handle),
      "example_interfaces/srv/AddTwoInts_Response") == 0);
  const char * request_hash = mbt_ts_message_type_hash(&request_handle);
  const char * response_hash = mbt_ts_message_type_hash(&response_handle);
  check_hash_prefix(request_hash, "example_interfaces/srv/AddTwoInts_Request");
  check_hash_prefix(response_hash, "example_interfaces/srv/AddTwoInts_Response");
  CHECK(request_hash != nullptr && response_hash != nullptr);
  if (request_hash != nullptr && response_hash != nullptr) {
    CHECK(std::strcmp(request_hash, response_hash) != 0);
  }

  example_interfaces__srv__AddTwoInts_Request request;
  example_interfaces__srv__AddTwoInts_Request__init(&request);
  request.a = 2;
  request.b = 3;
  uint8_t request_buffer[64] = {};
  size_t request_length = 0;
  CHECK(
    mbt_ts_serialize(
      &request_handle, &request, request_buffer, sizeof(request_buffer), &request_length));
  const uint8_t expected_request[] = {
    0x00, 0x01, 0x00, 0x00,
    0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
  };
  check_bytes(
    "C example_interfaces/srv/AddTwoInts request", request_buffer, request_length,
    expected_request, sizeof(expected_request));

  example_interfaces__srv__AddTwoInts_Request restored_request;
  example_interfaces__srv__AddTwoInts_Request__init(&restored_request);
  CHECK(mbt_ts_deserialize(&request_handle, request_buffer, request_length, &restored_request));
  CHECK(restored_request.a == 2);
  CHECK(restored_request.b == 3);
  example_interfaces__srv__AddTwoInts_Request__fini(&restored_request);
  example_interfaces__srv__AddTwoInts_Request__fini(&request);

  example_interfaces__srv__AddTwoInts_Response response;
  example_interfaces__srv__AddTwoInts_Response__init(&response);
  response.sum = 5;
  uint8_t response_buffer[64] = {};
  size_t response_length = 0;
  CHECK(
    mbt_ts_serialize(
      &response_handle, &response, response_buffer, sizeof(response_buffer), &response_length));
  const uint8_t expected_response[] = {
    0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
  };
  check_bytes(
    "C example_interfaces/srv/AddTwoInts response", response_buffer, response_length,
    expected_response, sizeof(expected_response));

  example_interfaces__srv__AddTwoInts_Response restored_response;
  example_interfaces__srv__AddTwoInts_Response__init(&restored_response);
  CHECK(
    mbt_ts_deserialize(
      &response_handle, response_buffer, response_length, &restored_response));
  CHECK(restored_response.sum == 5);
  example_interfaces__srv__AddTwoInts_Response__fini(&restored_response);
  example_interfaces__srv__AddTwoInts_Response__fini(&response);

  // The C++ generic service handle must resolve to the same type.
  const rosidl_service_type_support_t * cpp_ts =
    ROSIDL_TYPESUPPORT_INTERFACE__SERVICE_SYMBOL_NAME(
    rosidl_typesupport_cpp, example_interfaces, srv, AddTwoInts)();
  CHECK(cpp_ts != nullptr);
  CHECK(cpp_ts != nullptr && std::strcmp(cpp_ts->typesupport_identifier, "rosidl_typesupport_cpp") == 0);
  mbt_ts_service_t cpp_service{};
  check_init_ok(mbt_ts_service_init(cpp_ts, &cpp_service), "C++ service init", __LINE__);
  if (cpp_service.impl != nullptr) {
    CHECK(
      std::strcmp(
        mbt_ts_service_type_name(&cpp_service), "example_interfaces/srv/AddTwoInts") == 0);
    const char * cpp_service_hash = mbt_ts_service_type_hash(&cpp_service);
    CHECK(service_hash != nullptr && cpp_service_hash != nullptr);
    if (service_hash != nullptr && cpp_service_hash != nullptr) {
      CHECK(std::strcmp(service_hash, cpp_service_hash) == 0);
    }
    mbt_ts_message_t cpp_request_handle{};
    mbt_ts_message_t cpp_response_handle{};
    check_init_ok(
      mbt_ts_service_request(&cpp_service, &cpp_request_handle),
      "C++ service request", __LINE__);
    check_init_ok(
      mbt_ts_service_response(&cpp_service, &cpp_response_handle),
      "C++ service response", __LINE__);
    CHECK(
      std::strcmp(
        mbt_ts_type_name(&cpp_request_handle),
        "example_interfaces/srv/AddTwoInts_Request") == 0);
    CHECK(
      std::strcmp(
        mbt_ts_type_name(&cpp_response_handle),
        "example_interfaces/srv/AddTwoInts_Response") == 0);

    example_interfaces::srv::AddTwoInts_Request cpp_request;
    cpp_request.a = 2;
    cpp_request.b = 3;
    uint8_t cpp_buffer[64] = {};
    size_t cpp_length = 0;
    CHECK(
      mbt_ts_serialize(
        &cpp_request_handle, &cpp_request, cpp_buffer, sizeof(cpp_buffer), &cpp_length));
    CHECK(cpp_length == request_length);
    CHECK(std::memcmp(cpp_buffer, request_buffer, request_length) == 0);
    example_interfaces::srv::AddTwoInts_Request cpp_restored;
    CHECK(
      mbt_ts_deserialize(
        &cpp_request_handle, cpp_buffer, cpp_length, &cpp_restored));
    CHECK(cpp_restored.a == 2);
    CHECK(cpp_restored.b == 3);
    std::printf("ok: C++ example_interfaces/srv/AddTwoInts matches C encoding\n");
  }
}

void test_rejected_typesupport()
{
  const rosidl_message_type_support_t unsupported = {
    "unsupported_typesupport",
    nullptr,
    reject_message_typesupport,
    nullptr,
    nullptr,
    nullptr,
  };
  mbt_ts_message_t handle{};
  CHECK(mbt_ts_message_init(&unsupported, &handle) != 0);
  CHECK(handle.impl == nullptr);
  rcutils_reset_error();

  CHECK(mbt_ts_type_hash(&unsupported) == nullptr);
  rcutils_reset_error();
  std::printf("ok: non-Fast-RTPS typesupport is rejected\n");
}

}  // namespace

int main()
{
  test_c_string();
  test_cpp_string();
  test_int32_multi_array();
  test_empty_message();
  test_service();
  test_rejected_typesupport();

  if (failures != 0) {
    std::fprintf(stderr, "%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("all typesupport glue checks passed\n");
  return 0;
}
