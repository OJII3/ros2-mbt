///|
/// C bridge helpers supplied by `rmw/ffi/shim/rmw_bridge.c`.
///
/// All functions must be called from the MoonBit loop thread except the
/// command completion helpers, which the loop thread uses to wake the C
/// caller. Byte buffers are copied across the boundary so neither side
/// retains memory owned by the other.
extern "C" fn wake_fd() -> Int32 = "mbt_rmw_wake_fd"

///|
extern "C" fn loop_ready() -> Unit = "mbt_rmw_loop_ready"

///|
/// Report that the MoonBit event loop has stopped so pending and future
/// commands fail instead of blocking forever.
extern "C" fn loop_failed() -> Unit = "mbt_rmw_loop_failed"

///|
extern "C" fn pop_command() -> Int64 = "mbt_rmw_pop_command"

///|
extern "C" fn cmd_op(cmd : Int64) -> Int32 = "mbt_rmw_cmd_op"

///|
extern "C" fn cmd_arg(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_arg"

///|
extern "C" fn cmd_set_out_i64(
  cmd : Int64,
  index : Int32,
  value : Int64,
) -> Unit = "mbt_rmw_cmd_set_out_i64"

///|
#borrow(data)
extern "C" fn cmd_set_out_bytes(
  cmd : Int64,
  index : Int32,
  data : Bytes,
) -> Unit = "mbt_rmw_cmd_set_out_bytes"

///|
#borrow(data)
extern "C" fn cmd_set_error(cmd : Int64, data : Bytes) -> Unit = "mbt_rmw_cmd_set_error"

///|
extern "C" fn cmd_complete(cmd : Int64, ret : Int32) -> Unit = "mbt_rmw_cmd_complete"

///|
extern "C" fn cmd_in_bytes(cmd : Int64, slot : Int32) -> Bytes = "mbt_rmw_cmd_in_bytes"

///|
extern "C" fn cmd_in_str(cmd : Int64, slot : Int32) -> Bytes = "mbt_rmw_cmd_in_str"

///|
extern "C" fn cmd_wait_sub_count(cmd : Int64) -> Int32 = "mbt_rmw_cmd_wait_sub_count"

///|
extern "C" fn cmd_wait_sub_id(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_wait_sub_id"

///|
extern "C" fn cmd_wait_guard_count(cmd : Int64) -> Int32 = "mbt_rmw_cmd_wait_guard_count"

///|
extern "C" fn cmd_wait_guard_id(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_wait_guard_id"

///|
extern "C" fn cmd_wait_sub_ready(
  cmd : Int64,
  index : Int32,
  ready : Int32,
) -> Unit = "mbt_rmw_cmd_wait_sub_ready"

///|
extern "C" fn cmd_wait_guard_ready(
  cmd : Int64,
  index : Int32,
  ready : Int32,
) -> Unit = "mbt_rmw_cmd_wait_guard_ready"

///|
extern "C" fn cmd_wait_service_count(cmd : Int64) -> Int32 = "mbt_rmw_cmd_wait_service_count"

///|
extern "C" fn cmd_wait_service_id(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_wait_service_id"

///|
extern "C" fn cmd_wait_service_ready(
  cmd : Int64,
  index : Int32,
  ready : Int32,
) -> Unit = "mbt_rmw_cmd_wait_service_ready"

///|
extern "C" fn cmd_wait_client_count(cmd : Int64) -> Int32 = "mbt_rmw_cmd_wait_client_count"

///|
extern "C" fn cmd_wait_client_id(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_wait_client_id"

///|
extern "C" fn cmd_wait_client_ready(
  cmd : Int64,
  index : Int32,
  ready : Int32,
) -> Unit = "mbt_rmw_cmd_wait_client_ready"

///|
extern "C" fn cmd_wait_event_count(cmd : Int64) -> Int32 = "mbt_rmw_cmd_wait_event_count"

///|
extern "C" fn cmd_wait_event_id(cmd : Int64, index : Int32) -> Int64 = "mbt_rmw_cmd_wait_event_id"

///|
extern "C" fn cmd_wait_event_ready(
  cmd : Int64,
  index : Int32,
  ready : Int32,
) -> Unit = "mbt_rmw_cmd_wait_event_ready"

///|
extern "C" fn record_begin(cmd : Int64, kind : Int32) -> Unit = "mbt_rmw_record_begin"

///|
#borrow(data)
extern "C" fn record_str(cmd : Int64, field : Int32, data : Bytes) -> Unit = "mbt_rmw_record_str"

///|
extern "C" fn record_i64(cmd : Int64, field : Int32, value : Int64) -> Unit = "mbt_rmw_record_i64"

///|
#borrow(data)
extern "C" fn record_bytes(cmd : Int64, field : Int32, data : Bytes) -> Unit = "mbt_rmw_record_bytes"
