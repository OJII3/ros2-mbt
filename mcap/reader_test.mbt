///|
fn pub_test_string(buffer : Buffer, value : String) -> Unit {
  let bytes = @utf8.encode(value)
  buffer.write_uint_le(bytes.length().reinterpret_as_uint())
  buffer.write_bytesview(bytes)
}

///|
fn pub_test_record(buffer : Buffer, opcode : Byte, payload : Bytes) -> Unit {
  buffer.write_byte(opcode)
  buffer.write_uint64_le(payload.length().reinterpret_as_uint().to_uint64())
  buffer.write_bytesview(payload)
}

///|
fn pub_test_mcap_bytes() -> Bytes {
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  pub_test_string(header, "ros2")
  pub_test_string(header, "")
  pub_test_record(out, 0x01, header.to_bytes())
  pub_test_record(out, 0x0F, b"\x00\x00\x00\x00")
  out.to_bytes()
}

///|
fn pub_test_path(directory : String, name : String) -> String {
  if directory.has_suffix("/") {
    directory + name
  } else {
    directory + "/" + name
  }
}

///|
async fn pub_test_close_cleanup(
  directory : String,
  path : String,
) -> Unit nocancel {
  @fs.remove(path, allow_missing=true)
  @fs.remove(directory, allow_missing=true)
}

///|
async test "public MCAP reader exposes profile and data end records" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap-public")
  let path = pub_test_path(directory, "reader_test.mcap")
  @fs.write_binary(path, pub_test_mcap_bytes())
  defer pub_test_close_cleanup(directory, path)
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  defer handle.close()
  let reader = @mcap.Reader::new(handle).unwrap()
  assert_eq(reader.profile(), "ros2")
  match reader.next_record().unwrap() {
    Some(DataEnd) => ()
    _ => fail("expected DataEnd record")
  }
  assert_true(reader.next_record().unwrap() is None)
}

///|
async test "public MCAP reader reports truncated and invalid streams" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap-public")
  let invalid_path = pub_test_path(directory, "invalid.mcap")
  let truncated_path = pub_test_path(directory, "truncated.mcap")
  @fs.write_binary(invalid_path, b"not an mcap stream")
  @fs.write_binary(truncated_path, b"\x89MCAP0\r\n\x01\x00\x00")
  defer {
    @fs.remove(invalid_path, allow_missing=true)
    @fs.remove(truncated_path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let invalid_handle = @fs.open(invalid_path, mode=ReadOnly) catch {
    _ => fail("could not open invalid MCAP file")
  }
  let invalid = @mcap.Reader::new(invalid_handle)
  invalid_handle.close()
  guard invalid is Err(error) else { fail("expected invalid MCAP error") }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("magic"))
  assert_true(error.to_string().contains("MCAP"))

  let truncated_handle = @fs.open(truncated_path, mode=ReadOnly) catch {
    _ => fail("could not open truncated MCAP file")
  }
  let truncated = @mcap.Reader::new(truncated_handle)
  truncated_handle.close()
  guard truncated is Err(error) else { fail("expected truncated MCAP error") }
  assert_eq(error.kind(), InvalidData)
  assert_true(error.message().contains("truncated"))
}
