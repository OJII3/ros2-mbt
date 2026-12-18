///|
/// Serve one `example_interfaces/srv/AddTwoInts` request over ROS 2 DDS.
async fn main {
  let config = match @config.load() {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let prefix = match
    @rtps.GuidPrefix::from_array([
      0x4D, 0x42, 0x54, 0x52, 0x50, 0x53, 0, 0, 0, 0, 0, 44,
    ]) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let vendor_id = @rtps.VendorId::new(1, 15)
  let service = match
    @ros.RosService::new("/add_two_ints", "example_interfaces", "AddTwoInts") {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let request_reader_id = match @rtps.EntityId::new(b"\x00\x00\x2C", 0x04) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let response_writer_id = match @rtps.EntityId::new(b"\x00\x00\x2D", 0x03) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  let participant = match
    @transport.RosParticipant::new_ddsi(
      {
        guid_prefix: prefix,
        vendor_id,
        domain_id: config.domain_id,
        participant_id: 44U,
        ip: config.ip,
        lease_seconds: 60,
        first_sequence_number: 1L,
      },
      multicast_interface?=config.multicast_interface,
    ) {
    Ok(value) => value
    Err(message) => {
      println(message.to_string())
      return
    }
  }
  match participant.set_ros_node_identity("/demo", "moon_add_two_ints_server") {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match participant.register_default_ros_discovery_info() {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  match
    participant.register_service_server(
      service,
      request_reader_id,
      response_writer_id,
      request_type_hash="RIHS01_000c5fd92d6b2e1a05949348f584d6d652adea1e92d691792011ac2273508302",
      response_type_hash="RIHS01_de5c030d4af33cba2749310b249737b631594703f9300495f48bffb2b44dcc2f",
    ) {
    Ok(_) => ()
    Err(message) => {
      println(message.to_string())
      participant.close()
      return
    }
  }
  eprintln("SERVICE_SERVER_READY")
  match
    serve_once(
      participant, service, prefix, vendor_id, request_reader_id, response_writer_id,
    ) {
    Ok(_) => println("served AddTwoInts request")
    Err(message) => println(message.to_string())
  }
  participant.close()
}

///|
priv enum ServerEvent {
  Incoming(Result[(@rtps.Message, @socket.Addr), @errors.RosError])
  Discovered(
    Result[(@rtps.SedpEndpointData, @rtps.SedpEndpointData), @errors.RosError],
  )
  Heartbeat
}

///|
async fn serve_once(
  participant : @transport.RosParticipant,
  service : @ros.RosService,
  prefix : @rtps.GuidPrefix,
  vendor_id : @rtps.VendorId,
  request_reader_id : @rtps.EntityId,
  response_writer_id : @rtps.EntityId,
) -> Result[Unit, @errors.RosError] {
  let mut result : Result[Unit, @errors.RosError] = Err(
    @errors.RosError::invalid_state("service dispatcher stopped"),
  )
  @async.with_task_group() <| group => {
    let events : @aqueue.Queue[ServerEvent] = Queue(kind=Unbounded)
    group.spawn_bg(no_wait=true) <| () => {
      let result = participant.wait_for_service_endpoints(
        service,
        Publication,
        Subscription,
      )
      events.put(Discovered(result))
      if result is Ok(_) {
        while true {
          match participant.receive_discovery_once() {
            Ok(_) => ()
            Err(message) => {
              events.put(Discovered(Err(message)))
              break
            }
          }
        }
      }
    }
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        let incoming = participant.receive_user_message()
        events.put(Incoming(incoming))
        if incoming is Err(_) {
          break
        }
      }
    }
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        events.put(Heartbeat)
        @async.sleep(1000)
      }
    }
    let mut server : @transport.RosServiceServer? = None
    let early_requests : Array[(@rtps.Message, @socket.Addr)] = []
    while true {
      match events.get() {
        Heartbeat => {
          match participant.announce_spdp_once() {
            Ok(_) => ()
            Err(message) => {
              result = Err(message)
              return
            }
          }
          match participant.send_ros_discovery_heartbeats() {
            Ok(_) => ()
            Err(message) => {
              result = Err(message)
              return
            }
          }
        }
        Discovered(Err(message)) | Incoming(Err(message)) => {
          result = Err(message)
          return
        }
        Discovered(Ok((request_publication, response_subscription))) => {
          let wire_format = match
            participant
            .graph()
            .participant_vendor_id(request_publication.participant_guid()) {
            Some(vendor) if vendor == @rtps.VendorId::new(1, 16) =>
              @transport.RosServiceWireFormat::CycloneDdsPayload
            _ => DdsRpcInline
          }
          let ready = match
            @transport.RosServiceServer::new(
              {
                service,
                request_socket: participant.user_socket(),
                response_socket: participant.user_socket(),
                guid_prefix: prefix,
                vendor_id,
                request_reader_id,
                request_publication,
                response_writer_id,
                response_subscription,
                first_response_sequence_number: 1L,
              },
              wire_format~,
            ) {
            Ok(server) => server
            Err(message) => {
              result = Err(message)
              return
            }
          }
          for (message, source) in early_requests {
            match ready.handle_message(message, source) {
              Ok(_) => ()
              Err(message) => {
                result = Err(message)
                return
              }
            }
          }
          early_requests.clear()
          server = Some(ready)
        }
        Incoming(Ok((message, source))) =>
          match server {
            Some(server) =>
              match server.handle_message(message, source) {
                Ok(_) => ()
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
            None => {
              // Preserve requests that arrive before both client endpoints.
              let mut is_request = false
              for submessage in message.submessages() {
                match submessage.id() {
                  Data =>
                    match @rtps.DataSubmessage::from_submessage(submessage) {
                      Ok(data) if data.reader_id() == request_reader_id ||
                        data.reader_id() == @rtps.EntityId::unknown() =>
                        is_request = true
                      _ => ()
                    }
                  DataFrag =>
                    match
                      @rtps.DataFragSubmessage::from_submessage(submessage) {
                      Ok(data) if data.reader_id() == request_reader_id ||
                        data.reader_id() == @rtps.EntityId::unknown() =>
                        is_request = true
                      _ => ()
                    }
                  _ => ()
                }
              }
              if is_request {
                early_requests.push((message, source))
              }
            }
          }
      }
      match server {
        Some(server) =>
          match server.take_request() {
            Ok(Some((payload, identity, _))) => {
              let reader = match @cdr.Reader::from_bytes(payload) {
                Ok(reader) => reader
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              let a = match reader.read_i64() {
                Ok(value) => value
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              let b = match reader.read_i64() {
                Ok(value) => value
                Err(message) => {
                  result = Err(message)
                  return
                }
              }
              let response = @cdr.Writer::new()
              response.write_i64(a + b)
              result = server.respond(identity, response.to_bytes())
              return
            }
            Ok(None) => ()
            Err(message) => {
              result = Err(message)
              return
            }
          }
        None => ()
      }
    } nobreak {
      result = Err(
        @errors.RosError::invalid_state("service dispatcher stopped"),
      )
    }
  }
  result
}
