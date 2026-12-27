#define _GNU_SOURCE

/*
 * MoonBit native stub for the RMW command bridge.
 *
 * This file is compiled into the rmw/ffi package (see moon.pkg native-stub)
 * so that MoonBit test builds can link. The C shim in rmw/ffi/shim links
 * against the same definitions.
 */

#include <moonbit.h>

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "bridge.h"

extern void moonbit_init(void);
extern int32_t mbt_rmw_boot(void);
extern void mbt_rmw_loop_start(void);

/* ------------------------------------------------------------------------- */
/* Wakeup pipe, command queue, and the MoonBit loop thread                   */
/* ------------------------------------------------------------------------- */

static pthread_mutex_t mbt_queue_mutex = PTHREAD_MUTEX_INITIALIZER;
static mbt_rmw_cmd_t *mbt_queue_head = NULL;
static mbt_rmw_cmd_t *mbt_queue_tail = NULL;
static int mbt_wake_read_fd = -1;
static int mbt_wake_write_fd = -1;

static pthread_mutex_t mbt_loop_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t mbt_loop_cond = PTHREAD_COND_INITIALIZER;
static bool mbt_loop_started = false;
static bool mbt_loop_ready = false;
static bool mbt_loop_failed = false;

static pthread_once_t mbt_runtime_once = PTHREAD_ONCE_INIT;
extern void moonbit_init(void);
extern int32_t mbt_rmw_boot(void);

static void mbt_runtime_init_once(void)
{
  moonbit_init();
  (void)mbt_rmw_boot();
}

void mbt_rmw_runtime_init(void)
{
  pthread_once(&mbt_runtime_once, mbt_runtime_init_once);
}

static void *mbt_loop_thread_main(void *arg)
{
  (void)arg;
  mbt_rmw_loop_start();
  return NULL;
}

bool mbt_rmw_ensure_loop_started(void)
{
  pthread_mutex_lock(&mbt_loop_mutex);
  if (!mbt_loop_started) {
    int fds[2];
    if (pipe2(fds, O_NONBLOCK | O_CLOEXEC) != 0) {
      pthread_mutex_unlock(&mbt_loop_mutex);
      return false;
    }
    mbt_wake_read_fd = fds[0];
    mbt_wake_write_fd = fds[1];
    pthread_t thread;
    if (pthread_create(&thread, NULL, mbt_loop_thread_main, NULL) != 0) {
      close(mbt_wake_read_fd);
      close(mbt_wake_write_fd);
      mbt_wake_read_fd = -1;
      mbt_wake_write_fd = -1;
      pthread_mutex_unlock(&mbt_loop_mutex);
      return false;
    }
    pthread_detach(thread);
    mbt_loop_started = true;
  }
  while (!mbt_loop_ready && !mbt_loop_failed) {
    pthread_cond_wait(&mbt_loop_cond, &mbt_loop_mutex);
  }
  bool ok = mbt_loop_ready && !mbt_loop_failed;
  pthread_mutex_unlock(&mbt_loop_mutex);
  return ok;
}

/* ------------------------------------------------------------------------- */
/* Helpers called by MoonBit                                                 */
/* ------------------------------------------------------------------------- */

int32_t mbt_rmw_wake_fd(void)
{
  return mbt_wake_read_fd;
}

void mbt_rmw_loop_ready(void)
{
  pthread_mutex_lock(&mbt_loop_mutex);
  mbt_loop_ready = true;
  pthread_cond_broadcast(&mbt_loop_cond);
  pthread_mutex_unlock(&mbt_loop_mutex);
}

int64_t mbt_rmw_pop_command(void)
{
  pthread_mutex_lock(&mbt_queue_mutex);
  mbt_rmw_cmd_t *cmd = mbt_queue_head;
  if (cmd != NULL) {
    mbt_queue_head = cmd->next;
    if (mbt_queue_head == NULL) {
      mbt_queue_tail = NULL;
    }
    cmd->next = NULL;
  }
  pthread_mutex_unlock(&mbt_queue_mutex);
  return (int64_t)(intptr_t)cmd;
}

void mbt_rmw_loop_failed(void)
{
  pthread_mutex_lock(&mbt_loop_mutex);
  mbt_loop_failed = true;
  pthread_cond_broadcast(&mbt_loop_cond);
  pthread_mutex_unlock(&mbt_loop_mutex);
}

int32_t mbt_rmw_cmd_op(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : cmd->op;
}

int64_t mbt_rmw_cmd_arg(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || index >= MBT_CMD_ARG_COUNT) {
    return 0;
  }
  return cmd->args[index];
}

void mbt_rmw_cmd_set_out_i64(int64_t cmd_id, int32_t index, int64_t value)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || index >= MBT_CMD_OUT_I64_COUNT) {
    return;
  }
  cmd->out_i64[index] = value;
}

void mbt_rmw_cmd_set_out_bytes(int64_t cmd_id, int32_t index, moonbit_bytes_t data)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || index >= MBT_CMD_OUT_BYTES_COUNT) {
    return;
  }
  free(cmd->out_bytes[index]);
  cmd->out_bytes[index] = NULL;
  cmd->out_bytes_len[index] = 0;
  int32_t len = data == NULL ? 0 : Moonbit_array_length(data);
  if (len <= 0) {
    return;
  }
  void *copy = malloc((size_t)len);
  if (copy == NULL) {
    cmd->out_failed = true;
    return;
  }
  memcpy(copy, data, (size_t)len);
  cmd->out_bytes[index] = copy;
  cmd->out_bytes_len[index] = (size_t)len;
}

void mbt_rmw_cmd_set_error(int64_t cmd_id, moonbit_bytes_t data)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL) {
    return;
  }
  free(cmd->error);
  cmd->error = NULL;
  int32_t len = data == NULL ? 0 : Moonbit_array_length(data);
  if (len <= 0) {
    return;
  }
  char *copy = malloc((size_t)len + 1);
  if (copy == NULL) {
    return;
  }
  memcpy(copy, data, (size_t)len);
  copy[len] = '\0';
  cmd->error = copy;
}

void mbt_rmw_cmd_complete(int64_t cmd_id, int32_t ret)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL) {
    return;
  }
  cmd->ret = ret;
  /* The waiter cannot return from pthread_cond_wait until this function
     unlocks cmd->mutex, and the waiter frees cmd only after that unlock, so
     the completer touches neither the mutex nor the cond afterwards. */
  pthread_mutex_lock(&cmd->mutex);
  cmd->done = true;
  pthread_cond_broadcast(&cmd->cond);
  pthread_mutex_unlock(&cmd->mutex);
}

moonbit_bytes_t mbt_rmw_cmd_in_bytes(int64_t cmd_id, int32_t slot)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || slot < 0 || slot >= MBT_CMD_IN_BUF_COUNT ||
    cmd->in_buf[slot] == NULL || cmd->in_buf_len[slot] == 0)
  {
    return moonbit_make_bytes_raw(0);
  }
  int32_t len = (int32_t)cmd->in_buf_len[slot];
  moonbit_bytes_t result = moonbit_make_bytes_raw(len);
  memcpy(result, cmd->in_buf[slot], (size_t)len);
  return result;
}

moonbit_bytes_t mbt_rmw_cmd_in_str(int64_t cmd_id, int32_t slot)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || slot < 0 || slot >= MBT_CMD_IN_STR_COUNT ||
    cmd->in_str[slot] == NULL)
  {
    return moonbit_make_bytes_raw(0);
  }
  size_t len = strlen(cmd->in_str[slot]);
  moonbit_bytes_t result = moonbit_make_bytes_raw((int32_t)len);
  if (len > 0) {
    memcpy(result, cmd->in_str[slot], len);
  }
  return result;
}

int32_t mbt_rmw_cmd_wait_sub_count(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : (int32_t)cmd->wait_sub_count;
}

int64_t mbt_rmw_cmd_wait_sub_id(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || (size_t)index >= cmd->wait_sub_count) {
    return 0;
  }
  return cmd->wait_sub_ids[index];
}

int32_t mbt_rmw_cmd_wait_guard_count(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : (int32_t)cmd->wait_guard_count;
}

int64_t mbt_rmw_cmd_wait_guard_id(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || (size_t)index >= cmd->wait_guard_count) {
    return 0;
  }
  return cmd->wait_guard_ids[index];
}

void mbt_rmw_cmd_wait_sub_ready(int64_t cmd_id, int32_t index, int32_t ready)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->wait_sub_ready == NULL || index < 0 ||
    (size_t)index >= cmd->wait_sub_count)
  {
    return;
  }
  cmd->wait_sub_ready[index] = ready != 0 ? 1 : 0;
}

void mbt_rmw_cmd_wait_guard_ready(int64_t cmd_id, int32_t index, int32_t ready)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->wait_guard_ready == NULL || index < 0 ||
    (size_t)index >= cmd->wait_guard_count)
  {
    return;
  }
  cmd->wait_guard_ready[index] = ready != 0 ? 1 : 0;
}

int32_t mbt_rmw_cmd_wait_service_count(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : (int32_t)cmd->wait_service_count;
}

int64_t mbt_rmw_cmd_wait_service_id(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || (size_t)index >= cmd->wait_service_count) {
    return 0;
  }
  return cmd->wait_service_ids[index];
}

void mbt_rmw_cmd_wait_service_ready(int64_t cmd_id, int32_t index, int32_t ready)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->wait_service_ready == NULL || index < 0 ||
    (size_t)index >= cmd->wait_service_count)
  {
    return;
  }
  cmd->wait_service_ready[index] = ready != 0 ? 1 : 0;
}

int32_t mbt_rmw_cmd_wait_client_count(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : (int32_t)cmd->wait_client_count;
}

int64_t mbt_rmw_cmd_wait_client_id(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || (size_t)index >= cmd->wait_client_count) {
    return 0;
  }
  return cmd->wait_client_ids[index];
}

void mbt_rmw_cmd_wait_client_ready(int64_t cmd_id, int32_t index, int32_t ready)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->wait_client_ready == NULL || index < 0 ||
    (size_t)index >= cmd->wait_client_count)
  {
    return;
  }
  cmd->wait_client_ready[index] = ready != 0 ? 1 : 0;
}

int32_t mbt_rmw_cmd_wait_event_count(int64_t cmd_id)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  return cmd == NULL ? 0 : (int32_t)cmd->wait_event_count;
}

int64_t mbt_rmw_cmd_wait_event_id(int64_t cmd_id, int32_t index)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || index < 0 || (size_t)index >= cmd->wait_event_count) {
    return 0;
  }
  return cmd->wait_event_ids[index];
}

void mbt_rmw_cmd_wait_event_ready(int64_t cmd_id, int32_t index, int32_t ready)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->wait_event_ready == NULL || index < 0 ||
    (size_t)index >= cmd->wait_event_count)
  {
    return;
  }
  cmd->wait_event_ready[index] = ready != 0 ? 1 : 0;
}

void mbt_rmw_record_begin(int64_t cmd_id, int32_t kind)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL) {
    return;
  }
  if (cmd->record_count == cmd->record_capacity) {
    size_t next = cmd->record_capacity == 0 ? 8 : cmd->record_capacity * 2;
    mbt_record_t *records = realloc(cmd->records, next * sizeof(mbt_record_t));
    if (records == NULL) {
      cmd->record_failed = true;
      return;
    }
    cmd->records = records;
    cmd->record_capacity = next;
  }
  if (cmd->record_failed) {
    return;
  }
  mbt_record_t *record = &cmd->records[cmd->record_count++];
  memset(record, 0, sizeof(*record));
  record->kind = kind;
}

void mbt_rmw_record_str(int64_t cmd_id, int32_t field, moonbit_bytes_t data)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->record_count == 0 || field < 0 ||
    field >= MBT_RECORD_STR_COUNT || cmd->record_failed)
  {
    return;
  }
  mbt_record_t *record = &cmd->records[cmd->record_count - 1];
  free(record->str[field]);
  record->str[field] = NULL;
  int32_t len = data == NULL ? 0 : Moonbit_array_length(data);
  char *copy = malloc((size_t)len + 1);
  if (copy == NULL) {
    cmd->record_failed = true;
    return;
  }
  if (len > 0) {
    memcpy(copy, data, (size_t)len);
  }
  copy[len] = '\0';
  record->str[field] = copy;
}

void mbt_rmw_record_i64(int64_t cmd_id, int32_t field, int64_t value)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->record_count == 0 || field < 0 ||
    field >= MBT_RECORD_NUM_COUNT || cmd->record_failed)
  {
    return;
  }
  cmd->records[cmd->record_count - 1].num[field] = value;
}

void mbt_rmw_record_bytes(int64_t cmd_id, int32_t field, moonbit_bytes_t data)
{
  mbt_rmw_cmd_t *cmd = (mbt_rmw_cmd_t *)(intptr_t)cmd_id;
  if (cmd == NULL || cmd->record_count == 0 || field < 0 ||
    field >= MBT_RECORD_BYTES_COUNT || cmd->record_failed)
  {
    return;
  }
  mbt_record_t *record = &cmd->records[cmd->record_count - 1];
  record->bytes_len[field] = 0;
  int32_t len = data == NULL ? 0 : Moonbit_array_length(data);
  if (len <= 0) {
    return;
  }
  if ((size_t)len > MBT_RECORD_BYTES_SIZE) {
    len = (int32_t)MBT_RECORD_BYTES_SIZE;
  }
  memcpy(record->bytes[field], data, (size_t)len);
  record->bytes_len[field] = (size_t)len;
}

/* ------------------------------------------------------------------------- */
/* Command submission                                                        */
/* ------------------------------------------------------------------------- */

mbt_rmw_cmd_t *mbt_rmw_cmd_new(int32_t op)
{
  mbt_rmw_cmd_t *cmd = calloc(1, sizeof(mbt_rmw_cmd_t));
  if (cmd == NULL) {
    return NULL;
  }
  cmd->op = op;
  pthread_mutex_init(&cmd->mutex, NULL);
  pthread_cond_init(&cmd->cond, NULL);
  return cmd;
}

void mbt_rmw_cmd_free(mbt_rmw_cmd_t *cmd)
{
  if (cmd == NULL) {
    return;
  }
  for (int32_t i = 0; i < MBT_CMD_OUT_BYTES_COUNT; i++) {
    free(cmd->out_bytes[i]);
  }
  for (size_t i = 0; i < cmd->record_count; i++) {
    for (int32_t j = 0; j < MBT_RECORD_STR_COUNT; j++) {
      free(cmd->records[i].str[j]);
    }
  }
  free(cmd->records);
  free(cmd->error);
  free(cmd->wait_sub_ids);
  free(cmd->wait_guard_ids);
  free(cmd->wait_sub_ready);
  free(cmd->wait_guard_ready);
  free(cmd->wait_service_ids);
  free(cmd->wait_service_ready);
  free(cmd->wait_client_ids);
  free(cmd->wait_client_ready);
  free(cmd->wait_event_ids);
  free(cmd->wait_event_ready);
  pthread_mutex_destroy(&cmd->mutex);
  pthread_cond_destroy(&cmd->cond);
  free(cmd);
}


int32_t mbt_rmw_cmd_run(mbt_rmw_cmd_t *cmd)
{
  pthread_mutex_lock(&mbt_loop_mutex);
  bool loop_failed = mbt_loop_failed;
  pthread_mutex_unlock(&mbt_loop_mutex);
  if (loop_failed) {
    return MBT_RET_ERROR;
  }
  char byte = 1;
  pthread_mutex_lock(&mbt_queue_mutex);
  cmd->next = NULL;
  if (mbt_queue_tail == NULL) {
    mbt_queue_head = cmd;
  } else {
    mbt_queue_tail->next = cmd;
  }
  mbt_queue_tail = cmd;
  pthread_mutex_unlock(&mbt_queue_mutex);
  /* The pipe is non-blocking: EAGAIN means a wake byte is already pending.
     Retry EINTR so a signal cannot drop the wakeup. */
  for (;;) {
    ssize_t written = write(mbt_wake_write_fd, &byte, 1);
    if (written >= 0 || errno != EINTR) {
      break;
    }
  }
  pthread_mutex_lock(&cmd->mutex);
  while (!cmd->done) {
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_nsec += 100000000L;
    if (deadline.tv_nsec >= 1000000000L) {
      deadline.tv_sec += 1;
      deadline.tv_nsec -= 1000000000L;
    }
    int wait_result = pthread_cond_timedwait(
      &cmd->cond, &cmd->mutex, &deadline);
    if (wait_result == ETIMEDOUT) {
      pthread_mutex_lock(&mbt_loop_mutex);
      bool failed = mbt_loop_failed;
      pthread_mutex_unlock(&mbt_loop_mutex);
      if (failed) {
        pthread_mutex_lock(&mbt_queue_mutex);
        mbt_rmw_cmd_t **cursor = &mbt_queue_head;
        while (*cursor != NULL) {
          if (*cursor == cmd) {
            *cursor = cmd->next;
            if (mbt_queue_tail == cmd) {
              mbt_queue_tail = NULL;
              if (mbt_queue_head != NULL) {
                mbt_rmw_cmd_t *tail = mbt_queue_head;
                while (tail->next != NULL) {
                  tail = tail->next;
                }
                mbt_queue_tail = tail;
              }
            }
            break;
          }
          cursor = &(*cursor)->next;
        }
        pthread_mutex_unlock(&mbt_queue_mutex);
        pthread_mutex_unlock(&cmd->mutex);
        return MBT_RET_ERROR;
      }
    }
  }
  pthread_mutex_unlock(&cmd->mutex);
  if (cmd->ret == MBT_RET_OK && cmd->out_failed) {
    return MBT_RET_BAD_ALLOC;
  }
  return cmd->ret;
}
