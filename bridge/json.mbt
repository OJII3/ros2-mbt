///|
fn finite_float_json(value : Double) -> Json {
  if value != value ||
    value == @double.infinity ||
    value == @double.neg_infinity {
    Json::null()
  } else {
    Json::number(value)
  }
}

///|
/// Convert a decoded ROS value to JSON without truncating arrays or objects.
/// 64-bit integers keep their exact decimal representation, and non-finite
/// floats become JSON null.
pub fn value_to_json(value : @dynamic.Value) -> Json {
  match value {
    BoolValue(value) => Json::boolean(value)
    SignedValue(value) =>
      Json::number(value.to_double(), repr=value.to_string())
    UnsignedValue(value) =>
      Json::number(value.to_double(), repr=value.to_string())
    FloatValue(value) => finite_float_json(value)
    StringValue(value) => Json::string(value)
    ArrayValue(values) => Json::array(values.map(value_to_json))
    ObjectValue(fields) => {
      let object : Map[String, Json] = Map([])
      for (name, field_value) in fields {
        object.set(name, value_to_json(field_value))
      }
      Json::object(object)
    }
  }
}

///|
/// Encode one ROS sample as the bridge JSON envelope
/// `{"topic":...,"type":...,"source_timestamp_ns":...,"value":...}`.
pub fn encode_sample_json(
  topic : String,
  type_name : String,
  source_timestamp_ns : Int64,
  value : @dynamic.Value,
) -> String {
  "{\"topic\":" +
  Json::string(topic).stringify() +
  ",\"type\":" +
  Json::string(type_name).stringify() +
  ",\"source_timestamp_ns\":" +
  source_timestamp_ns.to_string() +
  ",\"value\":" +
  value_to_json(value).stringify() +
  "}"
}
