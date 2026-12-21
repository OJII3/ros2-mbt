///|
test "sensor_msgs message types CDR round trip" {
  let imu = @sensor_msgs.Imu::default()
  assert_eq(
    @sensor_msgs.Imu::from_cdr_bytes(imu.to_cdr_bytes().unwrap()).unwrap(),
    imu,
  )

  let scan = @sensor_msgs.LaserScan::default()
  assert_eq(
    @sensor_msgs.LaserScan::from_cdr_bytes(scan.to_cdr_bytes().unwrap()).unwrap(),
    scan,
  )

  let image = @sensor_msgs.Image::default()
  assert_eq(
    @sensor_msgs.Image::from_cdr_bytes(image.to_cdr_bytes().unwrap()).unwrap(),
    image,
  )

  let compressed_image = @sensor_msgs.CompressedImage::default()
  assert_eq(
    @sensor_msgs.CompressedImage::from_cdr_bytes(
      compressed_image.to_cdr_bytes().unwrap(),
    ).unwrap(),
    compressed_image,
  )

  let joint_state = @sensor_msgs.JointState::default()
  assert_eq(
    @sensor_msgs.JointState::from_cdr_bytes(joint_state.to_cdr_bytes().unwrap()).unwrap(),
    joint_state,
  )

  let point_field = @sensor_msgs.PointField::default()
  assert_eq(
    @sensor_msgs.PointField::from_cdr_bytes(point_field.to_cdr_bytes().unwrap()).unwrap(),
    point_field,
  )

  let nav_status = @sensor_msgs.NavSatStatus::default()
  assert_eq(
    @sensor_msgs.NavSatStatus::from_cdr_bytes(
      nav_status.to_cdr_bytes().unwrap(),
    ).unwrap(),
    nav_status,
  )

  let roi = @sensor_msgs.RegionOfInterest::default()
  assert_eq(
    @sensor_msgs.RegionOfInterest::from_cdr_bytes(roi.to_cdr_bytes().unwrap()).unwrap(),
    roi,
  )

  let camera_info = @sensor_msgs.CameraInfo::default()
  assert_eq(
    @sensor_msgs.CameraInfo::from_cdr_bytes(camera_info.to_cdr_bytes().unwrap()).unwrap(),
    camera_info,
  )

  let point_cloud = @sensor_msgs.PointCloud2::default()
  assert_eq(
    @sensor_msgs.PointCloud2::from_cdr_bytes(
      point_cloud.to_cdr_bytes().unwrap(),
    ).unwrap(),
    point_cloud,
  )

  let nav_fix = @sensor_msgs.NavSatFix::default()
  assert_eq(
    @sensor_msgs.NavSatFix::from_cdr_bytes(nav_fix.to_cdr_bytes().unwrap()).unwrap(),
    nav_fix,
  )
}

///|
test "sensor_msgs Image round trips a camera-sized payload" {
  let width = 640U
  let height = 480U
  let size = (width * height * 3U).reinterpret_as_int()
  let data = Array::makei(size, fn(index) { (index % 251).to_byte() })
  let image = @sensor_msgs.Image::new(
    @std.Header::default(),
    height,
    width,
    "rgb8",
    0,
    width * 3U,
    data,
  )
  let encoded = image.to_cdr_bytes().unwrap()
  let decoded = @sensor_msgs.Image::from_cdr_bytes(encoded).unwrap()
  assert_eq(decoded.data().length(), size)
  assert_eq(decoded.data_length(), size)
  assert_eq(decoded.data_view().length(), size)
  assert_eq(decoded.data_view()[0], data[0])
  assert_eq(decoded, image)
}

///|
test "sensor_msgs Image round trips a 4K payload" {
  let width = 3840U
  let height = 2160U
  let size = (width * height * 3U).reinterpret_as_int()
  let data = Array::makei(size, fn(index) { (index % 251).to_byte() })
  let image = @sensor_msgs.Image::new(
    @std.Header::default(),
    height,
    width,
    "rgb8",
    0,
    width * 3U,
    data,
  )
  let encoded = image.to_cdr_bytes().unwrap()
  assert_true(encoded.length() > size)
  let decoded = @sensor_msgs.Image::from_cdr_bytes(encoded).unwrap()
  assert_eq(decoded.data().length(), size)
  assert_eq(decoded, image)
}

///|
test "sensor_msgs sequence fields CDR round trip" {
  let laser_scan = @sensor_msgs.LaserScan::new(
    @std.Header::default(),
    -1.0F,
    1.0F,
    0.25F,
    0.01F,
    0.1F,
    0.2F,
    10.0F,
    [0.5F, 1.5F],
    [3.0F, 4.0F],
  )
  assert_eq(
    @sensor_msgs.LaserScan::from_cdr_bytes(laser_scan.to_cdr_bytes().unwrap()).unwrap(),
    laser_scan,
  )

  let joint_state = @sensor_msgs.JointState::new(
    @std.Header::default(),
    ["joint_a", "joint_b"],
    [0.25, -0.5],
    [1.0, 1.5],
    [0.0, 2.0],
  )
  assert_eq(
    @sensor_msgs.JointState::from_cdr_bytes(joint_state.to_cdr_bytes().unwrap()).unwrap(),
    joint_state,
  )

  let image = @sensor_msgs.Image::new(
    @std.Header::default(),
    1U,
    2U,
    "rgb8",
    0,
    6U,
    [10, 20, 30, 40, 50, 60],
  )
  assert_eq(
    @sensor_msgs.Image::from_cdr_bytes(image.to_cdr_bytes().unwrap()).unwrap(),
    image,
  )

  let point_cloud = @sensor_msgs.PointCloud2::new(
    @std.Header::default(),
    1U,
    1U,
    [@sensor_msgs.PointField::new("x", 0U, @sensor_msgs.FLOAT32, 1U)],
    false,
    4U,
    4U,
    [0, 0, 128, 63],
    true,
  )
  assert_eq(
    @sensor_msgs.PointCloud2::from_cdr_bytes(
      point_cloud.to_cdr_bytes().unwrap(),
    ).unwrap(),
    point_cloud,
  )
}

///|
test "sensor_msgs sequence getters return snapshots" {
  let imu = @sensor_msgs.Imu::default()
  let covariance = imu.orientation_covariance()
  covariance.clear()
  assert_eq(imu.orientation_covariance().length(), 9)
  let image = @sensor_msgs.Image::new(
    @std.Header::default(),
    1U,
    1U,
    "rgb8",
    0,
    3U,
    [1, 2, 3],
  )
  let data = image.data()
  data.push(4)
  assert_eq(image.data(), [1, 2, 3])
  let joint = @sensor_msgs.JointState::default()
  let names = joint.name()
  names.push("joint")
  assert_eq(joint.name().length(), 0)
}

///|
test "sensor_msgs constructors isolate mutable array inputs" {
  let header = @std.Header::default()
  let imu_covariance = Array::make(9, 1.0)
  let angular_covariance = Array::make(9, 2.0)
  let linear_covariance = Array::make(9, 3.0)
  let imu = @sensor_msgs.Imu::new(
    header,
    @geometry.Quaternion::default(),
    imu_covariance,
    @geometry.Vector3::default(),
    angular_covariance,
    @geometry.Vector3::default(),
    linear_covariance,
  )
  imu_covariance.clear()
  angular_covariance.push(4.0)
  linear_covariance.clear()
  assert_eq(imu.orientation_covariance().length(), 9)
  assert_eq(imu.angular_velocity_covariance()[0], 2.0)
  assert_eq(imu.angular_velocity_covariance().length(), 9)
  assert_eq(imu.linear_acceleration_covariance().length(), 9)

  let ranges = [0.5F, 1.5F]
  let intensities = [2.0F]
  let scan = @sensor_msgs.LaserScan::new(
    header,
    -1.0F,
    1.0F,
    0.1F,
    0.2F,
    0.3F,
    0.4F,
    5.0F,
    ranges,
    intensities,
  )
  ranges.clear()
  intensities.clear()
  assert_eq(scan.ranges(), [0.5F, 1.5F])
  assert_eq(scan.intensities(), [2.0F])

  let image_data : Array[Byte] = [1, 2, 3]
  let image = @sensor_msgs.Image::new(header, 1U, 1U, "rgb8", 0, 3U, image_data)
  image_data.push(4)
  assert_eq(image.data(), [1, 2, 3])

  let compressed_data : Array[Byte] = [5, 6]
  let compressed = @sensor_msgs.CompressedImage::new(
    header, "jpeg", compressed_data,
  )
  compressed_data.clear()
  assert_eq(compressed.data(), [5, 6])

  let names = ["joint"]
  let positions = [1.0]
  let velocities = [2.0]
  let efforts = [3.0]
  let joint = @sensor_msgs.JointState::new(
    header, names, positions, velocities, efforts,
  )
  names.clear()
  positions.push(4.0)
  velocities.clear()
  efforts.clear()
  assert_eq(joint.name(), ["joint"])
  assert_eq(joint.position(), [1.0])
  assert_eq(joint.velocity(), [2.0])
  assert_eq(joint.effort(), [3.0])

  let d = [0.1]
  let k = Array::make(9, 1.0)
  let r = Array::make(9, 2.0)
  let p = Array::make(12, 3.0)
  let camera = @sensor_msgs.CameraInfo::new(
    header,
    1U,
    1U,
    "plumb_bob",
    d,
    k,
    r,
    p,
    0U,
    0U,
    @sensor_msgs.RegionOfInterest::default(),
  )
  d.clear()
  k.push(4.0)
  r.clear()
  p.clear()
  assert_eq(camera.d(), [0.1])
  assert_eq(camera.k().length(), 9)
  assert_eq(camera.r().length(), 9)
  assert_eq(camera.p().length(), 12)

  let fields = [@sensor_msgs.PointField::new("x", 0U, @sensor_msgs.FLOAT32, 1U)]
  let cloud_data : Array[Byte] = [1, 2, 3, 4]
  let cloud = @sensor_msgs.PointCloud2::new(
    header, 1U, 1U, fields, false, 4U, 4U, cloud_data, true,
  )
  fields.clear()
  cloud_data.clear()
  assert_eq(cloud.fields().length(), 1)
  assert_eq(cloud.data(), [1, 2, 3, 4])

  let covariance = Array::make(9, 5.0)
  let fix = @sensor_msgs.NavSatFix::new(
    header,
    @sensor_msgs.NavSatStatus::default(),
    1.0,
    2.0,
    3.0,
    covariance,
    0,
  )
  covariance.clear()
  assert_eq(fix.position_covariance().length(), 9)
  assert_eq(fix.position_covariance()[0], 5.0)
}
