///|
async test "RosGraph forgets endpoints without breaking GUID pairing" {
  let local_prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let prefix_a = @core.GuidPrefix::from_array([
    1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let prefix_b = @core.GuidPrefix::from_array([
    2, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let vendor_id = @core.VendorId::new(1, 15)
  let socket = @wire.Udp::bind(@wire.udp_ipv4_addr(0x7F000001U, 0)).unwrap()
  defer socket.close()
  let locator = socket.local_unicast_locator().unwrap()
  let graph_publication_id = @core.EntityId::new(b"gph", 0xC2).unwrap()
  let graph_subscription_id = @core.EntityId::new(b"gph", 0xC7).unwrap()

  let subscription_a_guid = @core.Guid::new(
    prefix_a,
    @core.EntityId::new(b"sub", 0xC7).unwrap(),
  )
  let subscription_a = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    subscription_a_guid,
  ).unwrap()
  subscription_a.add_unicast_locator(locator)
  let publisher_a = ReliableRosDiscoveryPublisher::new_for_subscription({
    socket,
    guid_prefix: local_prefix,
    vendor_id,
    writer_id: graph_publication_id,
    subscription: subscription_a,
    first_sequence_number: 3L,
  }).unwrap()

  let subscription_b_guid = @core.Guid::new(
    prefix_b,
    @core.EntityId::new(b"sub", 0xC7).unwrap(),
  )
  let subscription_b = @ros_types.ros_discovery_info_to_sedp(
    Subscription,
    subscription_b_guid,
  ).unwrap()
  subscription_b.add_unicast_locator(locator)
  let publisher_b = ReliableRosDiscoveryPublisher::new_for_subscription({
    socket,
    guid_prefix: local_prefix,
    vendor_id,
    writer_id: graph_publication_id,
    subscription: subscription_b,
    first_sequence_number: 7L,
  }).unwrap()

  let publication_a_guid = @core.Guid::new(
    prefix_a,
    @core.EntityId::new(b"pub", 0xC2).unwrap(),
  )
  let publication_a = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    publication_a_guid,
  ).unwrap()
  publication_a.add_unicast_locator(locator)
  let reader_a = ReliableRosDiscoverySubscription::new_for_publication({
    socket,
    guid_prefix: local_prefix,
    vendor_id,
    reader_id: graph_subscription_id,
    publication: publication_a,
  }).unwrap()

  let publication_b_guid = @core.Guid::new(
    prefix_b,
    @core.EntityId::new(b"pub", 0xC2).unwrap(),
  )
  let publication_b = @ros_types.ros_discovery_info_to_sedp(
    Publication,
    publication_b_guid,
  ).unwrap()
  publication_b.add_unicast_locator(locator)
  let reader_b = ReliableRosDiscoverySubscription::new_for_publication({
    socket,
    guid_prefix: local_prefix,
    vendor_id,
    reader_id: graph_subscription_id,
    publication: publication_b,
  }).unwrap()

  let graph = RosGraph::new()
  graph.graph_publishers.push({
    guid: subscription_a_guid,
    publisher: publisher_a,
  })
  graph.graph_publishers.push({
    guid: subscription_b_guid,
    publisher: publisher_b,
  })
  graph.graph_subscriptions.push({
    guid: publication_a_guid,
    subscription: reader_a,
  })
  graph.graph_subscriptions.push({
    guid: publication_b_guid,
    subscription: reader_b,
  })

  graph.forget_endpoint(Publication, publication_a_guid)
  assert_eq(graph.graph_subscriptions.length(), 1)
  assert_eq(graph.graph_subscriptions[0].guid, publication_b_guid)
  assert_eq(graph.graph_publishers.length(), 2)

  graph.forget_endpoint(Subscription, subscription_b_guid)
  assert_eq(graph.graph_publishers.length(), 1)
  assert_eq(graph.graph_publishers[0].guid, subscription_a_guid)
  assert_eq(graph.graph_publishers[0].publisher.next_sequence_number(), 3L)

  graph.forget_participant(prefix_a)
  assert_eq(graph.graph_publishers.length(), 0)
  assert_eq(graph.graph_subscriptions.length(), 1)
  assert_eq(graph.graph_subscriptions[0].guid, publication_b_guid)
}
