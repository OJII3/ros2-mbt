/*
 * C ABI shim for the rmw_fastrtps_standalone_mbt shared library.
 *
 * The RMW symbols are exported from this translation unit. The MoonBit
 * package in rmw/ffi is linked into the same shared library and supplies the
 * future implementation. Right now every middleware operation is a stub
 * that reports RMW_RET_UNSUPPORTED.
 */

#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <rcutils/allocator.h>
#include <rcutils/strdup.h>

#include <rmw/check_type_identifiers_match.h>
#include <rmw/dynamic_message_type_support.h>
#include <rmw/error_handling.h>
#include <rmw/event.h>
#include <rmw/event_callback_type.h>
#include <rmw/features.h>
#include <rmw/get_network_flow_endpoints.h>
#include <rmw/get_node_info_and_types.h>
#include <rmw/get_service_names_and_types.h>
#include <rmw/get_topic_endpoint_info.h>
#include <rmw/get_topic_names_and_types.h>
#include <rmw/init.h>
#include <rmw/init_options.h>
#include <rmw/qos_profiles.h>
#include <rmw/rmw.h>

#define RMW_SHIM_EXPORT __attribute__((visibility("default")))

static const char rmw_implementation_identifier[] = "rmw_fastrtps_standalone_mbt";
static const char rmw_serialization_format[] = "cdr";

extern void moonbit_init(void);
extern int32_t mbt_rmw_boot(void);

static pthread_once_t rmw_mbt_boot_once = PTHREAD_ONCE_INIT;

static void rmw_mbt_boot_impl(void)
{
  moonbit_init();
  (void)mbt_rmw_boot();
}

/* Initialize the MoonBit runtime once, from the ELF constructor and rmw_init. */
static void rmw_mbt_ensure_initialized(void)
{
  pthread_once(&rmw_mbt_boot_once, rmw_mbt_boot_impl);
}

__attribute__((constructor)) static void rmw_mbt_constructor(void)
{
  rmw_mbt_ensure_initialized();
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_borrow_loaned_message(
  const rmw_publisher_t * publisher,
  const rosidl_message_type_support_t * type_support,
  void ** ros_message)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_client_request_publisher_get_actual_qos(
  const rmw_client_t * client,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_client_response_subscription_get_actual_qos(
  const rmw_client_t * client,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_client_set_on_new_response_callback(
  rmw_client_t * client,
  rmw_event_callback_t callback,
  const void * user_data)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_compare_gids_equal(
  const rmw_gid_t * gid1,
  const rmw_gid_t * gid2,
  bool * result)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_context_fini(
  rmw_context_t * context)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_count_clients(
  const rmw_node_t * node,
  const char * service_name,
  size_t * count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_count_publishers(
  const rmw_node_t * node,
  const char * topic_name,
  size_t * count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_count_services(
  const rmw_node_t * node,
  const char * service_name,
  size_t * count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_count_subscribers(
  const rmw_node_t * node,
  const char * topic_name,
  size_t * count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_client_t *
rmw_create_client(
  const rmw_node_t * node,
  const rosidl_service_type_support_t * type_support,
  const char * service_name,
  const rmw_qos_profile_t * qos_policies)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_guard_condition_t *
rmw_create_guard_condition(
  rmw_context_t * context)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_node_t *
rmw_create_node(
  rmw_context_t * context,
  const char * name,
  const char * namespace_)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_publisher_t *
rmw_create_publisher(
  const rmw_node_t * node,
  const rosidl_message_type_support_t * type_support,
  const char * topic_name,
  const rmw_qos_profile_t * qos_profile,
  const rmw_publisher_options_t * publisher_options)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_service_t *
rmw_create_service(
  const rmw_node_t * node,
  const rosidl_service_type_support_t * type_support,
  const char * service_name,
  const rmw_qos_profile_t * qos_profile)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_subscription_t *
rmw_create_subscription(
  const rmw_node_t * node,
  const rosidl_message_type_support_t * type_support,
  const char * topic_name,
  const rmw_qos_profile_t * qos_policies,
  const rmw_subscription_options_t * subscription_options)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_wait_set_t *
rmw_create_wait_set(
  rmw_context_t * context,
  size_t max_conditions)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_deserialize(
  const rmw_serialized_message_t * serialized_message,
  const rosidl_message_type_support_t * type_support,
  void * ros_message)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_client(
  rmw_node_t * node,
  rmw_client_t * client)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_guard_condition(
  rmw_guard_condition_t * guard_condition)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_node(
  rmw_node_t * node)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_publisher(
  rmw_node_t * node,
  rmw_publisher_t * publisher)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_service(
  rmw_node_t * node,
  rmw_service_t * service)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_subscription(
  rmw_node_t * node,
  rmw_subscription_t * subscription)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_destroy_wait_set(
  rmw_wait_set_t * wait_set)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_event_set_callback(
  rmw_event_t * event,
  rmw_event_callback_t callback,
  const void * user_data)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT bool
rmw_event_type_is_supported(
  rmw_event_type_t rmw_event_type)
{
  (void)rmw_event_type;
  return false;
}

RMW_SHIM_EXPORT bool
rmw_feature_supported(
  rmw_feature_t feature)
{
  (void)feature;
  return false;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_fini_publisher_allocation(
  rmw_publisher_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_fini_subscription_allocation(
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_client_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  rmw_names_and_types_t * service_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_gid_for_client(
  const rmw_client_t * client,
  rmw_gid_t * gid)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_gid_for_publisher(
  const rmw_publisher_t * publisher,
  rmw_gid_t * gid)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT const char *
rmw_get_implementation_identifier(void)
{
  return rmw_implementation_identifier;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_node_names(
  const rmw_node_t * node,
  rcutils_string_array_t * node_names,
  rcutils_string_array_t * node_namespaces)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_node_names_with_enclaves(
  const rmw_node_t * node,
  rcutils_string_array_t * node_names,
  rcutils_string_array_t * node_namespaces,
  rcutils_string_array_t * enclaves)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_publisher_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_publishers_info_by_topic(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * topic_name,
  bool no_mangle,
  rmw_topic_endpoint_info_array_t * publishers_info)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT const char *
rmw_get_serialization_format(void)
{
  return rmw_serialization_format;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_serialized_message_size(
  const rosidl_message_type_support_t * type_support,
  const rosidl_runtime_c__Sequence__bound * message_bounds,
  size_t * size)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_service_names_and_types(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  rmw_names_and_types_t * service_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_service_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  rmw_names_and_types_t * service_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_subscriber_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_subscriptions_info_by_topic(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * topic_name,
  bool no_mangle,
  rmw_topic_endpoint_info_array_t * subscriptions_info)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_get_topic_names_and_types(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init(
  const rmw_init_options_t * options,
  rmw_context_t * context)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(options, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(context, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_FOR_NULL_WITH_MSG(
    options->implementation_identifier,
    "expected initialized init options",
    return RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_TYPE_IDENTIFIERS_MATCH(
    options,
    options->implementation_identifier,
    rmw_implementation_identifier,
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION);
  RMW_CHECK_FOR_NULL_WITH_MSG(
    options->enclave,
    "expected non-null enclave",
    return RMW_RET_INVALID_ARGUMENT);
  if (NULL != context->implementation_identifier) {
    RMW_SET_ERROR_MSG("expected a zero-initialized context");
    return RMW_RET_INVALID_ARGUMENT;
  }
  rmw_mbt_ensure_initialized();
  RMW_SET_ERROR_MSG("rmw_init is not implemented in the rmw_fastrtps_standalone_mbt skeleton");
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init_options_copy(
  const rmw_init_options_t * src,
  rmw_init_options_t * dst)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(src, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(dst, RMW_RET_INVALID_ARGUMENT);
  if (NULL == src->implementation_identifier) {
    RMW_SET_ERROR_MSG("expected initialized src");
    return RMW_RET_INVALID_ARGUMENT;
  }
  RMW_CHECK_TYPE_IDENTIFIERS_MATCH(
    src,
    src->implementation_identifier,
    rmw_implementation_identifier,
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION);
  if (NULL != dst->implementation_identifier) {
    RMW_SET_ERROR_MSG("expected zero-initialized dst");
    return RMW_RET_INVALID_ARGUMENT;
  }
  rcutils_allocator_t allocator = src->allocator;
  RCUTILS_CHECK_ALLOCATOR(&allocator, return RMW_RET_INVALID_ARGUMENT);
  rmw_init_options_t tmp = *src;
  tmp.enclave = rcutils_strdup(tmp.enclave, allocator);
  if (NULL != src->enclave && NULL == tmp.enclave) {
    RMW_SET_ERROR_MSG("failed to allocate enclave");
    return RMW_RET_BAD_ALLOC;
  }
  tmp.security_options = rmw_get_zero_initialized_security_options();
  rmw_ret_t ret =
    rmw_security_options_copy(&src->security_options, &allocator, &tmp.security_options);
  if (RMW_RET_OK != ret) {
    allocator.deallocate(tmp.enclave, allocator.state);
    return ret;
  }
  tmp.discovery_options = rmw_get_zero_initialized_discovery_options();
  ret = rmw_discovery_options_copy(&src->discovery_options, &allocator, &tmp.discovery_options);
  if (RMW_RET_OK != ret) {
    allocator.deallocate(tmp.enclave, allocator.state);
    rmw_security_options_fini(&tmp.security_options, &allocator);
    return ret;
  }
  *dst = tmp;
  return RMW_RET_OK;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init_options_fini(
  rmw_init_options_t * init_options)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(init_options, RMW_RET_INVALID_ARGUMENT);
  if (NULL == init_options->implementation_identifier) {
    RMW_SET_ERROR_MSG("expected initialized init_options");
    return RMW_RET_INVALID_ARGUMENT;
  }
  RMW_CHECK_TYPE_IDENTIFIERS_MATCH(
    init_options,
    init_options->implementation_identifier,
    rmw_implementation_identifier,
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION);
  rcutils_allocator_t * allocator = &init_options->allocator;
  RCUTILS_CHECK_ALLOCATOR(allocator, return RMW_RET_INVALID_ARGUMENT);
  allocator->deallocate(init_options->enclave, allocator->state);
  rmw_ret_t ret = rmw_security_options_fini(&init_options->security_options, allocator);
  if (RMW_RET_OK != ret) {
    return ret;
  }
  ret = rmw_discovery_options_fini(&init_options->discovery_options);
  *init_options = rmw_get_zero_initialized_init_options();
  return ret;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init_options_init(
  rmw_init_options_t * init_options,
  rcutils_allocator_t allocator)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(init_options, RMW_RET_INVALID_ARGUMENT);
  RCUTILS_CHECK_ALLOCATOR(&allocator, return RMW_RET_INVALID_ARGUMENT);
  if (NULL != init_options->implementation_identifier) {
    RMW_SET_ERROR_MSG("expected zero-initialized init_options");
    return RMW_RET_INVALID_ARGUMENT;
  }
  init_options->instance_id = 0;
  init_options->implementation_identifier = rmw_implementation_identifier;
  init_options->allocator = allocator;
  init_options->impl = NULL;
  init_options->enclave = NULL;
  init_options->domain_id = RMW_DEFAULT_DOMAIN_ID;
  init_options->security_options = rmw_get_default_security_options();
  init_options->localhost_only = RMW_LOCALHOST_ONLY_DEFAULT;
  init_options->discovery_options = rmw_get_zero_initialized_discovery_options();
  return rmw_discovery_options_init(&init_options->discovery_options, 0, &allocator);
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init_publisher_allocation(
  const rosidl_message_type_support_t * type_support,
  const rosidl_runtime_c__Sequence__bound * message_bounds,
  rmw_publisher_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_init_subscription_allocation(
  const rosidl_message_type_support_t * type_support,
  const rosidl_runtime_c__Sequence__bound * message_bounds,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT const rmw_guard_condition_t *
rmw_node_get_graph_guard_condition(
  const rmw_node_t * node)
{
  return NULL;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publish(
  const rmw_publisher_t * publisher,
  const void * ros_message,
  rmw_publisher_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publish_loaned_message(
  const rmw_publisher_t * publisher,
  void * ros_message,
  rmw_publisher_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publish_serialized_message(
  const rmw_publisher_t * publisher,
  const rmw_serialized_message_t * serialized_message,
  rmw_publisher_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_assert_liveliness(
  const rmw_publisher_t * publisher)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_count_matched_subscriptions(
  const rmw_publisher_t * publisher,
  size_t * subscription_count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_event_init(
  rmw_event_t * rmw_event,
  const rmw_publisher_t * publisher,
  rmw_event_type_t event_type)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_get_actual_qos(
  const rmw_publisher_t * publisher,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_get_network_flow_endpoints(
  const rmw_publisher_t * publisher,
  rcutils_allocator_t * allocator,
  rmw_network_flow_endpoint_array_t * network_flow_endpoint_array)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_publisher_wait_for_all_acked(
  const rmw_publisher_t * publisher,
  rmw_time_t wait_timeout)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_qos_profile_check_compatible(
  const rmw_qos_profile_t publisher_profile,
  const rmw_qos_profile_t subscription_profile,
  rmw_qos_compatibility_type_t * compatibility,
  char * reason,
  size_t reason_size)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_return_loaned_message_from_publisher(
  const rmw_publisher_t * publisher,
  void * loaned_message)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_return_loaned_message_from_subscription(
  const rmw_subscription_t * subscription,
  void * loaned_message)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_send_request(
  const rmw_client_t * client,
  const void * ros_request,
  int64_t * sequence_id)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_send_response(
  const rmw_service_t * service,
  rmw_request_id_t * request_header,
  void * ros_response)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_serialization_support_init(
  const char * serialization_lib_name,
  rcutils_allocator_t * allocator,
  rosidl_dynamic_typesupport_serialization_support_t * serialization_support)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_serialize(
  const void * ros_message,
  const rosidl_message_type_support_t * type_support,
  rmw_serialized_message_t * serialized_message)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_service_request_subscription_get_actual_qos(
  const rmw_service_t * service,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_service_response_publisher_get_actual_qos(
  const rmw_service_t * service,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_service_server_is_available(
  const rmw_node_t * node,
  const rmw_client_t * client,
  bool * is_available)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_service_set_on_new_request_callback(
  rmw_service_t * service,
  rmw_event_callback_t callback,
  const void * user_data)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_set_log_severity(
  rmw_log_severity_t severity)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_shutdown(
  rmw_context_t * context)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_count_matched_publishers(
  const rmw_subscription_t * subscription,
  size_t * publisher_count)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_event_init(
  rmw_event_t * rmw_event,
  const rmw_subscription_t * subscription,
  rmw_event_type_t event_type)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_get_actual_qos(
  const rmw_subscription_t * subscription,
  rmw_qos_profile_t * qos)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_get_content_filter(
  const rmw_subscription_t * subscription,
  rcutils_allocator_t * allocator,
  rmw_subscription_content_filter_options_t * options)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_get_network_flow_endpoints(
  const rmw_subscription_t * subscription,
  rcutils_allocator_t * allocator,
  rmw_network_flow_endpoint_array_t * network_flow_endpoint_array)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_set_content_filter(
  rmw_subscription_t * subscription,
  const rmw_subscription_content_filter_options_t * options)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_subscription_set_on_new_message_callback(
  rmw_subscription_t * subscription,
  rmw_event_callback_t callback,
  const void * user_data)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take(
  const rmw_subscription_t * subscription,
  void * ros_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_dynamic_message(
  const rmw_subscription_t * subscription,
  rosidl_dynamic_typesupport_dynamic_data_t * dynamic_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_dynamic_message_with_info(
  const rmw_subscription_t * subscription,
  rosidl_dynamic_typesupport_dynamic_data_t * dynamic_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_event(
  const rmw_event_t * event_handle,
  void * event_info,
  bool * taken)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_loaned_message(
  const rmw_subscription_t * subscription,
  void ** loaned_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_loaned_message_with_info(
  const rmw_subscription_t * subscription,
  void ** loaned_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_request(
  const rmw_service_t * service,
  rmw_service_info_t * request_header,
  void * ros_request,
  bool * taken)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_response(
  const rmw_client_t * client,
  rmw_service_info_t * request_header,
  void * ros_response,
  bool * taken)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_sequence(
  const rmw_subscription_t * subscription,
  size_t count,
  rmw_message_sequence_t * message_sequence,
  rmw_message_info_sequence_t * message_info_sequence,
  size_t * taken,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_serialized_message(
  const rmw_subscription_t * subscription,
  rmw_serialized_message_t * serialized_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_serialized_message_with_info(
  const rmw_subscription_t * subscription,
  rmw_serialized_message_t * serialized_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_take_with_info(
  const rmw_subscription_t * subscription,
  void * ros_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_trigger_guard_condition(
  const rmw_guard_condition_t * guard_condition)
{
  return RMW_RET_UNSUPPORTED;
}

RMW_SHIM_EXPORT rmw_ret_t
rmw_wait(
  rmw_subscriptions_t * subscriptions,
  rmw_guard_conditions_t * guard_conditions,
  rmw_services_t * services,
  rmw_clients_t * clients,
  rmw_events_t * events,
  rmw_wait_set_t * wait_set,
  const rmw_time_t * wait_timeout)
{
  return RMW_RET_UNSUPPORTED;
}
