///|
/// RMW context contract implemented for a DDS participant.
pub impl @rmw.Context for RosParticipant with fn graph(self) {
  RosParticipant::to_rmw_graph(self)
}

///|
/// RMW context close rejects a context handle consumed by `create_node` with
/// `InvalidState` because ownership moved to the returned node; use the
/// node's close/dispose path (or the inherent `RosParticipant::close`) to
/// release the shared participant in that case. See the inherent participant
/// close documentation for the intentional split.
pub impl @rmw.Context for RosParticipant with fn close(self) {
  if self.is_context_consumed() {
    return Err(
      @errors.RosError::invalid_state(
        "the ROS participant context was consumed by create_node",
      ),
    )
  }
  RosParticipant::close(self)
  Ok(())
}

///|
/// RMW context factory implemented for a DDS participant.
///
/// `create_node` consumes the `RosParticipant` as the context and returns the
/// participant's single node, a `RosMiddleware` handle. The node identity is
/// configured on the participant, so a second call is rejected with
/// `InvalidState` rather than overwriting it, and a closed participant is
/// rejected without creating middleware. The existing-node check, the
/// consumed-context transition, and the node identity assignment are atomic
/// under the participant state lock, so concurrent calls cannot both succeed.
/// The original context handle is consumed: `@rmw.Context::close`, the public
/// `RosParticipant::ensure_open`, participant service factories, and
/// `into_parts` reject it with `InvalidState`. The returned node continues to
/// use the shared participant through its middleware handle. Closing the node
/// closes the participant. If setup fails after the middleware is created, the
/// middleware closes the participant before returning the error.
pub impl @rmw.ContextFactory for RosParticipant with fn create_node(
  self,
  node_name,
  node_namespace,
) {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  let lock = @async.Mutex()
  let middleware = RosMiddleware::new(
    self,
    RosEndpointDispatcher::new_buffering_unmatched(),
    lock,
  )
  match self.claim_ros_node_identity(node_namespace, node_name) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match middleware.trigger_default_ros_discovery_info() {
    Ok(_) => ()
    Err(message) => {
      middleware.close()
      return Err(message)
    }
  }
  let node : &@rmw.Node = middleware
  Ok(node)
}

///|
/// RMW node contract implemented for the node middleware handle.
pub impl @rmw.Node for RosMiddleware with fn set_node_identity(
  self,
  node_name,
  node_namespace,
) {
  RosMiddleware::set_node_identity(self, node_namespace, node_name)
}

///|
pub impl @rmw.Node for RosMiddleware with fn graph(self) {
  RosMiddleware::participant(self).to_rmw_graph()
}

///|
pub impl @rmw.Node for RosMiddleware with fn close(self) {
  RosMiddleware::close(self)
  Ok(())
}

///|
/// RMW publisher contract implemented for the middleware publisher.
pub impl @rmw.Publisher for MiddlewarePublisher with fn publish(self, payload) {
  MiddlewarePublisher::publish(self, payload)
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn topic_name(self) {
  self.info.ros_topic_name
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn type_name(self) {
  self.info.ros_type_name
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn type_hash(self) {
  self.info.type_hash
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn qos(self) {
  self.info.ros_qos
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn close(self) {
  MiddlewarePublisher::close(self)
}

///|
/// RMW subscription contract implemented for reliable ROS subscriptions.
pub impl @rmw.Subscription for ReliableRosSubscription with fn take(self) {
  match ReliableRosSubscription::receive(self) {
    Ok((payload, _source)) => Ok(Some(payload))
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Subscription for ReliableRosSubscription with fn topic_name(self) {
  self.topic().ros_name()
}

///|
pub impl @rmw.Subscription for ReliableRosSubscription with fn type_name(self) {
  self.topic().type_identity().to_type_path()
}

///|
pub impl @rmw.Subscription for ReliableRosSubscription with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Subscription for ReliableRosSubscription with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Subscription for ReliableRosSubscription with fn close(self) {
  self.close()
}

///|
/// RMW subscription contract implemented for best-effort ROS subscriptions.
pub impl @rmw.Subscription for RosSubscription with fn take(self) {
  match self.receive() {
    Ok((payload, _source)) => Ok(Some(payload))
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Subscription for RosSubscription with fn topic_name(self) {
  self.topic().ros_name()
}

///|
pub impl @rmw.Subscription for RosSubscription with fn type_name(self) {
  self.topic().type_identity().to_type_path()
}

///|
pub impl @rmw.Subscription for RosSubscription with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Subscription for RosSubscription with fn qos(self) {
  self.qos
}

///|
pub impl @rmw.Subscription for RosSubscription with fn close(self) {
  self.close()
  Ok(())
}

///|
/// RMW subscription contract implemented for the factory pull-based wrapper.
pub impl @rmw.Subscription for RmwSubscription with fn take(self) {
  RmwSubscription::take_payload(self)
}

///|
pub impl @rmw.Subscription for RmwSubscription with fn topic_name(self) {
  RmwSubscription::topic_name(self)
}

///|
pub impl @rmw.Subscription for RmwSubscription with fn type_name(self) {
  RmwSubscription::type_name(self)
}

///|
pub impl @rmw.Subscription for RmwSubscription with fn type_hash(self) {
  self.type_hash
}

///|
pub impl @rmw.Subscription for RmwSubscription with fn qos(self) {
  self.ros_qos
}

///|
pub impl @rmw.Subscription for RmwSubscription with fn close(self) {
  RmwSubscription::close(self)
}

///|
/// RMW client contract implemented for ROS service clients.
pub impl @rmw.Client for DdsServiceClient with fn call(self, payload) {
  let identity = match DdsServiceClient::request(self, payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match DdsServiceClient::receive_response(self, identity) {
    Ok((response, _source)) => Ok(response)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for DdsServiceClient with fn request(self, payload) {
  match DdsServiceClient::request(self, payload) {
    Ok(identity) => Ok(@rmw.RequestToken::new(identity.to_bytes()))
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for DdsServiceClient with fn receive_response(self, token) {
  let identity = match @core.SampleIdentity::from_bytes(token.to_bytes()) {
    Ok(value) => value
    Err(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service response token is invalid",
        ),
      )
  }
  match DdsServiceClient::receive_response(self, identity) {
    Ok((response, _source)) => Ok(response)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for DdsServiceClient with fn service_name(self) {
  self.service().ros_name()
}

///|
pub impl @rmw.Client for DdsServiceClient with fn type_name(self) {
  self.service().service_identity().to_type_path()
}

///|
pub impl @rmw.Client for DdsServiceClient with fn qos(self) {
  DdsServiceClient::qos(self)
}

///|
pub impl @rmw.Client for DdsServiceClient with fn close(self) {
  DdsServiceClient::close(self)
}

///|
/// RMW service contract implemented for ROS service servers.
pub impl @rmw.Service for DdsServiceServer with fn take_request(self) {
  match DdsServiceServer::take_request(self) {
    Ok(Some((payload, identity, _source))) =>
      Ok(
        Some(
          @rmw.ServiceRequest::new(
            payload,
            @rmw.RequestToken::new(identity.to_bytes()),
          ),
        ),
      )
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Service for DdsServiceServer with fn respond(
  self,
  request,
  payload,
) {
  let identity = match
    @core.SampleIdentity::from_bytes(request.token().to_bytes()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  DdsServiceServer::respond(self, identity, payload)
}

///|
pub impl @rmw.Service for DdsServiceServer with fn service_name(self) {
  self.service().ros_name()
}

///|
pub impl @rmw.Service for DdsServiceServer with fn type_name(self) {
  self.service().service_identity().to_type_path()
}

///|
pub impl @rmw.Service for DdsServiceServer with fn qos(self) {
  DdsServiceServer::qos(self)
}

///|
pub impl @rmw.Service for DdsServiceServer with fn close(self) {
  DdsServiceServer::close(self)
}

///|
fn rmw_topic_from_options(
  topic_name : String,
  type_name : String,
) -> Result[@ros_types.RosTopic, @errors.RosError] {
  @ros_types.RosTopic::from_type_path(topic_name, type_name)
}

///|
fn rmw_service_from_options(
  service_name : String,
  type_name : String,
) -> Result[@ros_types.RosService, @errors.RosError] {
  let parts = type_name.split("/").collect()
  if parts.length() != 3 {
    return Err(
      @errors.RosError::invalid_argument(
        "a ROS service type path must contain package/namespace/type",
      ),
    )
  }
  @ros_types.RosService::from_name(
    service_name,
    parts[0].to_owned(),
    parts[2].to_owned(),
    interface_namespace=parts[1].to_owned(),
  )
}

///|
/// Validate a user-supplied type hash. Empty means "unknown" and omits the
/// SEDP `typehash=` parameter; any non-empty hash must be a valid RIHS01 hash.
fn validate_type_hash(hash : String) -> Result[String, @errors.RosError] {
  if hash == "" {
    Ok("")
  } else if @ros_types.ros_type_hash_is_valid(hash) {
    Ok(hash)
  } else {
    Err(
      @errors.RosError::invalid_argument(
        "the ROS type hash is not a valid RIHS01 hash: " + hash,
      ),
    )
  }
}

///|
fn rmw_optional_type_hash_checked(
  hash : String,
) -> Result[String?, @errors.RosError] {
  match validate_type_hash(hash) {
    Ok("") => Ok(None)
    Ok(value) => Ok(Some(value))
    Err(message) => Err(message)
  }
}

///|
fn rmw_qos_has_finite_lifespan(qos : @rmw.Qos) -> Bool {
  let lifespan = qos.lifespan()
  !lifespan.is_unspecified() && !lifespan.is_infinite()
}

///|
fn validate_topic_lifespan(qos : @rmw.Qos) -> Result[Unit, @errors.RosError] {
  if rmw_qos_has_finite_lifespan(qos) {
    Err(
      @errors.RosError::unsupported(
        "finite lifespan is unsupported for user topics: the DDS backend does not enforce lifespan",
      ),
    )
  } else {
    Ok(())
  }
}

///|
fn validate_service_qos(
  qos : @rmw.Qos,
) -> Result[MiddlewareQos, @errors.RosError] {
  if rmw_qos_has_finite_lifespan(qos) {
    return Err(
      @errors.RosError::unsupported(
        "finite lifespan is unsupported for services: the DDS backend does not enforce lifespan",
      ),
    )
  }
  let middleware_qos = match MiddlewareQos::from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !middleware_qos.is_reliable() || middleware_qos.is_transient_local() {
    return Err(
      @errors.RosError::unsupported(
        "only reliable volatile QoS is supported for services",
      ),
    )
  }
  if qos != @rmw.Qos::services_default() {
    return Err(
      @errors.RosError::unsupported(
        "only the default service QoS profile is supported for services",
      ),
    )
  }
  Ok(middleware_qos)
}

///|
/// Validate the QoS profile of a user topic endpoint and convert it to the
/// backend representation.
///
/// The DDS backend supports only volatile durability and rejects finite
/// lifespan because it does not enforce lifespan.
pub fn validate_user_topic_qos(
  qos : @rmw.Qos,
) -> Result[MiddlewareQos, @errors.RosError] {
  match validate_topic_lifespan(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let middleware_qos = match MiddlewareQos::from_rmw(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if middleware_qos.is_transient_local() {
    return Err(
      @errors.RosError::unsupported(
        "only volatile durability is supported for user topics",
      ),
    )
  }
  Ok(middleware_qos)
}

///|
/// Resolve topic endpoint options into a validated ROS topic, type hash, and
/// backend QoS profile.
///
/// Empty type hashes are accepted as "unknown"; any non-empty type hash must
/// be a valid RIHS01 hash.
pub fn resolve_topic_endpoint_options(
  topic_name : String,
  type_name : String,
  type_hash : String,
  qos : @rmw.Qos,
) -> Result[(@ros_types.RosTopic, String, MiddlewareQos), @errors.RosError] {
  let middleware_qos = match validate_user_topic_qos(qos) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let topic = match rmw_topic_from_options(topic_name, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let type_hash = match validate_type_hash(type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((topic, type_hash, middleware_qos))
}

///|
/// Resolve service endpoint options into a validated ROS service and optional
/// request/response type hashes.
///
/// Only the exact default service QoS profile is supported.
pub fn resolve_service_endpoint_options(
  service_name : String,
  type_name : String,
  request_type_hash : String,
  response_type_hash : String,
  qos : @rmw.Qos,
) -> Result[(@ros_types.RosService, String?, String?), @errors.RosError] {
  match validate_service_qos(qos) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let request_type_hash = match
    rmw_optional_type_hash_checked(request_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let response_type_hash = match
    rmw_optional_type_hash_checked(response_type_hash) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let service = match rmw_service_from_options(service_name, type_name) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok((service, request_type_hash, response_type_hash))
}

///|
/// RMW node factory implemented for the DDS middleware node.
pub impl @rmw.NodeFactory for RosMiddleware with fn create_publisher(
  self,
  options,
) {
  let (topic, type_hash, middleware_qos) = match
    resolve_topic_endpoint_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let writer_id = match self.allocate_endpoint_id(0x03) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let registration = match
    self.begin_publisher_registration(
      topic, type_hash, middleware_qos, writer_id,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match registration.publisher.reconcile_subscriptions() {
    Ok(_) => ()
    Err(message) => {
      registration.publisher.stop_dispatch()
      registration.rollback(self)
      return Err(message)
    }
  }
  if self.participant.ensure_usable_locked() is Err(message) {
    registration.publisher.stop_dispatch()
    registration.rollback(self)
    return Err(message)
  }
  registration.commit()
  let publisher : &@rmw.Publisher = registration.publisher
  Ok(publisher)
}

///|
pub impl @rmw.NodeFactory for RosMiddleware with fn create_subscription(
  self,
  options,
) {
  let (topic, type_hash, middleware_qos) = match
    resolve_topic_endpoint_options(
      options.topic_name(),
      options.type_name(),
      options.type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let reader_id = match self.allocate_endpoint_id(0x04) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let endpoint_existed = self.has_local_endpoint(reader_id)
  match
    self.register_subscription(topic, type_hash, middleware_qos, reader_id) {
    Ok(_) => ()
    Err(message) => {
      if !endpoint_existed {
        self.rollback_endpoint(reader_id)
      }
      return Err(message)
    }
  }
  let subscription = match
    RmwSubscription::new(self, topic, reader_id, type_hash, middleware_qos) {
    Ok(value) => value
    Err(message) => {
      if !endpoint_existed {
        self.rollback_endpoint(reader_id)
      }
      return Err(message)
    }
  }
  match subscription.reconcile() {
    Ok(_) => ()
    Err(message) => {
      subscription.abort_local()
      if !endpoint_existed {
        self.rollback_endpoint(reader_id)
      }
      return Err(message)
    }
  }
  if self.participant.ensure_usable_locked() is Err(message) {
    subscription.abort_local()
    if !endpoint_existed {
      self.rollback_endpoint(reader_id)
    }
    return Err(message)
  }
  let result : &@rmw.Subscription = subscription
  Ok(result)
}

///|
pub impl @rmw.NodeFactory for RosMiddleware with fn create_client(self, options) {
  let (service, request_type_hash, response_type_hash) = match
    resolve_service_endpoint_options(
      options.service_name(),
      options.type_name(),
      options.request_type_hash(),
      options.response_type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let client = match
    self.create_service_client(
      service,
      request_type_hash,
      response_type_hash,
      None,
      @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Client = client
  Ok(result)
}

///|
pub impl @rmw.NodeFactory for RosMiddleware with fn create_service(
  self,
  options,
) {
  let (service, request_type_hash, response_type_hash) = match
    resolve_service_endpoint_options(
      options.service_name(),
      options.type_name(),
      options.request_type_hash(),
      options.response_type_hash(),
      options.qos(),
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let server = match
    self.create_service_server(
      service,
      request_type_hash,
      response_type_hash,
      None,
      @discovery.DEFAULT_DISCOVERY_TIMEOUT_MS,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let result : &@rmw.Service = server
  Ok(result)
}
