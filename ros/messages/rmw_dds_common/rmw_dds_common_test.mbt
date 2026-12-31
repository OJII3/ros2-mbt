///|
test "ROS discovery info round trips participant and node entities" {
  let gid = @rmw_dds_common.Gid::new(b"0123456789abcdef")
  let reader_gid = @rmw_dds_common.Gid::new(b"reader-entity-01")
  let writer_gid = @rmw_dds_common.Gid::new(b"writer-entity-01")
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker")
  node.add_reader_gid(reader_gid)
  node.add_writer_gid(writer_gid)
  let participant = @rmw_dds_common.ParticipantEntitiesInfo::new(gid)
  participant.add_node(node)
  let encoded = participant.to_cdr_bytes().unwrap()
  assert_eq(
    encoded, b"\x00\x01\x00\x000123456789abcdef\x01\x00\x00\x00\x06\x00\x00\x00/demo\x00\x00\x00\x07\x00\x00\x00talker\x00\x00\x01\x00\x00\x00reader-entity-01\x01\x00\x00\x00writer-entity-01",
  )
  let decoded = match
    @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes(encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.gid(), gid)
  assert_eq(decoded.node_entities_info_seq().length(), 1)
  let decoded_node = decoded.node_entities_info_seq()[0]
  assert_eq(decoded_node.node_namespace(), "/demo")
  assert_eq(decoded_node.node_name(), "talker")
  assert_eq(decoded_node.reader_gid_seq(), [reader_gid])
  assert_eq(decoded_node.writer_gid_seq(), [writer_gid])
  assert_eq(decoded.to_cdr_bytes().unwrap(), encoded)
}

///|
test "ROS discovery info getters and copies isolate nested arrays" {
  let gid = @rmw_dds_common.Gid::new(b"0123456789abcdef")
  let reader_gid = @rmw_dds_common.Gid::new(b"reader-entity-01")
  let writer_gid = @rmw_dds_common.Gid::new(b"writer-entity-01")
  let node = @rmw_dds_common.NodeEntitiesInfo::new("/demo", "talker")
  node.add_reader_gid(reader_gid)
  node.add_writer_gid(writer_gid)
  let readers = node.reader_gid_seq()
  readers.clear()
  assert_eq(node.reader_gid_seq(), [reader_gid])
  let writers = node.writer_gid_seq()
  writers.push(reader_gid)
  assert_eq(node.writer_gid_seq(), [writer_gid])
  let node_copy = node.copy()
  node_copy.add_reader_gid(writer_gid)
  assert_eq(node.reader_gid_seq(), [reader_gid])

  let participant = @rmw_dds_common.ParticipantEntitiesInfo::new(gid)
  participant.add_node(node)
  let nodes = participant.node_entities_info_seq()
  nodes[0].add_reader_gid(writer_gid)
  nodes.clear()
  assert_eq(participant.node_entities_info_seq().length(), 1)
  assert_eq(participant.node_entities_info_seq()[0].reader_gid_seq(), [
    reader_gid,
  ])
  let participant_copy = participant.copy()
  participant_copy.node_entities_info_seq()[0].add_writer_gid(reader_gid)
  assert_eq(participant.node_entities_info_seq()[0].writer_gid_seq(), [
    writer_gid,
  ])
}

///|
test "ROS discovery info rejects oversized names and GIDs on write" {
  assert_true(@rmw_dds_common.Gid::new(b"short").to_cdr_bytes() is Err(_))
  let oversized = @rmw_dds_common.NodeEntitiesInfo::new(
    String::repeat("x", 257),
    "node",
  )
  assert_true(oversized.to_cdr_bytes() is Err(_))
  assert_eq(
    @rmw_dds_common.NodeEntitiesInfo::type_support().unwrap().type_hash(),
    "RIHS01_8ffef65ee2d088c63b1e8fcd31e800ba9fc8dbe0ee15ca60d1676de5218087a7",
  )
}

///|
test "24-byte legacy GIDs parse without shifting across zero trailing bytes" {
  let first_gid = b"abcdefghijklmnop"
  let second_gid = b"12345678\x00\x00\x00\x00\x00\x00\x00\x00"
  let reserved = Bytes::make(8, 0)
  let writer = @cdr.Writer::new()
  writer.write_string("/demo")
  writer.write_string("talker")
  writer.write_u32(2U)
  writer.write_byte_array(first_gid)
  writer.write_byte_array(reserved)
  writer.write_byte_array(second_gid)
  writer.write_byte_array(reserved)
  writer.write_u32(0U)
  let decoded = @rmw_dds_common.NodeEntitiesInfo::from_cdr_bytes(
    writer.to_bytes().unwrap(),
  ).unwrap()
  assert_eq(decoded.node_namespace(), "/demo")
  assert_eq(decoded.node_name(), "talker")
  assert_eq(decoded.reader_gid_seq().map(fn(gid) { gid.data() }), [
    first_gid, second_gid,
  ])
  assert_eq(decoded.writer_gid_seq(), [])

  let participant_writer = @cdr.Writer::new()
  participant_writer.write_byte_array(b"0123456789abcdef")
  participant_writer.write_byte_array(reserved)
  participant_writer.write_u32(1U)
  participant_writer.write_string("/")
  participant_writer.write_string("node")
  participant_writer.write_u32(1U)
  participant_writer.write_byte_array(b"fedcba9876543210")
  participant_writer.write_byte_array(reserved)
  participant_writer.write_u32(0U)
  let participant = @rmw_dds_common.ParticipantEntitiesInfo::from_cdr_bytes(
    participant_writer.to_bytes().unwrap(),
  ).unwrap()
  assert_eq(participant.gid().data(), b"0123456789abcdef")
  let nodes = participant.node_entities_info_seq()
  assert_eq(nodes.length(), 1)
  assert_eq(nodes[0].reader_gid_seq()[0].data(), b"fedcba9876543210")
}
