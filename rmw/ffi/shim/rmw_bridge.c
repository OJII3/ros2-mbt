#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <rcutils/allocator.h>
#include <rcutils/env.h>
#include <rcutils/error_handling.h>
#include <rcutils/strdup.h>
#include <rcutils/types/string_array.h>
#include <rcutils/types/uint8_array.h>

#include <rosidl_runtime_c/type_hash.h>

#include <rmw/check_type_identifiers_match.h>
#include <rmw/error_handling.h>
#include <rmw/event.h>
#include <rmw/events_statuses/matched.h>
#include <rmw/names_and_types.h>
#include <rmw/init.h>
#include <rmw/init_options.h>
#include <rmw/qos_profiles.h>
#include <rmw/rmw.h>
#include <rmw/topic_endpoint_info.h>
#include <rmw/topic_endpoint_info_array.h>

#include "type_support.h"
#include "../bridge.h"

/* The MoonBit loop completes commands with MBT_RET_* and the shim hands those
 * numbers back to ROS as rmw_ret_t, so the two must agree. Checked at compile
 * time so a change in rmw/ret_types.h cannot silently desynchronise them. */
_Static_assert(MBT_RET_OK == RMW_RET_OK, "MBT_RET_OK must equal RMW_RET_OK");
_Static_assert(MBT_RET_ERROR == RMW_RET_ERROR,
  "MBT_RET_ERROR must equal RMW_RET_ERROR");
_Static_assert(MBT_RET_TIMEOUT == RMW_RET_TIMEOUT,
  "MBT_RET_TIMEOUT must equal RMW_RET_TIMEOUT");
_Static_assert(MBT_RET_UNSUPPORTED == RMW_RET_UNSUPPORTED,
  "MBT_RET_UNSUPPORTED must equal RMW_RET_UNSUPPORTED");
_Static_assert(MBT_RET_BAD_ALLOC == RMW_RET_BAD_ALLOC,
  "MBT_RET_BAD_ALLOC must equal RMW_RET_BAD_ALLOC");
_Static_assert(MBT_RET_INVALID_ARGUMENT == RMW_RET_INVALID_ARGUMENT,
  "MBT_RET_INVALID_ARGUMENT must equal RMW_RET_INVALID_ARGUMENT");

#define MBT_IDENTIFIER rmw_mbt_implementation_identifier
#define MBT_SERIALIZATION_FORMAT "cdr"

struct rmw_context_impl_s {
  int64_t id;
  size_t domain_id;
  bool localhost_only;
  bool shutdown;
  size_t node_count;
};

typedef struct mbt_guard {
  int64_t id;
  rmw_context_t *context;
} mbt_guard_t;

typedef struct mbt_guard_handle {
  rmw_guard_condition_t guard;
  mbt_guard_t data;
} mbt_guard_handle_t;

typedef struct mbt_event_slot {
  rmw_event_t event;
  int64_t id;
  bool active;
} mbt_event_slot_t;

/*
 * Events are owned by the publisher or subscription they observe. rmw_event_fini()
 * is implemented by librmw and never dispatches to the RMW implementation, so
 * this shim cannot observe event finalization and the MoonBit event state of a
 * slot is released only when the owning entity is destroyed.
 *
 * rmw_event_t.data points at a slot, and slot addresses stay fixed until the
 * entity is destroyed, so a finalized handle keeps its address valid.
 */
typedef struct mbt_event_slots {
  mbt_event_slot_t ** items;
  size_t count;
  size_t capacity;
} mbt_event_slots_t;

typedef struct mbt_node {
  rmw_node_t node;
  int64_t id;
  int64_t graph_guard_id;
  char *name;
  char *namespace_;
  rmw_context_t *context;
  rmw_guard_condition_t graph_guard;
  mbt_guard_t graph_guard_data;
} mbt_node_t;

typedef struct mbt_publisher {
  rmw_publisher_t publisher;
  int64_t id;
  char *topic_name;
  mbt_ts_message_t type_support;
  bool has_type_support;
  rmw_qos_profile_t qos;
  rmw_node_t *node;
  uint8_t gid[16];
  bool has_gid;
  mbt_event_slots_t event_slots;
} mbt_publisher_t;

typedef struct mbt_subscription {
  rmw_subscription_t subscription;
  int64_t id;
  char *topic_name;
  mbt_ts_message_t type_support;
  bool has_type_support;
  rmw_qos_profile_t qos;
  rmw_node_t *node;
  mbt_event_slots_t event_slots;
} mbt_subscription_t;

typedef struct mbt_pending_token {
  uint8_t writer_guid[16];
  int64_t sequence_number;
  uint8_t *token;
  size_t token_len;
  struct mbt_pending_token *next;
} mbt_pending_token_t;

typedef struct mbt_service {
  rmw_service_t service;
  int64_t id;
  char *service_name;
  mbt_ts_service_t service_type_support;
  bool has_service_type_support;
  mbt_ts_message_t request_type_support;
  bool has_request_type_support;
  mbt_ts_message_t response_type_support;
  bool has_response_type_support;
  rmw_qos_profile_t qos;
  rmw_node_t *node;
  uint8_t gid[16];
  bool has_gid;
  pthread_mutex_t pending_mutex;
  mbt_pending_token_t *pending;
} mbt_service_t;

typedef struct mbt_client {
  rmw_client_t client;
  int64_t id;
  char *service_name;
  mbt_ts_service_t service_type_support;
  bool has_service_type_support;
  mbt_ts_message_t request_type_support;
  bool has_request_type_support;
  mbt_ts_message_t response_type_support;
  bool has_response_type_support;
  rmw_qos_profile_t qos;
  rmw_node_t *node;
  uint8_t gid[16];
  bool has_gid;
  pthread_mutex_t pending_mutex;
  mbt_pending_token_t *pending;
} mbt_client_t;

typedef struct mbt_wait_set {
  rmw_wait_set_t wait_set;
  rmw_context_t *context;
} mbt_wait_set_t;

extern void mbt_rmw_loop_start(void);

static void mbt_set_cmd_error(mbt_rmw_cmd_t *cmd)
{
  if (cmd->error != NULL && cmd->error[0] != '\0') {
    RMW_SET_ERROR_MSG(cmd->error);
  } else {
    RMW_SET_ERROR_MSG("rmw_fastrtps_standalone_mbt command failed");
  }
}

static rmw_ret_t mbt_take_outcome_ret(mbt_rmw_cmd_t *cmd, int64_t outcome)
{
  mbt_set_cmd_error(cmd);
  switch (outcome) {
    case MBT_TAKE_TIMEOUT:
      return RMW_RET_TIMEOUT;
    default:
      return RMW_RET_ERROR;
  }
}

static void mbt_cleanup_entity(int32_t op, int64_t id)
{
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(op);
  if (cmd != NULL) {
    cmd->args[0] = id;
    (void)mbt_rmw_cmd_run(cmd);
    mbt_rmw_cmd_free(cmd);
  }
}

typedef struct mbt_qos_fields {
  int64_t fields[MBT_QOS_FIELD_COUNT];
  bool saw_default_or_unknown;
} mbt_qos_fields_t;

static int64_t mbt_clamp_depth(size_t depth)
{
  if (depth > (size_t)INT32_MAX) {
    return INT32_MAX;
  }
  return (int64_t)depth;
}

static bool mbt_normalize_qos(const rmw_qos_profile_t *in, mbt_qos_fields_t *out)
{
  /* RMW_QOS_POLICY_*_BEST_AVAILABLE is not implemented: reliability and
   * durability define it as value 4, liveliness as value 5, and history has no
   * BEST_AVAILABLE enumerator. It is not normalized to a default policy: the
   * default branch of every switch below rejects it, together with any other
   * unknown policy value. */
  memset(out, 0, sizeof(*out));
  bool def = false;
  int32_t reliability;
  switch (in->reliability) {
    case RMW_QOS_POLICY_RELIABILITY_RELIABLE:
      reliability = RMW_QOS_POLICY_RELIABILITY_RELIABLE;
      break;
    case RMW_QOS_POLICY_RELIABILITY_BEST_EFFORT:
      reliability = RMW_QOS_POLICY_RELIABILITY_BEST_EFFORT;
      break;
    case RMW_QOS_POLICY_RELIABILITY_SYSTEM_DEFAULT:
    case RMW_QOS_POLICY_RELIABILITY_UNKNOWN:
      reliability = RMW_QOS_POLICY_RELIABILITY_RELIABLE;
      def = true;
      break;
    default:
      return false;
  }
  int32_t durability;
  switch (in->durability) {
    case RMW_QOS_POLICY_DURABILITY_TRANSIENT_LOCAL:
      durability = RMW_QOS_POLICY_DURABILITY_TRANSIENT_LOCAL;
      break;
    case RMW_QOS_POLICY_DURABILITY_VOLATILE:
      durability = RMW_QOS_POLICY_DURABILITY_VOLATILE;
      break;
    case RMW_QOS_POLICY_DURABILITY_SYSTEM_DEFAULT:
    case RMW_QOS_POLICY_DURABILITY_UNKNOWN:
      durability = RMW_QOS_POLICY_DURABILITY_VOLATILE;
      def = true;
      break;
    default:
      return false;
  }
  int32_t history;
  switch (in->history) {
    case RMW_QOS_POLICY_HISTORY_KEEP_LAST:
      history = RMW_QOS_POLICY_HISTORY_KEEP_LAST;
      break;
    case RMW_QOS_POLICY_HISTORY_KEEP_ALL:
      history = RMW_QOS_POLICY_HISTORY_KEEP_ALL;
      break;
    case RMW_QOS_POLICY_HISTORY_SYSTEM_DEFAULT:
    case RMW_QOS_POLICY_HISTORY_UNKNOWN:
      history = RMW_QOS_POLICY_HISTORY_KEEP_LAST;
      def = true;
      break;
    default:
      return false;
  }
  int32_t liveliness;
  switch (in->liveliness) {
    case RMW_QOS_POLICY_LIVELINESS_AUTOMATIC:
      liveliness = RMW_QOS_POLICY_LIVELINESS_AUTOMATIC;
      break;
    case RMW_QOS_POLICY_LIVELINESS_MANUAL_BY_NODE:
      liveliness = RMW_QOS_POLICY_LIVELINESS_MANUAL_BY_NODE;
      break;
    case RMW_QOS_POLICY_LIVELINESS_MANUAL_BY_TOPIC:
      liveliness = RMW_QOS_POLICY_LIVELINESS_MANUAL_BY_TOPIC;
      break;
    case RMW_QOS_POLICY_LIVELINESS_SYSTEM_DEFAULT:
    case RMW_QOS_POLICY_LIVELINESS_UNKNOWN:
      liveliness = RMW_QOS_POLICY_LIVELINESS_AUTOMATIC;
      def = true;
      break;
    default:
      return false;
  }
  int64_t depth = mbt_clamp_depth(in->depth);
  if (history == RMW_QOS_POLICY_HISTORY_KEEP_LAST && depth == 0) {
    depth = 10;
    def = true;
  }
  out->fields[MBT_QOS_RELIABILITY] = reliability;
  out->fields[MBT_QOS_DURABILITY] = durability;
  out->fields[MBT_QOS_HISTORY] = history;
  out->fields[MBT_QOS_DEPTH] = depth;
  out->fields[MBT_QOS_DEADLINE_SEC] = (int64_t)in->deadline.sec;
  out->fields[MBT_QOS_DEADLINE_NSEC] = (int64_t)in->deadline.nsec;
  out->fields[MBT_QOS_LIFESPAN_SEC] = (int64_t)in->lifespan.sec;
  out->fields[MBT_QOS_LIFESPAN_NSEC] = (int64_t)in->lifespan.nsec;
  out->fields[MBT_QOS_LIVELINESS] = liveliness;
  out->fields[MBT_QOS_LEASE_SEC] = (int64_t)in->liveliness_lease_duration.sec;
  out->fields[MBT_QOS_LEASE_NSEC] = (int64_t)in->liveliness_lease_duration.nsec;
  out->fields[MBT_QOS_AVOID] = in->avoid_ros_namespace_conventions ? 1 : 0;
  out->saw_default_or_unknown = def;
  return true;
}

static void mbt_fields_to_profile(const int64_t *fields, rmw_qos_profile_t *out)
{
  memset(out, 0, sizeof(*out));
  out->reliability = (enum rmw_qos_reliability_policy_e)fields[MBT_QOS_RELIABILITY];
  out->durability = (enum rmw_qos_durability_policy_e)fields[MBT_QOS_DURABILITY];
  out->history = (enum rmw_qos_history_policy_e)fields[MBT_QOS_HISTORY];
  out->depth = (size_t)fields[MBT_QOS_DEPTH];
  out->deadline.sec = (uint64_t)fields[MBT_QOS_DEADLINE_SEC];
  out->deadline.nsec = (uint64_t)fields[MBT_QOS_DEADLINE_NSEC];
  out->lifespan.sec = (uint64_t)fields[MBT_QOS_LIFESPAN_SEC];
  out->lifespan.nsec = (uint64_t)fields[MBT_QOS_LIFESPAN_NSEC];
  out->liveliness = (enum rmw_qos_liveliness_policy_e)fields[MBT_QOS_LIVELINESS];
  out->liveliness_lease_duration.sec = (uint64_t)fields[MBT_QOS_LEASE_SEC];
  out->liveliness_lease_duration.nsec = (uint64_t)fields[MBT_QOS_LEASE_NSEC];
  out->avoid_ros_namespace_conventions = fields[MBT_QOS_AVOID] != 0;
}

static void mbt_record_qos_to_profile(const mbt_record_t *record, rmw_qos_profile_t *out)
{
  int64_t fields[MBT_QOS_FIELD_COUNT];
  for (int32_t i = 0; i < MBT_QOS_FIELD_COUNT; i++) {
    fields[i] = record->num[1 + i];
  }
  mbt_fields_to_profile(fields, out);
}

static bool mbt_identifier_matches(const char *identifier)
{
  return identifier != NULL && strcmp(identifier, MBT_IDENTIFIER) == 0;
}

static rmw_ret_t mbt_serialize_message(
  const mbt_ts_message_t * type_support,
  const void * ros_message,
  uint8_t ** out_buffer,
  size_t * out_length)
{
  uint32_t size = mbt_ts_get_serialized_size(type_support, ros_message);
  if (size == 0) {
    RMW_SET_ERROR_MSG("failed to compute serialized message size");
    return RMW_RET_ERROR;
  }
  uint8_t *buffer = malloc(size);
  if (buffer == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate serialized message buffer");
    return RMW_RET_BAD_ALLOC;
  }
  size_t length = 0;
  if (!mbt_ts_serialize(type_support, ros_message, buffer, size, &length)) {
    free(buffer);
    RMW_SET_ERROR_MSG("failed to serialize message");
    return RMW_RET_ERROR;
  }
  *out_buffer = buffer;
  *out_length = length;
  return RMW_RET_OK;
}

static void mbt_pending_clear(mbt_pending_token_t ** list)
{
  mbt_pending_token_t * node = *list;
  while (node != NULL) {
    mbt_pending_token_t * next = node->next;
    free(node->token);
    free(node);
    node = next;
  }
  *list = NULL;
}

static bool mbt_pending_add(
  mbt_pending_token_t ** list,
  const uint8_t * writer_guid,
  size_t writer_guid_len,
  int64_t sequence_number,
  const uint8_t * token,
  size_t token_len)
{
  mbt_pending_token_t * node = calloc(1, sizeof(mbt_pending_token_t));
  if (node == NULL) {
    return false;
  }
  node->token = malloc(token_len);
  if (node->token == NULL) {
    free(node);
    return false;
  }
  memcpy(node->token, token, token_len);
  node->token_len = token_len;
  size_t copy = writer_guid_len < 16 ? writer_guid_len : 16;
  memset(node->writer_guid, 0, sizeof(node->writer_guid));
  if (copy > 0) {
    memcpy(node->writer_guid, writer_guid, copy);
  }
  node->sequence_number = sequence_number;
  node->next = *list;
  *list = node;
  return true;
}

static mbt_pending_token_t * mbt_pending_find(
  mbt_pending_token_t * list,
  const uint8_t * writer_guid,
  size_t writer_guid_len,
  int64_t sequence_number)
{
  size_t copy = writer_guid_len < 16 ? writer_guid_len : 16;
  for (mbt_pending_token_t * node = list; node != NULL; node = node->next) {
    if (node->sequence_number != sequence_number) {
      continue;
    }
    if (copy > 0 && memcmp(node->writer_guid, writer_guid, copy) != 0) {
      continue;
    }
    return node;
  }
  return NULL;
}

static void mbt_pending_remove(
  mbt_pending_token_t ** list,
  mbt_pending_token_t * target)
{
  mbt_pending_token_t ** cursor = list;
  while (*cursor != NULL) {
    if (*cursor == target) {
      *cursor = target->next;
      free(target->token);
      free(target);
      return;
    }
    cursor = &(*cursor)->next;
  }
}

static void mbt_destroy_event_slot(mbt_event_slot_t * slot)
{
  if (!slot->active) {
    return;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_EVENT);
  if (cmd != NULL) {
    cmd->args[0] = slot->id;
    (void)mbt_rmw_cmd_run(cmd);
    mbt_rmw_cmd_free(cmd);
  }
  slot->active = false;
  slot->id = 0;
  memset(&slot->event, 0, sizeof(slot->event));
}

static void mbt_destroy_event_slots(mbt_event_slots_t * slots)
{
  for (size_t i = 0; i < slots->count; i++) {
    mbt_destroy_event_slot(slots->items[i]);
    free(slots->items[i]);
  }
  free(slots->items);
  slots->items = NULL;
  slots->count = 0;
  slots->capacity = 0;
}

static mbt_event_slot_t * mbt_find_event_slot(
  mbt_event_slots_t * slots,
  rmw_event_type_t event_type)
{
  for (size_t i = 0; i < slots->count; i++) {
    mbt_event_slot_t * slot = slots->items[i];
    if (slot->active && slot->event.event_type == event_type) {
      return slot;
    }
  }
  return NULL;
}

static mbt_event_slot_t * mbt_append_event_slot(mbt_event_slots_t * slots)
{
  if (slots->count == slots->capacity) {
    size_t capacity = slots->capacity == 0 ? 2 : slots->capacity * 2;
    mbt_event_slot_t ** items = realloc(slots->items, capacity * sizeof(*items));
    if (items == NULL) {
      return NULL;
    }
    slots->items = items;
    slots->capacity = capacity;
  }
  mbt_event_slot_t * slot = calloc(1, sizeof(mbt_event_slot_t));
  if (slot == NULL) {
    return NULL;
  }
  slots->items[slots->count++] = slot;
  return slot;
}

static rmw_ret_t mbt_event_init_common(
  rmw_event_t * rmw_event,
  mbt_event_slots_t * slots,
  const rmw_node_t * node,
  int64_t entity_id,
  int32_t kind,
  rmw_event_type_t event_type,
  rmw_event_type_t supported_type)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(rmw_event, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  if (event_type != supported_type) {
    RMW_SET_ERROR_MSG("event type is not supported");
    return RMW_RET_UNSUPPORTED;
  }
  mbt_node_t * node_wrapper = (mbt_node_t *)node->data;
  if (node_wrapper == NULL) {
    RMW_SET_ERROR_MSG("node is invalid");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_EVENT);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate create event command");
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = node_wrapper->id;
  cmd->args[1] = kind;
  cmd->args[2] = entity_id;
  cmd->args[3] = (int64_t)event_type;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  int64_t event_id = cmd->out_i64[0];
  mbt_rmw_cmd_free(cmd);
  mbt_event_slot_t * slot = mbt_find_event_slot(slots, event_type);
  if (slot == NULL) {
    slot = mbt_append_event_slot(slots);
    if (slot == NULL) {
      mbt_cleanup_entity(MBT_OP_DESTROY_EVENT, event_id);
      RMW_SET_ERROR_MSG("failed to allocate event slot");
      return RMW_RET_BAD_ALLOC;
    }
  } else {
    mbt_destroy_event_slot(slot);
  }
  slot->id = event_id;
  slot->active = true;
  slot->event.implementation_identifier = MBT_IDENTIFIER;
  slot->event.data = slot;
  slot->event.event_type = event_type;
  *rmw_event = slot->event;
  return RMW_RET_OK;
}

static size_t mbt_count_records(const mbt_rmw_cmd_t *cmd, int32_t kind)
{
  size_t count = 0;
  for (size_t i = 0; i < cmd->record_count; i++) {
    if (cmd->records[i].kind == kind) {
      count++;
    }
  }
  return count;
}

static rmw_ret_t mbt_build_node_names(
  const mbt_rmw_cmd_t *cmd,
  rcutils_string_array_t *names,
  rcutils_string_array_t *namespaces,
  rcutils_string_array_t *enclaves)
{
  size_t count = mbt_count_records(cmd, MBT_RECORD_NODE);
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  rcutils_ret_t rr = rcutils_string_array_init(names, count, &allocator);
  if (rr != RCUTILS_RET_OK) {
    RMW_SET_ERROR_MSG("failed to initialize node names array");
    return RMW_RET_BAD_ALLOC;
  }
  rr = rcutils_string_array_init(namespaces, count, &allocator);
  if (rr != RCUTILS_RET_OK) {
    rcutils_string_array_fini(names);
    RMW_SET_ERROR_MSG("failed to initialize node namespaces array");
    return RMW_RET_BAD_ALLOC;
  }
  if (enclaves != NULL) {
    rr = rcutils_string_array_init(enclaves, count, &allocator);
    if (rr != RCUTILS_RET_OK) {
      rcutils_string_array_fini(names);
      rcutils_string_array_fini(namespaces);
      RMW_SET_ERROR_MSG("failed to initialize enclaves array");
      return RMW_RET_BAD_ALLOC;
    }
  }
  size_t index = 0;
  for (size_t i = 0; i < cmd->record_count; i++) {
    const mbt_record_t *record = &cmd->records[i];
    if (record->kind != MBT_RECORD_NODE) {
      continue;
    }
    const char *name = record->str[0] != NULL ? record->str[0] : "";
    const char *ns = record->str[1] != NULL ? record->str[1] : "";
    names->data[index] = rcutils_strdup(name, allocator);
    namespaces->data[index] = rcutils_strdup(ns, allocator);
    if (enclaves != NULL) {
      enclaves->data[index] = rcutils_strdup("/", allocator);
    }
    bool failed = names->data[index] == NULL || namespaces->data[index] == NULL ||
      (enclaves != NULL && enclaves->data[index] == NULL);
    index++;
    if (failed) {
      rcutils_string_array_fini(names);
      rcutils_string_array_fini(namespaces);
      if (enclaves != NULL) {
        rcutils_string_array_fini(enclaves);
      }
      RMW_SET_ERROR_MSG("failed to allocate node name strings");
      return RMW_RET_BAD_ALLOC;
    }
  }
  return RMW_RET_OK;
}

static rmw_ret_t mbt_build_names_and_types(
  const mbt_rmw_cmd_t *cmd,
  int32_t record_kind,
  rmw_names_and_types_t *out,
  rcutils_allocator_t *allocator)
{
  size_t record_count = cmd->record_count;
  const char **names = NULL;
  size_t *type_counts = NULL;
  size_t unique = 0;
  if (record_count > 0) {
    names = calloc(record_count, sizeof(*names));
    type_counts = calloc(record_count, sizeof(*type_counts));
    if (names == NULL || type_counts == NULL) {
      free(names);
      free(type_counts);
      RMW_SET_ERROR_MSG("failed to allocate name grouping arrays");
      return RMW_RET_BAD_ALLOC;
    }
  }
  for (size_t i = 0; i < record_count; i++) {
    const mbt_record_t *record = &cmd->records[i];
    if (record->kind != record_kind || record->str[0] == NULL) {
      continue;
    }
    bool known = false;
    for (size_t j = 0; j < unique; j++) {
      if (strcmp(names[j], record->str[0]) == 0) {
        known = true;
        break;
      }
    }
    if (!known) {
      names[unique++] = record->str[0];
    }
  }
  for (size_t i = 0; i < record_count; i++) {
    const mbt_record_t *record = &cmd->records[i];
    if (record->kind != record_kind || record->str[0] == NULL) {
      continue;
    }
    const char *type = record->str[1] != NULL ? record->str[1] : "";
    if (type[0] == '\0') {
      continue;
    }
    bool duplicate = false;
    for (size_t k = 0; k < i; k++) {
      const mbt_record_t *earlier = &cmd->records[k];
      if (earlier->kind == record_kind && earlier->str[0] != NULL &&
        strcmp(earlier->str[0], record->str[0]) == 0 &&
        earlier->str[1] != NULL && strcmp(earlier->str[1], type) == 0)
      {
        duplicate = true;
        break;
      }
    }
    if (duplicate) {
      continue;
    }
    for (size_t j = 0; j < unique; j++) {
      if (strcmp(names[j], record->str[0]) == 0) {
        type_counts[j]++;
        break;
      }
    }
  }
  rmw_ret_t ret = rmw_names_and_types_init(out, unique, allocator);
  if (ret != RMW_RET_OK) {
    free(names);
    free(type_counts);
    return ret;
  }
  for (size_t j = 0; j < unique; j++) {
    out->names.data[j] = rcutils_strdup(names[j], *allocator);
    if (out->names.data[j] == NULL) {
      ret = RMW_RET_BAD_ALLOC;
      goto fail;
    }
    rcutils_ret_t rr = rcutils_string_array_init(
      &out->types[j], type_counts[j], allocator);
    if (rr != RCUTILS_RET_OK) {
      ret = RMW_RET_BAD_ALLOC;
      goto fail;
    }
    size_t type_index = 0;
    for (size_t i = 0; i < record_count; i++) {
      const mbt_record_t *record = &cmd->records[i];
      if (record->kind != record_kind || record->str[0] == NULL) {
        continue;
      }
      if (strcmp(record->str[0], names[j]) != 0) {
        continue;
      }
      const char *type = record->str[1] != NULL ? record->str[1] : "";
      if (type[0] == '\0') {
        continue;
      }
      bool duplicate = false;
      for (size_t k = 0; k < i; k++) {
        const mbt_record_t *earlier = &cmd->records[k];
        if (earlier->kind == record_kind && earlier->str[0] != NULL &&
          strcmp(earlier->str[0], record->str[0]) == 0 &&
          earlier->str[1] != NULL && strcmp(earlier->str[1], type) == 0)
        {
          duplicate = true;
          break;
        }
      }
      if (duplicate) {
        continue;
      }
      out->types[j].data[type_index] = rcutils_strdup(type, *allocator);
      if (out->types[j].data[type_index] == NULL) {
        ret = RMW_RET_BAD_ALLOC;
        goto fail;
      }
      type_index++;
    }
  }
  free(names);
  free(type_counts);
  return RMW_RET_OK;
fail:
  free(names);
  free(type_counts);
  rmw_ret_t fini_ret = rmw_names_and_types_fini(out);
  (void)fini_ret;
  return ret;
}

static rmw_ret_t mbt_build_endpoint_array(
  const mbt_rmw_cmd_t *cmd,
  rmw_topic_endpoint_info_array_t *out,
  rcutils_allocator_t *allocator)
{
  size_t count = mbt_count_records(cmd, MBT_RECORD_ENDPOINT);
  rmw_ret_t ret = rmw_topic_endpoint_info_array_init_with_size(out, count, allocator);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  size_t index = 0;
  for (size_t i = 0; i < cmd->record_count; i++) {
    const mbt_record_t *record = &cmd->records[i];
    if (record->kind != MBT_RECORD_ENDPOINT) {
      continue;
    }
    rmw_topic_endpoint_info_t *info = &out->info_array[index++];
    if (record->str[0] != NULL) {
      ret = rmw_topic_endpoint_info_set_node_name(info, record->str[0], allocator);
      if (ret != RMW_RET_OK) {
        goto fail;
      }
    }
    if (record->str[1] != NULL) {
      ret = rmw_topic_endpoint_info_set_node_namespace(
        info, record->str[1], allocator);
      if (ret != RMW_RET_OK) {
        goto fail;
      }
    }
    if (record->str[2] != NULL) {
      ret = rmw_topic_endpoint_info_set_topic_type(info, record->str[2], allocator);
      if (ret != RMW_RET_OK) {
        goto fail;
      }
    }
    if (record->str[3] != NULL && record->str[3][0] != '\0') {
      rosidl_type_hash_t hash;
      if (rosidl_parse_type_hash_string(record->str[3], &hash) == RCUTILS_RET_OK) {
        ret = rmw_topic_endpoint_info_set_topic_type_hash(info, &hash);
        if (ret != RMW_RET_OK) {
          goto fail;
        }
      }
    }
    ret = rmw_topic_endpoint_info_set_endpoint_type(
      info, (rmw_endpoint_type_t)record->num[0]);
    if (ret != RMW_RET_OK) {
      goto fail;
    }
    if (record->bytes_len[0] > 0) {
      ret = rmw_topic_endpoint_info_set_gid(
        info, record->bytes[0], record->bytes_len[0]);
      if (ret != RMW_RET_OK) {
        goto fail;
      }
    }
    rmw_qos_profile_t qos;
    mbt_record_qos_to_profile(record, &qos);
    ret = rmw_topic_endpoint_info_set_qos_profile(info, &qos);
    if (ret != RMW_RET_OK) {
      goto fail;
    }
  }
  return RMW_RET_OK;
fail:
  {
    rmw_ret_t fini_ret = rmw_topic_endpoint_info_array_fini(out, allocator);
    (void)fini_ret;
  }
  return ret;
}

static int64_t mbt_next_context_id = 1;

static bool mbt_resolve_domain_id(size_t requested, size_t *out)
{
  if (requested != RMW_DEFAULT_DOMAIN_ID) {
    if (requested > 232) {
      RMW_SET_ERROR_MSG("the domain id must be between 0 and 232");
      return false;
    }
    *out = requested;
    return true;
  }
  const char *env = NULL;
  const char *env_error = rcutils_get_env("ROS_DOMAIN_ID", &env);
  if (env_error != NULL) {
    RMW_SET_ERROR_MSG("failed to read ROS_DOMAIN_ID");
    return false;
  }
  if (env == NULL || env[0] == '\0') {
    *out = 0;
    return true;
  }
  char *end = NULL;
  errno = 0;
  unsigned long value = strtoul(env, &end, 10);
  if (errno != 0 || end == NULL || *end != '\0' || value > 232) {
    RMW_SET_ERROR_MSG("ROS_DOMAIN_ID must be a decimal integer between 0 and 232");
    return false;
  }
  *out = (size_t)value;
  return true;
}

static bool mbt_resolve_localhost_only(rmw_localhost_only_t requested)
{
  if (requested == RMW_LOCALHOST_ONLY_ENABLED) {
    return true;
  }
  if (requested == RMW_LOCALHOST_ONLY_DISABLED) {
    return false;
  }
  const char *env = NULL;
  if (rcutils_get_env("ROS_LOCALHOST_ONLY", &env) != NULL || env == NULL) {
    return false;
  }
  return strcmp(env, "1") == 0;
}

rmw_ret_t rmw_init(const rmw_init_options_t *options, rmw_context_t *context)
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
    MBT_IDENTIFIER,
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION);
  RMW_CHECK_FOR_NULL_WITH_MSG(
    options->enclave,
    "expected non-null enclave",
    return RMW_RET_INVALID_ARGUMENT);
  if (context->implementation_identifier != NULL) {
    RMW_SET_ERROR_MSG("expected a zero-initialized context");
    return RMW_RET_INVALID_ARGUMENT;
  }
  size_t domain_id = 0;
  if (!mbt_resolve_domain_id(options->domain_id, &domain_id)) {
    return RMW_RET_INVALID_ARGUMENT;
  }
  mbt_rmw_runtime_init();
  if (!mbt_rmw_ensure_loop_started()) {
    RMW_SET_ERROR_MSG("failed to start the MoonBit RMW event loop");
    return RMW_RET_ERROR;
  }
  rmw_context_impl_t *impl = calloc(1, sizeof(rmw_context_impl_t));
  if (impl == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate context impl");
    return RMW_RET_BAD_ALLOC;
  }
  impl->id = __atomic_fetch_add(&mbt_next_context_id, 1, __ATOMIC_RELAXED);
  impl->domain_id = domain_id;
  impl->localhost_only = mbt_resolve_localhost_only(options->localhost_only);
  context->options = rmw_get_zero_initialized_init_options();
  rmw_ret_t ret = rmw_init_options_copy(options, &context->options);
  if (ret != RMW_RET_OK) {
    free(impl);
    return ret;
  }
  context->instance_id = options->instance_id;
  context->implementation_identifier = MBT_IDENTIFIER;
  context->actual_domain_id = domain_id;
  context->impl = impl;
  return RMW_RET_OK;
}

rmw_ret_t rmw_shutdown(rmw_context_t * context)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(context, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_FOR_NULL_WITH_MSG(
    context->impl, "expected initialized context", return RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(context->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  if (context->impl->shutdown) {
    return RMW_RET_OK;
  }
  context->impl->shutdown = true;
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_SHUTDOWN_CONTEXT);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate shutdown command");
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = context->impl->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

rmw_ret_t rmw_context_fini(rmw_context_t * context)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(context, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_FOR_NULL_WITH_MSG(
    context->impl, "expected initialized context", return RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(context->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  if (!context->impl->shutdown) {
    RMW_SET_ERROR_MSG("context has not been shutdown");
    return RMW_RET_INVALID_ARGUMENT;
  }
  if (context->impl->node_count > 0) {
    RMW_SET_ERROR_MSG("Finalizing a context with active nodes");
    return RMW_RET_ERROR;
  }
  rmw_ret_t ret = rmw_init_options_fini(&context->options);
  free(context->impl);
  *context = rmw_get_zero_initialized_context();
  return ret;
}

rmw_node_t * rmw_create_node(
  rmw_context_t * context,
  const char * name,
  const char * namespace_)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(context, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(name, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(namespace_, NULL);
  if (!mbt_identifier_matches(context->implementation_identifier)) {
    RMW_SET_ERROR_MSG("context implementation identifier does not match");
    return NULL;
  }
  if (context->impl == NULL || context->impl->shutdown) {
    RMW_SET_ERROR_MSG("context is not valid");
    return NULL;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_NODE);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate create node command");
    return NULL;
  }
  cmd->args[0] = context->impl->id;
  cmd->args[1] = (int64_t)context->impl->domain_id;
  cmd->args[4] = context->impl->localhost_only ? 1 : 0;
  cmd->in_str[0] = name;
  cmd->in_str[1] = namespace_;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return NULL;
  }
  int64_t node_id = cmd->out_i64[0];
  int64_t guard_id = cmd->out_i64[1];
  mbt_rmw_cmd_free(cmd);
  mbt_node_t *node = calloc(1, sizeof(mbt_node_t));
  if (node == NULL) {
    mbt_cleanup_entity(MBT_OP_DESTROY_NODE, node_id);
    RMW_SET_ERROR_MSG("failed to allocate node");
    return NULL;
  }
  node->name = rcutils_strdup(name, rcutils_get_default_allocator());
  node->namespace_ = rcutils_strdup(namespace_, rcutils_get_default_allocator());
  if (node->name == NULL || node->namespace_ == NULL) {
    free(node->name);
    free(node->namespace_);
    free(node);
    mbt_cleanup_entity(MBT_OP_DESTROY_NODE, node_id);
    RMW_SET_ERROR_MSG("failed to allocate node name");
    return NULL;
  }
  node->id = node_id;
  node->graph_guard_id = guard_id;
  node->context = context;
  node->node.implementation_identifier = MBT_IDENTIFIER;
  node->node.data = node;
  node->node.name = node->name;
  node->node.namespace_ = node->namespace_;
  node->node.context = context;
  node->graph_guard.implementation_identifier = MBT_IDENTIFIER;
  node->graph_guard.data = &node->graph_guard_data;
  node->graph_guard.context = context;
  node->graph_guard_data.id = guard_id;
  node->graph_guard_data.context = context;
  context->impl->node_count++;
  return &node->node;
}

rmw_ret_t rmw_destroy_node(rmw_node_t * node)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_node_t *wrapper = (mbt_node_t *)node->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_NODE);
  if (cmd != NULL) {
    cmd->args[0] = wrapper->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  if (wrapper->context != NULL && wrapper->context->impl != NULL &&
    wrapper->context->impl->node_count > 0)
  {
    wrapper->context->impl->node_count--;
  }
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  allocator.deallocate(wrapper->name, allocator.state);
  allocator.deallocate(wrapper->namespace_, allocator.state);
  free(wrapper);
  return RMW_RET_OK;
}

const rmw_guard_condition_t * rmw_node_get_graph_guard_condition(const rmw_node_t * node)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, NULL);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    return NULL;
  }
  mbt_node_t *wrapper = (mbt_node_t *)node->data;
  return wrapper == NULL ? NULL : &wrapper->graph_guard;
}

static bool mbt_fill_qos_args(
  mbt_rmw_cmd_t *cmd,
  int32_t base,
  const rmw_qos_profile_t *qos,
  rmw_qos_profile_t *actual)
{
  mbt_qos_fields_t fields;
  if (!mbt_normalize_qos(qos, &fields)) {
    return false;
  }
  for (int32_t i = 0; i < MBT_QOS_FIELD_COUNT; i++) {
    cmd->args[base + i] = fields.fields[i];
  }
  mbt_fields_to_profile(fields.fields, actual);
  return true;
}

rmw_publisher_t * rmw_create_publisher(
  const rmw_node_t * node,
  const rosidl_message_type_support_t * type_support,
  const char * topic_name,
  const rmw_qos_profile_t * qos_profile,
  const rmw_publisher_options_t * publisher_options)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_name, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos_profile, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher_options, NULL);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    RMW_SET_ERROR_MSG("node implementation identifier does not match");
    return NULL;
  }
  mbt_node_t *node_wrapper = (mbt_node_t *)node->data;
  if (node_wrapper == NULL) {
    return NULL;
  }
  mbt_ts_message_t ts;
  if (mbt_ts_message_init(type_support, &ts) != 0) {
    return NULL;
  }
  const char *type_name = mbt_ts_type_name(&ts);
  const char *type_hash = mbt_ts_message_type_hash(&ts);
  if (type_name == NULL) {
    RMW_SET_ERROR_MSG("failed to resolve message type name");
    return NULL;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_PUBLISHER);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate create publisher command");
    return NULL;
  }
  rmw_qos_profile_t actual_qos;
  cmd->args[0] = node_wrapper->id;
  if (!mbt_fill_qos_args(cmd, 1, qos_profile, &actual_qos)) {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("unsupported QoS policy value");
    return NULL;
  }
  cmd->in_str[0] = topic_name;
  cmd->in_str[1] = type_name;
  cmd->in_str[2] = type_hash != NULL ? type_hash : "";
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return NULL;
  }
  int64_t publisher_id = cmd->out_i64[0];
  mbt_publisher_t *publisher = calloc(1, sizeof(mbt_publisher_t));
  if (publisher == NULL) {
    mbt_cleanup_entity(MBT_OP_DESTROY_PUBLISHER, publisher_id);
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("failed to allocate publisher");
    return NULL;
  }
  publisher->topic_name = rcutils_strdup(topic_name, rcutils_get_default_allocator());
  if (publisher->topic_name == NULL) {
    free(publisher);
    mbt_cleanup_entity(MBT_OP_DESTROY_PUBLISHER, publisher_id);
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("failed to allocate publisher topic name");
    return NULL;
  }
  publisher->id = publisher_id;
  publisher->type_support = ts;
  publisher->has_type_support = true;
  publisher->qos = actual_qos;
  publisher->node = (rmw_node_t *)node;
  if (cmd->out_bytes_len[0] == 16) {
    memcpy(publisher->gid, cmd->out_bytes[0], 16);
    publisher->has_gid = true;
  }
  mbt_rmw_cmd_free(cmd);
  publisher->publisher.implementation_identifier = MBT_IDENTIFIER;
  publisher->publisher.data = publisher;
  publisher->publisher.topic_name = publisher->topic_name;
  publisher->publisher.options = *publisher_options;
  publisher->publisher.can_loan_messages = false;
  return &publisher->publisher;
}

rmw_ret_t rmw_destroy_publisher(rmw_node_t * node, rmw_publisher_t * publisher)
{
  (void)node;
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_destroy_event_slots(&wrapper->event_slots);
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_PUBLISHER);
  if (cmd != NULL) {
    cmd->args[0] = wrapper->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  allocator.deallocate(wrapper->topic_name, allocator.state);
  free(wrapper);
  return RMW_RET_OK;
}

rmw_subscription_t * rmw_create_subscription(
  const rmw_node_t * node,
  const rosidl_message_type_support_t * type_support,
  const char * topic_name,
  const rmw_qos_profile_t * qos_policies,
  const rmw_subscription_options_t * subscription_options)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_name, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos_policies, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription_options, NULL);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    RMW_SET_ERROR_MSG("node implementation identifier does not match");
    return NULL;
  }
  mbt_node_t *node_wrapper = (mbt_node_t *)node->data;
  if (node_wrapper == NULL) {
    return NULL;
  }
  mbt_ts_message_t ts;
  if (mbt_ts_message_init(type_support, &ts) != 0) {
    return NULL;
  }
  const char *type_name = mbt_ts_type_name(&ts);
  const char *type_hash = mbt_ts_message_type_hash(&ts);
  if (type_name == NULL) {
    RMW_SET_ERROR_MSG("failed to resolve message type name");
    return NULL;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_SUBSCRIPTION);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate create subscription command");
    return NULL;
  }
  rmw_qos_profile_t actual_qos;
  cmd->args[0] = node_wrapper->id;
  if (!mbt_fill_qos_args(cmd, 1, qos_policies, &actual_qos)) {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("unsupported QoS policy value");
    return NULL;
  }
  cmd->in_str[0] = topic_name;
  cmd->in_str[1] = type_name;
  cmd->in_str[2] = type_hash != NULL ? type_hash : "";
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return NULL;
  }
  int64_t subscription_id = cmd->out_i64[0];
  mbt_rmw_cmd_free(cmd);
  mbt_subscription_t *subscription = calloc(1, sizeof(mbt_subscription_t));
  if (subscription == NULL) {
    mbt_cleanup_entity(MBT_OP_DESTROY_SUBSCRIPTION, subscription_id);
    RMW_SET_ERROR_MSG("failed to allocate subscription");
    return NULL;
  }
  subscription->topic_name = rcutils_strdup(
    topic_name, rcutils_get_default_allocator());
  if (subscription->topic_name == NULL) {
    free(subscription);
    mbt_cleanup_entity(MBT_OP_DESTROY_SUBSCRIPTION, subscription_id);
    RMW_SET_ERROR_MSG("failed to allocate subscription topic name");
    return NULL;
  }
  subscription->id = subscription_id;
  subscription->type_support = ts;
  subscription->has_type_support = true;
  subscription->qos = actual_qos;
  subscription->node = (rmw_node_t *)node;
  subscription->subscription.implementation_identifier = MBT_IDENTIFIER;
  subscription->subscription.data = subscription;
  subscription->subscription.topic_name = subscription->topic_name;
  subscription->subscription.options = *subscription_options;
  subscription->subscription.can_loan_messages = false;
  subscription->subscription.is_cft_enabled = false;
  return &subscription->subscription;
}

rmw_ret_t rmw_destroy_subscription(
  rmw_node_t * node,
  rmw_subscription_t * subscription)
{
  (void)node;
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_subscription_t *wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_destroy_event_slots(&wrapper->event_slots);
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_SUBSCRIPTION);
  if (cmd != NULL) {
    cmd->args[0] = wrapper->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  allocator.deallocate(wrapper->topic_name, allocator.state);
  free(wrapper);
  return RMW_RET_OK;
}

rmw_ret_t rmw_publish(
  const rmw_publisher_t * publisher,
  const void * ros_message,
  rmw_publisher_allocation_t * allocation)
{
  (void)allocation;
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_message, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL || !wrapper->has_type_support) {
    RMW_SET_ERROR_MSG("publisher has no type support");
    return RMW_RET_ERROR;
  }
  uint32_t size = mbt_ts_get_serialized_size(&wrapper->type_support, ros_message);
  if (size == 0) {
    RMW_SET_ERROR_MSG("failed to compute serialized message size");
    return RMW_RET_ERROR;
  }
  uint8_t *buffer = malloc(size);
  if (buffer == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  size_t length = 0;
  if (!mbt_ts_serialize(
      &wrapper->type_support, ros_message, buffer, size, &length))
  {
    free(buffer);
    RMW_SET_ERROR_MSG("failed to serialize message");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_PUBLISH);
  if (cmd == NULL) {
    free(buffer);
    RMW_SET_ERROR_MSG("failed to allocate publish command");
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  cmd->in_buf[0] = buffer;
  cmd->in_buf_len[0] = length;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  free(buffer);
  return (rmw_ret_t)ret;
}

rmw_ret_t rmw_publish_serialized_message(
  const rmw_publisher_t * publisher,
  const rmw_serialized_message_t * serialized_message,
  rmw_publisher_allocation_t * allocation)
{
  (void)allocation;
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(serialized_message, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_PUBLISH);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate publish command");
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  cmd->in_buf[0] = serialized_message->buffer;
  cmd->in_buf_len[0] = serialized_message->buffer_length;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

rmw_ret_t rmw_publisher_assert_liveliness(const rmw_publisher_t * publisher)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t * wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("publisher is invalid");
    return RMW_RET_ERROR;
  }
  if (wrapper->qos.liveliness == RMW_QOS_POLICY_LIVELINESS_AUTOMATIC) {
    /* Automatic liveliness is asserted by the middleware itself. */
    return RMW_RET_OK;
  }
  RMW_SET_ERROR_MSG("the DDS backend cannot assert manual liveliness");
  return RMW_RET_UNSUPPORTED;
}

rmw_ret_t rmw_publisher_count_matched_subscriptions(
  const rmw_publisher_t * publisher,
  size_t * subscription_count)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription_count, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_PUBLISHER_COUNT);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret == MBT_RET_OK) {
    *subscription_count = (size_t)cmd->out_i64[0];
  } else {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

rmw_ret_t rmw_publisher_get_actual_qos(
  const rmw_publisher_t * publisher,
  rmw_qos_profile_t * qos)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  *qos = wrapper->qos;
  return RMW_RET_OK;
}

rmw_ret_t rmw_subscription_count_matched_publishers(
  const rmw_subscription_t * subscription,
  size_t * publisher_count)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher_count, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_subscription_t *wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_SUBSCRIPTION_COUNT);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret == MBT_RET_OK) {
    *publisher_count = (size_t)cmd->out_i64[0];
  } else {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

rmw_ret_t rmw_subscription_get_actual_qos(
  const rmw_subscription_t * subscription,
  rmw_qos_profile_t * qos)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_subscription_t *wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  *qos = wrapper->qos;
  return RMW_RET_OK;
}

rmw_ret_t rmw_get_gid_for_publisher(
  const rmw_publisher_t * publisher,
  rmw_gid_t * gid)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(gid, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t *wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  gid->implementation_identifier = MBT_IDENTIFIER;
  memset(gid->data, 0, RMW_GID_STORAGE_SIZE);
  if (wrapper->has_gid) {
    memcpy(gid->data, wrapper->gid, 16);
  }
  return RMW_RET_OK;
}

rmw_ret_t rmw_compare_gids_equal(
  const rmw_gid_t * gid1,
  const rmw_gid_t * gid2,
  bool * result)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(gid1, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(gid2, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(result, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(gid1->implementation_identifier) ||
    !mbt_identifier_matches(gid2->implementation_identifier))
  {
    RMW_SET_ERROR_MSG("gid implementation identifier does not match");
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  *result = memcmp(gid1->data, gid2->data, RMW_GID_STORAGE_SIZE) == 0;
  return RMW_RET_OK;
}

static rmw_ret_t mbt_run_take_command(
  const rmw_subscription_t * subscription,
  mbt_rmw_cmd_t ** out_cmd)
{
  mbt_subscription_t *wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("subscription is invalid");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_TAKE);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  if (cmd->record_failed) {
    RMW_SET_ERROR_MSG("failed to allocate graph query records");
    mbt_rmw_cmd_free(cmd);
    return RMW_RET_BAD_ALLOC;
  }
  *out_cmd = cmd;
  return RMW_RET_OK;
}

static rmw_ret_t mbt_take_one(
  const rmw_subscription_t * subscription,
  void * ros_message,
  bool * taken,
  rmw_message_info_t * message_info)
{
  mbt_subscription_t *wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL || !wrapper->has_type_support) {
    RMW_SET_ERROR_MSG("subscription is invalid");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_run_take_command(subscription, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  if (cmd->out_i64[0] == MBT_TAKE_NO_DATA) {
    *taken = false;
    mbt_rmw_cmd_free(cmd);
    return RMW_RET_OK;
  }
  if (cmd->out_i64[0] != MBT_TAKE_DATA) {
    rmw_ret_t ret = mbt_take_outcome_ret(cmd, cmd->out_i64[0]);
    mbt_rmw_cmd_free(cmd);
    return ret;
  }
  const uint8_t *payload = (const uint8_t *)cmd->out_bytes[0];
  size_t payload_len = cmd->out_bytes_len[0];
  if (!mbt_ts_deserialize(
      &wrapper->type_support, payload, payload_len, ros_message))
  {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("failed to deserialize message");
    return RMW_RET_ERROR;
  }
  *taken = true;
  message_info->source_timestamp = (rmw_time_point_value_t)cmd->out_i64[2];
  message_info->received_timestamp = (rmw_time_point_value_t)cmd->out_i64[3];
  message_info->publication_sequence_number = (uint64_t)cmd->out_i64[1];
  message_info->reception_sequence_number =
    RMW_MESSAGE_INFO_SEQUENCE_NUMBER_UNSUPPORTED;
  message_info->publisher_gid.implementation_identifier = MBT_IDENTIFIER;
  memset(message_info->publisher_gid.data, 0, RMW_GID_STORAGE_SIZE);
  if (cmd->out_bytes_len[1] >= 16) {
    memcpy(message_info->publisher_gid.data, cmd->out_bytes[1], 16);
  }
  message_info->from_intra_process = false;
  mbt_rmw_cmd_free(cmd);
  return RMW_RET_OK;
}

rmw_ret_t rmw_take_with_info(
  const rmw_subscription_t * subscription,
  void * ros_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  (void)allocation;
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_message, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(message_info, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  return mbt_take_one(subscription, ros_message, taken, message_info);
}

rmw_ret_t rmw_take(
  const rmw_subscription_t * subscription,
  void * ros_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  rmw_message_info_t info;
  memset(&info, 0, sizeof(info));
  return rmw_take_with_info(
    subscription, ros_message, taken, &info, allocation);
}

rmw_ret_t rmw_take_serialized_message_with_info(
  const rmw_subscription_t * subscription,
  rmw_serialized_message_t * serialized_message,
  bool * taken,
  rmw_message_info_t * message_info,
  rmw_subscription_allocation_t * allocation)
{
  (void)allocation;
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(serialized_message, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(message_info, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_run_take_command(subscription, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  if (cmd->out_i64[0] == MBT_TAKE_NO_DATA) {
    *taken = false;
    mbt_rmw_cmd_free(cmd);
    return RMW_RET_OK;
  }
  if (cmd->out_i64[0] != MBT_TAKE_DATA) {
    rmw_ret_t ret = mbt_take_outcome_ret(cmd, cmd->out_i64[0]);
    mbt_rmw_cmd_free(cmd);
    return ret;
  }
  size_t payload_len = cmd->out_bytes_len[0];
  if (rcutils_uint8_array_resize(serialized_message, payload_len) != RCUTILS_RET_OK) {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("failed to resize serialized message");
    return RMW_RET_BAD_ALLOC;
  }
  if (payload_len > 0) {
    memcpy(serialized_message->buffer, cmd->out_bytes[0], payload_len);
  }
  serialized_message->buffer_length = payload_len;
  *taken = true;
  message_info->source_timestamp = (rmw_time_point_value_t)cmd->out_i64[2];
  message_info->received_timestamp = (rmw_time_point_value_t)cmd->out_i64[3];
  message_info->publication_sequence_number = (uint64_t)cmd->out_i64[1];
  message_info->reception_sequence_number =
    RMW_MESSAGE_INFO_SEQUENCE_NUMBER_UNSUPPORTED;
  message_info->publisher_gid.implementation_identifier = MBT_IDENTIFIER;
  memset(message_info->publisher_gid.data, 0, RMW_GID_STORAGE_SIZE);
  if (cmd->out_bytes_len[1] >= 16) {
    memcpy(message_info->publisher_gid.data, cmd->out_bytes[1], 16);
  }
  message_info->from_intra_process = false;
  mbt_rmw_cmd_free(cmd);
  return RMW_RET_OK;
}

rmw_ret_t rmw_take_serialized_message(
  const rmw_subscription_t * subscription,
  rmw_serialized_message_t * serialized_message,
  bool * taken,
  rmw_subscription_allocation_t * allocation)
{
  rmw_message_info_t info;
  memset(&info, 0, sizeof(info));
  return rmw_take_serialized_message_with_info(
    subscription, serialized_message, taken, &info, allocation);
}

rmw_ret_t rmw_take_sequence(
  const rmw_subscription_t * subscription,
  size_t count,
  rmw_message_sequence_t * message_sequence,
  rmw_message_info_sequence_t * message_info_sequence,
  size_t * taken,
  rmw_subscription_allocation_t * allocation)
{
  (void)allocation;
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(message_sequence, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(message_info_sequence, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  *taken = 0;
  message_sequence->size = 0;
  message_info_sequence->size = 0;
  if (message_sequence->capacity < count ||
    message_info_sequence->capacity < count)
  {
    RMW_SET_ERROR_MSG("insufficient message sequence capacity");
    return RMW_RET_INVALID_ARGUMENT;
  }
  size_t taken_count = 0;
  for (size_t i = 0; i < count; i++) {
    bool got = false;
    rmw_ret_t ret = mbt_take_one(
      subscription,
      message_sequence->data[i],
      &got,
      &message_info_sequence->data[i]);
    if (ret != RMW_RET_OK) {
      message_sequence->size = taken_count;
      message_info_sequence->size = taken_count;
      *taken = taken_count;
      return ret;
    }
    if (!got) {
      break;
    }
    taken_count++;
  }
  message_sequence->size = taken_count;
  message_info_sequence->size = taken_count;
  *taken = taken_count;
  return RMW_RET_OK;
}

rmw_ret_t rmw_serialize(
  const void * ros_message,
  const rosidl_message_type_support_t * type_support,
  rmw_serialized_message_t * serialized_message)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_message, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(serialized_message, RMW_RET_INVALID_ARGUMENT);
  mbt_ts_message_t handle;
  if (mbt_ts_message_init(type_support, &handle) != 0) {
    return RMW_RET_ERROR;
  }
  uint32_t size = mbt_ts_get_serialized_size(&handle, ros_message);
  if (size == 0) {
    RMW_SET_ERROR_MSG("failed to compute serialized message size");
    return RMW_RET_ERROR;
  }
  if (rcutils_uint8_array_resize(serialized_message, size) != RCUTILS_RET_OK) {
    RMW_SET_ERROR_MSG("failed to resize serialized message");
    return RMW_RET_BAD_ALLOC;
  }
  size_t length = 0;
  if (!mbt_ts_serialize(
      &handle,
      ros_message,
      serialized_message->buffer,
      serialized_message->buffer_capacity,
      &length))
  {
    RMW_SET_ERROR_MSG("failed to serialize message");
    return RMW_RET_ERROR;
  }
  serialized_message->buffer_length = length;
  return RMW_RET_OK;
}

rmw_ret_t rmw_deserialize(
  const rmw_serialized_message_t * serialized_message,
  const rosidl_message_type_support_t * type_support,
  void * ros_message)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(serialized_message, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_message, RMW_RET_INVALID_ARGUMENT);
  mbt_ts_message_t handle;
  if (mbt_ts_message_init(type_support, &handle) != 0) {
    return RMW_RET_ERROR;
  }
  if (!mbt_ts_deserialize(
      &handle,
      serialized_message->buffer,
      serialized_message->buffer_length,
      ros_message))
  {
    RMW_SET_ERROR_MSG("failed to deserialize message");
    return RMW_RET_ERROR;
  }
  return RMW_RET_OK;
}

rmw_guard_condition_t * rmw_create_guard_condition(rmw_context_t * context)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(context, NULL);
  if (!mbt_identifier_matches(context->implementation_identifier)) {
    RMW_SET_ERROR_MSG("context implementation identifier does not match");
    return NULL;
  }
  if (context->impl == NULL || context->impl->shutdown) {
    RMW_SET_ERROR_MSG("context is not valid");
    return NULL;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_GUARD);
  if (cmd == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate guard condition command");
    return NULL;
  }
  cmd->args[0] = context->impl->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return NULL;
  }
  int64_t guard_id = cmd->out_i64[0];
  mbt_rmw_cmd_free(cmd);
  mbt_guard_handle_t *handle = calloc(1, sizeof(mbt_guard_handle_t));
  if (handle == NULL) {
    mbt_cleanup_entity(MBT_OP_DESTROY_GUARD, guard_id);
    RMW_SET_ERROR_MSG("failed to allocate guard condition");
    return NULL;
  }
  handle->guard.implementation_identifier = MBT_IDENTIFIER;
  handle->guard.data = &handle->data;
  handle->guard.context = context;
  handle->data.id = guard_id;
  handle->data.context = context;
  return &handle->guard;
}

rmw_ret_t rmw_destroy_guard_condition(rmw_guard_condition_t * guard_condition)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(guard_condition, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(guard_condition->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_guard_t *data = (mbt_guard_t *)guard_condition->data;
  if (data == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_GUARD);
  if (cmd != NULL) {
    cmd->args[0] = data->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  free((mbt_guard_handle_t *)guard_condition);
  return RMW_RET_OK;
}

rmw_ret_t rmw_trigger_guard_condition(const rmw_guard_condition_t * guard_condition)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(guard_condition, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(guard_condition->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_guard_t *data = (mbt_guard_t *)guard_condition->data;
  if (data == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_TRIGGER_GUARD);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = data->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

rmw_wait_set_t * rmw_create_wait_set(rmw_context_t * context, size_t max_conditions)
{
  (void)max_conditions;
  RMW_CHECK_ARGUMENT_FOR_NULL(context, NULL);
  if (!mbt_identifier_matches(context->implementation_identifier)) {
    RMW_SET_ERROR_MSG("context implementation identifier does not match");
    return NULL;
  }
  if (context->impl == NULL) {
    RMW_SET_ERROR_MSG("context is not valid");
    return NULL;
  }
  mbt_wait_set_t *wrapper = calloc(1, sizeof(mbt_wait_set_t));
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate wait set");
    return NULL;
  }
  wrapper->wait_set.implementation_identifier = MBT_IDENTIFIER;
  wrapper->wait_set.data = wrapper;
  wrapper->context = context;
  return &wrapper->wait_set;
}

rmw_ret_t rmw_destroy_wait_set(rmw_wait_set_t * wait_set)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(wait_set, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(wait_set->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  free(wait_set);
  return RMW_RET_OK;
}

rmw_ret_t rmw_wait(
  rmw_subscriptions_t * subscriptions,
  rmw_guard_conditions_t * guard_conditions,
  rmw_services_t * services,
  rmw_clients_t * clients,
  rmw_events_t * events,
  rmw_wait_set_t * wait_set,
  const rmw_time_t * wait_timeout)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(wait_set, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(wait_set->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  size_t sub_count = subscriptions != NULL ? subscriptions->subscriber_count : 0;
  size_t guard_count = guard_conditions != NULL ?
    guard_conditions->guard_condition_count : 0;
  size_t service_count = services != NULL ? services->service_count : 0;
  size_t client_count = clients != NULL ? clients->client_count : 0;
  size_t event_count = events != NULL ? events->event_count : 0;
  if (sub_count > 0 && subscriptions->subscribers == NULL) {
    RMW_SET_ERROR_MSG("subscriptions array is null");
    return RMW_RET_INVALID_ARGUMENT;
  }
  if (guard_count > 0 && guard_conditions->guard_conditions == NULL) {
    RMW_SET_ERROR_MSG("guard conditions array is null");
    return RMW_RET_INVALID_ARGUMENT;
  }
  if (service_count > 0 && services->services == NULL) {
    RMW_SET_ERROR_MSG("services array is null");
    return RMW_RET_INVALID_ARGUMENT;
  }
  if (client_count > 0 && clients->clients == NULL) {
    RMW_SET_ERROR_MSG("clients array is null");
    return RMW_RET_INVALID_ARGUMENT;
  }
  if (event_count > 0 && events->events == NULL) {
    RMW_SET_ERROR_MSG("events array is null");
    return RMW_RET_INVALID_ARGUMENT;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(MBT_OP_WAIT);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  if (wait_timeout == NULL) {
    cmd->args[0] = 9223372036LL;
    cmd->args[1] = 854775807LL;
  } else {
    cmd->args[0] = (int64_t)wait_timeout->sec;
    cmd->args[1] = (int64_t)wait_timeout->nsec;
  }
  if (sub_count > 0) {
    cmd->wait_sub_ids = calloc(sub_count, sizeof(int64_t));
    cmd->wait_sub_ready = calloc(sub_count, sizeof(uint8_t));
    if (cmd->wait_sub_ids == NULL || cmd->wait_sub_ready == NULL) {
      mbt_rmw_cmd_free(cmd);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->wait_sub_count = sub_count;
    for (size_t i = 0; i < sub_count; i++) {
      void *entry = subscriptions->subscribers[i];
      if (entry == NULL) {
        mbt_rmw_cmd_free(cmd);
        RMW_SET_ERROR_MSG("subscription entry is null");
        return RMW_RET_INVALID_ARGUMENT;
      }
      mbt_subscription_t *wrapper = (mbt_subscription_t *)entry;
      cmd->wait_sub_ids[i] = wrapper->id;
    }
  }
  if (guard_count > 0) {
    cmd->wait_guard_ids = calloc(guard_count, sizeof(int64_t));
    cmd->wait_guard_ready = calloc(guard_count, sizeof(uint8_t));
    if (cmd->wait_guard_ids == NULL || cmd->wait_guard_ready == NULL) {
      mbt_rmw_cmd_free(cmd);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->wait_guard_count = guard_count;
    for (size_t i = 0; i < guard_count; i++) {
      void *entry = guard_conditions->guard_conditions[i];
      if (entry == NULL) {
        mbt_rmw_cmd_free(cmd);
        RMW_SET_ERROR_MSG("guard condition entry is null");
        return RMW_RET_INVALID_ARGUMENT;
      }
      /* rcl passes each guard condition's `data` field in the wait array
         (rcl/wait.c: rcl_wait_set_add_guard_condition). */
      mbt_guard_t *wrapper = (mbt_guard_t *)entry;
      cmd->wait_guard_ids[i] = wrapper->id;
    }
  }
  if (service_count > 0) {
    cmd->wait_service_ids = calloc(service_count, sizeof(int64_t));
    cmd->wait_service_ready = calloc(service_count, sizeof(uint8_t));
    if (cmd->wait_service_ids == NULL || cmd->wait_service_ready == NULL) {
      mbt_rmw_cmd_free(cmd);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->wait_service_count = service_count;
    for (size_t i = 0; i < service_count; i++) {
      void *entry = services->services[i];
      if (entry == NULL) {
        mbt_rmw_cmd_free(cmd);
        RMW_SET_ERROR_MSG("service entry is null");
        return RMW_RET_INVALID_ARGUMENT;
      }
      mbt_service_t *wrapper = (mbt_service_t *)entry;
      cmd->wait_service_ids[i] = wrapper->id;
    }
  }
  if (client_count > 0) {
    cmd->wait_client_ids = calloc(client_count, sizeof(int64_t));
    cmd->wait_client_ready = calloc(client_count, sizeof(uint8_t));
    if (cmd->wait_client_ids == NULL || cmd->wait_client_ready == NULL) {
      mbt_rmw_cmd_free(cmd);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->wait_client_count = client_count;
    for (size_t i = 0; i < client_count; i++) {
      void *entry = clients->clients[i];
      if (entry == NULL) {
        mbt_rmw_cmd_free(cmd);
        RMW_SET_ERROR_MSG("client entry is null");
        return RMW_RET_INVALID_ARGUMENT;
      }
      mbt_client_t *wrapper = (mbt_client_t *)entry;
      cmd->wait_client_ids[i] = wrapper->id;
    }
  }
  if (event_count > 0) {
    cmd->wait_event_ids = calloc(event_count, sizeof(int64_t));
    cmd->wait_event_ready = calloc(event_count, sizeof(uint8_t));
    if (cmd->wait_event_ids == NULL || cmd->wait_event_ready == NULL) {
      mbt_rmw_cmd_free(cmd);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->wait_event_count = event_count;
    for (size_t i = 0; i < event_count; i++) {
      void *entry = events->events[i];
      if (entry == NULL) {
        mbt_rmw_cmd_free(cmd);
        RMW_SET_ERROR_MSG("event entry is null");
        return RMW_RET_INVALID_ARGUMENT;
      }
      rmw_event_t *event = (rmw_event_t *)entry;
      mbt_event_slot_t *slot = (mbt_event_slot_t *)event->data;
      if (slot != NULL) {
        cmd->wait_event_ids[i] = slot->id;
      }
    }
  }
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK && ret != MBT_RET_TIMEOUT) {
    mbt_set_cmd_error(cmd);
  }
  if (ret == MBT_RET_OK || ret == MBT_RET_TIMEOUT) {
    for (size_t i = 0; i < sub_count; i++) {
      if (cmd->wait_sub_ready[i] == 0) {
        subscriptions->subscribers[i] = NULL;
      }
    }
    for (size_t i = 0; i < guard_count; i++) {
      if (cmd->wait_guard_ready[i] == 0) {
        guard_conditions->guard_conditions[i] = NULL;
      }
    }
    for (size_t i = 0; i < service_count; i++) {
      if (cmd->wait_service_ready[i] == 0) {
        services->services[i] = NULL;
      }
    }
    for (size_t i = 0; i < client_count; i++) {
      if (cmd->wait_client_ready[i] == 0) {
        clients->clients[i] = NULL;
      }
    }
    for (size_t i = 0; i < event_count; i++) {
      if (cmd->wait_event_ready[i] == 0) {
        events->events[i] = NULL;
      }
    }
  }
  mbt_rmw_cmd_free(cmd);
  return (rmw_ret_t)ret;
}

static bool mbt_init_service_type_support(
  const rosidl_service_type_support_t * type_support,
  mbt_ts_service_t * service_ts,
  mbt_ts_message_t * request_ts,
  mbt_ts_message_t * response_ts)
{
  if (mbt_ts_service_init(type_support, service_ts) != 0) {
    return false;
  }
  if (mbt_ts_service_request(service_ts, request_ts) != 0) {
    return false;
  }
  if (mbt_ts_service_response(service_ts, response_ts) != 0) {
    return false;
  }
  return true;
}

rmw_service_t * rmw_create_service(
  const rmw_node_t * node,
  const rosidl_service_type_support_t * type_support,
  const char * service_name,
  const rmw_qos_profile_t * qos_profile)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(service_name, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos_profile, NULL);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    RMW_SET_ERROR_MSG("node implementation identifier does not match");
    return NULL;
  }
  mbt_node_t * node_wrapper = (mbt_node_t *)node->data;
  if (node_wrapper == NULL) {
    RMW_SET_ERROR_MSG("node is invalid");
    return NULL;
  }
  mbt_service_t * service = calloc(1, sizeof(mbt_service_t));
  if (service == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate service");
    return NULL;
  }
  service->service_name = rcutils_strdup(
    service_name, rcutils_get_default_allocator());
  if (service->service_name == NULL) {
    free(service);
    RMW_SET_ERROR_MSG("failed to allocate service name");
    return NULL;
  }
  if (!mbt_init_service_type_support(
      type_support,
      &service->service_type_support,
      &service->request_type_support,
      &service->response_type_support))
  {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(service->service_name, allocator.state);
    free(service);
    return NULL;
  }
  service->has_service_type_support = true;
  service->has_request_type_support = true;
  service->has_response_type_support = true;
  const char * type_name = mbt_ts_service_type_name(&service->service_type_support);
  const char * request_hash =
    mbt_ts_message_type_hash(&service->request_type_support);
  const char * response_hash =
    mbt_ts_message_type_hash(&service->response_type_support);
  const char * service_hash =
    mbt_ts_service_type_hash(&service->service_type_support);
  if (type_name == NULL) {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(service->service_name, allocator.state);
    free(service);
    RMW_SET_ERROR_MSG("failed to resolve service type name");
    return NULL;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_SERVICE);
  if (cmd == NULL) {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(service->service_name, allocator.state);
    free(service);
    RMW_SET_ERROR_MSG("failed to allocate create service command");
    return NULL;
  }
  rmw_qos_profile_t actual_qos;
  cmd->args[0] = node_wrapper->id;
  if (!mbt_fill_qos_args(cmd, 1, qos_profile, &actual_qos)) {
    mbt_rmw_cmd_free(cmd);
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(service->service_name, allocator.state);
    free(service);
    RMW_SET_ERROR_MSG("unsupported QoS policy value");
    return NULL;
  }
  cmd->in_str[0] = service_name;
  cmd->in_str[1] = type_name;
  cmd->in_str[2] = request_hash != NULL ? request_hash : "";
  cmd->in_str[3] = response_hash != NULL ? response_hash : "";
  cmd->in_str[4] = service_hash != NULL ? service_hash : "";
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(service->service_name, allocator.state);
    free(service);
    return NULL;
  }
  service->id = cmd->out_i64[0];
  if (cmd->out_bytes_len[0] == 16) {
    memcpy(service->gid, cmd->out_bytes[0], 16);
    service->has_gid = true;
  }
  mbt_rmw_cmd_free(cmd);
  service->qos = actual_qos;
  service->node = (rmw_node_t *)node;
  pthread_mutex_init(&service->pending_mutex, NULL);
  service->pending = NULL;
  service->service.implementation_identifier = MBT_IDENTIFIER;
  service->service.data = service;
  service->service.service_name = service->service_name;
  return &service->service;
}

rmw_ret_t rmw_destroy_service(rmw_node_t * node, rmw_service_t * service)
{
  (void)node;
  RMW_CHECK_ARGUMENT_FOR_NULL(service, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(service->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_service_t * wrapper = (mbt_service_t *)service->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_SERVICE);
  if (cmd != NULL) {
    cmd->args[0] = wrapper->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  pthread_mutex_lock(&wrapper->pending_mutex);
  mbt_pending_clear(&wrapper->pending);
  pthread_mutex_unlock(&wrapper->pending_mutex);
  pthread_mutex_destroy(&wrapper->pending_mutex);
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  allocator.deallocate(wrapper->service_name, allocator.state);
  free(wrapper);
  return RMW_RET_OK;
}

rmw_ret_t rmw_service_request_subscription_get_actual_qos(
  const rmw_service_t * service,
  rmw_qos_profile_t * qos)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(service, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(service->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_service_t * wrapper = (mbt_service_t *)service->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  *qos = wrapper->qos;
  return RMW_RET_OK;
}

rmw_ret_t rmw_service_response_publisher_get_actual_qos(
  const rmw_service_t * service,
  rmw_qos_profile_t * qos)
{
  return rmw_service_request_subscription_get_actual_qos(service, qos);
}

rmw_client_t * rmw_create_client(
  const rmw_node_t * node,
  const rosidl_service_type_support_t * type_support,
  const char * service_name,
  const rmw_qos_profile_t * qos_policies)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(type_support, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(service_name, NULL);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos_policies, NULL);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    RMW_SET_ERROR_MSG("node implementation identifier does not match");
    return NULL;
  }
  mbt_node_t * node_wrapper = (mbt_node_t *)node->data;
  if (node_wrapper == NULL) {
    RMW_SET_ERROR_MSG("node is invalid");
    return NULL;
  }
  mbt_client_t * client = calloc(1, sizeof(mbt_client_t));
  if (client == NULL) {
    RMW_SET_ERROR_MSG("failed to allocate client");
    return NULL;
  }
  client->service_name = rcutils_strdup(
    service_name, rcutils_get_default_allocator());
  if (client->service_name == NULL) {
    free(client);
    RMW_SET_ERROR_MSG("failed to allocate service name");
    return NULL;
  }
  if (!mbt_init_service_type_support(
      type_support,
      &client->service_type_support,
      &client->request_type_support,
      &client->response_type_support))
  {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(client->service_name, allocator.state);
    free(client);
    return NULL;
  }
  client->has_service_type_support = true;
  client->has_request_type_support = true;
  client->has_response_type_support = true;
  const char * type_name = mbt_ts_service_type_name(&client->service_type_support);
  const char * request_hash =
    mbt_ts_message_type_hash(&client->request_type_support);
  const char * response_hash =
    mbt_ts_message_type_hash(&client->response_type_support);
  const char * service_hash =
    mbt_ts_service_type_hash(&client->service_type_support);
  if (type_name == NULL) {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(client->service_name, allocator.state);
    free(client);
    RMW_SET_ERROR_MSG("failed to resolve service type name");
    return NULL;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_CREATE_CLIENT);
  if (cmd == NULL) {
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(client->service_name, allocator.state);
    free(client);
    RMW_SET_ERROR_MSG("failed to allocate create client command");
    return NULL;
  }
  rmw_qos_profile_t actual_qos;
  cmd->args[0] = node_wrapper->id;
  if (!mbt_fill_qos_args(cmd, 1, qos_policies, &actual_qos)) {
    mbt_rmw_cmd_free(cmd);
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(client->service_name, allocator.state);
    free(client);
    RMW_SET_ERROR_MSG("unsupported QoS policy value");
    return NULL;
  }
  cmd->in_str[0] = service_name;
  cmd->in_str[1] = type_name;
  cmd->in_str[2] = request_hash != NULL ? request_hash : "";
  cmd->in_str[3] = response_hash != NULL ? response_hash : "";
  cmd->in_str[4] = service_hash != NULL ? service_hash : "";
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    rcutils_allocator_t allocator = rcutils_get_default_allocator();
    allocator.deallocate(client->service_name, allocator.state);
    free(client);
    return NULL;
  }
  client->id = cmd->out_i64[0];
  if (cmd->out_bytes_len[0] == 16) {
    memcpy(client->gid, cmd->out_bytes[0], 16);
    client->has_gid = true;
  }
  mbt_rmw_cmd_free(cmd);
  client->qos = actual_qos;
  client->node = (rmw_node_t *)node;
  pthread_mutex_init(&client->pending_mutex, NULL);
  client->pending = NULL;
  client->client.implementation_identifier = MBT_IDENTIFIER;
  client->client.data = client;
  client->client.service_name = client->service_name;
  return &client->client;
}

rmw_ret_t rmw_destroy_client(rmw_node_t * node, rmw_client_t * client)
{
  (void)node;
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_DESTROY_CLIENT);
  if (cmd != NULL) {
    cmd->args[0] = wrapper->id;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
    }
    mbt_rmw_cmd_free(cmd);
  }
  pthread_mutex_lock(&wrapper->pending_mutex);
  mbt_pending_clear(&wrapper->pending);
  pthread_mutex_unlock(&wrapper->pending_mutex);
  pthread_mutex_destroy(&wrapper->pending_mutex);
  rcutils_allocator_t allocator = rcutils_get_default_allocator();
  allocator.deallocate(wrapper->service_name, allocator.state);
  free(wrapper);
  return RMW_RET_OK;
}

rmw_ret_t rmw_client_request_publisher_get_actual_qos(
  const rmw_client_t * client,
  rmw_qos_profile_t * qos)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(qos, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  *qos = wrapper->qos;
  return RMW_RET_OK;
}

rmw_ret_t rmw_client_response_subscription_get_actual_qos(
  const rmw_client_t * client,
  rmw_qos_profile_t * qos)
{
  return rmw_client_request_publisher_get_actual_qos(client, qos);
}

rmw_ret_t rmw_get_gid_for_client(
  const rmw_client_t * client,
  rmw_gid_t * gid)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(gid, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  gid->implementation_identifier = MBT_IDENTIFIER;
  memset(gid->data, 0, RMW_GID_STORAGE_SIZE);
  if (wrapper->has_gid) {
    memcpy(gid->data, wrapper->gid, 16);
  }
  return RMW_RET_OK;
}

rmw_ret_t rmw_send_request(
  const rmw_client_t * client,
  const void * ros_request,
  int64_t * sequence_id)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_request, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(sequence_id, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL || !wrapper->has_request_type_support) {
    RMW_SET_ERROR_MSG("client has no request type support");
    return RMW_RET_ERROR;
  }
  uint8_t * buffer = NULL;
  size_t length = 0;
  rmw_ret_t ret = mbt_serialize_message(
    &wrapper->request_type_support, ros_request, &buffer, &length);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_SEND_REQUEST);
  if (cmd == NULL) {
    free(buffer);
    RMW_SET_ERROR_MSG("failed to allocate send request command");
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  cmd->in_buf[0] = buffer;
  cmd->in_buf_len[0] = length;
  int32_t cmd_ret = mbt_rmw_cmd_run(cmd);
  if (cmd_ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    free(buffer);
    return (rmw_ret_t)cmd_ret;
  }
  if (cmd->out_bytes_len[0] == 0) {
    mbt_rmw_cmd_free(cmd);
    free(buffer);
    RMW_SET_ERROR_MSG("the service request token is missing");
    return RMW_RET_ERROR;
  }
  int64_t sequence = cmd->out_i64[0];
  pthread_mutex_lock(&wrapper->pending_mutex);
  bool added = mbt_pending_add(
    &wrapper->pending,
    wrapper->gid,
    sizeof(wrapper->gid),
    sequence,
    (const uint8_t *)cmd->out_bytes[0],
    cmd->out_bytes_len[0]);
  pthread_mutex_unlock(&wrapper->pending_mutex);
  mbt_rmw_cmd_free(cmd);
  free(buffer);
  if (!added) {
    RMW_SET_ERROR_MSG("failed to track the service request token");
    return RMW_RET_BAD_ALLOC;
  }
  *sequence_id = sequence;
  return RMW_RET_OK;
}

rmw_ret_t rmw_take_request(
  const rmw_service_t * service,
  rmw_service_info_t * request_header,
  void * ros_request,
  bool * taken)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(service, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(request_header, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_request, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(service->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_service_t * wrapper = (mbt_service_t *)service->data;
  if (wrapper == NULL || !wrapper->has_request_type_support) {
    RMW_SET_ERROR_MSG("service has no request type support");
    return RMW_RET_ERROR;
  }
  *taken = false;
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_TAKE_REQUEST);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  if (cmd->out_i64[0] == MBT_TAKE_NO_DATA) {
    mbt_rmw_cmd_free(cmd);
    return RMW_RET_OK;
  }
  if (cmd->out_i64[0] != MBT_TAKE_DATA) {
    rmw_ret_t ret = mbt_take_outcome_ret(cmd, cmd->out_i64[0]);
    mbt_rmw_cmd_free(cmd);
    return ret;
  }
  const uint8_t * payload = (const uint8_t *)cmd->out_bytes[0];
  size_t payload_len = cmd->out_bytes_len[0];
  if (!mbt_ts_deserialize(
      &wrapper->request_type_support, payload, payload_len, ros_request))
  {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("failed to deserialize service request");
    return RMW_RET_ERROR;
  }
  int64_t sequence = cmd->out_i64[1];
  int64_t source_timestamp = cmd->out_i64[2];
  int64_t received_timestamp = cmd->out_i64[3];
  const uint8_t * writer_guid = (const uint8_t *)cmd->out_bytes[1];
  size_t writer_guid_len = cmd->out_bytes_len[1];
  const uint8_t * token = (const uint8_t *)cmd->out_bytes[2];
  size_t token_len = cmd->out_bytes_len[2];
  if (token_len == 0) {
    mbt_rmw_cmd_free(cmd);
    RMW_SET_ERROR_MSG("the service request token is missing");
    return RMW_RET_ERROR;
  }
  pthread_mutex_lock(&wrapper->pending_mutex);
  bool added = mbt_pending_add(
    &wrapper->pending,
    writer_guid,
    writer_guid_len,
    sequence,
    token,
    token_len);
  pthread_mutex_unlock(&wrapper->pending_mutex);
  memset(request_header, 0, sizeof(*request_header));
  request_header->source_timestamp = (rmw_time_point_value_t)source_timestamp;
  request_header->received_timestamp = (rmw_time_point_value_t)received_timestamp;
  memset(request_header->request_id.writer_guid, 0, RMW_GID_STORAGE_SIZE);
  size_t copy = writer_guid_len < RMW_GID_STORAGE_SIZE ?
    writer_guid_len : RMW_GID_STORAGE_SIZE;
  if (copy > 0 && writer_guid != NULL) {
    memcpy(request_header->request_id.writer_guid, writer_guid, copy);
  }
  request_header->request_id.sequence_number = sequence;
  mbt_rmw_cmd_free(cmd);
  if (!added) {
    RMW_SET_ERROR_MSG("failed to track the service request token");
    return RMW_RET_BAD_ALLOC;
  }
  *taken = true;
  return RMW_RET_OK;
}

rmw_ret_t rmw_send_response(
  const rmw_service_t * service,
  rmw_request_id_t * request_header,
  void * ros_response)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(service, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(request_header, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_response, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(service->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_service_t * wrapper = (mbt_service_t *)service->data;
  if (wrapper == NULL || !wrapper->has_response_type_support) {
    RMW_SET_ERROR_MSG("service has no response type support");
    return RMW_RET_ERROR;
  }
  uint8_t * buffer = NULL;
  size_t length = 0;
  rmw_ret_t ret = mbt_serialize_message(
    &wrapper->response_type_support, ros_response, &buffer, &length);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  pthread_mutex_lock(&wrapper->pending_mutex);
  mbt_pending_token_t * node = mbt_pending_find(
    wrapper->pending,
    request_header->writer_guid,
    RMW_GID_STORAGE_SIZE,
    request_header->sequence_number);
  if (node == NULL) {
    pthread_mutex_unlock(&wrapper->pending_mutex);
    free(buffer);
    RMW_SET_ERROR_MSG("unknown service request id");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_SEND_RESPONSE);
  if (cmd == NULL) {
    pthread_mutex_unlock(&wrapper->pending_mutex);
    free(buffer);
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  cmd->in_buf[0] = node->token;
  cmd->in_buf_len[0] = node->token_len;
  cmd->in_buf[1] = buffer;
  cmd->in_buf_len[1] = length;
  int32_t cmd_ret = mbt_rmw_cmd_run(cmd);
  if (cmd_ret == MBT_RET_OK) {
    mbt_pending_remove(&wrapper->pending, node);
  } else {
    mbt_set_cmd_error(cmd);
  }
  pthread_mutex_unlock(&wrapper->pending_mutex);
  mbt_rmw_cmd_free(cmd);
  free(buffer);
  return (rmw_ret_t)cmd_ret;
}

rmw_ret_t rmw_take_response(
  const rmw_client_t * client,
  rmw_service_info_t * request_header,
  void * ros_response,
  bool * taken)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(request_header, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(ros_response, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL || !wrapper->has_response_type_support) {
    RMW_SET_ERROR_MSG("client has no response type support");
    return RMW_RET_ERROR;
  }
  *taken = false;
  pthread_mutex_lock(&wrapper->pending_mutex);
  mbt_pending_token_t ** cursor = &wrapper->pending;
  while (*cursor != NULL) {
    mbt_pending_token_t * node = *cursor;
    mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_TAKE_RESPONSE);
    if (cmd == NULL) {
      pthread_mutex_unlock(&wrapper->pending_mutex);
      return RMW_RET_BAD_ALLOC;
    }
    cmd->args[0] = wrapper->id;
    cmd->in_buf[0] = node->token;
    cmd->in_buf_len[0] = node->token_len;
    int32_t ret = mbt_rmw_cmd_run(cmd);
    if (ret != MBT_RET_OK) {
      mbt_set_cmd_error(cmd);
      mbt_rmw_cmd_free(cmd);
      pthread_mutex_unlock(&wrapper->pending_mutex);
      return (rmw_ret_t)ret;
    }
    int64_t outcome = cmd->out_i64[0];
    if (outcome == MBT_TAKE_NO_DATA) {
      mbt_rmw_cmd_free(cmd);
      cursor = &node->next;
      continue;
    }
    if (outcome == MBT_TAKE_TIMEOUT || outcome == MBT_TAKE_DISCARDED_TOKEN) {
      rmw_ret_t ret = mbt_take_outcome_ret(cmd, outcome);
      *cursor = node->next;
      free(node->token);
      free(node);
      mbt_rmw_cmd_free(cmd);
      pthread_mutex_unlock(&wrapper->pending_mutex);
      return ret;
    }
    if (outcome != MBT_TAKE_DATA) {
      rmw_ret_t ret = mbt_take_outcome_ret(cmd, outcome);
      mbt_rmw_cmd_free(cmd);
      pthread_mutex_unlock(&wrapper->pending_mutex);
      return ret;
    }
    const uint8_t * payload = (const uint8_t *)cmd->out_bytes[0];
    size_t payload_len = cmd->out_bytes_len[0];
    if (!mbt_ts_deserialize(
        &wrapper->response_type_support, payload, payload_len, ros_response))
    {
      *cursor = node->next;
      free(node->token);
      free(node);
      mbt_rmw_cmd_free(cmd);
      pthread_mutex_unlock(&wrapper->pending_mutex);
      RMW_SET_ERROR_MSG("failed to deserialize service response");
      return RMW_RET_ERROR;
    }
    memset(request_header, 0, sizeof(*request_header));
    request_header->source_timestamp =
      (rmw_time_point_value_t)cmd->out_i64[1];
    request_header->received_timestamp =
      (rmw_time_point_value_t)cmd->out_i64[2];
    request_header->request_id.sequence_number = cmd->out_i64[3];
    memset(request_header->request_id.writer_guid, 0, RMW_GID_STORAGE_SIZE);
    size_t guid_len = cmd->out_bytes_len[1];
    size_t copy = guid_len < RMW_GID_STORAGE_SIZE ?
      guid_len : RMW_GID_STORAGE_SIZE;
    if (copy > 0 && cmd->out_bytes[1] != NULL) {
      memcpy(request_header->request_id.writer_guid, cmd->out_bytes[1], copy);
    }
    *cursor = node->next;
    free(node->token);
    free(node);
    mbt_rmw_cmd_free(cmd);
    *taken = true;
    pthread_mutex_unlock(&wrapper->pending_mutex);
    return RMW_RET_OK;
  }
  pthread_mutex_unlock(&wrapper->pending_mutex);
  return RMW_RET_OK;
}

rmw_ret_t rmw_service_server_is_available(
  const rmw_node_t * node,
  const rmw_client_t * client,
  bool * is_available)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(client, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(is_available, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  if (!mbt_identifier_matches(client->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_client_t * wrapper = (mbt_client_t *)client->data;
  if (wrapper == NULL) {
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_CLIENT_MATCHED_COUNT);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  *is_available = cmd->out_i64[0] > 0;
  mbt_rmw_cmd_free(cmd);
  return RMW_RET_OK;
}

/*
 * Only RMW_EVENT_PUBLICATION_MATCHED is supported for publishers; any other
 * event type returns RMW_RET_UNSUPPORTED without touching the events the
 * publisher already holds.
 */
rmw_ret_t rmw_publisher_event_init(
  rmw_event_t * rmw_event,
  const rmw_publisher_t * publisher,
  rmw_event_type_t event_type)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(publisher, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(publisher->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_publisher_t * wrapper = (mbt_publisher_t *)publisher->data;
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("publisher is invalid");
    return RMW_RET_ERROR;
  }
  return mbt_event_init_common(
    rmw_event,
    &wrapper->event_slots,
    wrapper->node,
    wrapper->id,
    MBT_EVENT_KIND_PUBLISHER,
    event_type,
    RMW_EVENT_PUBLICATION_MATCHED);
}

/*
 * Only RMW_EVENT_SUBSCRIPTION_MATCHED is supported for subscriptions; any other
 * event type returns RMW_RET_UNSUPPORTED without touching the events the
 * subscription already holds.
 */
rmw_ret_t rmw_subscription_event_init(
  rmw_event_t * rmw_event,
  const rmw_subscription_t * subscription,
  rmw_event_type_t event_type)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(subscription, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(subscription->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_subscription_t * wrapper = (mbt_subscription_t *)subscription->data;
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("subscription is invalid");
    return RMW_RET_ERROR;
  }
  return mbt_event_init_common(
    rmw_event,
    &wrapper->event_slots,
    wrapper->node,
    wrapper->id,
    MBT_EVENT_KIND_SUBSCRIPTION,
    event_type,
    RMW_EVENT_SUBSCRIPTION_MATCHED);
}

rmw_ret_t rmw_take_event(
  const rmw_event_t * event_handle,
  void * event_info,
  bool * taken)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(event_handle, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(event_info, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(taken, RMW_RET_INVALID_ARGUMENT);
  if (!mbt_identifier_matches(event_handle->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_event_slot_t * slot = (mbt_event_slot_t *)event_handle->data;
  if (slot == NULL || !slot->active) {
    *taken = false;
    return RMW_RET_OK;
  }
  mbt_rmw_cmd_t * cmd = mbt_rmw_cmd_new(MBT_OP_TAKE_EVENT);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = slot->id;
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  if (cmd->out_i64[0] == 0) {
    *taken = false;
    mbt_rmw_cmd_free(cmd);
    return RMW_RET_OK;
  }
  switch (event_handle->event_type) {
    case RMW_EVENT_PUBLICATION_MATCHED:
    case RMW_EVENT_SUBSCRIPTION_MATCHED: {
        rmw_matched_status_t * status = (rmw_matched_status_t *)event_info;
        memset(status, 0, sizeof(*status));
        status->current_count = (size_t)cmd->out_i64[1];
        status->current_count_change = (int32_t)cmd->out_i64[2];
        status->total_count = (size_t)cmd->out_i64[3];
        status->total_count_change = (size_t)cmd->out_i64[4];
        break;
      }
    default:
      mbt_rmw_cmd_free(cmd);
      RMW_SET_ERROR_MSG("event type is not supported");
      return RMW_RET_UNSUPPORTED;
  }
  *taken = true;
  mbt_rmw_cmd_free(cmd);
  return RMW_RET_OK;
}

static rmw_ret_t mbt_graph_command(
  const rmw_node_t * node,
  int32_t op,
  int32_t kind,
  const char * topic,
  const char * node_name,
  const char * node_namespace,
  mbt_rmw_cmd_t ** out_cmd)
{
  if (!mbt_identifier_matches(node->implementation_identifier)) {
    return RMW_RET_INCORRECT_RMW_IMPLEMENTATION;
  }
  mbt_node_t *wrapper = (mbt_node_t *)node->data;
  if (wrapper == NULL) {
    RMW_SET_ERROR_MSG("node is invalid");
    return RMW_RET_ERROR;
  }
  mbt_rmw_cmd_t *cmd = mbt_rmw_cmd_new(op);
  if (cmd == NULL) {
    return RMW_RET_BAD_ALLOC;
  }
  cmd->args[0] = wrapper->id;
  cmd->args[1] = kind;
  if (topic != NULL) {
    cmd->in_str[0] = topic;
  }
  if (node_name != NULL) {
    cmd->in_str[0] = node_name;
  }
  if (node_namespace != NULL) {
    cmd->in_str[1] = node_namespace;
  }
  int32_t ret = mbt_rmw_cmd_run(cmd);
  if (ret != MBT_RET_OK) {
    mbt_set_cmd_error(cmd);
    mbt_rmw_cmd_free(cmd);
    return (rmw_ret_t)ret;
  }
  *out_cmd = cmd;
  return RMW_RET_OK;
}

rmw_ret_t rmw_get_node_names(
  const rmw_node_t * node,
  rcutils_string_array_t * node_names,
  rcutils_string_array_t * node_namespaces)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_names, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespaces, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_GRAPH_NODE_NAMES, 0, NULL, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_node_names(cmd, node_names, node_namespaces, NULL);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_node_names_with_enclaves(
  const rmw_node_t * node,
  rcutils_string_array_t * node_names,
  rcutils_string_array_t * node_namespaces,
  rcutils_string_array_t * enclaves)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_names, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespaces, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(enclaves, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_GRAPH_NODE_NAMES, 0, NULL, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_node_names(cmd, node_names, node_namespaces, enclaves);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_topic_names_and_types(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  (void)no_demangle;
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_GRAPH_TOPICS, 0, NULL, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_TOPIC, topic_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_service_names_and_types(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  rmw_names_and_types_t * service_names_and_types)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(service_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_GRAPH_SERVICES, 0, NULL, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_SERVICE, service_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_publisher_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  (void)no_demangle;
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespace, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_TOPICS_BY_NODE, 0, NULL, node_name, node_namespace, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_TOPIC, topic_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_subscriber_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  bool no_demangle,
  rmw_names_and_types_t * topic_names_and_types)
{
  (void)no_demangle;
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespace, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_TOPICS_BY_NODE, 1, NULL, node_name, node_namespace, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_TOPIC, topic_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_service_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  rmw_names_and_types_t * service_names_and_types)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespace, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(service_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_SERVICES_BY_NODE, 0, NULL, node_name, node_namespace, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_SERVICE, service_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_client_names_and_types_by_node(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * node_name,
  const char * node_namespace,
  rmw_names_and_types_t * service_names_and_types)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(node_namespace, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(service_names_and_types, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_SERVICES_BY_NODE, 1, NULL, node_name, node_namespace, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_names_and_types(
    cmd, MBT_RECORD_SERVICE, service_names_and_types, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_publishers_info_by_topic(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * topic_name,
  bool no_mangle,
  rmw_topic_endpoint_info_array_t * publishers_info)
{
  (void)no_mangle;
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(publishers_info, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_TOPIC_ENDPOINTS, 0, topic_name, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_endpoint_array(cmd, publishers_info, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

rmw_ret_t rmw_get_subscriptions_info_by_topic(
  const rmw_node_t * node,
  rcutils_allocator_t * allocator,
  const char * topic_name,
  bool no_mangle,
  rmw_topic_endpoint_info_array_t * subscriptions_info)
{
  (void)no_mangle;
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(allocator, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(topic_name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(subscriptions_info, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_TOPIC_ENDPOINTS, 1, topic_name, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  ret = mbt_build_endpoint_array(cmd, subscriptions_info, allocator);
  mbt_rmw_cmd_free(cmd);
  return ret;
}

static rmw_ret_t mbt_count_endpoints(
  const rmw_node_t * node,
  const char * name,
  int32_t kind,
  size_t * count)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(node, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(name, RMW_RET_INVALID_ARGUMENT);
  RMW_CHECK_ARGUMENT_FOR_NULL(count, RMW_RET_INVALID_ARGUMENT);
  mbt_rmw_cmd_t *cmd = NULL;
  rmw_ret_t ret = mbt_graph_command(
    node, MBT_OP_COUNT_ENDPOINTS, kind, name, NULL, NULL, &cmd);
  if (ret != RMW_RET_OK) {
    return ret;
  }
  *count = (size_t)cmd->out_i64[0];
  mbt_rmw_cmd_free(cmd);
  return RMW_RET_OK;
}

rmw_ret_t rmw_count_publishers(
  const rmw_node_t * node,
  const char * topic_name,
  size_t * count)
{
  return mbt_count_endpoints(node, topic_name, 0, count);
}

rmw_ret_t rmw_count_subscribers(
  const rmw_node_t * node,
  const char * topic_name,
  size_t * count)
{
  return mbt_count_endpoints(node, topic_name, 1, count);
}

rmw_ret_t rmw_count_services(
  const rmw_node_t * node,
  const char * service_name,
  size_t * count)
{
  return mbt_count_endpoints(node, service_name, 2, count);
}

rmw_ret_t rmw_count_clients(
  const rmw_node_t * node,
  const char * service_name,
  size_t * count)
{
  return mbt_count_endpoints(node, service_name, 3, count);
}

static int32_t mbt_append_reason(
  char * reason,
  size_t reason_size,
  size_t * offset,
  const char * text)
{
  if (reason == NULL || reason_size == 0) {
    return 0;
  }
  size_t len = strlen(text);
  if (*offset >= reason_size - 1) {
    return 0;
  }
  size_t available = reason_size - 1 - *offset;
  size_t copy = len < available ? len : available;
  if (copy > 0) {
    memcpy(reason + *offset, text, copy);
    *offset += copy;
  }
  reason[*offset] = '\0';
  return 0;
}

static bool mbt_duration_le(
  const rmw_time_t * offered,
  const rmw_time_t * requested)
{
  if (offered->sec != requested->sec) {
    return offered->sec < requested->sec;
  }
  return offered->nsec <= requested->nsec;
}

rmw_ret_t rmw_qos_profile_check_compatible(
  const rmw_qos_profile_t publisher_profile,
  const rmw_qos_profile_t subscription_profile,
  rmw_qos_compatibility_type_t * compatibility,
  char * reason,
  size_t reason_size)
{
  RMW_CHECK_ARGUMENT_FOR_NULL(compatibility, RMW_RET_INVALID_ARGUMENT);
  if (reason == NULL && reason_size != 0) {
    RMW_SET_ERROR_MSG("reason is null but reason_size is not zero");
    return RMW_RET_INVALID_ARGUMENT;
  }
  mbt_qos_fields_t pub;
  mbt_qos_fields_t sub;
  if (!mbt_normalize_qos(&publisher_profile, &pub) ||
    !mbt_normalize_qos(&subscription_profile, &sub))
  {
    RMW_SET_ERROR_MSG("unsupported QoS policy value");
    return RMW_RET_INVALID_ARGUMENT;
  }
  bool error = false;
  bool warning = pub.saw_default_or_unknown || sub.saw_default_or_unknown;
  size_t offset = 0;
  if (reason != NULL && reason_size > 0) {
    reason[0] = '\0';
  }
  if (pub.fields[MBT_QOS_RELIABILITY] == RMW_QOS_POLICY_RELIABILITY_BEST_EFFORT &&
    sub.fields[MBT_QOS_RELIABILITY] == RMW_QOS_POLICY_RELIABILITY_RELIABLE)
  {
    error = true;
    mbt_append_reason(reason, reason_size, &offset, "reliability;");
  }
  if (pub.fields[MBT_QOS_DURABILITY] == RMW_QOS_POLICY_DURABILITY_VOLATILE &&
    sub.fields[MBT_QOS_DURABILITY] == RMW_QOS_POLICY_DURABILITY_TRANSIENT_LOCAL)
  {
    error = true;
    mbt_append_reason(reason, reason_size, &offset, "durability;");
  }
  if (pub.fields[MBT_QOS_LIVELINESS] < sub.fields[MBT_QOS_LIVELINESS]) {
    error = true;
    mbt_append_reason(reason, reason_size, &offset, "liveliness;");
  }
  bool sub_deadline_unspecified =
    subscription_profile.deadline.sec == 0 && subscription_profile.deadline.nsec == 0;
  bool pub_deadline_unspecified =
    publisher_profile.deadline.sec == 0 && publisher_profile.deadline.nsec == 0;
  if (!sub_deadline_unspecified &&
    (pub_deadline_unspecified ||
    !mbt_duration_le(&publisher_profile.deadline, &subscription_profile.deadline)))
  {
    error = true;
    mbt_append_reason(reason, reason_size, &offset, "deadline;");
  }
  bool sub_lease_unspecified =
    subscription_profile.liveliness_lease_duration.sec == 0 &&
    subscription_profile.liveliness_lease_duration.nsec == 0;
  bool pub_lease_unspecified =
    publisher_profile.liveliness_lease_duration.sec == 0 &&
    publisher_profile.liveliness_lease_duration.nsec == 0;
  if (!sub_lease_unspecified &&
    (pub_lease_unspecified ||
    !mbt_duration_le(
      &publisher_profile.liveliness_lease_duration,
      &subscription_profile.liveliness_lease_duration)))
  {
    error = true;
    mbt_append_reason(reason, reason_size, &offset, "liveliness_lease_duration;");
  }
  if (warning) {
    mbt_append_reason(
      reason, reason_size, &offset, "qos policy is system default or unknown;");
  }
  if (error) {
    *compatibility = RMW_QOS_COMPATIBILITY_ERROR;
  } else if (warning) {
    *compatibility = RMW_QOS_COMPATIBILITY_WARNING;
  } else {
    *compatibility = RMW_QOS_COMPATIBILITY_OK;
  }
  return RMW_RET_OK;
}

rmw_ret_t rmw_set_log_severity(rmw_log_severity_t severity)
{
  (void)severity;
  RMW_SET_ERROR_MSG("the DDS backend does not expose log severity control");
  return RMW_RET_UNSUPPORTED;
}
