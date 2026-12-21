///|
/// Read a CDR fixed-size `float64` array without a length prefix.
pub fn Reader::read_f64_array(
  self : Reader,
  length : Int32,
) -> Result[Array[Double], @errors.RosError] {
  if length < 0 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.aligned_offset(8)
  if length > (self.bytes.length() - start) / 8 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + length * 8
  let values : Array[Double] = Array::unsafe_make_uninit(length)
  let bytes = self.bytes
  let mut index = 0
  let mut offset = start
  if self.little_endian {
    while index < length {
      values[index] = bytes
        .unsafe_read_uint64_le(offset)
        .reinterpret_as_double()
      index += 1
      offset += 8
    }
  } else {
    while index < length {
      values[index] = bytes
        .unsafe_read_uint64_be(offset)
        .reinterpret_as_double()
      index += 1
      offset += 8
    }
  }
  Ok(values)
}

///|
/// Read a CDR `float64` sequence with a uint32 length prefix.
pub fn Reader::read_f64_sequence(
  self : Reader,
) -> Result[Array[Double], @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  self.read_f64_array(length)
}

///|
/// Read a CDR fixed-size `float32` array without a length prefix.
pub fn Reader::read_f32_array(
  self : Reader,
  length : Int32,
) -> Result[Array[Float], @errors.RosError] {
  if length < 0 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.aligned_offset(4)
  if length > (self.bytes.length() - start) / 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + length * 4
  let values : Array[Float] = Array::unsafe_make_uninit(length)
  let bytes = self.bytes
  let mut index = 0
  let mut offset = start
  if self.little_endian {
    while index < length {
      values[index] = Float::reinterpret_from_uint(
        bytes.unsafe_read_uint32_le(offset),
      )
      index += 1
      offset += 4
    }
  } else {
    while index < length {
      values[index] = Float::reinterpret_from_uint(
        bytes.unsafe_read_uint32_be(offset),
      )
      index += 1
      offset += 4
    }
  }
  Ok(values)
}

///|
/// Read a CDR `float32` sequence with a uint32 length prefix.
pub fn Reader::read_f32_sequence(
  self : Reader,
) -> Result[Array[Float], @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  self.read_f32_array(length)
}

///|
/// Read a CDR fixed-size signed 32-bit array without a length prefix.
pub fn Reader::read_i32_array(
  self : Reader,
  length : Int32,
) -> Result[Array[Int32], @errors.RosError] {
  if length < 0 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.aligned_offset(4)
  if length > (self.bytes.length() - start) / 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + length * 4
  let values : Array[Int32] = Array::unsafe_make_uninit(length)
  let bytes = self.bytes
  let mut index = 0
  let mut offset = start
  if self.little_endian {
    while index < length {
      values[index] = bytes.unsafe_read_uint32_le(offset).reinterpret_as_int()
      index += 1
      offset += 4
    }
  } else {
    while index < length {
      values[index] = bytes.unsafe_read_uint32_be(offset).reinterpret_as_int()
      index += 1
      offset += 4
    }
  }
  Ok(values)
}

///|
/// Read a CDR signed 32-bit sequence with a uint32 length prefix.
pub fn Reader::read_i32_sequence(
  self : Reader,
) -> Result[Array[Int32], @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  self.read_i32_array(length)
}

///|
/// Read a CDR fixed-size unsigned 32-bit array without a length prefix.
pub fn Reader::read_u32_array(
  self : Reader,
  length : Int32,
) -> Result[Array[UInt32], @errors.RosError] {
  if length < 0 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  let start = self.aligned_offset(4)
  if length > (self.bytes.length() - start) / 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + length * 4
  let values : Array[UInt32] = Array::unsafe_make_uninit(length)
  let bytes = self.bytes
  let mut index = 0
  let mut offset = start
  if self.little_endian {
    while index < length {
      values[index] = bytes.unsafe_read_uint32_le(offset)
      index += 1
      offset += 4
    }
  } else {
    while index < length {
      values[index] = bytes.unsafe_read_uint32_be(offset)
      index += 1
      offset += 4
    }
  }
  Ok(values)
}

///|
/// Read a CDR unsigned 32-bit sequence with a uint32 length prefix.
pub fn Reader::read_u32_sequence(
  self : Reader,
) -> Result[Array[UInt32], @errors.RosError] {
  let start = self.aligned_offset(4)
  if start > self.bytes.length() - 4 {
    return Err(@errors.RosError::invalid_data("truncated CDR payload"))
  }
  self.offset = start + 4
  let length = cdr_reader_read_u32(self.bytes, start, self.little_endian).reinterpret_as_int()
  self.read_u32_array(length)
}

///|
const CDR_BULK_ARRAY_THRESHOLD : Int32 = 32

///|
/// Write a CDR fixed-size `float64` array without a length prefix.
pub fn Writer::write_f64_array(
  self : Writer,
  values : ArrayView[Double],
) -> Unit {
  self.align(8)
  let length = values.length()
  if length >= CDR_BULK_ARRAY_THRESHOLD {
    let byte_length = length * 8
    let bytes = FixedArray::make(byte_length, b'\x00')
    let mut offset = 0
    for value in values {
      bytes.unsafe_write_uint64_le(offset, value.reinterpret_as_uint64())
      offset += 8
    }
    self.current.write_bytesview(
      Bytes::from_array(bytes.unsafe_view(start=0, end=byte_length)),
    )
    return
  }
  for value in values {
    self.current.write_double_le(value)
  }
}

///|
/// Write a CDR `float64` sequence with a uint32 length prefix.
pub fn Writer::write_f64_sequence(
  self : Writer,
  values : ArrayView[Double],
) -> Unit {
  self.write_u32(values.length().reinterpret_as_uint())
  self.write_f64_array(values)
}

///|
/// Write a CDR fixed-size `float32` array without a length prefix.
pub fn Writer::write_f32_array(
  self : Writer,
  values : ArrayView[Float],
) -> Unit {
  self.align(4)
  let length = values.length()
  if length >= CDR_BULK_ARRAY_THRESHOLD {
    let byte_length = length * 4
    let bytes = FixedArray::make(byte_length, b'\x00')
    let mut offset = 0
    for value in values {
      bytes.unsafe_write_uint32_le(offset, value.reinterpret_as_uint())
      offset += 4
    }
    self.current.write_bytesview(
      Bytes::from_array(bytes.unsafe_view(start=0, end=byte_length)),
    )
    return
  }
  for value in values {
    self.current.write_float_le(value)
  }
}

///|
/// Write a CDR `float32` sequence with a uint32 length prefix.
pub fn Writer::write_f32_sequence(
  self : Writer,
  values : ArrayView[Float],
) -> Unit {
  self.write_u32(values.length().reinterpret_as_uint())
  self.write_f32_array(values)
}

///|
/// Write a CDR fixed-size signed 32-bit array without a length prefix.
pub fn Writer::write_i32_array(
  self : Writer,
  values : ArrayView[Int32],
) -> Unit {
  self.align(4)
  let length = values.length()
  if length >= CDR_BULK_ARRAY_THRESHOLD {
    let byte_length = length * 4
    let bytes = FixedArray::make(byte_length, b'\x00')
    let mut offset = 0
    for value in values {
      bytes.unsafe_write_uint32_le(offset, value.reinterpret_as_uint())
      offset += 4
    }
    self.current.write_bytesview(
      Bytes::from_array(bytes.unsafe_view(start=0, end=byte_length)),
    )
    return
  }
  for value in values {
    self.current.write_int_le(value)
  }
}

///|
/// Write a CDR signed 32-bit sequence with a uint32 length prefix.
pub fn Writer::write_i32_sequence(
  self : Writer,
  values : ArrayView[Int32],
) -> Unit {
  self.write_u32(values.length().reinterpret_as_uint())
  self.write_i32_array(values)
}

///|
/// Write a CDR fixed-size unsigned 32-bit array without a length prefix.
pub fn Writer::write_u32_array(
  self : Writer,
  values : ArrayView[UInt32],
) -> Unit {
  self.align(4)
  let length = values.length()
  if length >= CDR_BULK_ARRAY_THRESHOLD {
    let byte_length = length * 4
    let bytes = FixedArray::make(byte_length, b'\x00')
    let mut offset = 0
    for value in values {
      bytes.unsafe_write_uint32_le(offset, value)
      offset += 4
    }
    self.current.write_bytesview(
      Bytes::from_array(bytes.unsafe_view(start=0, end=byte_length)),
    )
    return
  }
  for value in values {
    self.current.write_uint_le(value)
  }
}

///|
/// Write a CDR unsigned 32-bit sequence with a uint32 length prefix.
pub fn Writer::write_u32_sequence(
  self : Writer,
  values : ArrayView[UInt32],
) -> Unit {
  self.write_u32(values.length().reinterpret_as_uint())
  self.write_u32_array(values)
}
