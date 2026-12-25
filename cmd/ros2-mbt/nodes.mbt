///|
fn node_names(graph : @dds_core.RosDiscoveryGraph) -> Array[String] {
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
  with_cli_session(spin_time_ms, async fn(cli) {
    @async.pause()
    for name in node_names(cli.participant.ros_discovery_graph()) {
      println(name)
    }
    Ok(())
  })
}
