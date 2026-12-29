///|
test "message definitions reject invalid MoonBit nested type names" {
  let invalid_names = ["foo", "type", "_Foo", "@_.Type", "String"]
  for name in invalid_names {
    let reference = MessageTypeReference::{
      ros_name: "Vector3",
      moon_name: name,
    }
    let result = MessageDefinition::new(
      "demo",
      "msg",
      "Pose",
      [MessageField::new("Vector3", "value")],
      nested_types=[reference],
    )
    assert_true(result is Err(_))
  }
  let valid = MessageTypeReference::{
    ros_name: "Vector3",
    moon_name: "@geometry.Vector3",
  }
  assert_true(
    MessageDefinition::new(
      "demo",
      "msg",
      "Pose",
      [MessageField::new("Vector3", "value")],
      nested_types=[valid],
    )
    is Ok(_),
  )
}
