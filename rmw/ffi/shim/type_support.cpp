/*
 * FastCDR typesupport glue behind the C ABI shim.
 *
 * The generic rosidl handles given to rmw_create_publisher / rmw_create_service
 * are resolved to the Fast RTPS specific handles, whose `data` points at the
 * generated message/service callbacks. Serialization mirrors rmw_fastrtps:
 * XCDRv1 plain CDR with a 4-byte encapsulation header, and a single dummy byte
 * for empty plain messages.
 */

#include "type_support.h"

#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <utility>

#include <fastcdr/Cdr.h>
#include <fastcdr/FastBuffer.h>
#include <fastcdr/exceptions/Exception.h>

#include <rcutils/allocator.h>
#include <rcutils/error_handling.h>
#include <rosidl_runtime_c/type_hash.h>

#include <rosidl_typesupport_fastrtps_c/identifier.h>
#include <rosidl_typesupport_fastrtps_cpp/identifier.hpp>
#include <rosidl_typesupport_fastrtps_cpp/message_type_support.h>
#include <rosidl_typesupport_fastrtps_cpp/service_type_support.h>

namespace
{

struct MessageEntry
{
  const message_type_support_callbacks_t * callbacks = nullptr;
  bool has_data = true;
  std::string type_name;
  std::string type_hash;
};

struct ServiceEntry
{
  std::string type_name;
  std::string type_hash;
  std::unique_ptr<MessageEntry> request;
  std::unique_ptr<MessageEntry> response;
};

using MessageCache = std::unordered_map<const void *, std::unique_ptr<MessageEntry>>;
using ServiceCache = std::unordered_map<const void *, std::unique_ptr<ServiceEntry>>;
using HashCache = std::unordered_map<const rosidl_type_hash_t *, std::string>;

std::mutex & message_cache_mutex()
{
  static std::mutex mutex;
  return mutex;
}

std::mutex & service_cache_mutex()
{
  static std::mutex mutex;
  return mutex;
}

std::mutex & hash_cache_mutex()
{
  static std::mutex mutex;
  return mutex;
}

// Caches are process-lifetime and intentionally never destroyed.
MessageCache & message_cache()
{
  static MessageCache * cache = new MessageCache();
  return *cache;
}

ServiceCache & service_cache()
{
  static ServiceCache * cache = new ServiceCache();
  return *cache;
}

HashCache & hash_cache()
{
  static HashCache * cache = new HashCache();
  return *cache;
}

std::string normalize_namespace(const char * raw_namespace)
{
  if (raw_namespace == nullptr) {
    return std::string();
  }
  std::string result(raw_namespace);
  const size_t cpp_separator = result.find("::");
  if (cpp_separator != std::string::npos) {
    size_t position = cpp_separator;
    while (position != std::string::npos) {
      result.replace(position, 2, "/");
      position = result.find("::", position + 1);
    }
    return result;
  }
  const size_t c_separator = result.rfind("__");
  if (c_separator != std::string::npos) {
    result.replace(c_separator, 2, "/");
  }
  return result;
}

std::string make_type_name(const char * raw_namespace, const char * name)
{
  const std::string normalized = normalize_namespace(raw_namespace);
  const std::string base = (name != nullptr) ? std::string(name) : std::string();
  if (normalized.empty()) {
    return base;
  }
  return normalized + "/" + base;
}

const char * stringify_hash_cached(const rosidl_type_hash_t * type_hash)
{
  if (type_hash == nullptr) {
    return nullptr;
  }
  std::lock_guard<std::mutex> lock(hash_cache_mutex());
  HashCache & cache = hash_cache();
  const auto existing = cache.find(type_hash);
  if (existing != cache.end()) {
    return existing->second.c_str();
  }
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  char * raw = nullptr;
  if (rosidl_stringify_type_hash(type_hash, allocator, &raw) != RCUTILS_RET_OK || raw == nullptr) {
    rcutils_reset_error();
    return nullptr;
  }
  std::string stringified(raw);
  allocator.deallocate(raw, allocator.state);
  const auto inserted = cache.emplace(type_hash, std::move(stringified));
  return inserted.first->second.c_str();
}

const rosidl_message_type_support_t * try_resolve_message(
  const rosidl_message_type_support_t * handle, const char * identifier)
{
  if (handle == nullptr) {
    return nullptr;
  }
  if (handle->func != nullptr) {
    return get_message_typesupport_handle(handle, identifier);
  }
  if (handle->typesupport_identifier != nullptr &&
    std::strcmp(handle->typesupport_identifier, identifier) == 0)
  {
    return handle;
  }
  return nullptr;
}

const rosidl_message_type_support_t * resolve_message_handle(
  const rosidl_message_type_support_t * handle)
{
  if (handle == nullptr) {
    return nullptr;
  }
  const rosidl_message_type_support_t * concrete =
    try_resolve_message(handle, rosidl_typesupport_fastrtps_c__identifier);
  if (concrete != nullptr) {
    return concrete;
  }
  rcutils_reset_error();
  concrete = try_resolve_message(handle, rosidl_typesupport_fastrtps_cpp::typesupport_identifier);
  if (concrete != nullptr) {
    return concrete;
  }
  rcutils_reset_error();
  return nullptr;
}

const rosidl_service_type_support_t * try_resolve_service(
  const rosidl_service_type_support_t * handle, const char * identifier)
{
  if (handle == nullptr) {
    return nullptr;
  }
  if (handle->func != nullptr) {
    return get_service_typesupport_handle(handle, identifier);
  }
  if (handle->typesupport_identifier != nullptr &&
    std::strcmp(handle->typesupport_identifier, identifier) == 0)
  {
    return handle;
  }
  return nullptr;
}

const rosidl_service_type_support_t * resolve_service_handle(
  const rosidl_service_type_support_t * handle)
{
  if (handle == nullptr) {
    return nullptr;
  }
  const rosidl_service_type_support_t * concrete =
    try_resolve_service(handle, rosidl_typesupport_fastrtps_c__identifier);
  if (concrete != nullptr) {
    return concrete;
  }
  rcutils_reset_error();
  concrete = try_resolve_service(handle, rosidl_typesupport_fastrtps_cpp::typesupport_identifier);
  if (concrete != nullptr) {
    return concrete;
  }
  rcutils_reset_error();
  return nullptr;
}

const rosidl_type_hash_t * message_hash_ptr(
  const rosidl_message_type_support_t * source,
  const rosidl_message_type_support_t * concrete)
{
  if (source != nullptr && source->get_type_hash_func != nullptr) {
    if (const rosidl_type_hash_t * hash = source->get_type_hash_func(source)) {
      return hash;
    }
  }
  if (concrete != nullptr && concrete->get_type_hash_func != nullptr) {
    if (const rosidl_type_hash_t * hash = concrete->get_type_hash_func(concrete)) {
      return hash;
    }
  }
  return nullptr;
}

std::unique_ptr<MessageEntry> build_message_entry(
  const rosidl_message_type_support_t * hash_source,
  const rosidl_message_type_support_t * concrete,
  std::string * error)
{
  const auto * callbacks =
    static_cast<const message_type_support_callbacks_t *>(concrete->data);
  if (
    callbacks == nullptr || callbacks->cdr_serialize == nullptr ||
    callbacks->cdr_deserialize == nullptr ||
    callbacks->get_serialized_size == nullptr ||
    callbacks->max_serialized_size == nullptr)
  {
    *error = "resolved message type support does not expose Fast RTPS callbacks";
    return nullptr;
  }
  auto entry = std::make_unique<MessageEntry>();
  entry->callbacks = callbacks;
  char bounds_info = 0;
  const size_t max_size = callbacks->max_serialized_size(bounds_info);
  const bool is_plain = bounds_info == ROSIDL_TYPESUPPORT_FASTRTPS_PLAIN_TYPE;
  entry->has_data = !(is_plain && max_size == 0);
  entry->type_name = make_type_name(callbacks->message_namespace_, callbacks->message_name_);
  if (
    const char * hash =
      stringify_hash_cached(message_hash_ptr(hash_source, concrete)))
  {
    entry->type_hash = hash;
  }
  return entry;
}

size_t serialized_size_of(const MessageEntry * entry, const void * ros_msg)
{
  if (!entry->has_data) {
    return 4 + 1;
  }
  return 4 + static_cast<size_t>(entry->callbacks->get_serialized_size(ros_msg));
}

std::unique_ptr<MessageEntry> build_service_member_entry(
  const rosidl_message_type_support_t * generic_member,
  const rosidl_message_type_support_t * concrete_member,
  const char * role,
  std::string * error)
{
  const rosidl_message_type_support_t * concrete = resolve_message_handle(concrete_member);
  if (concrete == nullptr) {
    *error = std::string("service ") + role + " type support is not from Fast RTPS";
    return nullptr;
  }
  auto entry = build_message_entry(concrete_member, concrete, error);
  if (entry == nullptr) {
    return nullptr;
  }
  if (entry->type_hash.empty() && generic_member != nullptr) {
    if (
      const char * hash =
        stringify_hash_cached(message_hash_ptr(generic_member, nullptr)))
    {
      entry->type_hash = hash;
    }
  }
  return entry;
}

}  // namespace

extern "C"
{

int mbt_ts_message_init(const rosidl_message_type_support_t * ts, mbt_ts_message_t * out)
{
  if (ts == nullptr || out == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_message_init: null argument");
    return -1;
  }
  const rosidl_message_type_support_t * concrete = resolve_message_handle(ts);
  if (concrete == nullptr) {
    RCUTILS_SET_ERROR_MSG(
      "mbt_ts_message_init: type support is neither rosidl_typesupport_fastrtps_c "
      "nor rosidl_typesupport_fastrtps_cpp");
    return -1;
  }
  {
    std::lock_guard<std::mutex> lock(message_cache_mutex());
    const auto existing = message_cache().find(concrete);
    if (existing != message_cache().end()) {
      out->impl = existing->second.get();
      return 0;
    }
  }
  std::string error;
  std::unique_ptr<MessageEntry> entry = build_message_entry(ts, concrete, &error);
  if (entry == nullptr) {
    RCUTILS_SET_ERROR_MSG(error.c_str());
    return -1;
  }
  std::lock_guard<std::mutex> lock(message_cache_mutex());
  std::unique_ptr<MessageEntry> & slot = message_cache()[concrete];
  if (slot == nullptr) {
    slot = std::move(entry);
  }
  out->impl = slot.get();
  return 0;
}

uint32_t mbt_ts_get_serialized_size(const mbt_ts_message_t * handle, const void * ros_msg)
{
  if (handle == nullptr || handle->impl == nullptr || ros_msg == nullptr) {
    return 0;
  }
  const auto * entry = static_cast<const MessageEntry *>(handle->impl);
  return static_cast<uint32_t>(serialized_size_of(entry, ros_msg));
}

bool mbt_ts_serialize(
  const mbt_ts_message_t * handle,
  const void * ros_msg,
  uint8_t * buf,
  size_t cap,
  size_t * out_len)
{
  if (
    handle == nullptr || handle->impl == nullptr || ros_msg == nullptr ||
    out_len == nullptr || (buf == nullptr && cap > 0))
  {
    RCUTILS_SET_ERROR_MSG("mbt_ts_serialize: invalid argument");
    return false;
  }
  const auto * entry = static_cast<const MessageEntry *>(handle->impl);
  const size_t needed = serialized_size_of(entry, ros_msg);
  if (cap < needed) {
    RCUTILS_SET_ERROR_MSG_WITH_FORMAT_STRING(
      "mbt_ts_serialize: buffer of %zu bytes is smaller than the %zu byte message", cap, needed);
    return false;
  }
  try {
    eprosima::fastcdr::FastBuffer buffer(reinterpret_cast<char *>(buf), cap);
    eprosima::fastcdr::Cdr ser(
      buffer, eprosima::fastcdr::Cdr::DEFAULT_ENDIAN, eprosima::fastcdr::CdrVersion::XCDRv1);
    ser.set_encoding_flag(eprosima::fastcdr::EncodingAlgorithmFlag::PLAIN_CDR);
    ser.serialize_encapsulation();
    if (entry->has_data) {
      if (!entry->callbacks->cdr_serialize(ros_msg, ser)) {
        RCUTILS_SET_ERROR_MSG("mbt_ts_serialize: cdr_serialize returned false");
        return false;
      }
    } else {
      ser << static_cast<uint8_t>(0);
    }
    *out_len = ser.get_serialized_data_length();
    return true;
  } catch (const eprosima::fastcdr::exception::Exception & exception) {
    RCUTILS_SET_ERROR_MSG_WITH_FORMAT_STRING(
      "mbt_ts_serialize: Fast CDR exception: %s", exception.what());
    return false;
  } catch (const std::exception & exception) {
    RCUTILS_SET_ERROR_MSG_WITH_FORMAT_STRING(
      "mbt_ts_serialize: exception: %s", exception.what());
    return false;
  }
}

bool mbt_ts_deserialize(
  const mbt_ts_message_t * handle,
  const uint8_t * data,
  size_t len,
  void * ros_msg)
{
  if (
    handle == nullptr || handle->impl == nullptr || data == nullptr || ros_msg == nullptr)
  {
    RCUTILS_SET_ERROR_MSG("mbt_ts_deserialize: invalid argument");
    return false;
  }
  const auto * entry = static_cast<const MessageEntry *>(handle->impl);
  try {
    eprosima::fastcdr::FastBuffer buffer(
      reinterpret_cast<char *>(const_cast<uint8_t *>(data)), len);
    eprosima::fastcdr::Cdr deser(buffer, eprosima::fastcdr::Cdr::DEFAULT_ENDIAN);
    deser.read_encapsulation();
    if (entry->has_data) {
      if (!entry->callbacks->cdr_deserialize(deser, ros_msg)) {
        RCUTILS_SET_ERROR_MSG("mbt_ts_deserialize: cdr_deserialize returned false");
        return false;
      }
    } else {
      uint8_t dummy = 0;
      deser >> dummy;
      (void)dummy;
    }
    return true;
  } catch (const eprosima::fastcdr::exception::Exception & exception) {
    RCUTILS_SET_ERROR_MSG_WITH_FORMAT_STRING(
      "mbt_ts_deserialize: Fast CDR exception: %s", exception.what());
    return false;
  } catch (const std::exception & exception) {
    RCUTILS_SET_ERROR_MSG_WITH_FORMAT_STRING(
      "mbt_ts_deserialize: exception: %s", exception.what());
    return false;
  }
}

const char * mbt_ts_type_name(const mbt_ts_message_t * handle)
{
  if (handle == nullptr || handle->impl == nullptr) {
    return nullptr;
  }
  const auto * entry = static_cast<const MessageEntry *>(handle->impl);
  return entry->type_name.empty() ? nullptr : entry->type_name.c_str();
}

const char * mbt_ts_message_type_hash(const mbt_ts_message_t * handle)
{
  if (handle == nullptr || handle->impl == nullptr) {
    return nullptr;
  }
  const auto * entry = static_cast<const MessageEntry *>(handle->impl);
  return entry->type_hash.empty() ? nullptr : entry->type_hash.c_str();
}

const char * mbt_ts_type_hash(const rosidl_message_type_support_t * ts)
{
  if (ts == nullptr) {
    return nullptr;
  }
  const rosidl_type_hash_t * type_hash = nullptr;
  if (ts->get_type_hash_func != nullptr) {
    type_hash = ts->get_type_hash_func(ts);
  }
  if (type_hash == nullptr) {
    const rosidl_message_type_support_t * concrete = resolve_message_handle(ts);
    if (concrete != nullptr && concrete->get_type_hash_func != nullptr) {
      type_hash = concrete->get_type_hash_func(concrete);
    }
  }
  return stringify_hash_cached(type_hash);
}

int mbt_ts_service_init(const rosidl_service_type_support_t * ts, mbt_ts_service_t * out)
{
  if (ts == nullptr || out == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_init: null argument");
    return -1;
  }
  const rosidl_service_type_support_t * concrete = resolve_service_handle(ts);
  if (concrete == nullptr) {
    RCUTILS_SET_ERROR_MSG(
      "mbt_ts_service_init: type support is neither rosidl_typesupport_fastrtps_c "
      "nor rosidl_typesupport_fastrtps_cpp");
    return -1;
  }
  {
    std::lock_guard<std::mutex> lock(service_cache_mutex());
    const auto existing = service_cache().find(concrete);
    if (existing != service_cache().end()) {
      out->impl = existing->second.get();
      return 0;
    }
  }
  const auto * callbacks =
    static_cast<const service_type_support_callbacks_t *>(concrete->data);
  if (
    callbacks == nullptr || callbacks->request_members_ == nullptr ||
    callbacks->response_members_ == nullptr)
  {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_init: service callbacks are incomplete");
    return -1;
  }
  auto entry = std::make_unique<ServiceEntry>();
  entry->type_name = make_type_name(callbacks->service_namespace_, callbacks->service_name_);
  const rosidl_type_hash_t * service_hash = nullptr;
  if (ts->get_type_hash_func != nullptr) {
    service_hash = ts->get_type_hash_func(ts);
  }
  if (service_hash == nullptr && concrete->get_type_hash_func != nullptr) {
    service_hash = concrete->get_type_hash_func(concrete);
  }
  if (const char * hash = stringify_hash_cached(service_hash)) {
    entry->type_hash = hash;
  }
  std::string error;
  entry->request = build_service_member_entry(
    ts->request_typesupport, callbacks->request_members_, "request", &error);
  if (entry->request == nullptr) {
    RCUTILS_SET_ERROR_MSG(error.c_str());
    return -1;
  }
  entry->response = build_service_member_entry(
    ts->response_typesupport, callbacks->response_members_, "response", &error);
  if (entry->response == nullptr) {
    RCUTILS_SET_ERROR_MSG(error.c_str());
    return -1;
  }
  std::lock_guard<std::mutex> lock(service_cache_mutex());
  std::unique_ptr<ServiceEntry> & slot = service_cache()[concrete];
  if (slot == nullptr) {
    slot = std::move(entry);
  }
  out->impl = slot.get();
  return 0;
}

const char * mbt_ts_service_type_name(const mbt_ts_service_t * handle)
{
  if (handle == nullptr || handle->impl == nullptr) {
    return nullptr;
  }
  const auto * entry = static_cast<const ServiceEntry *>(handle->impl);
  return entry->type_name.empty() ? nullptr : entry->type_name.c_str();
}

const char * mbt_ts_service_type_hash(const mbt_ts_service_t * handle)
{
  if (handle == nullptr || handle->impl == nullptr) {
    return nullptr;
  }
  const auto * entry = static_cast<const ServiceEntry *>(handle->impl);
  return entry->type_hash.empty() ? nullptr : entry->type_hash.c_str();
}

int mbt_ts_service_request(const mbt_ts_service_t * handle, mbt_ts_message_t * out)
{
  if (handle == nullptr || handle->impl == nullptr || out == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_request: null argument");
    return -1;
  }
  const auto * entry = static_cast<const ServiceEntry *>(handle->impl);
  if (entry->request == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_request: no request type support");
    return -1;
  }
  out->impl = entry->request.get();
  return 0;
}

int mbt_ts_service_response(const mbt_ts_service_t * handle, mbt_ts_message_t * out)
{
  if (handle == nullptr || handle->impl == nullptr || out == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_response: null argument");
    return -1;
  }
  const auto * entry = static_cast<const ServiceEntry *>(handle->impl);
  if (entry->response == nullptr) {
    RCUTILS_SET_ERROR_MSG("mbt_ts_service_response: no response type support");
    return -1;
  }
  out->impl = entry->response.get();
  return 0;
}

}  // extern "C"
