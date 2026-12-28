///|
/// A bag path that cannot be accessed must fail with an `Io` error that keeps
/// the operating-system error as its cause instead of flattening it into the
/// message text.
async test "bag scan keeps the I/O error of an inaccessible path" {
  let directory = @fs.tmpdir(prefix="ros2-mbt-bag-error")
  @fs.remove(directory, recursive=true)
  match @rosbag.scan_bag(directory) {
    Ok(_) => fail("expected scanning an inaccessible path to fail")
    Err(error) => {
      assert_eq(error.kind(), Io)
      assert_eq(error.message(), "could not access bag path: " + directory)
      assert_true(error.source_error() is Some(_))
      match error.cause() {
        Some(cause) => assert_eq(cause.kind(), Io)
        None => fail("a failed path lookup keeps the error it wrapped")
      }
    }
  }
}
