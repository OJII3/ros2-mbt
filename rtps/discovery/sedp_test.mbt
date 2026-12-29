///|
fn sedp_test_guid(kind : Byte) -> Result[@core.Guid, @errors.RosError] {
  match @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Err(message) => Err(message)
    Ok(prefix) =>
      match @core.EntityId::new(b"abc", kind) {
        Err(message) => Err(message)
        Ok(entity_id) => Ok(@core.Guid::new(prefix, entity_id))
      }
  }
}

///|
fn sedp_test_string_be(value : String) -> Bytes {
  let encoded = @utf8.encode(value)
  let bytes : Array[Byte] = []
  parameter_test_append_u32_be(
    bytes,
    (encoded.length() + 1).reinterpret_as_uint(),
  )
  for byte in encoded {
    bytes.push(byte)
  }
  bytes.push(0)
  Bytes::from_array(bytes)
}

///|
fn sedp_test_octet_sequence_be(value : Bytes) -> Bytes {
  let bytes : Array[Byte] = []
  parameter_test_append_u32_be(bytes, value.length().reinterpret_as_uint())
  for byte in value {
    bytes.push(byte)
  }
  Bytes::from_array(bytes)
}

///|
fn sedp_test_deadline_endpoint(
  kind : @discovery.SedpEndpointKind,
  deadline : (Int32, UInt32)?,
) -> @discovery.SedpEndpointData {
  let endpoint = match kind {
    Publication =>
      @discovery.SedpEndpointData::new(
        Publication,
        sedp_test_guid(0xC2).unwrap(),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap()
    Subscription =>
      @discovery.SedpEndpointData::new(
        Subscription,
        sedp_test_guid(0xC7).unwrap(),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap()
  }
  match deadline {
    Some((seconds, nanoseconds)) =>
      endpoint.add_parameter(@discovery.qos_deadline(seconds, nanoseconds))
    None => ()
  }
  endpoint
}

///|
fn sedp_test_liveliness_endpoint(
  kind : @discovery.SedpEndpointKind,
  lease : (Int32, UInt32)?,
) -> @discovery.SedpEndpointData {
  let endpoint = match kind {
    Publication =>
      @discovery.SedpEndpointData::new(
        Publication,
        sedp_test_guid(0xC2).unwrap(),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap()
    Subscription =>
      @discovery.SedpEndpointData::new(
        Subscription,
        sedp_test_guid(0xC7).unwrap(),
        "rt/chatter",
        "std_msgs::msg::dds_::String_",
      ).unwrap()
  }
  match lease {
    Some((seconds, nanoseconds)) =>
      endpoint.add_parameter(
        @discovery.qos_liveliness(
          @discovery.LIVELINESS_AUTOMATIC,
          seconds,
          nanoseconds,
        ),
      )
    None => ()
  }
  endpoint
}

///|
test "SEDP endpoint data round trips required fields and locators" {
  let endpoint_guid = match sedp_test_guid(0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let participant_guid = match sedp_test_guid(0xC1) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let locator = match @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7410) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @discovery.SedpEndpointData::new(
      Publication,
      endpoint_guid,
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value.with_participant_guid(participant_guid)
    Err(message) => fail(message.to_string())
  }
  endpoint.add_unicast_locator(locator)
  endpoint.add_parameter(
    @core.Parameter::new(
      @core.PID_RELIABILITY,
      b"\x02\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    ),
  )
  endpoint.add_parameter(
    @discovery.qos_user_data(b"typehash=RIHS01_000102;\x00"),
  )
  let encoded = match endpoint.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let encoded_parameters = match @core.ParameterList::from_cdr_bytes(encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut key_hash_found = false
  let mut type_max_size_found = false
  let mut user_data_found = false
  for parameter in encoded_parameters.values() {
    if parameter.id() == @core.PID_KEY_HASH {
      key_hash_found = true
      assert_eq(parameter.value(), endpoint_guid.to_bytes())
    }
    if parameter.id() == @core.PID_TYPE_MAX_SIZE_SERIALIZED {
      type_max_size_found = true
      assert_eq(parameter.value(), b"\x00\x00\x00\x00")
    }
    if parameter.id() == @core.PID_USER_DATA {
      user_data_found = true
      assert_eq(
        parameter.value(),
        b"\x18\x00\x00\x00typehash=RIHS01_000102;\x00",
      )
    }
  }
  assert_true(key_hash_found)
  assert_true(type_max_size_found)
  assert_true(user_data_found)
  let decoded = match
    @discovery.SedpEndpointData::from_cdr_bytes(Publication, encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded.endpoint_guid(), endpoint_guid)
  assert_eq(decoded.participant_guid(), participant_guid)
  assert_eq(decoded.topic_name(), "rt/chatter")
  assert_eq(decoded.type_name(), "std_msgs::msg::dds_::String_")
  assert_eq(decoded.kind(), Publication)
  let decoded_user_data = decoded.extra_parameters()
  let mut decoded_user_data_found = false
  for parameter in decoded_user_data {
    if parameter.id() == @core.PID_USER_DATA {
      decoded_user_data_found = true
      assert_eq(parameter.value(), b"typehash=RIHS01_000102;\x00")
    }
  }
  assert_true(decoded_user_data_found)
  assert_eq(decoded.type_hash(), Ok(Some("RIHS01_000102")))
  let reencoded = match decoded.to_cdr_bytes() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(reencoded, encoded)
  let vendor_encoded = match
    endpoint.to_cdr_bytes(vendor_id=@core.VendorId::new(1, 15)) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let vendor_parameters = match
    @core.ParameterList::from_cdr_bytes(vendor_encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut protocol_found = false
  let mut vendor_found = false
  for parameter in vendor_parameters.values() {
    if parameter.id() == @core.PID_PROTOCOL_VERSION {
      protocol_found = true
      assert_eq(parameter.value(), b"\x02\x03\x00\x00")
    }
    if parameter.id() == @core.PID_VENDOR_ID {
      vendor_found = true
      assert_eq(parameter.value(), b"\x01\x0F\x00\x00")
    }
  }
  assert_true(protocol_found)
  assert_true(vendor_found)
  let reader_id = match @core.EntityId::new(b"rdr", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"wrt", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let data = match endpoint.to_data_submessage(reader_id, writer_id, 1L) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let parsed = match
    @discovery.SedpEndpointData::from_data_submessage(Publication, data) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(parsed.topic_name(), endpoint.topic_name())
  let message = match
    endpoint.to_message(@core.VendorId::new(1, 15), reader_id, writer_id, 1L) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(message.submessages().length(), 1)
}

///|
test "SEDP decodes PL_CDR_BE endpoint fields and QoS" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let participant_guid = sedp_test_guid(0xC1).unwrap()
  let locator = @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7410U).unwrap()
  let payload : Array[Byte] = [0, 2, 0, 0]
  parameter_test_append_be_parameter(
    payload,
    @core.PID_ENDPOINT_GUID,
    endpoint_guid.to_bytes(),
  )
  parameter_test_append_be_parameter(
    payload,
    @core.PID_PARTICIPANT_GUID,
    participant_guid.to_bytes(),
  )
  parameter_test_append_be_parameter(
    payload,
    @core.PID_TOPIC_NAME,
    sedp_test_string_be("rt/chatter"),
  )
  parameter_test_append_be_parameter(
    payload,
    @core.PID_TYPE_NAME,
    sedp_test_string_be("example::Type"),
  )
  let locator_value : Array[Byte] = []
  parameter_test_append_u32_be(
    locator_value,
    locator.kind().reinterpret_as_uint(),
  )
  parameter_test_append_u32_be(locator_value, locator.port())
  for byte in locator.address() {
    locator_value.push(byte)
  }
  parameter_test_append_be_parameter(
    payload,
    @core.PID_UNICAST_LOCATOR,
    Bytes::from_array(locator_value),
  )
  let reliability : Array[Byte] = []
  parameter_test_append_u32_be(reliability, @discovery.RELIABILITY_RELIABLE)
  parameter_test_append_u32_be(reliability, 0U)
  parameter_test_append_u32_be(reliability, 0U)
  parameter_test_append_be_parameter(
    payload,
    @core.PID_RELIABILITY,
    Bytes::from_array(reliability),
  )
  parameter_test_append_be_parameter(
    payload,
    @core.PID_DATA_REPRESENTATION,
    b"\x00\x00\x00\x01\x00\x00",
  )
  parameter_test_append_be_parameter(
    payload,
    @core.PID_USER_DATA,
    sedp_test_octet_sequence_be(b"typehash=RIHS01_test;"),
  )
  parameter_test_append_be_parameter(payload, @core.PID_SENTINEL, b"")

  let serialized_payload = Bytes::from_array(payload)
  let decoded = @discovery.SedpEndpointData::from_cdr_bytes(
    Publication,
    serialized_payload,
  ).unwrap()
  assert_eq(decoded.endpoint_guid(), endpoint_guid)
  assert_eq(decoded.participant_guid(), participant_guid)
  assert_eq(decoded.topic_name(), "rt/chatter")
  assert_eq(decoded.type_name(), "example::Type")
  assert_eq(decoded.unicast_locators(), [locator])
  assert_eq(decoded.type_hash(), Ok(Some("RIHS01_test")))
  let qos = decoded.qos().unwrap()
  assert_eq(qos.reliability(), @discovery.RELIABILITY_RELIABLE)
  assert_eq(qos.data_representation(), [@discovery.DATA_REPRESENTATION_XCDR1])
  let data = @core.DataSubmessage::new(
    @core.EntityId::new(b"rdr", @discovery.ENTITYID_SEDP_PUBLICATIONS_READER).unwrap(),
    @core.EntityId::new(b"wrt", @discovery.ENTITYID_SEDP_PUBLICATIONS_WRITER).unwrap(),
    1L,
    serialized_payload.exact_view(),
  )
  assert_eq(
    @discovery.SedpEndpointData::from_data_submessage(Publication, data)
    .unwrap()
    .topic_name(),
    "rt/chatter",
  )
}

///|
test "SEDP extracts an endpoint GUID from key-only data" {
  let prefix = @core.GuidPrefix::from_array([
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  let endpoint_id = @core.EntityId::new(b"pub", 0x02).unwrap()
  let endpoint_guid = @core.Guid::new(prefix, endpoint_id)
  let reader_id = @core.EntityId::new(b"rea", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wri", 0xC2).unwrap()
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    2L,
    b"".exact_view(),
  ).with_key(endpoint_guid.to_bytes().exact_view())
  assert_eq(
    @discovery.SedpEndpointData::endpoint_guid_from_key_data(data).unwrap(),
    endpoint_guid,
  )
}

///|
test "SEDP builds an endpoint dispose DATA sample" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let reader_id = @core.EntityId::new(b"rea", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wri", 0xC2).unwrap()
  let data = endpoint.to_dispose_data_submessage(reader_id, writer_id, 4L)
  assert_true((data.flags() & @core.DATA_FLAG_KEY) != 0x00)
  assert_eq(
    data.status_info(),
    Ok(Some(@core.STATUS_INFO_DISPOSED | @core.STATUS_INFO_UNREGISTERED)),
  )
  assert_eq(
    @discovery.SedpEndpointData::endpoint_guid_from_key_data(data).unwrap(),
    endpoint_guid,
  )
}

///|
test "SEDP endpoint type hash is optional and validates malformed typehash entries" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  assert_eq(endpoint.type_hash(), Ok(None))
  endpoint.add_parameter(@discovery.qos_user_data(b"typehash="))
  assert_true(endpoint.type_hash() is Err(_))

  let non_utf8_value = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  non_utf8_value.add_parameter(@discovery.qos_user_data(b"typehash=\xFF;"))
  assert_true(non_utf8_value.type_hash() is Err(_))

  let extra_equals = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  extra_equals.add_parameter(@discovery.qos_user_data(b"typehash=RIHS01_a=b;"))
  assert_true(extra_equals.type_hash() is Err(_))
}

///|
test "SEDP endpoint type hash ignores unrelated non-UTF-8 user data" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  endpoint.add_parameter(@discovery.qos_user_data(Bytes::from_array([0xFF])))
  assert_eq(endpoint.type_hash(), Ok(None))

  let mixed = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  mixed.add_parameter(
    @discovery.qos_user_data(b"foo=\xFF;typehash=RIHS01_abc;"),
  )
  assert_eq(mixed.type_hash(), Ok(Some("RIHS01_abc")))
}

///|
test "SEDP endpoint service type hash parses independent USER_DATA entries" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  assert_eq(endpoint.service_type_hash(), Ok(None))
  endpoint.add_parameter(
    @discovery.qos_user_data(
      b"typehash=RIHS01_endpoint;sertypehash=RIHS01_service;",
    ),
  )
  assert_eq(endpoint.type_hash(), Ok(Some("RIHS01_endpoint")))
  assert_eq(endpoint.service_type_hash(), Ok(Some("RIHS01_service")))
}

///|
test "SEDP endpoint service type hash validates malformed entries independently" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let missing_value = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  missing_value.add_parameter(@discovery.qos_user_data(b"sertypehash="))
  assert_true(missing_value.service_type_hash() is Err(_))
  assert_eq(missing_value.type_hash(), Ok(None))

  let non_utf8_value = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  non_utf8_value.add_parameter(@discovery.qos_user_data(b"sertypehash=\xFF;"))
  assert_true(non_utf8_value.service_type_hash() is Err(_))

  let extra_equals = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  extra_equals.add_parameter(
    @discovery.qos_user_data(b"sertypehash=RIHS01_a=b;"),
  )
  assert_true(extra_equals.service_type_hash() is Err(_))

  let malformed_typehash = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  malformed_typehash.add_parameter(@discovery.qos_user_data(b"typehash="))
  assert_eq(malformed_typehash.service_type_hash(), Ok(None))
  assert_true(malformed_typehash.type_hash() is Err(_))
}

///|
test "SEDP endpoint service type hash ignores unrelated non-UTF-8 user data" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let unrelated = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  unrelated.add_parameter(@discovery.qos_user_data(Bytes::from_array([0xFF])))
  assert_eq(unrelated.service_type_hash(), Ok(None))

  let mixed = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  mixed.add_parameter(
    @discovery.qos_user_data(b"foo=\xFF;sertypehash=RIHS01_abc;"),
  )
  assert_eq(mixed.service_type_hash(), Ok(Some("RIHS01_abc")))

  let similar_key = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  similar_key.add_parameter(
    @discovery.qos_user_data(b"sertypehashx=RIHS01_abc;"),
  )
  assert_eq(similar_key.service_type_hash(), Ok(None))
}

///|
test "SEDP parser rejects missing required fields" {
  let parameters = @core.ParameterList::new()
  parameters.add(
    @core.Parameter::new(@core.PID_TOPIC_NAME, b"\x01\x00\x00\x00\x00"),
  )
  assert_true(
    @discovery.SedpEndpointData::from_parameter_list(Subscription, parameters)
    is Err(_),
  )
}

///|
test "SEDP resolves predefined builtin writer entity IDs" {
  let publication_writer = match @core.EntityId::new(b"\x00\x00\x03", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let subscription_writer = match @core.EntityId::new(b"\x00\x00\x04", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let unknown_writer = match @core.EntityId::new(b"\x00\x00\x05", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(
    @discovery.SedpEndpointKind::from_builtin_writer_id(publication_writer),
    Ok(Publication),
  )
  assert_eq(
    @discovery.SedpEndpointKind::from_builtin_writer_id(subscription_writer),
    Ok(Subscription),
  )
  assert_true(
    @discovery.SedpEndpointKind::from_builtin_writer_id(unknown_writer)
    is Err(_),
  )
}

///|
test "SEDP resolves builtin reader and writer IDs by endpoint kind" {
  let publication_reader = @discovery.SedpEndpointKind::Publication.builtin_reader_id()
  let publication_writer = @discovery.SedpEndpointKind::Publication.builtin_writer_id()
  let subscription_reader = @discovery.SedpEndpointKind::Subscription.builtin_reader_id()
  let subscription_writer = @discovery.SedpEndpointKind::Subscription.builtin_writer_id()
  assert_eq(publication_reader.key(), b"\x00\x00\x03")
  assert_eq(publication_reader.kind(), 0xC7)
  assert_eq(publication_writer.key(), b"\x00\x00\x03")
  assert_eq(publication_writer.kind(), 0xC2)
  assert_eq(subscription_reader.key(), b"\x00\x00\x04")
  assert_eq(subscription_reader.kind(), 0xC7)
  assert_eq(subscription_writer.key(), b"\x00\x00\x04")
  assert_eq(subscription_writer.kind(), 0xC2)
}

///|
test "SEDP reads basic QoS and checks offered compatibility" {
  let prefix = match
    @core.GuidPrefix::from_array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let writer_id = match @core.EntityId::new(b"pub", 0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let reader_id = match @core.EntityId::new(b"sub", 0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let publication = match
    @discovery.SedpEndpointData::new(
      Publication,
      @core.Guid::new(prefix, writer_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  publication.add_parameter(
    @discovery.qos_reliability(@discovery.RELIABILITY_RELIABLE, 0, 0),
  )
  publication.add_parameter(
    @discovery.qos_durability(@discovery.DURABILITY_TRANSIENT_LOCAL),
  )
  publication.add_parameter(
    @discovery.qos_history(@discovery.HISTORY_KEEP_LAST, 1),
  )
  let subscription = match
    @discovery.SedpEndpointData::new(
      Subscription,
      @core.Guid::new(prefix, reader_id),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  subscription.add_parameter(
    @discovery.qos_reliability(@discovery.RELIABILITY_BEST_EFFORT, 0, 0),
  )
  subscription.add_parameter(
    @discovery.qos_durability(@discovery.DURABILITY_VOLATILE),
  )
  subscription.add_parameter(
    @discovery.qos_history(@discovery.HISTORY_KEEP_LAST, 1),
  )
  let qos = match publication.qos() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(qos.reliability(), @discovery.RELIABILITY_RELIABLE)
  assert_eq(qos.durability(), @discovery.DURABILITY_TRANSIENT_LOCAL)
  assert_true(
    match publication.qos_compatible_with(subscription) {
      Ok(value) => value
      Err(message) => fail(message.to_string())
    },
  )
  assert_true(subscription.qos_compatible_with(publication) is Err(_))
}

///|
test "SEDP matches deadline and liveliness offered/requested QoS" {
  let publication = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_parameter(@discovery.qos_deadline(1, 0U))
  publication.add_parameter(
    @discovery.qos_liveliness(
      @discovery.LIVELINESS_MANUAL_BY_PARTICIPANT,
      3,
      0U,
    ),
  )

  let compatible_subscription = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  compatible_subscription.add_parameter(@discovery.qos_deadline(2, 0U))
  compatible_subscription.add_parameter(
    @discovery.qos_liveliness(@discovery.LIVELINESS_AUTOMATIC, 4, 0U),
  )
  assert_true(publication.qos_compatible_with(compatible_subscription).unwrap())

  let deadline_too_strict = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  deadline_too_strict.add_parameter(@discovery.qos_deadline(0, 500_000_000U))
  deadline_too_strict.add_parameter(
    @discovery.qos_liveliness(@discovery.LIVELINESS_AUTOMATIC, 4, 0U),
  )
  assert_false(publication.qos_compatible_with(deadline_too_strict).unwrap())

  let liveliness_too_strict = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  liveliness_too_strict.add_parameter(@discovery.qos_deadline(2, 0U))
  liveliness_too_strict.add_parameter(
    @discovery.qos_liveliness(@discovery.LIVELINESS_MANUAL_BY_TOPIC, 4, 0U),
  )
  assert_false(publication.qos_compatible_with(liveliness_too_strict).unwrap())

  let lease_too_strict = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  lease_too_strict.add_parameter(@discovery.qos_deadline(2, 0U))
  lease_too_strict.add_parameter(
    @discovery.qos_liveliness(@discovery.LIVELINESS_AUTOMATIC, 2, 0U),
  )
  assert_false(publication.qos_compatible_with(lease_too_strict).unwrap())
}

///|
test "SEDP deadline parameters follow the three-state offered/requested rule" {
  let unspecified_publication = sedp_test_deadline_endpoint(
    Publication,
    Some((0, 0U)),
  )
  let unspecified_subscription = sedp_test_deadline_endpoint(
    Subscription,
    Some((0, 0U)),
  )
  let infinite_publication = sedp_test_deadline_endpoint(Publication, None)
  let infinite_subscription = sedp_test_deadline_endpoint(Subscription, None)
  let finite_publication = sedp_test_deadline_endpoint(
    Publication,
    Some((2, 0U)),
  )
  let finite_subscription = sedp_test_deadline_endpoint(
    Subscription,
    Some((2, 0U)),
  )

  assert_false(
    unspecified_publication.qos_compatible_with(infinite_subscription).unwrap(),
  )

  assert_true(
    infinite_publication.qos_compatible_with(unspecified_subscription).unwrap(),
  )
  assert_true(
    unspecified_publication
    .qos_compatible_with(unspecified_subscription)
    .unwrap(),
  )
  assert_true(
    finite_publication.qos_compatible_with(unspecified_subscription).unwrap(),
  )

  assert_false(
    unspecified_publication.qos_compatible_with(finite_subscription).unwrap(),
  )
}

///|
test "SEDP liveliness lease parameters follow the three-state offered/requested rule" {
  let unspecified_publication = sedp_test_liveliness_endpoint(
    Publication,
    Some((0, 0U)),
  )
  let unspecified_subscription = sedp_test_liveliness_endpoint(
    Subscription,
    Some((0, 0U)),
  )
  let infinite_publication = sedp_test_liveliness_endpoint(Publication, None)
  let infinite_subscription = sedp_test_liveliness_endpoint(Subscription, None)
  let one_second_publication = sedp_test_liveliness_endpoint(
    Publication,
    Some((1, 0U)),
  )
  let one_second_subscription = sedp_test_liveliness_endpoint(
    Subscription,
    Some((1, 0U)),
  )
  let two_seconds_publication = sedp_test_liveliness_endpoint(
    Publication,
    Some((2, 0U)),
  )
  let two_seconds_subscription = sedp_test_liveliness_endpoint(
    Subscription,
    Some((2, 0U)),
  )

  assert_false(
    unspecified_publication.qos_compatible_with(infinite_subscription).unwrap(),
  )
  assert_false(
    unspecified_publication
    .qos_compatible_with(two_seconds_subscription)
    .unwrap(),
  )

  assert_true(
    infinite_publication.qos_compatible_with(unspecified_subscription).unwrap(),
  )
  assert_true(
    one_second_publication
    .qos_compatible_with(unspecified_subscription)
    .unwrap(),
  )
  assert_true(
    unspecified_publication
    .qos_compatible_with(unspecified_subscription)
    .unwrap(),
  )

  assert_true(
    one_second_publication
    .qos_compatible_with(two_seconds_subscription)
    .unwrap(),
  )
  assert_false(
    two_seconds_publication
    .qos_compatible_with(one_second_subscription)
    .unwrap(),
  )
  assert_false(
    infinite_publication.qos_compatible_with(two_seconds_subscription).unwrap(),
  )
  assert_true(
    one_second_publication.qos_compatible_with(infinite_subscription).unwrap(),
  )
  assert_true(
    infinite_publication.qos_compatible_with(infinite_subscription).unwrap(),
  )
}

///|
test "SEDP rejects malformed deadline and liveliness QoS" {
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  endpoint.add_parameter(
    @core.Parameter::new(@core.PID_DEADLINE, b"\x00\x00\x00\x00"),
  )
  assert_true(endpoint.qos() is Err(_))

  let liveliness_endpoint = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  liveliness_endpoint.add_parameter(
    @core.Parameter::new(
      @core.PID_LIVELINESS,
      b"\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    ),
  )
  assert_true(liveliness_endpoint.qos() is Err(_))
}

///|
test "SEDP rejects invalid reliability, durability, and history QoS" {
  let invalid_parameters = [
    @discovery.qos_reliability(0U, 0, 0),
    @core.Parameter::new(@core.PID_RELIABILITY, b"\x02\x00\x00\x00"),
    @discovery.qos_durability(4U),
    @discovery.qos_history(2U, 1),
    @discovery.qos_history(@discovery.HISTORY_KEEP_LAST, 0),
  ]
  for parameter in invalid_parameters {
    let endpoint = @discovery.SedpEndpointData::new(
      Publication,
      sedp_test_guid(0xC2).unwrap(),
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ).unwrap()
    endpoint.add_parameter(parameter)
    assert_true(endpoint.qos() is Err(_))
  }
}

///|
test "SEDP omitted reliability defaults depend on endpoint kind" {
  let publication = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rr/add_two_intsReply",
    "example_interfaces::srv::dds_::AddTwoInts_Response_",
  ).unwrap()
  publication.add_parameter(
    @discovery.qos_durability(@discovery.DURABILITY_VOLATILE),
  )
  assert_eq(
    publication.qos().unwrap().reliability(),
    @discovery.RELIABILITY_RELIABLE,
  )

  let subscription = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rq/add_two_intsRequest",
    "example_interfaces::srv::dds_::AddTwoInts_Request_",
  ).unwrap()
  subscription.add_parameter(
    @discovery.qos_durability(@discovery.DURABILITY_VOLATILE),
  )
  assert_eq(
    subscription.qos().unwrap().reliability(),
    @discovery.RELIABILITY_BEST_EFFORT,
  )
}

///|
test "SEDP matches endpoints only when data representations overlap" {
  let publication = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  publication.add_parameter(
    @discovery.qos_data_representation([@discovery.DATA_REPRESENTATION_XCDR2]),
  )
  let subscription_xcdr2 = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription_xcdr2.add_parameter(
    @discovery.qos_data_representation([@discovery.DATA_REPRESENTATION_XCDR2]),
  )
  assert_true(publication.qos_compatible_with(subscription_xcdr2).unwrap())

  let subscription_xcdr1 = @discovery.SedpEndpointData::new(
    Subscription,
    sedp_test_guid(0xC7).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  subscription_xcdr1.add_parameter(
    @discovery.qos_data_representation([@discovery.DATA_REPRESENTATION_XCDR1]),
  )
  assert_false(publication.qos_compatible_with(subscription_xcdr1).unwrap())
}

///|
test "SEDP rejects malformed data representation sequences" {
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  endpoint.add_parameter(
    @core.Parameter::new(
      @core.PID_DATA_REPRESENTATION,
      b"\x02\x00\x00\x00\x00\x00",
    ),
  )
  assert_true(endpoint.qos() is Err(_))
}

///|
test "SEDP rejects overflowing variable-length fields" {
  let oversized_length = b"\xFC\xFF\xFF\x7F"
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  endpoint.add_parameter(
    @core.Parameter::new(@core.PID_DATA_REPRESENTATION, oversized_length),
  )
  assert_true(endpoint.qos() is Err(_))

  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    sedp_test_guid(0xC2).unwrap(),
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let parameters = endpoint.to_parameter_list().unwrap()
  parameters.add(@core.Parameter::new(@core.PID_USER_DATA, oversized_length))
  assert_true(
    @discovery.SedpEndpointData::from_parameter_list(Publication, parameters)
    is Err(_),
  )

  let parameters = @core.ParameterList::new()
  parameters.add(
    @core.Parameter::new(
      @core.PID_ENDPOINT_GUID,
      sedp_test_guid(0xC2).unwrap().to_bytes(),
    ),
  )
  parameters.add(@core.Parameter::new(@core.PID_TOPIC_NAME, oversized_length))
  assert_true(
    @discovery.SedpEndpointData::from_parameter_list(Publication, parameters)
    is Err(_),
  )
}

///|
test "SEDP subscription advertises that it does not expect inline QoS" {
  let endpoint_guid = match sedp_test_guid(0xC7) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @discovery.SedpEndpointData::new(
      Subscription,
      endpoint_guid,
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let parameters = match endpoint.to_parameter_list() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut expects_inline_qos_found = false
  for parameter in parameters.values() {
    if parameter.id() == @core.PID_EXPECTS_INLINE_QOS {
      expects_inline_qos_found = true
      assert_eq(parameter.value(), b"\x00\x00\x00\x00")
    }
  }
  assert_true(expects_inline_qos_found)
}

///|
test "SEDP does not duplicate direction-specific standard parameters" {
  let endpoint_guid = match sedp_test_guid(0xC2) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let endpoint = match
    @discovery.SedpEndpointData::new(
      Publication,
      endpoint_guid,
      "rt/chatter",
      "std_msgs::msg::dds_::String_",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  endpoint.add_parameter(@discovery.qos_type_max_size_serialized(1024))
  let parameters = match endpoint.to_parameter_list() {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let mut count = 0
  for parameter in parameters.values() {
    if parameter.id() == @core.PID_TYPE_MAX_SIZE_SERIALIZED {
      count += 1
      assert_eq(parameter.value(), b"\x00\x04\x00\x00")
    }
  }
  assert_eq(count, 1)
}

///|
test "SEDP DATA accepts an unencapsulated ParameterList" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let encoded = endpoint.to_cdr_bytes().unwrap()
  let reader_id = @core.EntityId::new(b"rdr", 0xC7).unwrap()
  let writer_id = @core.EntityId::new(b"wrt", 0xC2).unwrap()
  let data = @core.DataSubmessage::new(
    reader_id,
    writer_id,
    1L,
    encoded[4:].to_owned().exact_view(),
  )
  let decoded = @discovery.SedpEndpointData::from_data_submessage(
    Publication,
    data,
  ).unwrap()
  assert_eq(decoded.endpoint_guid(), endpoint_guid)
  assert_eq(decoded.topic_name(), "rt/chatter")
}

///|
test "SEDP array getters return snapshots" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let locator = @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 9000).unwrap()
  endpoint.add_unicast_locator(locator)
  endpoint.add_multicast_locator(locator)
  endpoint.add_parameter(
    @core.Parameter::new(@core.PID_DOMAIN_ID, b"\x00\x00\x00\x00"),
  )
  let unicast = endpoint.unicast_locators()
  unicast.clear()
  assert_eq(endpoint.unicast_locators().length(), 1)
  let multicast = endpoint.multicast_locators()
  multicast.clear()
  assert_eq(endpoint.multicast_locators().length(), 1)
  let parameters = endpoint.extra_parameters()
  parameters.clear()
  assert_eq(endpoint.extra_parameters().length(), 1)

  let qos = @discovery.SedpQos::new(
    @discovery.RELIABILITY_RELIABLE,
    @discovery.DURABILITY_VOLATILE,
    @discovery.HISTORY_KEEP_LAST,
    10,
  )
  let representations = qos.data_representation()
  representations.clear()
  assert_eq(qos.data_representation().length(), 1)
}

///|
test "SEDP parses PID_LIFESPAN and rejects malformed lifespan" {
  let endpoint_guid = sedp_test_guid(0xC2).unwrap()
  let endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  let default_qos = endpoint.qos().unwrap()
  assert_eq(default_qos.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(default_qos.lifespan_fraction(), 0xFFFFFFFFU)

  let infinite_endpoint = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  infinite_endpoint.add_parameter(
    @discovery.qos_lifespan(0x7FFFFFFF, 0xFFFFFFFFU),
  )
  let infinite_qos = infinite_endpoint.qos().unwrap()
  assert_eq(infinite_qos.lifespan_seconds(), 0x7FFFFFFF)
  assert_eq(infinite_qos.lifespan_fraction(), 0xFFFFFFFFU)
  assert_eq(
    infinite_qos.lifespan_parameter().value(),
    b"\xFF\xFF\xFF\x7F\xFF\xFF\xFF\xFF",
  )

  endpoint.add_parameter(@discovery.qos_lifespan(3, 500_000_000U))
  let qos = endpoint.qos().unwrap()
  assert_eq(qos.lifespan_seconds(), 3)
  assert_eq(qos.lifespan_fraction(), 0x80000000U)
  assert_eq(
    qos.lifespan_parameter().value(),
    b"\x03\x00\x00\x00\x00\x00\x00\x80",
  )

  let decoded = @discovery.SedpEndpointData::from_parameter_list(
    Publication,
    endpoint.to_parameter_list().unwrap(),
  ).unwrap()
  let decoded_qos = decoded.qos().unwrap()
  assert_eq(decoded_qos.lifespan_seconds(), 3)
  assert_eq(decoded_qos.lifespan_fraction(), 0x80000000U)

  let truncated = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  truncated.add_parameter(
    @core.Parameter::new(@core.PID_LIFESPAN, b"\x00\x00\x00\x00"),
  )
  assert_true(truncated.qos() is Err(_))

  let negative = @discovery.SedpEndpointData::new(
    Publication,
    endpoint_guid,
    "rt/chatter",
    "std_msgs::msg::dds_::String_",
  ).unwrap()
  negative.add_parameter(
    @core.Parameter::new(
      @core.PID_LIFESPAN,
      b"\xFF\xFF\xFF\xFF\x00\x00\x00\x00",
    ),
  )
  assert_true(negative.qos() is Err(_))
}
