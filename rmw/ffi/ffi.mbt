///|
#export_name("mbt_rmw_boot")
pub fn boot() -> Int32 {
  0
}

///|
/// Run the single-threaded MoonBit RMW event loop. Called once on the loop
/// pthread started by the C shim.
#export_name("mbt_rmw_loop_start")
pub fn loop_start() -> Unit {
  @signal.set_global_cancellation_signals([])
  @async.run_async_main(async fn() { loop_main() })
}
