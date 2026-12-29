///|
test "ROS message parser ignores comments and generates a primitive CDR codec" {
  let definition = match
    @compiler.parse_message(
      "demo_msgs", "msg", "Pose", "# position\nbool valid\nchar sign\nint8 i8\nuint8 u8\nint16 i16\nuint16 u16\nint32 x\nuint32 y\nint64 timestamp\nuint64 sequence\nfloat32 weight\nfloat64 height # inline comment\nstring frame_id\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.package_name(), "demo_msgs")
  assert_eq(definition.interface_namespace(), "msg")
  assert_eq(definition.type_name(), "Pose")
  assert_eq(definition.fields().length(), 13)
  assert_eq(definition.fields()[0].name(), "valid")
  assert_eq(definition.fields()[12].type_name(), "string")
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.length() > 500)
  assert_true(generated.contains("pub struct Pose"))
  assert_true(generated.contains("sign : Byte"))
  assert_true(generated.contains("writer.write_u8(self.sign)"))
  assert_true(generated.contains("let sign = match reader.read_u8()"))
  assert_true(generated.contains("writer.write_i16_int(self.i16)"))
  assert_true(generated.contains("writer.write_u16_uint(self.u16)"))
  assert_true(generated.contains("writer.write_f64(self.height)"))
  assert_true(generated.contains("reader.read_string()"))
  assert_true(
    generated.contains("pub const Pose_TYPE_HASH : String = \"RIHS01_"),
  )
  assert_true(
    generated.contains(
      "pub fn Pose::type_support() -> Result[@message_type.RosMessageType[Pose], @errors.RosError]",
    ),
  )
  assert_true(generated.contains("@message_type.RosMessageType::from_parts("))
  assert_false(generated.contains("@endpoints"))
  assert_true(generated.contains("\"demo_msgs\",\n    \"msg\",\n    \"Pose\","))
}

///|
test "ROS service parser generates request and response codecs" {
  let definition = match
    @compiler.parse_service(
      "example_interfaces", "AddTwoInts", "int64 a\nint64 b\n---\nint64 sum\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.package_name(), "example_interfaces")
  assert_eq(definition.service_name(), "AddTwoInts")
  assert_eq(definition.request().type_name(), "AddTwoInts_Request")
  assert_eq(definition.request().fields().length(), 2)
  assert_eq(definition.response().type_name(), "AddTwoInts_Response")
  assert_eq(definition.response().fields().length(), 1)
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub struct AddTwoInts_Request"))
  assert_true(generated.contains("pub struct AddTwoInts_Response"))
  assert_true(generated.contains("writer.write_i64(self.a)"))
  assert_true(generated.contains("writer.write_i64(self.sum)"))
  assert_true(generated.contains("-> Result[Unit, @errors.RosError]"))
  assert_true(generated.contains("-> Result[Bytes, @errors.RosError]"))
  assert_true(
    generated.contains(
      "pub const AddTwoInts_TYPE_HASH : String = \"RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a\"",
    ),
  )
}

///|
test "ROS service request and response hashes match RIHS01 vectors" {
  let definition = @compiler.parse_service(
    "example_interfaces", "AddTwoInts", "int64 a\nint64 b\n---\nint64 sum",
  ).unwrap()
  assert_eq(
    definition.request().type_hash(),
    Ok(
      "RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
    ),
  )
  assert_eq(
    definition.response().type_hash(),
    Ok(
      "RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    ),
  )
}

///|
test "ROS service hash includes the generated event type" {
  let definition = @compiler.parse_service(
    "example_interfaces", "AddTwoInts", "int64 a\nint64 b\n---\nint64 sum",
  ).unwrap()
  assert_eq(
    definition.type_hash(),
    Ok(
      "RIHS01_e118de6bf5eeb66a2491b5bda11202e7b68f198d6f67922cf30364858239c81a",
    ),
  )
}

///|
test "ROS service parser requires exactly one separator" {
  assert_true(@compiler.parse_service("demo", "Empty", "int32 value") is Err(_))
  assert_true(
    @compiler.parse_service("demo", "Empty", "int32 value\n---\n---\n")
    is Err(_),
  )
}

///|
test "ROS service parser recognizes only a standalone separator line" {
  let definition = @compiler.parse_service(
    "demo", "Separated", "string DELIMITER=\"---\"\n# --- is part of this comment\n---\nint32 value",
  ).unwrap()
  assert_eq(definition.request().constants().length(), 1)
  assert_eq(definition.response().fields().length(), 1)
}

///|
test "ROS message parser treats tabs as whitespace" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Tabbed", "\tint32\tvalue\n\tfloat64\tSCALE\t=\t1.5",
  ).unwrap()
  assert_eq(definition.fields().length(), 1)
  assert_eq(definition.fields()[0].name(), "value")
  assert_eq(definition.constants().length(), 1)
  assert_eq(definition.constants()[0].name(), "SCALE")
}

///|
test "ROS message parser generates validated primitive field defaults" {
  let source = "bool enabled TrUe\nint32 count 42\nstring label hello world\nint32[3] samples [1, 2, 3]\nint32[<=3] history []\nint32[2] zeros"
  let definition = @compiler.parse_message("demo", "msg", "Defaulted", source).unwrap()
  assert_eq(definition.fields().length(), 6)
  assert_eq(definition.fields()[0].default_value(), Some("true"))
  assert_eq(definition.fields()[1].default_value(), Some("42"))
  assert_eq(definition.fields()[2].default_value(), Some("\"hello world\""))
  assert_eq(definition.fields()[3].default_value(), Some("[1, 2, 3]"))
  assert_eq(definition.fields()[4].default_value(), Some("[]"))
  assert_eq(definition.fields()[5].default_value(), None)
  let generated = definition.generate_moonbit().unwrap()
  assert_true(
    generated.contains(
      "generated ROS fixed array length does not match its declaration",
    ),
  )
  assert_true(generated.contains("pub fn Defaulted::default() -> Defaulted"))
  assert_true(generated.contains("let enabled : Bool = true"))
  assert_true(generated.contains("let count : Int = 42"))
  assert_true(generated.contains("let label : String = \"hello world\""))
  assert_true(generated.contains("let samples : Array[Int] = [1, 2, 3]"))
  assert_true(generated.contains("let history : Array[Int] = []"))
  assert_true(generated.contains("let zeros : Array[Int] = Array::make(2, 0)"))
  let without_defaults = @compiler.parse_message(
    "demo", "msg", "Defaulted", "bool enabled\nint32 count\nstring label\nint32[3] samples\nint32[<=3] history\nint32[2] zeros",
  ).unwrap()
  assert_eq(definition.type_hash(), without_defaults.type_hash())
}

///|
test "ROS message parser validates float and string-array defaults" {
  let definition = @compiler.parse_message(
    "demo", "msg", "ArrayDefaults", "float32 ratio 1.5\nstring<=12[] names [\"alpha, beta\", \"gamma\"]",
  ).unwrap()
  assert_eq(definition.fields()[0].default_value(), Some("1.5F"))
  assert_eq(
    definition.fields()[1].default_value(),
    Some("[\"alpha, beta\", \"gamma\"]"),
  )
  assert_true(
    definition
    .generate_moonbit()
    .unwrap()
    .contains("let names : Array[String] = [\"alpha, beta\", \"gamma\"]"),
  )
}

///|
test "ROS string field defaults preserve assignment characters" {
  let definition = @compiler.parse_message(
    "demo", "msg", "StringDefaults", "string scalar \"a=b\"\nstring unquoted a=b=c\nstring[] values [\"a=b\", \"c<=d\"]",
  ).unwrap()
  assert_eq(definition.fields()[0].default_value(), Some("\"a=b\""))
  assert_eq(definition.fields()[1].default_value(), Some("\"a=b=c\""))
  assert_eq(definition.fields()[2].default_value(), Some("[\"a=b\", \"c<=d\"]"))
}

///|
test "ROS message parser keeps # inside quoted defaults and constants" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Hashes", "string label \"a#b\" # trailing comment\nstring TAG=\"c#d\" # trailing comment\nstring[] tags [\"x#y\", \"z\"]\nint32 count 7",
  ).unwrap()
  assert_eq(definition.fields().length(), 3)
  assert_eq(definition.fields()[0].name(), "label")
  assert_eq(definition.fields()[0].default_value(), Some("\"a#b\""))
  assert_eq(definition.fields()[1].name(), "tags")
  assert_eq(definition.fields()[1].default_value(), Some("[\"x#y\", \"z\"]"))
  assert_eq(definition.fields()[2].default_value(), Some("7"))
  assert_eq(definition.constants().length(), 1)
  assert_eq(definition.constants()[0].name(), "TAG")
  assert_eq(definition.constants()[0].value(), "\"c#d\"")
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("let label : String = \"a#b\""))
  assert_true(generated.contains("let tags : Array[String] = [\"x#y\", \"z\"]"))
  assert_true(generated.contains("pub const TAG : String = \"c#d\""))
}

///|
test "ROS message dependency extraction follows the parser's constant rule" {
  let references = @compiler.message_referenced_types(
    "int32 LIMIT=4\nstring label \"a=b\"\nVector3 position\nVector3[] history\n",
  ).unwrap()
  assert_eq(references, ["Vector3"])
  let defaulted = @compiler.message_referenced_types(
    "geometry_msgs/Vector3 position \"a=b\"\n",
  ).unwrap()
  assert_eq(defaulted, ["geometry_msgs/Vector3"])
}

///|
test "ROS message parser generates CDR codecs for wide strings" {
  let definition = @compiler.parse_message(
    "demo", "msg", "WideStrings", "wstring LABEL=\"猫\"\nwstring data\nwstring<=4 label\nwstring<=2 bounded \"🙂\"\nwstring[] values [\"猫\", \"🙂\"]",
  ).unwrap()
  assert_eq(definition.constants()[0].value(), "\"猫\"")
  assert_eq(definition.fields()[0].type_name(), "wstring")
  assert_eq(definition.fields()[1].string_upper_bound(), Some(4))
  assert_eq(definition.fields()[2].default_value(), Some("\"🙂\""))
  assert_eq(definition.fields()[3].default_value(), Some("[\"猫\", \"🙂\"]"))
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("data : String"))
  assert_true(generated.contains("writer.write_wstring(self.data)"))
  assert_true(generated.contains("reader.read_wstring()"))
  assert_true(generated.contains("writer.write_bounded_wstring(self.label, 4)"))
  assert_true(generated.contains("pub const LABEL : String = \"猫\""))
  assert_true(generated.contains("let bounded : String = \"🙂\""))
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "TooWide", "wstring<=1 value \"🙂\"",
    )
    is Err(_),
  )
}

///|
test "ROS message parser rejects malformed primitive field defaults" {
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int8 value 128")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int32[2] values [1]")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "Invalid", "uint8[<=2] values [1, 256]",
    )
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "string<=3 name too long")
    is Err(_),
  )
}

///|
test "ROS message parser and generator handle scalar constants" {
  let definition = match
    @compiler.parse_message(
      "demo", "msg", "Limits", "bool ENABLED=1\nbool DISABLED=0\nint32 MAX=42\nfloat64 SCALE=1.5\nstring LABEL=\"demo\"\nint32 value",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.constants().length(), 5)
  assert_eq(definition.constants()[0].name(), "ENABLED")
  assert_eq(definition.constants()[2].name(), "MAX")
  assert_eq(definition.constants()[4].value(), "\"demo\"")
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub const ENABLED : Bool = true"))
  assert_true(generated.contains("pub const DISABLED : Bool = false"))
  assert_true(generated.contains("pub const MAX : Int = 42"))
  assert_true(generated.contains("pub const SCALE : Double = 1.5"))
  assert_true(generated.contains("pub const LABEL : String = \"demo\""))
}

///|
test "ROS string constants preserve assignment characters in values" {
  let definition = @compiler.parse_message(
    "demo", "msg", "StringConstant", "string COMPARISON=\"a<=b=c\"",
  ).unwrap()
  assert_eq(definition.constants().length(), 1)
  assert_eq(definition.constants()[0].value(), "\"a<=b=c\"")
  assert_true(
    definition
    .generate_moonbit()
    .unwrap()
    .contains("pub const COMPARISON : String = \"a<=b=c\""),
  )
}

///|
test "ROS float constants accept exponent notation" {
  let definition = @compiler.parse_message(
    "demo", "msg", "FloatConstants", "float32 SMALL=1.25e-3\nfloat32 WHOLE=1\nfloat64 LARGE=-2E+9\nfloat64 POSITIVE=+2E3\nfloat64 LEADING=.5\nfloat64 TRAILING=1.\nfloat64 GROUPED=1_000.5e+2",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub const SMALL : Float = 1.25e-3F"))
  assert_true(generated.contains("pub const WHOLE : Float = 1.0F"))
  assert_true(generated.contains("pub const LARGE : Double = -2.0e+9"))
  assert_true(generated.contains("pub const POSITIVE : Double = 2.0e3"))
  assert_true(generated.contains("pub const LEADING : Double = 0.5"))
  assert_true(generated.contains("pub const TRAILING : Double = 1.0"))
  assert_true(generated.contains("pub const GROUPED : Double = 1000.5e+2"))
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "float64 BAD=1e")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "float32 BAD=1.2.3")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "float64 BAD=1__0.0")
    is Err(_),
  )
}

///|
test "ROS string constants accept quoted and unquoted values" {
  let definition = @compiler.parse_message(
    "demo", "msg", "StringConstants", "string SINGLE='single quoted'\nstring RAW=unquoted value\nstring ESCAPED=\"say \\\"hi\\\"\"\nstring UNICODE=\"猫\"",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(
    generated.contains("pub const SINGLE : String = \"single quoted\""),
  )
  assert_true(generated.contains("pub const RAW : String = \"unquoted value\""))
  assert_true(
    generated.contains("pub const ESCAPED : String = \"say \\\"hi\\\"\""),
  )
  assert_true(generated.contains("pub const UNICODE : String = \"猫\""))
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "Invalid", "string BAD=\"bad \"quote\"\"",
    )
    is Err(_),
  )
}

///|
test "ROS string constants escape backslashes in generated literals" {
  let source = "string PATH=\"a" + "\\" + "\\" + "b\""
  let generated = @compiler.parse_message("demo", "msg", "StringPath", source)
    .unwrap()
    .generate_moonbit()
    .unwrap()
  let four_backslashes = "\\" + "\\" + "\\" + "\\"
  assert_true(
    generated.contains(
      "pub const PATH : String = \"a" + four_backslashes + "b\"",
    ),
  )
}

///|
test "ROS integer constants accept base prefixes and normalize literals" {
  let definition = @compiler.parse_message(
    "demo", "msg", "IntegerConstants", "int8 MIN=-0x80\nuint8 BYTE=0xFF\nint16 OCTAL=0o77_777\nuint32 BINARY=0b11111111111111111111111111111111\nint64 WIDE=-0x8000000000000000\nuint64 UNSIGNED=0xFFFF_FFFF_FFFF_FFFF",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("pub const MIN : Int = -128"))
  assert_true(generated.contains("pub const BYTE : Byte = 255"))
  assert_true(generated.contains("pub const OCTAL : Int = 32767"))
  assert_true(generated.contains("pub const BINARY : UInt = 4294967295"))
  assert_true(
    generated.contains("pub const WIDE : Int64 = -9223372036854775808L"),
  )
  assert_true(
    generated.contains("pub const UNSIGNED : UInt64 = 18446744073709551615UL"),
  )
}

///|
test "ROS integer constants reject values outside their declared widths" {
  let invalid_constants = [
    "int8 VALUE=-129", "uint8 VALUE=256", "int16 VALUE=32768", "uint16 VALUE=65536",
    "int32 VALUE=2147483648", "uint32 VALUE=4294967296", "int64 VALUE=9223372036854775808",
    "uint64 VALUE=18446744073709551616", "byte VALUE=-1", "char VALUE=256",
  ]
  for constant in invalid_constants {
    assert_true(
      @compiler.parse_message("demo", "msg", "Invalid", constant) is Err(_),
    )
  }
}

///|
test "ROS message parser rejects duplicate names and invalid constant names" {
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "Duplicate", "int32 value\nint32 value",
    )
    is Err(_),
  )
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "Duplicate", "int32 VALUE=1\nint32 VALUE=2",
    )
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int32 value=1") is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int32 VALUE_=1")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int32 VALUE__1=1")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message(
      "demo", "msg", "Valid", "int32 VALUE_1=1\nint32 value",
    )
    is Ok(_),
  )
}

///|
test "ROS message generator handles fixed arrays and sequences" {
  let definition = match
    @compiler.parse_message(
      "demo", "msg", "Arrays", "int32[3] values\nfloat64[] samples",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.fields()[0].collection(), FixedArray(3))
  assert_eq(definition.fields()[1].collection(), Sequence)
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("writer.write_i32_array(self.values)"))
  assert_true(generated.contains("reader.read_i32_array(3)"))
  assert_true(generated.contains("writer.write_f64_sequence(self.samples)"))
  assert_true(generated.contains("reader.read_f64_sequence()"))
  assert_true(generated.contains("values: values.copy(),"))
  assert_true(generated.contains("samples: samples.copy(),"))
  assert_true(
    generated.contains(
      "pub fn Arrays::values(self : Arrays) -> Array[Int] {\n  self.values.copy()\n}",
    ),
  )
  assert_true(
    generated.contains(
      "pub fn Arrays::samples(self : Arrays) -> Array[Double] {\n  self.samples.copy()\n}",
    ),
  )
}

///|
test "ROS message generator copies fixed, bounded, and unbounded array fields" {
  let definition = @compiler.parse_message(
    "demo", "msg", "CopiedArrays", "int32[3] fixed\nint32[] sequence\nint32[<=4] bounded\nint32 scalar",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("fixed: fixed.copy(),"))
  assert_true(generated.contains("sequence: sequence.copy(),"))
  assert_true(generated.contains("bounded: bounded.copy(),"))
  assert_true(generated.contains("    scalar,"))
  assert_true(generated.contains("  self.fixed.copy()\n"))
  assert_true(generated.contains("  self.sequence.copy()\n"))
  assert_true(generated.contains("  self.bounded.copy()\n"))
  assert_false(generated.contains("self.scalar.copy()"))
}

///|
test "ROS message generator uses owned construction for defaults and decoding" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Owned", "int32[3] fixed\nint32[] sequence\nint32 scalar",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("fixed: fixed.copy(),"))
  assert_true(generated.contains("sequence: sequence.copy(),"))
  assert_true(
    generated.contains("  {\n    fixed,\n    sequence,\n    scalar,\n  }\n}"),
  )
  assert_true(
    generated.contains("Ok({\n    fixed,\n    sequence,\n    scalar,\n  })\n}"),
  )
  assert_false(generated.contains("Ok(Owned::new("))
  assert_false(generated.contains("Owned::new(fixed, sequence, scalar)"))
  let defaulted = @compiler.parse_message(
    "demo", "msg", "DefaultedOwned", "int32[2] zeros",
  ).unwrap()
  let defaulted_generated = defaulted.generate_moonbit().unwrap()
  assert_true(defaulted_generated.contains("{\n    zeros,\n  }"))
  assert_false(defaulted_generated.contains("DefaultedOwned::new(zeros)"))
}

///|
test "ROS message generator bulk-copies byte collections" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Blob", "uint8[] data\nbyte[4] id\nchar[<=8] text",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("writer.write_byte_sequence_view(self.data)"))
  assert_true(generated.contains("writer.write_byte_array_view(self.id)"))
  assert_false(generated.contains("Bytes::from_array"))
  assert_true(
    generated.contains(
      "pub fn Blob::data_view(self : Blob) -> ArrayView[Byte] {\n  self.data\n}",
    ),
  )
  assert_true(
    generated.contains(
      "pub fn Blob::data_length(self : Blob) -> Int32 {\n  self.data.length()\n}",
    ),
  )
  assert_true(
    generated.contains(
      "pub fn Blob::id_view(self : Blob) -> ArrayView[Byte] {\n  self.id\n}",
    ),
  )
  assert_true(
    generated.contains(
      "pub fn Blob::id_length(self : Blob) -> Int32 {\n  self.id.length()\n}",
    ),
  )
  assert_true(generated.contains("@cdr.Writer::with_capacity("))
  assert_true(generated.contains("self.data.length() * 1"))
  assert_true(
    generated.contains("reader.read_byte_array_to_array(data_length)"),
  )
  assert_true(generated.contains("reader.read_byte_array_to_array(4)"))
  assert_true(generated.contains("if self.text.length() > 8"))
  assert_false(generated.contains("writer.write_u8(value)"))
}

///|
test "ROS message writer checks narrow integer field ranges" {
  let definition = @compiler.parse_message(
    "demo", "msg", "IntegerWidths", "int8 small\nint16 medium\nuint16 count\nint8[] samples",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("if self.small < -128 || self.small > 127"))
  assert_true(
    generated.contains("if self.medium < -32768 || self.medium > 32767"),
  )
  assert_true(generated.contains("if self.count > 65535U"))
  assert_true(generated.contains("if value < -128 || value > 127"))
  assert_true(generated.contains("generated ROS int8 value is out of range"))
}

///|
test "ROS message generator handles bounded sequences" {
  let definition = match
    @compiler.parse_message("demo", "msg", "Bounded", "int32[<=3] values") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.fields()[0].collection(), BoundedSequence(3))
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("writer.write_i32_sequence(self.values)"))
  assert_true(generated.contains("if self.values.length() > 3"))
  assert_true(
    generated.contains("generated ROS bounded sequence exceeds its bound"),
  )
  assert_true(
    generated.contains(
      "@errors.RosError::capacity_exceeded(\"generated ROS bounded sequence exceeds its bound\")",
    ),
  )
  assert_true(generated.contains("values_length > 3"))
}

///|
test "ROS message parser preserves bounded string metadata and array shapes" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Strings", "string<=12 text\nstring<=8[2] labels\nstring<=4[] names\nstring<=7[<=3] tags",
  ).unwrap()
  assert_eq(definition.fields()[0].type_name(), "string")
  assert_eq(definition.fields()[0].string_upper_bound(), Some(12))
  assert_eq(definition.fields()[1].string_upper_bound(), Some(8))
  assert_eq(definition.fields()[1].collection(), FixedArray(2))
  assert_eq(definition.fields()[2].collection(), Sequence)
  assert_eq(definition.fields()[3].collection(), BoundedSequence(3))
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("text : String"))
  assert_true(generated.contains("labels : Array[String]"))
  assert_true(generated.contains("writer.write_bounded_string(self.text, 12)"))
  assert_true(generated.contains("reader.read_bounded_string(12)"))
  assert_true(generated.contains("-> Result[Unit, @errors.RosError]"))
  assert_true(generated.contains("-> Result[Bytes, @errors.RosError]"))
  assert_true(
    generated.contains(
      "@errors.RosError::invalid_data(\"trailing bytes after generated ROS message\")",
    ),
  )
  assert_true(generated.contains("remaining_is_zero_filled()"))
  assert_true(generated.contains("writer.write_bounded_string(value, 8)"))
  assert_true(generated.contains("reader.read_bounded_string(8)"))

  let unbounded = @compiler.parse_message(
    "demo", "msg", "Strings", "string text",
  ).unwrap()
  let larger_bound = @compiler.parse_message(
    "demo", "msg", "Strings", "string<=13 text",
  ).unwrap()
  assert_true(definition.type_hash().unwrap() != unbounded.type_hash().unwrap())
  assert_true(
    unbounded.type_hash().unwrap() != larger_bound.type_hash().unwrap(),
  )
}

///|
test "ROS message parser rejects malformed bounded string types" {
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "string<=0 name")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "int32<=4 value")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Invalid", "string<=x name")
    is Err(_),
  )
}

///|
test "ROS message generator handles nested message fields" {
  let nested_types : Array[@compiler.MessageTypeReference] = [
    @compiler.MessageTypeReference::new("geometry_msgs/msg/Vector3"),
  ]
  let definition = match
    @compiler.parse_message(
      "demo",
      "msg",
      "Pose",
      "geometry_msgs/msg/Vector3 position\ngeometry_msgs/msg/Vector3[] history\ngeometry_msgs/msg/Vector3[<=2] bounded",
      nested_types~,
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(definition.nested_types().length(), 1)
  assert_eq(definition.fields()[0].type_name(), "geometry_msgs/msg/Vector3")
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("position : Vector3"))
  assert_true(generated.contains("self.position.write_cdr(writer)"))
  assert_true(generated.contains("Vector3::read_cdr(reader)"))
  assert_true(generated.contains("bounded_length > 2"))
  assert_true(
    generated.contains("if self.position.write_cdr(writer) is Err(message)"),
  )
  assert_true(generated.contains("if self.bounded.length() > 2"))
  assert_true(generated.contains("Vector3::default()"))
}

///|
test "ROS message workspace resolves local dependencies in dependency order" {
  let vector = match
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let pose = match
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Pose", "Vector3 position\nVector3[] history\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let workspace = @compiler.MessageWorkspace::new()
  match workspace.add_source(pose) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match workspace.add_source(vector) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let ordered = match workspace.dependency_order("demo_msgs", "msg") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_eq(ordered.length(), 2)
  assert_eq(ordered[0].type_name(), "Vector3")
  assert_eq(ordered[1].type_name(), "Pose")
  let generated = match workspace.generate_moonbit("demo_msgs", "msg") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(generated.contains("pub struct Vector3"))
  assert_true(generated.contains("pub struct Pose"))
  assert_true(generated.contains("position : Vector3"))
  assert_true(generated.contains("Vector3::read_cdr(reader)"))
}

///|
test "ROS message workspace generates qualified external imports" {
  let mapping = @compiler.MessageImport::new(
      "geometry_msgs", "vendor/geometry_msgs/msg",
    )
    .unwrap()
    .with_moon_alias("geometry")
    .unwrap()
  let vector = match
    @compiler.MessageSource::new(
      "geometry_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let pose = match
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Pose", "geometry_msgs/Vector3 position\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let workspace = @compiler.MessageWorkspace::new()
  match workspace.add_import(mapping) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match workspace.add_source(vector) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match workspace.add_source(pose) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  let generated = match
    workspace.generate_message_moonbit("demo_msgs", "msg", "Pose") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  assert_true(generated.contains("\"vendor/geometry_msgs/msg\" @geometry"))
  assert_true(generated.contains("position : @geometry.Vector3"))
  assert_true(generated.contains("@geometry.Vector3::read_cdr(reader)"))
  assert_true(
    generated.contains("pub const Pose_TYPE_HASH : String = \"RIHS01_"),
  )
  assert_true(generated.contains("pub fn Pose::type_support()"))
}

///|
test "ROS message generation reports an unresolvable type hash" {
  let pose = @compiler.MessageSource::new(
    "demo_msgs", "msg", "Pose", "geometry_msgs/Vector3 position\n",
  ).unwrap()
  let workspace = @compiler.MessageWorkspace::new()
  workspace
  .add_import(
    @compiler.MessageImport::new("geometry_msgs", "vendor/geometry_msgs/msg")
    .unwrap()
    .with_moon_alias("geometry")
    .unwrap(),
  )
  .unwrap()
  workspace.add_source(pose).unwrap()
  let error = match
    workspace.generate_message_moonbit("demo_msgs", "msg", "Pose") {
    Ok(_) => fail("generating a message without its nested source must fail")
    Err(message) => message
  }
  assert_eq(error.kind(), NotFound)
  assert_true(
    error.to_string().contains("demo_msgs/msg/Pose") &&
    error.to_string().contains("geometry_msgs/Vector3"),
  )

  let definition = @compiler.parse_message(
    "demo_msgs",
    "msg",
    "Pose",
    "Vector3 position",
    nested_types=[@compiler.MessageTypeReference::new("Vector3")],
  ).unwrap()
  let standalone_error = match definition.generate_moonbit() {
    Ok(_) => fail("generating a nested message without a workspace must fail")
    Err(message) => message
  }
  assert_eq(standalone_error.kind(), InvalidState)
  assert_true(standalone_error.to_string().contains("demo_msgs/msg/Pose"))
}

///|
test "ROS message workspace resolves without imports but codegen requires them" {
  let missing = match
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Pose", "geometry_msgs/Vector3 position\n",
    ) {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let missing_workspace = @compiler.MessageWorkspace::new()
  match missing_workspace.add_source(missing) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_true(missing_workspace.resolve("demo_msgs", "msg", "Pose") is Ok(_))
  assert_true(missing_workspace.dependency_order("demo_msgs", "msg") is Ok(_))
  assert_true(
    missing_workspace.generate_message_moonbit("demo_msgs", "msg", "Pose")
    is Err(_),
  )

  let first = match
    @compiler.MessageSource::new("demo_msgs", "msg", "First", "Second value\n") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let second = match
    @compiler.MessageSource::new("demo_msgs", "msg", "Second", "First value\n") {
    Ok(value) => value
    Err(message) => fail(message.to_string())
  }
  let cyclic_workspace = @compiler.MessageWorkspace::new()
  match cyclic_workspace.add_source(first) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  match cyclic_workspace.add_source(second) {
    Ok(_) => ()
    Err(message) => fail(message.to_string())
  }
  assert_true(cyclic_workspace.dependency_order("demo_msgs", "msg") is Err(_))
}

///|
test "ROS message parser rejects unsupported definitions" {
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "int32[<3] values") is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "int32[<=0] values") is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "other_type value") is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "int32 VALUE-NOT-ID")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "int32 BAD=not_number")
    is Err(_),
  )
  assert_true(
    @compiler.parse_message("demo", "msg", "Bad", "bool INVALID=2") is Err(_),
  )
  let nested_types : Array[@compiler.MessageTypeReference] = [
    @compiler.MessageTypeReference::new("Vector3"),
  ]
  assert_true(
    @compiler.parse_message(
      "demo",
      "msg",
      "Bad",
      "Missing value",
      nested_types~,
    )
    is Err(_),
  )
}

///|
test "ROS message generator emits capacity hints for all field kinds" {
  let definition = @compiler.parse_message(
    "demo", "msg", "Hints", "string label\nint32[] values\nfloat64[4] covariance\nint16 scalar",
  ).unwrap()
  let generated = definition.generate_moonbit().unwrap()
  assert_true(generated.contains("let writer = @cdr.Writer::with_capacity("))
  assert_false(generated.contains("let writer = @cdr.Writer::new()"))
  assert_true(generated.contains("(5 + self.label.length() * 3)"))
  assert_true(generated.contains("(4 + self.values.length() * 4)"))
  assert_true(generated.contains("+ 32"))
  assert_true(generated.contains("+ 2"))

  let scalar = @compiler.parse_message("demo", "msg", "Scalar", "int32 x").unwrap()
  let scalar_generated = scalar.generate_moonbit().unwrap()
  assert_true(
    scalar_generated.contains("let writer = @cdr.Writer::with_capacity(12 + 4)"),
  )
  assert_false(scalar_generated.contains("let writer = @cdr.Writer::new()"))
}

///|
test "ROS message type references derive and override their MoonBit name" {
  assert_eq(
    @compiler.MessageTypeReference::new("Vector3").moon_name(),
    "Vector3",
  )
  assert_eq(
    @compiler.MessageTypeReference::new("geometry_msgs/msg/Vector3").moon_name(),
    "Vector3",
  )
  assert_eq(
    @compiler.MessageTypeReference::new("demo/msg/String").moon_name(),
    "StringMessage",
  )
  assert_eq(
    @compiler.MessageTypeReference::new("demo/msg/type").moon_name(),
    "TypeMessage",
  )
  let custom = @compiler.MessageTypeReference::new("geometry_msgs/msg/Vector3")
    .with_moon_name("@geometry.Vector3")
    .unwrap()
  assert_eq(custom.moon_name(), "@geometry.Vector3")
  assert_eq(custom.ros_name(), "geometry_msgs/msg/Vector3")
  assert_eq(
    @compiler.MessageTypeReference::new("Vector3")
    .with_moon_name("Vector3")
    .unwrap()
    .moon_name(),
    "Vector3",
  )
  for
    invalid_name in [
      "foo", "type", "_Foo", "@_.Type", "not valid", "String", "@cdr.Vector3", "@geometry.string",
    ] {
    assert_true(
      @compiler.MessageTypeReference::new("Vector3").with_moon_name(
        invalid_name,
      )
      is Err(_),
    )
  }
}

///|
test "ROS message imports derive MoonBit aliases and accept real module paths" {
  let default = @compiler.MessageImport::new(
    "std_msgs", "OJII3/ros2-mbt/ros/messages/std_msgs",
  ).unwrap()
  assert_eq(default.moon_alias(), "std_msgs")
  let keyword = @compiler.MessageImport::new("type", "demo/type").unwrap()
  assert_eq(keyword.moon_alias(), "type_pkg")
  let hyphen = @compiler.MessageImport::new(
    "demo-msgs", "OJII3/ros2-mbt/ros/messages/demo_msgs",
  ).unwrap()
  assert_eq(hyphen.moon_alias(), "demo_msgs")
  let cdr = @compiler.MessageImport::new("cdr", "demo/cdr").unwrap()
  assert_eq(cdr.moon_alias(), "cdr_pkg")
  let errors = @compiler.MessageImport::new("errors", "demo/errors").unwrap()
  assert_eq(errors.moon_alias(), "errors_pkg")
  let message_type = @compiler.MessageImport::new(
    "message_type", "demo/message_type",
  ).unwrap()
  assert_eq(message_type.moon_alias(), "message_type_pkg")
  let debug = @compiler.MessageImport::new("debug", "demo/debug").unwrap()
  assert_eq(debug.moon_alias(), "debug_pkg")
  let bench = @compiler.MessageImport::new("bench", "demo/bench").unwrap()
  assert_eq(bench.moon_alias(), "bench_pkg")
  assert_true(@compiler.MessageImport::new("_", "demo/underscore") is Err(_))
  assert_true(
    @compiler.MessageImport::new("_demo", "demo/underscore") is Err(_),
  )
  assert_true(@compiler.MessageImport::new("9demo", "demo/digits") is Err(_))
  let custom = @compiler.MessageImport::new(
      "geometry_msgs", "vendor/geometry_msgs/msg",
    )
    .unwrap()
    .with_moon_alias("geometry")
    .unwrap()
  assert_eq(custom.moon_alias(), "geometry")
  let base = @compiler.MessageImport::new(
    "geometry_msgs", "vendor/geometry_msgs/msg",
  ).unwrap()
  for
    invalid_alias in [
      "type", "bench", "cdr", "debug", "errors", "message_type", "_", "9alias", "not valid",
    ] {
    assert_true(base.with_moon_alias(invalid_alias) is Err(_))
  }
  assert_true(@compiler.MessageImport::new("demo", "bad path/msg") is Err(_))
  assert_true(
    @compiler.MessageImport::new("demo", "OJII3/ros2-mbt/ros/messages/demo")
    is Ok(_),
  )
}

///|
test "ROS workspace resolves external references without MoonBit imports" {
  let workspace = @compiler.MessageWorkspace::new()
  workspace
  .add_source(
    @compiler.MessageSource::new(
      "geometry_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z",
    ).unwrap(),
  )
  .unwrap()
  workspace
  .add_source(
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Pose", "geometry_msgs/msg/Vector3 position",
    ).unwrap(),
  )
  .unwrap()
  let definition = workspace.resolve("demo_msgs", "msg", "Pose").unwrap()
  assert_eq(definition.nested_types().length(), 1)
  assert_eq(definition.nested_types()[0].moon_name(), "Vector3")
  let ordered = workspace.dependency_order("demo_msgs", "msg").unwrap()
  assert_eq(ordered.length(), 1)
  assert_eq(ordered[0].type_name(), "Pose")
  let hash = workspace.type_hash("demo_msgs", "msg", "Pose").unwrap()
  assert_true(hash.has_prefix("RIHS01_"))
  assert_true(
    workspace.generate_message_moonbit("demo_msgs", "msg", "Pose") is Err(_),
  )
}

///|
test "ROS message codegen qualifies external references with the derived alias" {
  let workspace = @compiler.MessageWorkspace::new()
  workspace
  .add_source(
    @compiler.MessageSource::new(
      "geometry_msgs", "msg", "Vector3", "float64 x\nfloat64 y\nfloat64 z",
    ).unwrap(),
  )
  .unwrap()
  workspace
  .add_source(
    @compiler.MessageSource::new(
      "demo_msgs", "msg", "Pose", "geometry_msgs/msg/Vector3 position",
    ).unwrap(),
  )
  .unwrap()
  workspace
  .add_import(
    @compiler.MessageImport::new(
      "geometry_msgs", "OJII3/ros2-mbt/ros/messages/geometry_msgs",
    ).unwrap(),
  )
  .unwrap()
  let generated = workspace
    .generate_message_moonbit("demo_msgs", "msg", "Pose")
    .unwrap()
  assert_true(
    generated.contains(
      "\"OJII3/ros2-mbt/ros/messages/geometry_msgs\" @geometry_msgs",
    ),
  )
  assert_true(generated.contains("position : @geometry_msgs.Vector3"))
  assert_true(generated.contains("@geometry_msgs.Vector3::read_cdr(reader)"))
}

///|
test "ROS service type hash constants avoid message constant collisions" {
  let workspace = @compiler.MessageWorkspace::new()
  let generated = workspace
    .generate_service_moonbit("demo", "type", "int32 a\n---\nint32 b")
    .unwrap()
  assert_true(generated.contains("pub struct Type_Request"))
  assert_true(
    generated.contains("pub const TypeService_TYPE_HASH : String = \"RIHS01_"),
  )
  assert_false(generated.contains("TypeMessage_TYPE_HASH"))
  let upper = workspace
    .generate_service_moonbit("demo", "AddTwoInts", "int32 a\n---\nint32 b")
    .unwrap()
  assert_true(
    upper.contains("pub const AddTwoInts_TYPE_HASH : String = \"RIHS01_"),
  )
  let underscored = workspace
    .generate_service_moonbit("demo", "_Foo", "int32 a\n---\nint32 b")
    .unwrap()
  assert_true(underscored.contains("pub struct Foo_Request"))
  assert_true(
    underscored.contains("pub const FooService_TYPE_HASH : String = \"RIHS01_"),
  )
}

///|
test "ROS message workspace reports missing imports with the package name" {
  let pose = @compiler.MessageSource::new(
    "demo_msgs", "msg", "Pose", "geometry_msgs/Vector3 position",
  ).unwrap()
  let workspace = @compiler.MessageWorkspace::new()
  workspace.add_source(pose).unwrap()
  let error = match workspace.generate_moonbit("demo_msgs", "msg") {
    Ok(_) => fail("generating a message without its import must fail")
    Err(message) => message
  }
  assert_eq(error.kind(), NotFound)
  assert_true(error.to_string().contains("geometry_msgs"))
}
