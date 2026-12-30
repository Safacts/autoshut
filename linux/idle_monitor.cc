#include "idle_monitor.h"

#include <gdk/gdk.h>
#include <gdk/gdkx.h>
#include <X11/extensions/scrnsaver.h>
#include <wayland-client.h>

#include "ext-idle-notify-client.h"

namespace {

constexpr guint kWaylandIdleThresholdMs = 1000;

struct IdleMonitor {
  GtkWindow* window = nullptr;
  GDBusConnection* session_bus = nullptr;
  wl_display* wayland = nullptr;
  wl_registry* registry = nullptr;
  ext_idle_notifier_v1* notifier = nullptr;
  ext_idle_notification_v1* notification = nullptr;
  gint64 idle_since_usec = 0;

  ~IdleMonitor() {
    if (notification) ext_idle_notification_v1_destroy(notification);
    if (notifier) ext_idle_notifier_v1_destroy(notifier);
    if (registry) wl_registry_destroy(registry);
    if (wayland) wl_display_disconnect(wayland);
    g_clear_object(&session_bus);
  }
};

void OnWaylandIdle(void* data, ext_idle_notification_v1*) {
  auto* monitor = static_cast<IdleMonitor*>(data);
  monitor->idle_since_usec =
      g_get_monotonic_time() - kWaylandIdleThresholdMs * 1000;
}

void OnWaylandResumed(void* data, ext_idle_notification_v1*) {
  static_cast<IdleMonitor*>(data)->idle_since_usec = 0;
}

const ext_idle_notification_v1_listener kIdleListener = {
    OnWaylandIdle, OnWaylandResumed};

struct WaylandGlobals {
  uint32_t seat = 0;
  uint32_t notifier = 0;
};

void OnGlobal(void* data, wl_registry*, uint32_t name, const char* interface,
              uint32_t) {
  auto* globals = static_cast<WaylandGlobals*>(data);
  if (!globals->notifier &&
      g_str_equal(interface, ext_idle_notifier_v1_interface.name)) {
    globals->notifier = name;
  }
  if (!globals->seat && g_str_equal(interface, wl_seat_interface.name)) {
    globals->seat = name;
  }
}

void OnGlobalRemove(void*, wl_registry*, uint32_t) {}

const wl_registry_listener kRegistryListener = {OnGlobal, OnGlobalRemove};

bool InitializeWayland(IdleMonitor* monitor) {
  monitor->wayland = wl_display_connect(nullptr);
  if (!monitor->wayland) return false;
  monitor->registry = wl_display_get_registry(monitor->wayland);
  WaylandGlobals globals;
  wl_registry_add_listener(monitor->registry, &kRegistryListener, &globals);
  if (wl_display_roundtrip(monitor->wayland) < 0 ||
      !globals.seat || !globals.notifier) {
    wl_registry_destroy(monitor->registry);
    monitor->registry = nullptr;
    return false;
  }

  auto* seat = static_cast<wl_seat*>(
      wl_registry_bind(monitor->registry, globals.seat, &wl_seat_interface, 1));
  monitor->notifier = static_cast<ext_idle_notifier_v1*>(wl_registry_bind(
      monitor->registry, globals.notifier, &ext_idle_notifier_v1_interface, 1));
  wl_registry_destroy(monitor->registry);
  monitor->registry = nullptr;
  monitor->notification = ext_idle_notifier_v1_get_idle_notification(
      monitor->notifier, kWaylandIdleThresholdMs, seat);
  wl_seat_destroy(seat);
  ext_idle_notification_v1_add_listener(monitor->notification, &kIdleListener,
                                       monitor);
  return true;
}

gint64 ReadIdle(IdleMonitor* monitor) {
  if (monitor->session_bus) {
    g_autoptr(GVariant) response = g_dbus_connection_call_sync(
        monitor->session_bus, "org.gnome.Mutter.IdleMonitor",
        "/org/gnome/Mutter/IdleMonitor/Core", "org.gnome.Mutter.IdleMonitor",
        "GetIdletime", nullptr, G_VARIANT_TYPE("(t)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 500, nullptr, nullptr);
    if (response) {
      guint64 milliseconds = 0;
      g_variant_get(response, "(t)", &milliseconds);
      return static_cast<gint64>(milliseconds);
    }
  }

  if (monitor->notification && wl_display_roundtrip(monitor->wayland) >= 0) {
    return monitor->idle_since_usec == 0
               ? 0
               : (g_get_monotonic_time() - monitor->idle_since_usec) / 1000;
  }

  // Xwayland tracks X11 windows only. Use XScreenSaver only in an X11 session.
  if (g_strcmp0(g_getenv("XDG_SESSION_TYPE"), "wayland") == 0 ||
      g_getenv("WAYLAND_DISPLAY")) {
    return -1;
  }
  auto* gdk_display = gdk_display_get_default();
  if (!gdk_display || !GDK_IS_X11_DISPLAY(gdk_display)) return -1;
  auto* display = gdk_x11_display_get_xdisplay(gdk_display);
  int event_base = 0;
  int error_base = 0;
  XScreenSaverInfo info = {};
  if (!XScreenSaverQueryExtension(display, &event_base, &error_base) ||
      !XScreenSaverQueryInfo(display, DefaultRootWindow(display), &info)) {
    return -1;
  }
  return static_cast<gint64>(info.idle);
}

void OnPowerOff(GObject* connection, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(connection), result, nullptr);
  if (!reply) {
    fl_method_call_respond_error(
        call, "shutdown_failed",
        "Linux could not power off. Check this session's power permissions.",
        nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) accepted = fl_value_new_bool(TRUE);
  fl_method_call_respond_success(call, accepted, nullptr);
}

bool WarningVisible(IdleMonitor* monitor) {
  return monitor->window &&
         gtk_widget_get_mapped(GTK_WIDGET(monitor->window)) &&
         gtk_window_is_active(monitor->window);
}

void OnMethodCall(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* monitor = static_cast<IdleMonitor*>(data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_str_equal(method, "presentShutdownWarning")) {
    gtk_window_deiconify(monitor->window);
    gtk_window_present(monitor->window);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  if (g_str_equal(method, "isShutdownWarningVisible")) {
    g_autoptr(FlValue) visible = fl_value_new_bool(WarningVisible(monitor));
    fl_method_call_respond_success(call, visible, nullptr);
    return;
  }
  const bool read = g_str_equal(method, "idleMilliseconds");
  if (!read && !g_str_equal(method, "shutdownIfStillIdle")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }

  g_autoptr(GDBusConnection) system_bus =
      read ? nullptr : g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  const gint64 idle = ReadIdle(monitor);
  if (idle < 0) {
    fl_method_call_respond_error(
        call, "idle_unavailable",
        "This Linux session does not expose system-wide idle time. Use X11 or a compatible Wayland compositor.",
        nullptr, nullptr);
    return;
  }
  if (read) {
    g_autoptr(FlValue) milliseconds = fl_value_new_int(idle);
    fl_method_call_respond_success(call, milliseconds, nullptr);
    return;
  }

  FlValue* argument = fl_method_call_get_args(call);
  if (fl_value_get_type(argument) != FL_VALUE_TYPE_INT ||
      fl_value_get_int(argument) < 1000) {
    fl_method_call_respond_error(call, "invalid_idle", "Expected an idle time.",
                                 nullptr, nullptr);
  } else if (!WarningVisible(monitor) || idle < fl_value_get_int(argument)) {
    g_autoptr(FlValue) skipped = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(call, skipped, nullptr);
  } else if (!system_bus) {
    fl_method_call_respond_error(call, "shutdown_failed",
                                 "Linux system power management is unavailable.",
                                 nullptr, nullptr);
  } else {
    g_dbus_connection_call(
        system_bus, "org.freedesktop.login1", "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager", "PowerOff",
        g_variant_new("(b)", FALSE), G_VARIANT_TYPE_UNIT, G_DBUS_CALL_FLAGS_NONE,
        5000, nullptr, OnPowerOff, g_object_ref(call));
  }
}

}  // namespace

void register_idle_monitor(FlView* view) {
  auto* monitor = new IdleMonitor();
  monitor->window = GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(view)));
  monitor->session_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (g_getenv("WAYLAND_DISPLAY")) InitializeWayland(monitor);
  auto* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* channel = fl_method_channel_new(messenger, "autoshut/desktop",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel, OnMethodCall, monitor,
      [](gpointer data) { delete static_cast<IdleMonitor*>(data); });
  g_object_set_data_full(G_OBJECT(view), "autoshut-idle-monitor", channel,
                         g_object_unref);
}
