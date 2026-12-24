///|
/// RMW context contract implemented for a DDS participant.
pub impl @rmw.Context for RosParticipant with fn graph(self) {
  RosParticipant::to_rmw_graph(self)
}

///|
pub impl @rmw.Context for RosParticipant with fn close(self) {
  RosParticipant::close(self)
}

///|
/// RMW context factory implemented for a DDS participant.
///
/// `create_node` consumes the `RosParticipant` as the context and returns the
/// participant's single node, a `RosMiddleware` handle. The node identity is
/// configured on the participant, so a second call is rejected with
/// `InvalidState` rather than overwriting it, and a closed participant is
/// rejected without creating middleware. Closing the node closes the
/// participant. If setup fails after the middleware is created, the middleware
/// closes the participant before returning the error.
pub impl @rmw.ContextFactory for RosParticipant with fn create_node(
  self,
  node_namespace,
  node_name,
) {
  if self.ensure_open() is Err(message) {
    return Err(message)
  }
  if self.ros_graph.ros_node_namespace is Some(_) ||
    self.ros_graph.ros_node_name is Some(_) {
    return Err(
      @errors.RosError::invalid_state(
        "a node already exists for this ROS participant",
      ),
    )
  }
  let lock = @async.Mutex()
  let middleware = RosMiddleware::new(
    self,
    RosEndpointDispatcher::new_buffering_unmatched(),
    lock,
  )
  match middleware.set_node_identity(node_namespace, node_name) {
    Ok(_) => ()
    Err(message) => {
      middleware.close()
      return Err(message)
    }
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
  node_namespace,
  node_name,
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
  self.stop_dispatch()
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
pub impl @rmw.Subscription for ReliableRosSubscription with fn close(self) {
  self.abort_dispatch()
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
pub impl @rmw.Subscription for RosSubscription with fn close(self) {
  let _ = self
}

///|
/// RMW client contract implemented for ROS service clients.
pub impl @rmw.Client for RosServiceClient with fn call(self, payload) {
  let identity = match RosServiceClient::request(self, payload) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match RosServiceClient::receive_response(self, identity) {
    Ok((response, _source)) => Ok(response)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for RosServiceClient with fn request(self, payload) {
  match RosServiceClient::request(self, payload) {
    Ok(identity) => Ok(@rmw.RequestToken::new(identity.to_bytes()))
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for RosServiceClient with fn receive_response(self, token) {
  let identity = match @core.SampleIdentity::from_bytes(token.to_bytes()) {
    Ok(value) => value
    Err(_) =>
      return Err(
        @errors.RosError::invalid_argument(
          "the service response token is invalid",
        ),
      )
  }
  match RosServiceClient::receive_response(self, identity) {
    Ok((response, _source)) => Ok(response)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Client for RosServiceClient with fn service_name(self) {
  self.service().ros_name()
}

///|
pub impl @rmw.Client for RosServiceClient with fn type_name(self) {
  self.service().service_identity().to_type_path()
}

///|
pub impl @rmw.Client for RosServiceClient with fn close(self) {
  RosServiceClient::close(self)
}

///|
/// RMW service contract implemented for ROS service servers.
pub impl @rmw.Service for RosServiceServer with fn take_request(self) {
  match RosServiceServer::take_request(self) {
    Ok(Some((payload, identity, _source))) =>
      Ok(Some(@rmw.ServiceRequest::new(payload, identity.to_bytes())))
    Ok(None) => Ok(None)
    Err(message) => Err(message)
  }
}

///|
pub impl @rmw.Service for RosServiceServer with fn respond(
  self,
  request,
  payload,
) {
  let identity = match @core.SampleIdentity::from_bytes(request.token()) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  RosServiceServer::respond(self, identity, payload)
}

///|
pub impl @rmw.Service for RosServiceServer with fn service_name(self) {
  self.service().ros_name()
}

///|
pub impl @rmw.Service for RosServiceServer with fn type_name(self) {
  self.service().service_identity().to_type_path()
}

///|
pub impl @rmw.Service for RosServiceServer with fn close(self) {
  RosServiceServer::close(self)
}
