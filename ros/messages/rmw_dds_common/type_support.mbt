///|
/// Return the `rmw_dds_common/msg/Gid` wire identity and codecs.
pub fn Gid::type_support() -> Result[
  @message_type.RosMessageType[Gid],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rmw_dds_common",
    "msg",
    "Gid",
    "RIHS01_ab6f21cfbb0a6dbb837161e1110c2051a2850ed9f9c53944d7115d9bcebedf71",
    Gid::to_cdr_bytes,
    Gid::from_cdr_bytes,
    Gid::write_cdr,
    Gid::read_cdr,
  )
}

///|
/// Return the `rmw_dds_common/msg/NodeEntitiesInfo` wire identity and codecs.
pub fn NodeEntitiesInfo::type_support() -> Result[
  @message_type.RosMessageType[NodeEntitiesInfo],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rmw_dds_common",
    "msg",
    "NodeEntitiesInfo",
    "RIHS01_8ffef65ee2d088c63b1e8fcd31e800ba9fc8dbe0ee15ca60d1676de5218087a7",
    NodeEntitiesInfo::to_cdr_bytes,
    NodeEntitiesInfo::from_cdr_bytes,
    NodeEntitiesInfo::write_cdr,
    NodeEntitiesInfo::read_cdr,
  )
}

///|
/// Return the `rmw_dds_common/msg/ParticipantEntitiesInfo` wire identity and
/// codecs.
pub fn ParticipantEntitiesInfo::type_support() -> Result[
  @message_type.RosMessageType[ParticipantEntitiesInfo],
  @errors.RosError,
] {
  @message_type.RosMessageType::from_parts(
    "rmw_dds_common",
    "msg",
    "ParticipantEntitiesInfo",
    "RIHS01_91a0593bacdcc50ea9bdcf849a938b128412cc1ea821245c663bcd26f83c295e",
    ParticipantEntitiesInfo::to_cdr_bytes,
    ParticipantEntitiesInfo::from_cdr_bytes,
    ParticipantEntitiesInfo::write_cdr,
    ParticipantEntitiesInfo::read_cdr,
  )
}
