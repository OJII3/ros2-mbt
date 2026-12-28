///|
/// Largest RTPS `SequenceNumber` (RTPS 2.3 §8.3.5.2): 2^63 - 1. A writer that
/// commits this sequence cannot allocate another one.
pub const RTPS_MAX_SEQUENCE_NUMBER : Int64 = 0x7FFFFFFFFFFFFFFFL

///|
/// Width of the `SequenceNumberSet` and `FragmentNumberSet` bitmaps
/// (RTPS 2.3 §9.4.2.6, §9.4.2.11). A `numBits` above this is malformed.
pub const RTPS_MAX_BITMAP_BITS : Int32 = 256

///|
/// `RTPS_MAX_BITMAP_BITS` in the `UInt32` type that carries `numBits` on the
/// wire.
pub const RTPS_MAX_BITMAP_BITS_U32 : UInt32 = 256U
