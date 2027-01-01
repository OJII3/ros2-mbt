///|
struct GenerationTarget {
  package_name : String
  interface_namespace : String
  type_name : String
  source_path : String
  output_path : String
}

///|
fn generation_targets() -> Array[GenerationTarget] {
  [
    {
      package_name: "builtin_interfaces",
      interface_namespace: "msg",
      type_name: "Time",
      source_path: "rosidl/message_sources/builtin_interfaces/msg/Time.msg",
      output_path: "ros/messages/builtin_interfaces/builtin_interfaces.mbt",
    },
    {
      package_name: "builtin_interfaces",
      interface_namespace: "msg",
      type_name: "Duration",
      source_path: "rosidl/message_sources/builtin_interfaces/msg/Duration.msg",
      output_path: "ros/messages/builtin_interfaces/builtin_interfaces.mbt",
    },
    {
      package_name: "std_msgs",
      interface_namespace: "msg",
      type_name: "String",
      source_path: "rosidl/message_sources/std_msgs/msg/String.msg",
      output_path: "ros/messages/std_msgs/std_msgs.mbt",
    },
    {
      package_name: "std_msgs",
      interface_namespace: "msg",
      type_name: "Header",
      source_path: "rosidl/message_sources/std_msgs/msg/Header.msg",
      output_path: "ros/messages/std_msgs/std_msgs.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "Bounded",
      source_path: "rosidl/testdata/message_sources/demo/msg/Bounded.msg",
      output_path: "rosidl/testdata/codegen_fixture/bounded.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "BoundedString",
      source_path: "rosidl/testdata/message_sources/demo/msg/BoundedString.msg",
      output_path: "rosidl/testdata/codegen_fixture/bounded_string.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "Defaulted",
      source_path: "rosidl/testdata/message_sources/demo/msg/Defaulted.msg",
      output_path: "rosidl/testdata/codegen_fixture/defaulted.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "WideStrings",
      source_path: "rosidl/testdata/message_sources/demo/msg/WideStrings.msg",
      output_path: "rosidl/testdata/codegen_fixture/wide_strings.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "IntegerConstants",
      source_path: "rosidl/testdata/message_sources/demo/msg/IntegerConstants.msg",
      output_path: "rosidl/testdata/codegen_fixture/integer_constants.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "FloatConstants",
      source_path: "rosidl/testdata/message_sources/demo/msg/FloatConstants.msg",
      output_path: "rosidl/testdata/codegen_fixture/float_constants.mbt",
    },
    {
      package_name: "demo",
      interface_namespace: "msg",
      type_name: "StringConstants",
      source_path: "rosidl/testdata/message_sources/demo/msg/StringConstants.msg",
      output_path: "rosidl/testdata/codegen_fixture/string_constants.mbt",
    },
  ]
}

///|
fn strip_import_block(source : String) -> String {
  if !source.has_prefix("import {\n") {
    return source
  }
  let bytes = @utf8.encode(source)
  let mut index = 0
  while index + 2 < bytes.length() {
    if bytes[index] == b'}' &&
      bytes[index + 1] == b'\n' &&
      bytes[index + 2] == b'\n' {
      return @utf8.decode(bytes[index + 3:]) catch { _ => "" }
    }
    index += 1
  }
  source
}

///|
fn is_identifier_byte(byte : Byte) -> Bool {
  (byte >= b'A' && byte <= b'Z') ||
  (byte >= b'a' && byte <= b'z') ||
  (byte >= b'0' && byte <= b'9') ||
  byte == b'_'
}

///|
/// `moon fmt` reflows the generated module, canonicalizes the `Int` and `UInt`
/// aliases to `Int32` and `UInt32`, and adds trailing commas to wrapped lists,
/// so whitespace, those aliases, and trailing commas are normalized here while
/// every other token must match exactly.
fn normalize_generated(source : String) -> String {
  let bytes = @utf8.encode(source)
  let output : Array[Byte] = []
  let mut index = 0
  while index < bytes.length() {
    let byte = bytes[index]
    if byte == b' ' || byte == b'\n' || byte == b'\r' || byte == b'\t' {
      index += 1
      continue
    }
    if is_identifier_byte(byte) {
      let start = index
      while index < bytes.length() && is_identifier_byte(bytes[index]) {
        index += 1
      }
      let word = @utf8.decode(bytes[start:index]) catch { _ => "" }
      let replacement = if word == "Int" {
        "Int32"
      } else if word == "UInt" {
        "UInt32"
      } else {
        word
      }
      for token_byte in @utf8.encode(replacement) {
        output.push(token_byte)
      }
      output.push(b' ')
      continue
    }
    if byte == b',' {
      let mut look = index + 1
      while look < bytes.length() &&
            (
              bytes[look] == b' ' ||
              bytes[look] == b'\n' ||
              bytes[look] == b'\r' ||
              bytes[look] == b'\t'
            ) {
        look += 1
      }
      if look < bytes.length() &&
        (bytes[look] == b')' || bytes[look] == b']' || bytes[look] == b'}') {
        index += 1
        continue
      }
    }
    output.push(byte)
    index += 1
  }
  @utf8.decode(Bytes::from_array(output)) catch {
    _ => ""
  }
}

///|
async test "generated message modules match their .msg sources" {
  let write_generated = @env.get_env_var("ROSIDL_WRITE_GENERATED") is Some(_)
  let targets = generation_targets()
  let workspace = @compiler.MessageWorkspace::new()
  for target in targets {
    let source = @fs.read_text(target.source_path) catch {
      err => {
        let message = "cannot read ROS message source " +
          target.source_path +
          ": " +
          Error::to_string(err)
        fail(message)
      }
    }
    workspace
    .add_source(
      @compiler.MessageSource::new(
        target.package_name,
        target.interface_namespace,
        target.type_name,
        source,
      ).unwrap(),
    )
    .unwrap()
  }
  workspace
  .add_import(
    @compiler.MessageImport::new(
      "builtin_interfaces", "ros/messages/builtin_interfaces",
    ).unwrap(),
  )
  .unwrap()
  let output_paths : Array[String] = []
  let output_bodies : Array[String] = []
  for target in targets {
    let generated = workspace
      .generate_message_moonbit(
        target.package_name,
        target.interface_namespace,
        target.type_name,
      )
      .unwrap()
    let body = strip_import_block(generated)
    let mut index = 0
    let mut found = false
    while index < output_paths.length() {
      if output_paths[index] == target.output_path {
        output_bodies[index] = output_bodies[index] + "\n" + body
        found = true
      }
      index += 1
    }
    if !found {
      output_paths.push(target.output_path)
      output_bodies.push(body)
    }
  }
  for i in 0..<output_paths.length() {
    let path = output_paths[i]
    let body = output_bodies[i]
    if write_generated {
      @fs.write_text(path, body)
    } else {
      let expected = @fs.read_text(path) catch {
        err =>
          fail(
            "cannot read generated message " +
            path +
            ": " +
            Error::to_string(err),
          )
      }
      if normalize_generated(expected) != normalize_generated(body) {
        let message = path +
          " is stale; regenerate it with scripts/generate_ros_messages.sh"
        fail(message)
      }
    }
  }
}

///|
async test "synthetic service message sources match their .msg files" {
  let pairs = [
    (
      "builtin_interfaces", "Time", "rosidl/message_sources/builtin_interfaces/msg/Time.msg",
    ),
    (
      "service_msgs", "ServiceEventInfo", "rosidl/message_sources/service_msgs/msg/ServiceEventInfo.msg",
    ),
  ]
  for (package_name, type_name, path) in pairs {
    let embedded = match
      @compiler.builtin_message_source(package_name, type_name) {
      Some(value) => value
      None =>
        fail("missing synthetic source for " + package_name + "/" + type_name)
    }
    let file = @fs.read_text(path) catch {
      err => {
        let message = "cannot read synthetic message source " +
          path +
          ": " +
          Error::to_string(err)
        fail(message)
      }
    }
    if embedded != file {
      fail(
        "builtin_message_source(" +
        package_name +
        ", " +
        type_name +
        ") drifted from " +
        path,
      )
    }
  }
}
