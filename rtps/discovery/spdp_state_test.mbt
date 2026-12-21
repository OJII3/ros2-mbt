///|
fn state_test_participant(
  id : Byte,
  seconds : Int32,
  nanos : UInt32,
) -> @discovery.SpdpParticipantData {
  let prefix = @core.GuidPrefix::from_array([
    id, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
  ]).unwrap()
  @discovery.SpdpParticipantData::new(
    @core.Guid::new(prefix, @core.EntityId::new(b"abc", 0xC1).unwrap()),
    @core.VendorId::new(1, 15),
    0,
    seconds,
    nanos,
    3U,
  )
}

///|
fn state_test_announce(
  state : @discovery.SpdpState,
  participant : @discovery.SpdpParticipantData,
  now_ms : Int64,
) -> (@discovery.SpdpState, Array[@discovery.ParticipantEvent]) {
  state.receive(
    participant.to_data_submessage(
      @core.EntityId::unknown(),
      @core.EntityId::unknown(),
      1L,
    ),
    now_ms,
  )
}

///|
test "SPDP deadlines include equality, refresh, and rediscovery" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 500_000_000U)
  let (next, events) = state_test_announce(state, remote, 100L)
  state = next
  assert_true(events[0] is Participant(_))
  assert_eq(state.next_deadline(), Some(1600L))
  let (next, events) = state.expire(1599L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state_test_announce(state, remote, 1599L)
  state = next
  assert_true(events[0] is Participant(_))
  assert_eq(state.next_deadline(), Some(3099L))
  let (next, events) = state.expire(1600L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state.expire(3098L)
  state = next
  assert_eq(events.length(), 0)
  let (next, removed) = state.expire(3099L)
  state = next
  assert_eq(removed.length(), 1)
  assert_true(
    removed[0] is ParticipantRemoved(guid) && guid == remote.participant_guid(),
  )
  assert_eq(state.next_deadline(), None)
  let (next, events) = state.expire(4000L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state_test_announce(state, remote, 5000L)
  state = next
  assert_eq(events.length(), 1)
  assert_eq(state.next_deadline(), Some(6500L))
  let (next, events) = state.expire(6501L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP zero and fractional leases round up to milliseconds" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let (next, _) = state_test_announce(
    state,
    state_test_participant(1, 0, 1U),
    10L,
  )
  state = next
  assert_eq(state.next_deadline(), Some(11L))
  let (next, events) = state.expire(10L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state.expire(11L)
  state = next
  assert_eq(events.length(), 1)
  let (next, _) = state_test_announce(
    state,
    state_test_participant(1, 0, 0U),
    11L,
  )
  state = next
  let (next, events) = state.expire(11L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP finite and infinite leases can replace each other" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let finite = state_test_participant(1, 1, 0U)
  let infinite = state_test_participant(1, 0x7FFFFFFF, 0xFFFFFFFFU)
  let (next, _) = state_test_announce(state, finite, 0L)
  state = next
  let (next, _) = state_test_announce(state, infinite, 1L)
  state = next
  assert_eq(state.next_deadline(), None)
  let (next, events) = state.expire(10_000_000_000L)
  state = next
  assert_eq(events.length(), 0)
  let (next, _) = state_test_announce(state, finite, 10_000_000_000L)
  state = next
  let (next, events) = state.expire(10_000_001_000L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP dispose removes leases and allows rediscovery" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 0U)
  let (next, _) = state_test_announce(state, remote, 0L)
  state = next
  let dispose = remote.to_dispose_data_submessage(
    @core.EntityId::unknown(),
    @core.EntityId::unknown(),
    2L,
  )
  let (next, events) = state.receive(dispose, 100L)
  state = next
  assert_true(
    events[0] is ParticipantRemoved(guid) && guid == remote.participant_guid(),
  )
  assert_eq(state.next_deadline(), None)
  let (next, events) = state.expire(1000L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state.receive(dispose, 1000L)
  state = next
  assert_eq(events.length(), 1)
  let (next, _) = state_test_announce(state, remote, 2000L)
  state = next
  let (next, events) = state.expire(3000L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP selects earliest deadline and retains unrelated participants" {
  let local_participant = state_test_participant(0, 60, 0U)
  let mut state = @discovery.SpdpState::new(local_participant)
  let (next, _) = state_test_announce(state, local_participant, 0L)
  state = next
  assert_eq(state.next_deadline(), None)
  let (next, _) = state_test_announce(
    state,
    state_test_participant(1, 3, 0U),
    0L,
  )
  state = next
  let (next, _) = state_test_announce(
    state,
    state_test_participant(2, 1, 0U),
    0L,
  )
  state = next
  assert_eq(state.next_deadline(), Some(1000L))
  let (next, events) = state.expire(1000L)
  state = next
  assert_eq(events.length(), 1)
  assert_eq(state.next_deadline(), Some(3000L))
  assert_eq(state.participants().length(), 1)
  let (next, events) = state.expire(3000L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP long leases retain their absolute deadline" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let (next, _) = state_test_announce(
    state,
    state_test_participant(1, 0x7FFFFFFF, 0U),
    0L,
  )
  state = next
  assert_eq(state.next_deadline(), Some(2147483647000L))
  let (next, events) = state.expire(2147483647L)
  state = next
  assert_eq(events.length(), 0)
  let (next, events) = state.expire(2147483647000L)
  state = next
  assert_eq(events.length(), 1)
}

///|
test "SPDP receive expires before same-deadline rediscovery under traffic" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 0U)
  let (next, _) = state_test_announce(state, remote, 0L)
  state = next
  for now in [1000L, 2000L, 4000L] {
    let (next, events) = state_test_announce(state, remote, now)
    state = next
    assert_eq(events.length(), 2)
    assert_true(
      events[0] is ParticipantRemoved(guid) && guid == remote.participant_guid(),
    )
    assert_true(
      events[1] is Participant(participant) &&
      participant.participant_guid() == remote.participant_guid(),
    )
    assert_eq(state.next_deadline(), Some(now + 1000L))
    assert_eq(state.participants().length(), 1)
  }
}

///|
test "SPDP state participant snapshots isolate nested locator arrays" {
  let state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 60, 0U)
  let locator = @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7400).unwrap()
  remote.add_metatraffic_unicast(locator)
  let (state, events) = state_test_announce(state, remote, 0L)
  let stored = state.participants()
  stored[0].add_metatraffic_unicast(
    @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7401).unwrap(),
  )
  assert_eq(state.participants()[0].metatraffic_unicast_locators().length(), 1)
  match events[0] {
    Participant(event) => {
      event.add_metatraffic_unicast(
        @core.Locator::udp_v4(b"\x7F\x00\x00\x01", 7402).unwrap(),
      )
      assert_eq(
        state.participants()[0].metatraffic_unicast_locators().length(),
        1,
      )
    }
    ParticipantRemoved(_) => fail("expected a participant event")
  }
}

///|
test "SPDP invalid receive still expires due participants" {
  let mut state = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 0U)
  let (next, _) = state_test_announce(state, remote, 0L)
  state = next
  let wrong_domain = @discovery.SpdpParticipantData::new(
    remote.participant_guid(),
    remote.vendor_id(),
    99,
    60,
    0U,
    3U,
  )
  let (next, events) = state_test_announce(state, wrong_domain, 1000L)
  state = next
  assert_eq(events.length(), 1)
  assert_true(
    events[0] is ParticipantRemoved(guid) && guid == remote.participant_guid(),
  )
  assert_eq(state.next_deadline(), None)
}

///|
test "SPDP transitions leave the input state unchanged" {
  let initial = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 0U)
  let (active, _) = state_test_announce(initial, remote, 0L)
  assert_eq(initial.participants().length(), 0)
  assert_eq(initial.next_deadline(), None)
  let (expired, expired_events) = active.expire(1000L)
  assert_eq(expired_events.length(), 1)
  assert_eq(active.participants().length(), 1)
  assert_eq(active.next_deadline(), Some(1000L))
  assert_eq(expired.participants().length(), 0)
  assert_eq(expired.next_deadline(), None)

  let refreshed = state_test_participant(1, 5, 0U)
  let (refreshed_state, refresh_events) = state_test_announce(
    active, refreshed, 100L,
  )
  assert_eq(refresh_events.length(), 1)
  assert_eq(active.participants()[0].lease_seconds(), 1)
  assert_eq(active.next_deadline(), Some(1000L))
  assert_eq(refreshed_state.participants()[0].lease_seconds(), 5)
  assert_eq(refreshed_state.next_deadline(), Some(5100L))

  let dispose = refreshed.to_dispose_data_submessage(
    @core.EntityId::unknown(),
    @core.EntityId::unknown(),
    2L,
  )
  let (disposed, dispose_events) = refreshed_state.receive(dispose, 200L)
  assert_eq(dispose_events.length(), 1)
  assert_eq(refreshed_state.participants().length(), 1)
  assert_eq(refreshed_state.next_deadline(), Some(5100L))
  assert_eq(disposed.participants().length(), 0)
}

///|
test "SPDP transitions from the same state are repeatable" {
  let initial = @discovery.SpdpState::new(state_test_participant(0, 60, 0U))
  let remote = state_test_participant(1, 1, 0U)
  let (active, _) = state_test_announce(initial, remote, 0L)
  let (first_state, first_events) = state_test_announce(active, remote, 1000L)
  let (second_state, second_events) = state_test_announce(active, remote, 1000L)
  assert_eq(first_events.length(), 2)
  assert_eq(second_events.length(), 2)
  assert_true(first_events[0] is ParticipantRemoved(_))
  assert_true(second_events[0] is ParticipantRemoved(_))
  assert_true(first_events[1] is Participant(_))
  assert_true(second_events[1] is Participant(_))
  assert_eq(first_state.next_deadline(), second_state.next_deadline())
  assert_eq(
    first_state.participants().length(),
    second_state.participants().length(),
  )
  assert_eq(active.next_deadline(), Some(1000L))
  assert_eq(active.participants().length(), 1)
}
