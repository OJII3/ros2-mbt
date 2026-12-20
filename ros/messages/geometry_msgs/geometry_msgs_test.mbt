///|
test "geometry_msgs Twist CDR round trip" {
  let message = @geometry_msgs.Twist::new(
    @geometry_msgs.Vector3::new(1.5, -2.0, 3.25),
    @geometry_msgs.Vector3::new(-4.5, 5.0, 6.75),
  )
  let encoded = message.to_cdr_bytes().unwrap()
  assert_eq(encoded.length(), 52)
  let decoded = match @geometry_msgs.Twist::from_cdr_bytes(encoded) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(decoded, message)
}

///|
test "geometry_msgs covariance getters return snapshots" {
  let message = @geometry_msgs.PoseWithCovariance::default()
  let covariance = message.covariance()
  covariance.clear()
  assert_eq(message.covariance().length(), 36)
  let twist = @geometry_msgs.TwistWithCovariance::default()
  let twist_covariance = twist.covariance()
  twist_covariance.push(1.0)
  assert_eq(twist.covariance().length(), 36)
}

///|
test "geometry_msgs covariance constructors isolate input arrays" {
  let pose_covariance = Array::make(36, 1.0)
  let pose = @geometry_msgs.PoseWithCovariance::new(
    @geometry_msgs.Pose::default(),
    pose_covariance,
  )
  pose_covariance.clear()
  assert_eq(pose.covariance().length(), 36)
  assert_eq(pose.covariance()[0], 1.0)

  let twist_covariance = Array::make(36, 2.0)
  let twist = @geometry_msgs.TwistWithCovariance::new(
    @geometry_msgs.Twist::default(),
    twist_covariance,
  )
  twist_covariance.push(3.0)
  assert_eq(twist.covariance().length(), 36)
  assert_eq(twist.covariance()[0], 2.0)
}
