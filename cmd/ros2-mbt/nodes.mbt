///|
fn node_names(graph : @transport.RosDiscoveryGraph) -> Array[String] {
  let result : Array[String] = []
  for participant in graph.ros_participants() {
    for node in participant.node_entities_info_seq() {
      let name = if node.node_namespace() == "/" {
        "/" + node.node_name()
      } else {
        node.node_namespace() + "/" + node.node_name()
      }
      if !result.contains(name) {
        result.push(name)
      }
    }
  }
  result.sort_by(fn(left, right) { left.lexical_compare(right) })
  result
}

///|
async fn run_node_list(spin_time_ms : Int32) -> Result[Unit, @errors.RosError] {
  with_cli_session(true, spin_time_ms, true, async fn(cli) {
    @async.pause()
    for name in node_names(cli.participant.graph()) {
      println(name)
    }
    Ok(())
  })
}
