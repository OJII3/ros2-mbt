#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <thread>

#include <rcutils/allocator.h>
#include <rcutils/error_handling.h>
#include <rcutils/strdup.h>

#include <rmw/error_handling.h>
#include <rmw/event.h>
#include <rmw/features.h>
#include <rmw/init.h>
#include <rmw/init_options.h>
#include <rmw/qos_profiles.h>
#include <rmw/rmw.h>

#include <std_msgs/msg/string.h>
#include <std_msgs/msg/string.hpp>

#include <example_interfaces/srv/add_two_ints.hpp>

namespace
{

int failures = 0;

void check(bool condition, const char * expression, int line)
{
  if (!condition) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expression);
    ++failures;
  }
}

#define CHECK(condition) check((condition), #condition, __LINE__)

void check_rmw(rmw_ret_t result, const char * what, int line)
{
  if (result != RMW_RET_OK) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "FAIL line %d: %s: %s\n", line, what, error.str);
    rcutils_reset_error();
    ++failures;
  }
}

#define CHECK_RMW(expression) check_rmw((expression), #expression, __LINE__)

const rosidl_message_type_support_t * string_type_support()
{
  return ROSIDL_TYPESUPPORT_INTERFACE__MESSAGE_SYMBOL_NAME(
    rosidl_typesupport_cpp, std_msgs, msg, String)();
}

const rosidl_service_type_support_t * add_two_ints_type_support()
{
  return ROSIDL_TYPESUPPORT_INTERFACE__SERVICE_SYMBOL_NAME(
    rosidl_typesupport_cpp, example_interfaces, srv, AddTwoInts)();
}

rmw_qos_profile_t explicit_qos()
{
  rmw_qos_profile_t qos = rmw_qos_profile_default;
  qos.liveliness = RMW_QOS_POLICY_LIVELINESS_AUTOMATIC;
  return qos;
}

void check_qos_rejected_by_creation_apis(
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  const rosidl_service_type_support_t * service_ts,
  const char * name,
  const rmw_qos_profile_t & qos)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, name, &qos, &publisher_options);
  CHECK(publisher == nullptr);
  if (publisher != nullptr) {
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
  } else {
    rcutils_reset_error();
  }

  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_subscription_t * subscription = rmw_create_subscription(
    node, ts, name, &qos, &subscription_options);
  CHECK(subscription == nullptr);
  if (subscription != nullptr) {
    CHECK_RMW(rmw_destroy_subscription(node, subscription));
  } else {
    rcutils_reset_error();
  }

  rmw_service_t * service = rmw_create_service(
    node, service_ts, name, &qos);
  CHECK(service == nullptr);
  if (service != nullptr) {
    CHECK_RMW(rmw_destroy_service(node, service));
  } else {
    rcutils_reset_error();
  }

  rmw_client_t * client = rmw_create_client(
    node, service_ts, name, &qos);
  CHECK(client == nullptr);
  if (client != nullptr) {
    CHECK_RMW(rmw_destroy_client(node, client));
  } else {
    rcutils_reset_error();
  }
}

void test_qos_normalization(
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  const rosidl_service_type_support_t * service_ts)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();

  rmw_qos_profile_t unknown = rmw_qos_profile_default;
  unknown.reliability = static_cast<rmw_qos_reliability_policy_t>(99);
  unknown.durability = static_cast<rmw_qos_durability_policy_t>(77);
  unknown.history = static_cast<rmw_qos_history_policy_t>(55);
  unknown.liveliness = static_cast<rmw_qos_liveliness_policy_t>(44);
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_unknown_policy", unknown);

  rmw_qos_profile_t bad_reliability = rmw_qos_profile_default;
  bad_reliability.reliability =
    static_cast<rmw_qos_reliability_policy_t>(99);
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_bad_reliability", bad_reliability);

  rmw_qos_profile_t bad_durability = rmw_qos_profile_default;
  bad_durability.durability =
    static_cast<rmw_qos_durability_policy_t>(77);
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_bad_durability", bad_durability);

  rmw_qos_profile_t bad_history = rmw_qos_profile_default;
  bad_history.history = static_cast<rmw_qos_history_policy_t>(55);
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_bad_history", bad_history);

  rmw_qos_profile_t bad_liveliness = rmw_qos_profile_default;
  bad_liveliness.liveliness =
    static_cast<rmw_qos_liveliness_policy_t>(44);
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_bad_liveliness", bad_liveliness);

  rmw_qos_profile_t best_available_reliability = rmw_qos_profile_default;
  best_available_reliability.reliability =
    RMW_QOS_POLICY_RELIABILITY_BEST_AVAILABLE;
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_best_available_reliability",
    best_available_reliability);

  rmw_qos_profile_t best_available_durability = rmw_qos_profile_default;
  best_available_durability.durability =
    RMW_QOS_POLICY_DURABILITY_BEST_AVAILABLE;
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_best_available_durability",
    best_available_durability);

  rmw_qos_profile_t best_available_liveliness = rmw_qos_profile_default;
  best_available_liveliness.liveliness =
    RMW_QOS_POLICY_LIVELINESS_BEST_AVAILABLE;
  check_qos_rejected_by_creation_apis(
    node, ts, service_ts, "/qos_best_available_liveliness",
    best_available_liveliness);

  rmw_qos_profile_t qos = rmw_qos_profile_system_default;
  qos.lifespan.sec = 5;
  qos.lifespan.nsec = 7;
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, "/qos_normalization", &qos, &publisher_options);
  CHECK(publisher != nullptr);
  if (publisher == nullptr) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "create publisher failed: %s\n", error.str);
    rcutils_reset_error();
    return;
  }
  rmw_qos_profile_t actual{};
  CHECK_RMW(rmw_publisher_get_actual_qos(publisher, &actual));
  CHECK(actual.reliability == RMW_QOS_POLICY_RELIABILITY_RELIABLE);
  CHECK(actual.durability == RMW_QOS_POLICY_DURABILITY_VOLATILE);
  CHECK(actual.history == RMW_QOS_POLICY_HISTORY_KEEP_LAST);
  CHECK(actual.depth == 10);
  CHECK(actual.lifespan.sec == 5);
  CHECK(actual.lifespan.nsec == 7);
  CHECK(actual.liveliness == RMW_QOS_POLICY_LIVELINESS_AUTOMATIC);
  CHECK(!actual.avoid_ros_namespace_conventions);
  CHECK_RMW(rmw_destroy_publisher(node, publisher));

  rmw_qos_profile_t avoid = explicit_qos();
  avoid.avoid_ros_namespace_conventions = true;
  rmw_publisher_t * rejected_avoid = rmw_create_publisher(
    node, ts, "/qos_avoid_namespace", &avoid, &publisher_options);
  CHECK(rejected_avoid == nullptr);
  if (rejected_avoid != nullptr) {
    CHECK_RMW(rmw_destroy_publisher(node, rejected_avoid));
  } else {
    rcutils_reset_error();
  }
}

void test_declared_capabilities(
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts)
{
  CHECK(
    rmw_feature_supported(
      RMW_FEATURE_MESSAGE_INFO_PUBLICATION_SEQUENCE_NUMBER));
  CHECK(
    !rmw_feature_supported(
      RMW_FEATURE_MESSAGE_INFO_RECEPTION_SEQUENCE_NUMBER));

  CHECK(
    rmw_set_log_severity(RMW_LOG_SEVERITY_INFO) == RMW_RET_UNSUPPORTED);
  rcutils_reset_error();

  rmw_qos_profile_t qos = explicit_qos();
  rmw_publisher_options_t publisher_options =
    rmw_get_default_publisher_options();
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, "/liveliness_assertion", &qos, &publisher_options);
  CHECK(publisher != nullptr);
  if (publisher == nullptr) {
    rcutils_reset_error();
    return;
  }
  CHECK_RMW(rmw_publisher_assert_liveliness(publisher));
  CHECK_RMW(rmw_destroy_publisher(node, publisher));
}

void test_qos_compatibility()
{
  rmw_qos_compatibility_type_t compatibility{};
  char reason[256];

  rmw_qos_profile_t pub = explicit_qos();
  rmw_qos_profile_t sub = explicit_qos();
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_OK);
  CHECK(reason[0] == '\0');

  pub.reliability = RMW_QOS_POLICY_RELIABILITY_BEST_EFFORT;
  sub.reliability = RMW_QOS_POLICY_RELIABILITY_RELIABLE;
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_ERROR);
  CHECK(std::strstr(reason, "reliability") != nullptr);

  pub = explicit_qos();
  sub = explicit_qos();
  pub.durability = RMW_QOS_POLICY_DURABILITY_VOLATILE;
  sub.durability = RMW_QOS_POLICY_DURABILITY_TRANSIENT_LOCAL;
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_ERROR);
  CHECK(std::strstr(reason, "durability") != nullptr);

  pub = explicit_qos();
  sub = explicit_qos();
  pub.deadline.sec = 2;
  sub.deadline.sec = 1;
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_ERROR);
  CHECK(std::strstr(reason, "deadline") != nullptr);

  pub = rmw_qos_profile_system_default;
  sub = explicit_qos();
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_WARNING);
  CHECK(std::strstr(reason, "default") != nullptr);

  pub = explicit_qos();
  sub = explicit_qos();
  pub.lifespan.sec = 1;
  sub.lifespan.sec = 5;
  CHECK_RMW(
    rmw_qos_profile_check_compatible(
      pub, sub, &compatibility, reason, sizeof(reason)));
  CHECK(compatibility == RMW_QOS_COMPATIBILITY_OK);
  CHECK(reason[0] == '\0');

  rmw_qos_profile_t invalid_pub = explicit_qos();
  invalid_pub.reliability = static_cast<rmw_qos_reliability_policy_t>(99);
  compatibility = RMW_QOS_COMPATIBILITY_OK;
  reason[0] = 'x';
  CHECK(
    rmw_qos_profile_check_compatible(
      invalid_pub, explicit_qos(), &compatibility, reason, sizeof(reason)) ==
    RMW_RET_INVALID_ARGUMENT);
  rcutils_reset_error();

  rmw_qos_profile_t invalid_sub = explicit_qos();
  invalid_sub.durability = static_cast<rmw_qos_durability_policy_t>(77);
  compatibility = RMW_QOS_COMPATIBILITY_OK;
  reason[0] = 'x';
  CHECK(
    rmw_qos_profile_check_compatible(
      explicit_qos(), invalid_sub, &compatibility, reason, sizeof(reason)) ==
    RMW_RET_INVALID_ARGUMENT);
  rcutils_reset_error();

  invalid_pub = explicit_qos();
  invalid_pub.history = static_cast<rmw_qos_history_policy_t>(55);
  compatibility = RMW_QOS_COMPATIBILITY_OK;
  reason[0] = 'x';
  CHECK(
    rmw_qos_profile_check_compatible(
      invalid_pub, explicit_qos(), &compatibility, reason, sizeof(reason)) ==
    RMW_RET_INVALID_ARGUMENT);
  rcutils_reset_error();

  invalid_sub = explicit_qos();
  invalid_sub.liveliness = static_cast<rmw_qos_liveliness_policy_t>(44);
  compatibility = RMW_QOS_COMPATIBILITY_OK;
  reason[0] = 'x';
  CHECK(
    rmw_qos_profile_check_compatible(
      explicit_qos(), invalid_sub, &compatibility, reason, sizeof(reason)) ==
    RMW_RET_INVALID_ARGUMENT);
  rcutils_reset_error();
}

void test_wait_timeout_and_guard_wake(
  rmw_context_t * context,
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  rmw_wait_set_t * wait_set)
{
  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_qos_profile_t qos = explicit_qos();
  rmw_subscription_t * subscription = rmw_create_subscription(
    node, ts, "/wait_timeout_probe", &qos, &subscription_options);
  CHECK(subscription != nullptr);
  if (subscription == nullptr) {
    rcutils_reset_error();
    return;
  }

  // rcl passes each entity's `data` field to rmw_wait
  // (rcl/wait.c: rcl_wait_set_add_subscription).
  void * sub_entries[1] = {subscription->data};
  rmw_subscriptions_t subscriptions{};
  subscriptions.subscriber_count = 1;
  subscriptions.subscribers = sub_entries;

  rmw_time_t timeout{0, 50 * 1000 * 1000};
  rmw_ret_t ret = rmw_wait(
    &subscriptions, nullptr, nullptr, nullptr, nullptr, wait_set, &timeout);
  CHECK(ret == RMW_RET_TIMEOUT);
  CHECK(subscriptions.subscribers[0] == nullptr);
  rcutils_reset_error();

  rmw_guard_condition_t * guard = rmw_create_guard_condition(context);
  CHECK(guard != nullptr);
  if (guard == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_destroy_subscription(node, subscription));
    return;
  }
  void * guard_entries[1] = {guard->data};
  rmw_guard_conditions_t guard_conditions{};
  guard_conditions.guard_condition_count = 1;
  guard_conditions.guard_conditions = guard_entries;
  sub_entries[0] = subscription->data;

  std::atomic<bool> triggered{false};
  std::thread trigger_thread([&]() {
      std::this_thread::sleep_for(std::chrono::milliseconds(50));
      triggered = rmw_trigger_guard_condition(guard) == RMW_RET_OK;
    });
  rmw_time_t guard_timeout{2, 0};
  ret = rmw_wait(
    &subscriptions, &guard_conditions, nullptr, nullptr, nullptr, wait_set,
    &guard_timeout);
  trigger_thread.join();
  CHECK(ret == RMW_RET_OK);
  CHECK(guard_conditions.guard_conditions[0] == guard->data);
  CHECK(subscriptions.subscribers[0] == nullptr);
  CHECK(triggered.load());
  if (ret != RMW_RET_OK) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(
      stderr, "guard wait returned %d: %s\n", static_cast<int>(ret),
      error.str);
    rcutils_reset_error();
  }

  guard_entries[0] = guard->data;
  rmw_time_t zero_timeout{0, 0};
  ret = rmw_wait(
    nullptr, &guard_conditions, nullptr, nullptr, nullptr, wait_set,
    &zero_timeout);
  CHECK(ret == RMW_RET_TIMEOUT);
  CHECK(guard_conditions.guard_conditions[0] == nullptr);
  rcutils_reset_error();

  CHECK_RMW(rmw_destroy_guard_condition(guard));
  CHECK_RMW(rmw_destroy_subscription(node, subscription));

  const rmw_guard_condition_t * node_guard =
    rmw_node_get_graph_guard_condition(node);
  CHECK(node_guard != nullptr);
  if (node_guard != nullptr) {
    void * infinite_entries[1] = {node_guard->data};
    rmw_guard_conditions_t infinite_guards{};
    infinite_guards.guard_condition_count = 1;
    infinite_guards.guard_conditions = infinite_entries;
    std::atomic<bool> infinite_triggered{false};
    std::thread infinite_thread([&]() {
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
        infinite_triggered =
          rmw_trigger_guard_condition(node_guard) == RMW_RET_OK;
      });
    ret = rmw_wait(
      nullptr, &infinite_guards, nullptr, nullptr, nullptr, wait_set,
      nullptr);
    infinite_thread.join();
    CHECK(ret == RMW_RET_OK);
    CHECK(infinite_guards.guard_conditions[0] != nullptr);
    CHECK(infinite_triggered.load());
    if (ret != RMW_RET_OK) {
      rcutils_error_string_t error = rcutils_get_error_string();
      std::fprintf(
        stderr, "infinite guard wait returned %d: %s\n",
        static_cast<int>(ret), error.str);
      rcutils_reset_error();
    }
  }
}

void test_matched_event(
  rmw_context_t * context,
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  rmw_wait_set_t * wait_set)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();
  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_qos_profile_t qos = explicit_qos();
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, "/matched_event_probe", &qos, &publisher_options);
  CHECK(publisher != nullptr);
  if (publisher == nullptr) {
    rcutils_reset_error();
    return;
  }
  rmw_event_t event = rmw_get_zero_initialized_event();
  CHECK_RMW(
    rmw_publisher_event_init(
      &event, publisher, RMW_EVENT_PUBLICATION_MATCHED));

  rmw_node_t * other = rmw_create_node(context, "matched_event_peer", "/test");
  CHECK(other != nullptr);
  if (other == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }
  rmw_subscription_t * subscription = rmw_create_subscription(
    other, ts, "/matched_event_probe", &qos, &subscription_options);
  CHECK(subscription != nullptr);
  if (subscription == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_destroy_node(other));
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }

  // rcl passes the rmw event handle itself in the wait array
  // (rcl/wait.c: rcl_wait_set_add_event).
  void * event_entries[1] = {&event};
  rmw_events_t events{};
  events.event_count = 1;
  events.events = event_entries;
  rmw_time_t event_timeout{10, 0};
  rmw_ret_t ret = rmw_wait(
    nullptr, nullptr, nullptr, nullptr, &events, wait_set, &event_timeout);
  CHECK(ret == RMW_RET_OK);
  CHECK(events.events[0] == &event);
  if (ret != RMW_RET_OK) {
    rcutils_reset_error();
  }
  rmw_matched_status_t status{};
  bool taken = false;
  CHECK_RMW(rmw_take_event(&event, &status, &taken));
  CHECK(taken);
  CHECK(status.current_count == 1);
  CHECK(status.total_count >= 1);

  CHECK_RMW(rmw_event_fini(&event));
  CHECK_RMW(rmw_destroy_subscription(other, subscription));
  CHECK_RMW(rmw_destroy_node(other));
  CHECK_RMW(rmw_destroy_publisher(node, publisher));
}

void test_event_slots(
  rmw_context_t * context,
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  rmw_wait_set_t * wait_set)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();
  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_qos_profile_t qos = explicit_qos();
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, "/event_slot_probe", &qos, &publisher_options);
  CHECK(publisher != nullptr);
  if (publisher == nullptr) {
    rcutils_reset_error();
    return;
  }
  rmw_event_t first = rmw_get_zero_initialized_event();
  CHECK_RMW(
    rmw_publisher_event_init(
      &first, publisher, RMW_EVENT_PUBLICATION_MATCHED));
  rmw_event_t second = rmw_get_zero_initialized_event();
  CHECK_RMW(
    rmw_publisher_event_init(
      &second, publisher, RMW_EVENT_PUBLICATION_MATCHED));
  CHECK(first.data != nullptr);
  CHECK(second.data != nullptr);

  rmw_event_t unsupported = rmw_get_zero_initialized_event();
  CHECK(
    rmw_publisher_event_init(
      &unsupported, publisher, RMW_EVENT_SUBSCRIPTION_MATCHED) ==
    RMW_RET_UNSUPPORTED);
  rcutils_reset_error();
  CHECK(first.data != nullptr);
  CHECK(second.data != nullptr);

  rmw_node_t * other = rmw_create_node(context, "event_slot_peer", "/test");
  CHECK(other != nullptr);
  if (other == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_event_fini(&first));
    CHECK_RMW(rmw_event_fini(&second));
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }
  rmw_subscription_t * subscription = rmw_create_subscription(
    other, ts, "/event_slot_probe", &qos, &subscription_options);
  CHECK(subscription != nullptr);
  if (subscription == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_event_fini(&first));
    CHECK_RMW(rmw_event_fini(&second));
    CHECK_RMW(rmw_destroy_node(other));
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }

  void * event_entries[1] = {&first};
  rmw_events_t events{};
  events.event_count = 1;
  events.events = event_entries;
  rmw_time_t timeout{10, 0};
  rmw_ret_t ret = rmw_wait(
    nullptr, nullptr, nullptr, nullptr, &events, wait_set, &timeout);
  CHECK(ret == RMW_RET_OK);
  if (ret != RMW_RET_OK) {
    rcutils_reset_error();
  }
  CHECK(events.events[0] == &first);
  rmw_matched_status_t status{};
  bool taken = false;
  CHECK_RMW(rmw_take_event(&first, &status, &taken));
  CHECK(taken);
  CHECK(status.current_count == 1);
  rmw_matched_status_t second_status{};
  bool second_taken = false;
  CHECK_RMW(rmw_take_event(&second, &second_status, &second_taken));

  CHECK_RMW(rmw_event_fini(&first));
  CHECK_RMW(rmw_event_fini(&second));
  CHECK_RMW(rmw_destroy_subscription(other, subscription));
  CHECK_RMW(rmw_destroy_node(other));
  CHECK_RMW(rmw_destroy_publisher(node, publisher));

  rmw_subscription_t * unfinalized = rmw_create_subscription(
    node, ts, "/event_slot_subscription", &qos, &subscription_options);
  CHECK(unfinalized != nullptr);
  if (unfinalized == nullptr) {
    rcutils_reset_error();
    return;
  }
  rmw_event_t sub_first = rmw_get_zero_initialized_event();
  rmw_event_t sub_second = rmw_get_zero_initialized_event();
  CHECK_RMW(
    rmw_subscription_event_init(
      &sub_first, unfinalized, RMW_EVENT_SUBSCRIPTION_MATCHED));
  CHECK_RMW(
    rmw_subscription_event_init(
      &sub_second, unfinalized, RMW_EVENT_SUBSCRIPTION_MATCHED));
  CHECK(sub_first.data != nullptr);
  CHECK(sub_second.data != nullptr);
  CHECK_RMW(rmw_destroy_subscription(node, unfinalized));
}

void test_finite_lifespan_attaches(
  rmw_context_t * context,
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts,
  rmw_wait_set_t * wait_set)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();
  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_qos_profile_t qos = explicit_qos();
  qos.lifespan.sec = 3;
  qos.lifespan.nsec = 0;
  rmw_publisher_t * publisher = rmw_create_publisher(
    node, ts, "/finite_lifespan_probe", &qos, &publisher_options);
  CHECK(publisher != nullptr);
  if (publisher == nullptr) {
    rcutils_reset_error();
    return;
  }
  rmw_qos_profile_t actual{};
  CHECK_RMW(rmw_publisher_get_actual_qos(publisher, &actual));
  CHECK(actual.lifespan.sec == 3);
  CHECK(actual.lifespan.nsec == 0);
  rmw_event_t event = rmw_get_zero_initialized_event();
  CHECK_RMW(
    rmw_publisher_event_init(&event, publisher, RMW_EVENT_PUBLICATION_MATCHED));
  rmw_node_t * other = rmw_create_node(context, "finite_lifespan_peer", "/test");
  CHECK(other != nullptr);
  if (other == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_event_fini(&event));
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }
  rmw_subscription_t * subscription = rmw_create_subscription(
    other, ts, "/finite_lifespan_probe", &qos, &subscription_options);
  CHECK(subscription != nullptr);
  if (subscription == nullptr) {
    rcutils_reset_error();
    CHECK_RMW(rmw_event_fini(&event));
    CHECK_RMW(rmw_destroy_node(other));
    CHECK_RMW(rmw_destroy_publisher(node, publisher));
    return;
  }
  CHECK_RMW(rmw_subscription_get_actual_qos(subscription, &actual));
  CHECK(actual.lifespan.sec == 3);
  CHECK(actual.lifespan.nsec == 0);
  void * event_entries[1] = {&event};
  rmw_events_t events{};
  events.event_count = 1;
  events.events = event_entries;
  rmw_time_t timeout{10, 0};
  rmw_ret_t ret = rmw_wait(
    nullptr, nullptr, nullptr, nullptr, &events, wait_set, &timeout);
  CHECK(ret == RMW_RET_OK);
  if (ret != RMW_RET_OK) {
    rcutils_reset_error();
  }
  CHECK_RMW(rmw_event_fini(&event));
  CHECK_RMW(rmw_destroy_subscription(other, subscription));
  CHECK_RMW(rmw_destroy_node(other));
  CHECK_RMW(rmw_destroy_publisher(node, publisher));
}

void test_entity_lifecycle(
  rmw_context_t * context,
  rmw_node_t * node,
  const rosidl_message_type_support_t * ts)
{
  rmw_publisher_options_t publisher_options = rmw_get_default_publisher_options();
  rmw_subscription_options_t subscription_options =
    rmw_get_default_subscription_options();
  rmw_qos_profile_t qos = explicit_qos();
  for (int i = 0; i < 64; ++i) {
    rmw_publisher_t * publisher = rmw_create_publisher(
      node, ts, "/lifecycle_topic", &qos, &publisher_options);
    CHECK(publisher != nullptr);
    if (publisher != nullptr) {
      CHECK_RMW(rmw_destroy_publisher(node, publisher));
    } else {
      rcutils_reset_error();
    }
    rmw_subscription_t * subscription = rmw_create_subscription(
      node, ts, "/lifecycle_topic", &qos, &subscription_options);
    CHECK(subscription != nullptr);
    if (subscription != nullptr) {
      CHECK_RMW(rmw_destroy_subscription(node, subscription));
    } else {
      rcutils_reset_error();
    }
    rmw_guard_condition_t * guard = rmw_create_guard_condition(context);
    CHECK(guard != nullptr);
    if (guard != nullptr) {
      CHECK_RMW(rmw_destroy_guard_condition(guard));
    } else {
      rcutils_reset_error();
    }
  }
  for (int i = 0; i < 4; ++i) {
    char name[32];
    std::snprintf(name, sizeof(name), "lifecycle_node_%d", i);
    rmw_node_t * temp = rmw_create_node(context, name, "/test");
    CHECK(temp != nullptr);
    if (temp != nullptr) {
      CHECK_RMW(rmw_destroy_node(temp));
    } else {
      rcutils_reset_error();
    }
  }
}

}  // namespace

int main()
{
  rmw_init_options_t options = rmw_get_zero_initialized_init_options();
  CHECK_RMW(
    rmw_init_options_init(&options, rcutils_get_default_allocator()));
  options.enclave = rcutils_strdup("/", options.allocator);
  CHECK(options.enclave != nullptr);

  rmw_context_t context = rmw_get_zero_initialized_context();
  rmw_ret_t ret = rmw_init(&options, &context);
  if (ret != RMW_RET_OK) {
    rcutils_error_string_t error = rcutils_get_error_string();
    std::fprintf(stderr, "rmw_init failed: %s\n", error.str);
    return 1;
  }
  CHECK_RMW(rmw_init_options_fini(&options));

  const rosidl_message_type_support_t * ts = string_type_support();
  CHECK(ts != nullptr);
  const rosidl_service_type_support_t * service_ts =
    add_two_ints_type_support();
  CHECK(service_ts != nullptr);
  rmw_node_t * node = rmw_create_node(&context, "c_api_node", "/test");
  CHECK(node != nullptr);
  if (node == nullptr || ts == nullptr || service_ts == nullptr) {
    rcutils_reset_error();
    return 1;
  }

  test_qos_normalization(node, ts, service_ts);
  test_qos_compatibility();
  test_declared_capabilities(node, ts);

  rmw_wait_set_t * wait_set = rmw_create_wait_set(&context, 16);
  CHECK(wait_set != nullptr);
  if (wait_set == nullptr) {
    rcutils_reset_error();
    return 1;
  }
  test_wait_timeout_and_guard_wake(&context, node, ts, wait_set);
  test_matched_event(&context, node, ts, wait_set);
  test_event_slots(&context, node, ts, wait_set);
  test_finite_lifespan_attaches(&context, node, ts, wait_set);
  test_entity_lifecycle(&context, node, ts);
  CHECK_RMW(rmw_destroy_wait_set(wait_set));
  CHECK_RMW(rmw_destroy_node(node));
  CHECK_RMW(rmw_shutdown(&context));
  CHECK_RMW(rmw_context_fini(&context));

  if (failures != 0) {
    std::fprintf(stderr, "%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("All rmw C ABI checks passed\n");
  return 0;
}
