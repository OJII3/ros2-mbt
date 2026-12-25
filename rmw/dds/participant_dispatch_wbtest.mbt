///|
async test "participant dispatcher recovers a dropped graph announcement" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let remote_prefix = @core.GuidPrefix::from_array([
    11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let local_identity = @rtps_discovery.new_ddsi_participant({
    guid_prefix: local_prefix,
    vendor_id,
    domain_id: 0,
    participant_id: 0,
    ip: 0x7F000001U,
    lease_seconds: 60,
  }).unwrap()
  let discovery_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer discovery_socket.close()
  let user_socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer user_socket.close()
  let participant = RosParticipant::from_sockets({
    discovery_socket,
    user_socket,
    participant: local_identity,
    domain_id: 0,
    first_sequence_number: 1L,
  }).unwrap()
  let remote_receiver = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer remote_receiver.close()
  let publication_id = @core.EntityId::new(b"gph", 0x03).unwrap()
  let subscription_id = @core.EntityId::new(b"gph", 0x04).unwrap()
  let local_publication = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    @core.Guid::new(local_prefix, publication_id),
  ).unwrap()
  local_publication.add_unicast_locator(
    user_socket.local_unicast_locator().unwrap(),
  )
  let remote_subscription = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    @core.Guid::new(remote_prefix, subscription_id),
  ).unwrap()
  remote_subscription.add_unicast_locator(
    remote_receiver.local_unicast_locator().unwrap(),
  )
  let remote_reader = ReliableRosDiscoverySubscription::new_for_publication({
    socket: remote_receiver,
    guid_prefix: remote_prefix,
    vendor_id,
    reader_id: subscription_id,
    publication: local_publication,
  }).unwrap()
  let local_writer = ReliableRosDiscoveryPublisher::new_for_subscription({
    socket: user_socket,
    guid_prefix: local_prefix,
    vendor_id,
    writer_id: publication_id,
    subscription: remote_subscription,
    first_sequence_number: 1L,
  }).unwrap()
  participant.ros_graph.graph_publishers.push({
    guid: remote_subscription.endpoint_guid(),
    publisher: local_writer,
  })
  let gid = @ros_types.gid_from_guid(
    @core.Guid::new(local_prefix, publication_id),
  ).unwrap()
  let info = @ros_types.ParticipantEntitiesInfo::new(gid)
  let graph_node = @ros_types.NodeEntitiesInfo::new("/demo", "talker")
  graph_node.add_writer_gid(gid)
  info.add_node(graph_node)
  participant.ros_graph.graph_publishers[0].publisher
  .announce_once(info)
  .unwrap()
  ignore(@wire.receive_rtps_message(remote_receiver).unwrap())
  ignore(@wire.receive_rtps_message(remote_receiver).unwrap())
  participant.send_ros_discovery_heartbeats().unwrap()
  ignore(
    @async.with_timeout(3000, () => remote_reader.receive_heartbeat()).unwrap(),
  )
  ignore(participant.receive_user_message().unwrap())
  let (recovered, _) = @async.with_timeout(3000, () => remote_reader.receive()).unwrap()
  assert_eq(recovered.to_cdr_bytes().unwrap(), info.to_cdr_bytes().unwrap())
}
