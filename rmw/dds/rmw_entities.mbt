///|
fn rmw_topic_name_from_dds(dds_name : String) -> String {
  match @names.dds_topic_to_ros_name(dds_name) {
    Ok(value) => value.value()
    Err(_) => dds_name
  }
}

///|
fn rmw_type_name_from_dds(dds_type_name : String) -> String {
  match @names.dds_type_to_ros_type(dds_type_name) {
    Ok(value) => value.to_type_path()
    Err(_) => dds_type_name
  }
}

///|
fn MiddlewareQos::to_rmw_qos(self : MiddlewareQos) -> @rmw.Qos {
  match rmw_qos_from_sedp(self.backend) {
    Ok(value) => value
    Err(_) => @rmw.Qos::default()
  }
}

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
  rmw_topic_name_from_dds(self.info.topic_name)
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn type_name(self) {
  rmw_type_name_from_dds(self.info.type_name)
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn type_hash(self) {
  self.info.type_hash
}

///|
pub impl @rmw.Publisher for MiddlewarePublisher with fn qos(self) {
  self.info.qos.to_rmw_qos()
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
