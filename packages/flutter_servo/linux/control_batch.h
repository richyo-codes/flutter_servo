#pragma once

#include <glib.h>

// Process one bounded batch per main-loop turn, even if Servo stops waking.
template <typename Owner, bool (*DispatchOne)(Owner*)>
void dispatch_batch(Owner* owner) {
  for (int i = 0; i < 64; ++i) {
    if (!DispatchOne(owner)) return;
  }
  if (!owner->control_source_id) {
    owner->control_source_id = g_idle_add([](gpointer data) -> gboolean {
      auto* target = static_cast<Owner*>(data);
      target->control_source_id = 0;
      dispatch_batch<Owner, DispatchOne>(target);
      return G_SOURCE_REMOVE;
    }, owner);
  }
}
