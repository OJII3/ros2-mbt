///|
/// Create a managed action client that registers its three service client
/// endpoint pairs and reliable feedback/status subscriptions, discovers the
/// remote action server, constructs the composed client, and owns all created
/// resources.
///
/// Discovery and construction are transactional: any failure rolls back the
/// registered local endpoints. On success, `RosActionClient::close`
/// unregisters all local endpoints. All endpoints share the participant
/// user-data socket.
async fn create_action_client_with_dispatch(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format : @rmw_dds.RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : @rmw_dds.RosDispatchOwnership,
) -> Result[RosActionClient, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let ownership = @rmw_dds.RosOwnedResources::new(self)
  let built_clients : Array[@rmw_dds.RosServiceClient] = []
  let built_subscriptions : Array[@rmw_dds.ReliableRosSubscription] = []
  let result = ownership.complete_or_rollback(async fn() {
    let send_goal = action.send_goal_service()
    let get_result = action.get_result_service()
    let cancel_goal = action.cancel_goal_service()
    let (send_goal_request_id, send_goal_response_id) = match
      self.register_managed_service_client(
        send_goal,
        ownership,
        request_type_hash=type_hashes.send_goal_request(),
        response_type_hash=type_hashes.send_goal_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (get_result_request_id, get_result_response_id) = match
      self.register_managed_service_client(
        get_result,
        ownership,
        request_type_hash=type_hashes.get_result_request(),
        response_type_hash=type_hashes.get_result_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (cancel_goal_request_id, cancel_goal_response_id) = match
      self.register_managed_service_client(
        cancel_goal,
        ownership,
        request_type_hash=type_hashes.cancel_goal_request(),
        response_type_hash=type_hashes.cancel_goal_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let feedback_reader_id = match self.allocate_endpoint_id(0x04) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    ownership.track_endpoint(feedback_reader_id)
    let status_reader_id = match self.allocate_endpoint_id(0x04) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    ownership.track_endpoint(status_reader_id)
    let feedback_qos = @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_VOLATILE,
      @rtps_discovery.HISTORY_KEEP_LAST,
      10,
    )
    let status_qos = @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
      @rtps_discovery.HISTORY_KEEP_LAST,
      1,
    )
    if self.register_topic_endpoint(
        action.feedback_topic(),
        Subscription,
        feedback_reader_id,
        feedback_qos,
        type_hash=type_hashes.feedback(),
      )
      is Err(message) {
      return Err(message)
    }
    if self.register_topic_endpoint(
        action.status_topic(),
        Subscription,
        status_reader_id,
        status_qos,
        type_hash=type_hashes.status(),
      )
      is Err(message) {
      return Err(message)
    }
    let endpoints = match
      RosActionEndpoints::discover(self, action, timeout_ms~) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let send_goal_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(endpoints.send_goal_response_publication())
    }
    let get_result_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(
          endpoints.get_result_response_publication(),
        )
    }
    let cancel_goal_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(
          endpoints.cancel_goal_response_publication(),
        )
    }
    let send_goal_client = match
      @rmw_dds.RosServiceClient::new_with_dispatch(
        self.service_client_config(
          send_goal,
          send_goal_request_id,
          endpoints.send_goal_request_subscription(),
          send_goal_response_id,
          endpoints.send_goal_response_publication(),
        ),
        send_goal_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(send_goal_client)
    let get_result_client = match
      @rmw_dds.RosServiceClient::new_with_dispatch(
        self.service_client_config(
          get_result,
          get_result_request_id,
          endpoints.get_result_request_subscription(),
          get_result_response_id,
          endpoints.get_result_response_publication(),
        ),
        get_result_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(get_result_client)
    let cancel_goal_client = match
      @rmw_dds.RosServiceClient::new_with_dispatch(
        self.service_client_config(
          cancel_goal,
          cancel_goal_request_id,
          endpoints.cancel_goal_request_subscription(),
          cancel_goal_response_id,
          endpoints.cancel_goal_response_publication(),
        ),
        cancel_goal_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_clients.push(cancel_goal_client)
    let feedback_subscription = match
      @rmw_dds.ReliableRosSubscription::new_with_dispatch(
        {
          topic: action.feedback_topic(),
          socket: self.user_socket(),
          guid_prefix: self.local_participant_guid().prefix(),
          vendor_id: self.local_vendor_id(),
          reader_id: feedback_reader_id,
          publication: endpoints.feedback_publication(),
        },
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_subscriptions.push(feedback_subscription)
    let status_subscription = match
      @rmw_dds.ReliableRosSubscription::new_with_dispatch(
        {
          topic: action.status_topic(),
          socket: self.user_socket(),
          guid_prefix: self.local_participant_guid().prefix(),
          vendor_id: self.local_vendor_id(),
          reader_id: status_reader_id,
          publication: endpoints.status_publication(),
        },
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_subscriptions.push(status_subscription)
    let client = match
      RosActionClient::new({
        action,
        send_goal_client,
        get_result_client,
        cancel_goal_client,
        feedback_subscription,
        status_subscription,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    client.ownership = Some(ownership)
    Ok(client)
  })
  match result {
    Ok(client) => Ok(client)
    Err(message) => {
      for client in built_clients {
        ignore(client.close())
      }
      for subscription in built_subscriptions {
        subscription.abort_dispatch()
      }
      Err(message)
    }
  }
}

///|
/// Create a managed action client bound to the participant dispatcher.
pub async fn ros_participant_create_action_client(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  create_action_client_with_dispatch(
    self,
    action,
    type_hashes,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Managed typed action client constructor using the action descriptor from
/// `action_type`. Wire type hashes are supplied explicitly by `type_hashes`.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] ros_participant_create_action_client_for(
  self : @rmw_dds.RosParticipant,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionClient, @errors.RosError] {
  ros_participant_create_action_client(
    self,
    action_type.action(),
    type_hashes,
    wire_format?,
    timeout_ms~,
  )
}

///|
/// Create a managed action server that registers its three service server
/// endpoint pairs and feedback/status topic publications, discovers the remote
/// action client, constructs the composed server, and owns all registered
/// endpoints.
///
/// Discovery and construction are transactional: any failure rolls back the
/// registered local endpoints. On success, `RosActionServer::close`
/// unregisters all local endpoints. Sockets are borrowed from the participant.
async fn create_action_server_with_dispatch(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format : @rmw_dds.RosServiceWireFormat?,
  timeout_ms : Int32,
  dispatch : @rmw_dds.RosDispatchOwnership,
) -> Result[RosActionServer, @errors.RosError] {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if timeout_ms <= 0 {
    return Err(
      @errors.RosError::invalid_argument(
        "the discovery wait timeout must be positive",
      ),
    )
  }
  let dispatcher = match dispatch {
    Dispatched(dispatcher, _) => dispatcher
    DirectSocket =>
      return Err(
        @errors.RosError::invalid_state(
          "managed action endpoints require a dispatcher owner",
        ),
      )
  }
  let ownership = @rmw_dds.RosOwnedResources::new(self)
  let built_servers : Array[@rmw_dds.RosServiceServer] = []
  let built_publishers : Array[@rmw_dds.ReliableRosPublisher] = []
  let result = ownership.complete_or_rollback(async fn() {
    let send_goal = action.send_goal_service()
    let get_result = action.get_result_service()
    let cancel_goal = action.cancel_goal_service()
    let (send_goal_request_id, send_goal_response_id) = match
      self.register_managed_service_server(
        send_goal,
        ownership,
        request_type_hash=type_hashes.send_goal_request(),
        response_type_hash=type_hashes.send_goal_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (get_result_request_id, get_result_response_id) = match
      self.register_managed_service_server(
        get_result,
        ownership,
        request_type_hash=type_hashes.get_result_request(),
        response_type_hash=type_hashes.get_result_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let (cancel_goal_request_id, cancel_goal_response_id) = match
      self.register_managed_service_server(
        cancel_goal,
        ownership,
        request_type_hash=type_hashes.cancel_goal_request(),
        response_type_hash=type_hashes.cancel_goal_response(),
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let feedback_writer_id = match self.allocate_endpoint_id(0x03) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    ownership.track_endpoint(feedback_writer_id)
    let status_writer_id = match self.allocate_endpoint_id(0x03) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    ownership.track_endpoint(status_writer_id)
    let feedback_qos = @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_VOLATILE,
      @rtps_discovery.HISTORY_KEEP_LAST,
      10,
    )
    let status_qos = @rtps_discovery.SedpQos::new(
      @rtps_discovery.RELIABILITY_RELIABLE,
      @rtps_discovery.DURABILITY_TRANSIENT_LOCAL,
      @rtps_discovery.HISTORY_KEEP_LAST,
      1,
    )
    if self.register_topic_endpoint(
        action.feedback_topic(),
        Publication,
        feedback_writer_id,
        feedback_qos,
        type_hash=type_hashes.feedback(),
      )
      is Err(message) {
      return Err(message)
    }
    if self.register_topic_endpoint(
        action.status_topic(),
        Publication,
        status_writer_id,
        status_qos,
        type_hash=type_hashes.status(),
      )
      is Err(message) {
      return Err(message)
    }
    let endpoints = match
      RosActionServerEndpoints::discover(self, action, timeout_ms~) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let send_goal_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(endpoints.send_goal_request_publication())
    }
    let get_result_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(endpoints.get_result_request_publication())
    }
    let cancel_goal_wire_format = match wire_format {
      Some(value) => value
      None =>
        self.service_wire_format_for(
          endpoints.cancel_goal_request_publication(),
        )
    }
    let send_goal_server = match
      @rmw_dds.RosServiceServer::new_with_dispatch(
        self.service_server_config(
          send_goal,
          send_goal_request_id,
          endpoints.send_goal_request_publication(),
          send_goal_response_id,
          endpoints.send_goal_response_subscription(),
        ),
        send_goal_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_servers.push(send_goal_server)
    let get_result_server = match
      @rmw_dds.RosServiceServer::new_with_dispatch(
        self.service_server_config(
          get_result,
          get_result_request_id,
          endpoints.get_result_request_publication(),
          get_result_response_id,
          endpoints.get_result_response_subscription(),
        ),
        get_result_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_servers.push(get_result_server)
    let cancel_goal_server = match
      @rmw_dds.RosServiceServer::new_with_dispatch(
        self.service_server_config(
          cancel_goal,
          cancel_goal_request_id,
          endpoints.cancel_goal_request_publication(),
          cancel_goal_response_id,
          endpoints.cancel_goal_response_subscription(),
        ),
        cancel_goal_wire_format,
        dispatch,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_servers.push(cancel_goal_server)
    let feedback_publisher = match
      @rmw_dds.ReliableRosPublisher::new_with_dispatch(
        {
          topic: action.feedback_topic(),
          socket: self.user_socket(),
          guid_prefix: self.local_participant_guid().prefix(),
          vendor_id: self.local_vendor_id(),
          writer_id: feedback_writer_id,
          first_sequence_number: 1L,
        },
        Some(endpoints.feedback_subscription()),
        dispatcher,
        None,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_publishers.push(feedback_publisher)
    let status_publisher = match
      @rmw_dds.ReliableRosPublisher::new_with_dispatch(
        {
          topic: action.status_topic(),
          socket: self.user_socket(),
          guid_prefix: self.local_participant_guid().prefix(),
          vendor_id: self.local_vendor_id(),
          writer_id: status_writer_id,
          first_sequence_number: 1L,
        },
        Some(endpoints.status_subscription()),
        dispatcher,
        None,
      ) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    built_publishers.push(status_publisher)
    let server = match
      RosActionServer::new({
        action,
        send_goal_server,
        get_result_server,
        cancel_goal_server,
        feedback_publisher,
        status_publisher,
      }) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    server.ownership = Some(ownership)
    Ok(server)
  })
  match result {
    Ok(server) => Ok(server)
    Err(message) => {
      for server in built_servers {
        ignore(server.close())
      }
      for publisher in built_publishers {
        publisher.stop_dispatch()
      }
      Err(message)
    }
  }
}

///|
/// Create a managed action server bound to the participant dispatcher.
pub async fn ros_participant_create_action_server(
  self : @rmw_dds.RosParticipant,
  action : @ros_types.RosAction,
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  create_action_server_with_dispatch(
    self,
    action,
    type_hashes,
    wire_format,
    timeout_ms,
    self.dispatch_ownership(),
  )
}

///|
/// Managed typed action server constructor using the action descriptor from
/// `action_type`. Wire type hashes are supplied explicitly by `type_hashes`.
pub async fn[GoalMsg, ResultMsg, FeedbackMsg] ros_participant_create_action_server_for(
  self : @rmw_dds.RosParticipant,
  action_type : @ros_types.RosActionType[GoalMsg, ResultMsg, FeedbackMsg],
  type_hashes : @ros_types.RosActionTypeHashes,
  wire_format? : @rmw_dds.RosServiceWireFormat,
  timeout_ms~ : Int32 = @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
) -> Result[RosActionServer, @errors.RosError] {
  ros_participant_create_action_server(
    self,
    action_type.action(),
    type_hashes,
    wire_format?,
    timeout_ms~,
  )
}
