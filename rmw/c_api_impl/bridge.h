/*
 * Shared command protocol between the C shim and the MoonBit RMW loop.
 *
 * The command structure, opcodes, record kinds, and QoS field numbering must
 * stay in sync with the MoonBit side. Opcodes, return codes, take outcomes,
 * record kinds, and event kinds/types are named constants in
 * rmw/c_api_impl/loop.mbt that rmw/c_api_impl/protocol_test.mbt checks against
 * this header. Command argument slots, QoS field positions, and record field
 * positions are implicit indices in rmw/c_api_impl/command_decode.mbt and
 * rmw/c_api_impl/commands.mbt.
 */
#ifndef MBT_RMW_BRIDGE_H_
#define MBT_RMW_BRIDGE_H_

#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

extern const char rmw_mbt_implementation_identifier[];

enum {
  MBT_OP_CREATE_NODE = 1,
  MBT_OP_DESTROY_NODE = 2,
  MBT_OP_CREATE_PUBLISHER = 3,
  MBT_OP_DESTROY_PUBLISHER = 4,
  MBT_OP_PUBLISH = 5,
  MBT_OP_CREATE_SUBSCRIPTION = 6,
  MBT_OP_DESTROY_SUBSCRIPTION = 7,
  MBT_OP_TAKE = 8,
  MBT_OP_CREATE_GUARD = 9,
  MBT_OP_DESTROY_GUARD = 10,
  MBT_OP_TRIGGER_GUARD = 11,
  MBT_OP_WAIT = 12,
  MBT_OP_PUBLISHER_COUNT = 13,
  MBT_OP_SUBSCRIPTION_COUNT = 14,
  MBT_OP_GRAPH_NODE_NAMES = 15,
  MBT_OP_GRAPH_TOPICS = 16,
  MBT_OP_GRAPH_SERVICES = 17,
  MBT_OP_TOPIC_ENDPOINTS = 18,
  MBT_OP_COUNT_ENDPOINTS = 19,
  MBT_OP_TOPICS_BY_NODE = 20,
  MBT_OP_SERVICES_BY_NODE = 21,
  MBT_OP_SHUTDOWN_CONTEXT = 22,
  MBT_OP_CREATE_SERVICE = 23,
  MBT_OP_DESTROY_SERVICE = 24,
  MBT_OP_CREATE_CLIENT = 25,
  MBT_OP_DESTROY_CLIENT = 26,
  MBT_OP_SEND_REQUEST = 27,
  MBT_OP_TAKE_REQUEST = 28,
  MBT_OP_SEND_RESPONSE = 29,
  MBT_OP_TAKE_RESPONSE = 30,
  MBT_OP_CLIENT_MATCHED_COUNT = 31,
  MBT_OP_CREATE_EVENT = 32,
  MBT_OP_DESTROY_EVENT = 33,
  MBT_OP_TAKE_EVENT = 34,
};

enum {
  MBT_RECORD_NODE = 1,
  MBT_RECORD_TOPIC = 2,
  MBT_RECORD_SERVICE = 3,
  MBT_RECORD_ENDPOINT = 4,
};

/* Values mirror rmw/event.h: rmw_event_type_t.
 *
 * Only the matched events are supported: MBT_EVENT_TYPE_PUBLICATION_MATCHED for
 * MBT_EVENT_KIND_PUBLISHER and MBT_EVENT_TYPE_SUBSCRIPTION_MATCHED for
 * MBT_EVENT_KIND_SUBSCRIPTION. The C shim validates the combination and returns
 * RMW_RET_UNSUPPORTED for any other event type before sending the command, so
 * only supported pairs reach the loop. As a protocol guard the MoonBit decoder
 * rejects unknown kind or type values with MBT_RET_INVALID_ARGUMENT and a
 * known but unsupported combination with MBT_RET_UNSUPPORTED. */
enum {
  MBT_EVENT_TYPE_SUBSCRIPTION_MATCHED = 5,
  MBT_EVENT_TYPE_PUBLICATION_MATCHED = 10,
};

enum {
  MBT_EVENT_KIND_PUBLISHER = 0,
  MBT_EVENT_KIND_SUBSCRIPTION = 1,
};

enum {
  MBT_QOS_RELIABILITY = 0,
  MBT_QOS_DURABILITY = 1,
  MBT_QOS_HISTORY = 2,
  MBT_QOS_DEPTH = 3,
  MBT_QOS_DEADLINE_SEC = 4,
  MBT_QOS_DEADLINE_NSEC = 5,
  MBT_QOS_LIFESPAN_SEC = 6,
  MBT_QOS_LIFESPAN_NSEC = 7,
  MBT_QOS_LIVELINESS = 8,
  MBT_QOS_LEASE_SEC = 9,
  MBT_QOS_LEASE_NSEC = 10,
  MBT_QOS_AVOID = 11,
  MBT_QOS_FIELD_COUNT = 12,
};

enum {
  MBT_RET_OK = 0,
  MBT_RET_ERROR = 1,
  MBT_RET_TIMEOUT = 2,
  MBT_RET_UNSUPPORTED = 3,
  MBT_RET_BAD_ALLOC = 10,
  MBT_RET_INVALID_ARGUMENT = 11,
};

/*
 * Outcome of a take-like command, reported in cmd->out_i64[0] while the
 * command itself completes with MBT_RET_OK. Must stay in sync with the
 * TAKE_* constants in rmw/c_api_impl/loop.mbt.
 *
 * 0 = nothing to take, 1 = data returned, 2 = the entity or runtime is in an
 * invalid state, 3 = the request deadline expired (the runtime released the
 * token), 4 = the request token can never be satisfied.
 */
enum {
  MBT_TAKE_NO_DATA = 0,
  MBT_TAKE_DATA = 1,
  MBT_TAKE_INVALID_STATE = 2,
  MBT_TAKE_TIMEOUT = 3,
  MBT_TAKE_DISCARDED_TOKEN = 4,
};

#define MBT_CMD_ARG_COUNT 24
#define MBT_CMD_IN_BUF_COUNT 4
#define MBT_CMD_IN_STR_COUNT 8
#define MBT_CMD_OUT_I64_COUNT 16
#define MBT_CMD_OUT_BYTES_COUNT 8
#define MBT_RECORD_STR_COUNT 6
#define MBT_RECORD_NUM_COUNT 16
#define MBT_RECORD_BYTES_COUNT 4
#define MBT_RECORD_BYTES_SIZE 32

typedef struct mbt_record {
  int32_t kind;
  char *str[MBT_RECORD_STR_COUNT];
  int64_t num[MBT_RECORD_NUM_COUNT];
  uint8_t bytes[MBT_RECORD_BYTES_COUNT][MBT_RECORD_BYTES_SIZE];
  size_t bytes_len[MBT_RECORD_BYTES_COUNT];
} mbt_record_t;

typedef struct mbt_rmw_cmd {
  int32_t op;
  int64_t args[MBT_CMD_ARG_COUNT];
  const void *in_buf[MBT_CMD_IN_BUF_COUNT];
  size_t in_buf_len[MBT_CMD_IN_BUF_COUNT];
  const char *in_str[MBT_CMD_IN_STR_COUNT];
  int64_t out_i64[MBT_CMD_OUT_I64_COUNT];
  void *out_bytes[MBT_CMD_OUT_BYTES_COUNT];
  size_t out_bytes_len[MBT_CMD_OUT_BYTES_COUNT];
  char *error;
  mbt_record_t *records;
  size_t record_count;
  size_t record_capacity;
  bool record_failed;
  int64_t *wait_sub_ids;
  size_t wait_sub_count;
  int64_t *wait_guard_ids;
  size_t wait_guard_count;
  uint8_t *wait_sub_ready;
  uint8_t *wait_guard_ready;
  int64_t *wait_service_ids;
  size_t wait_service_count;
  uint8_t *wait_service_ready;
  int64_t *wait_client_ids;
  size_t wait_client_count;
  uint8_t *wait_client_ready;
  int64_t *wait_event_ids;
  size_t wait_event_count;
  uint8_t *wait_event_ready;
  int32_t ret;
  bool out_failed;
  bool done;
  pthread_mutex_t mutex;
  pthread_cond_t cond;
  struct mbt_rmw_cmd *next;
} mbt_rmw_cmd_t;


mbt_rmw_cmd_t * mbt_rmw_cmd_new(int32_t op);
void mbt_rmw_cmd_free(mbt_rmw_cmd_t *cmd);
int32_t mbt_rmw_cmd_run(mbt_rmw_cmd_t *cmd);
void mbt_rmw_runtime_init(void);
bool mbt_rmw_ensure_loop_started(void);

#endif
