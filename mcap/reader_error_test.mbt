///|
fn mcap_error_test_string(buffer : Buffer, value : Bytes) -> Unit {
  buffer.write_uint_le(value.length().reinterpret_as_uint())
  buffer.write_bytesview(value)
}

///|
/// A Header whose profile is not UTF-8 must fail with an `InvalidData` error
/// that keeps the decoding failure as its cause instead of flattening it into
/// the message text.
async test "MCAP reader keeps the decoding error of an invalid UTF-8 header" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-mcap-error")
  let path = directory + "/invalid_utf8.mcap"
  let out = Buffer()
  out.write_bytesview(b"\x89MCAP0\r\n")
  let header = Buffer()
  mcap_error_test_string(header, b"\xFF\xFE")
  mcap_error_test_string(header, b"")
  out.write_byte(0x01)
  out.write_uint64_le(header.length().reinterpret_as_uint().to_uint64())
  out.write_bytesview(header.to_bytes())
  @fs.write_binary(path, out.to_bytes())
  defer {
    @fs.remove(path, allow_missing=true)
    @fs.remove(directory, allow_missing=true)
  }
  let handle = @fs.open(path, mode=ReadOnly) catch {
    _ => fail("could not open test MCAP file")
  }
  let result = @mcap.Reader::new(handle)
  handle.close()
  guard result is Err(error) else {
    fail("expected an invalid UTF-8 profile to fail")
  }
  assert_eq(error.kind(), InvalidData)
  assert_eq(error.message(), "MCAP string is not valid UTF-8")
  assert_true(error.source_error() is Some(_))
  match error.cause() {
    Some(cause) => assert_eq(cause.kind(), InvalidData)
    None => fail("a decoding failure keeps the error it wrapped")
  }
}
