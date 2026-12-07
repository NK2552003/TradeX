#include "my_application.h"

#include <cstdint>
#include <cstring>
#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr char kWindowChromeChannel[] =
    "com.nk2552003.alphajournal/window_chrome";

struct WindowChromeContext {
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* channel;
  bool is_fullscreen;
};

FlValue* build_window_state_value(WindowChromeContext* ctx) {
  FlValue* map = fl_value_new_map();
  const gboolean maximized =
      ctx->window != nullptr ? gtk_window_is_maximized(ctx->window) : FALSE;
  const gboolean focused =
      ctx->window != nullptr ? gtk_window_is_active(ctx->window) : TRUE;
  fl_value_set_string_take(map, "isMaximized", fl_value_new_bool(maximized));
  fl_value_set_string_take(map, "isFullScreen",
                           fl_value_new_bool(ctx->is_fullscreen));
  fl_value_set_string_take(map, "isFocused", fl_value_new_bool(focused));
  return map;
}

void emit_window_state(WindowChromeContext* ctx) {
  if (ctx == nullptr || ctx->channel == nullptr || ctx->window == nullptr) {
    return;
  }
  g_autoptr(FlValue) state = build_window_state_value(ctx);
  fl_method_channel_invoke_method(ctx->channel, "stateChanged", state, nullptr,
                                  nullptr, nullptr);
}

bool query_pointer_root_coords(GtkWindow* window, gint* out_x, gint* out_y) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (display == nullptr) return false;
  GdkSeat* seat = gdk_display_get_default_seat(display);
  if (seat == nullptr) return false;
  GdkDevice* pointer = gdk_seat_get_pointer(seat);
  if (pointer == nullptr) return false;
  gdk_device_get_position(pointer, nullptr, out_x, out_y);
  return true;
}

bool parse_resize_edge(const gchar* name, GdkWindowEdge* out_edge) {
  if (name == nullptr) return false;
  if (std::strcmp(name, "north") == 0) {
    *out_edge = GDK_WINDOW_EDGE_NORTH;
    return true;
  }
  if (std::strcmp(name, "south") == 0) {
    *out_edge = GDK_WINDOW_EDGE_SOUTH;
    return true;
  }
  if (std::strcmp(name, "east") == 0) {
    *out_edge = GDK_WINDOW_EDGE_EAST;
    return true;
  }
  if (std::strcmp(name, "west") == 0) {
    *out_edge = GDK_WINDOW_EDGE_WEST;
    return true;
  }
  if (std::strcmp(name, "northWest") == 0) {
    *out_edge = GDK_WINDOW_EDGE_NORTH_WEST;
    return true;
  }
  if (std::strcmp(name, "northEast") == 0) {
    *out_edge = GDK_WINDOW_EDGE_NORTH_EAST;
    return true;
  }
  if (std::strcmp(name, "southWest") == 0) {
    *out_edge = GDK_WINDOW_EDGE_SOUTH_WEST;
    return true;
  }
  if (std::strcmp(name, "southEast") == 0) {
    *out_edge = GDK_WINDOW_EDGE_SOUTH_EAST;
    return true;
  }
  return false;
}

void window_chrome_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  auto* ctx = static_cast<WindowChromeContext*>(user_data);
  if (ctx == nullptr || ctx->window == nullptr) {
    g_autoptr(FlMethodResponse) resp =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "close") == 0) {
    gtk_window_close(ctx->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "minimize") == 0) {
    gtk_window_iconify(ctx->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "toggleMaximize") == 0) {
    if (ctx->is_fullscreen) {
      gtk_window_unfullscreen(ctx->window);
    } else if (gtk_window_is_maximized(ctx->window)) {
      gtk_window_unmaximize(ctx->window);
    } else {
      gtk_window_maximize(ctx->window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "toggleFullScreen") == 0) {
    if (ctx->is_fullscreen) {
      gtk_window_unfullscreen(ctx->window);
    } else {
      gtk_window_fullscreen(ctx->window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "startDrag") == 0) {
    gint root_x = 0;
    gint root_y = 0;
    if (query_pointer_root_coords(ctx->window, &root_x, &root_y)) {
      gtk_window_begin_move_drag(ctx->window, 1, root_x, root_y,
                                 gtk_get_current_event_time());
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "startResize") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* edge_val = fl_value_lookup_string(args, "edge");
      GdkWindowEdge edge = GDK_WINDOW_EDGE_SOUTH_EAST;
      if (edge_val != nullptr &&
          fl_value_get_type(edge_val) == FL_VALUE_TYPE_STRING &&
          parse_resize_edge(fl_value_get_string(edge_val), &edge)) {
        gint root_x = 0;
        gint root_y = 0;
        if (query_pointer_root_coords(ctx->window, &root_x, &root_y)) {
          gtk_window_begin_resize_drag(ctx->window, edge, 1, root_x, root_y,
                                       gtk_get_current_event_time());
        }
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "syncTheme") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* dark_val = fl_value_lookup_string(args, "isDark");
      if (dark_val != nullptr &&
          fl_value_get_type(dark_val) == FL_VALUE_TYPE_BOOL) {
        GtkSettings* settings = gtk_settings_get_default();
        if (settings != nullptr) {
          g_object_set(settings, "gtk-application-prefer-dark-theme",
                       fl_value_get_bool(dark_val), nullptr);
        }
      }
      FlValue* argb_val = fl_value_lookup_string(args, "argb");
      if (ctx->view != nullptr && argb_val != nullptr &&
          fl_value_get_type(argb_val) == FL_VALUE_TYPE_INT) {
        const uint32_t argb =
            static_cast<uint32_t>(fl_value_get_int(argb_val));
        GdkRGBA rgba;
        rgba.alpha = static_cast<double>((argb >> 24) & 0xFF) / 255.0;
        rgba.red = static_cast<double>((argb >> 16) & 0xFF) / 255.0;
        rgba.green = static_cast<double>((argb >> 8) & 0xFF) / 255.0;
        rgba.blue = static_cast<double>(argb & 0xFF) / 255.0;
        fl_view_set_background_color(ctx->view, &rgba);
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "getState") == 0) {
    g_autoptr(FlValue) state = build_window_state_value(ctx);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(state));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

gboolean on_window_state_event(GtkWidget* widget, GdkEventWindowState* event,
                               gpointer user_data) {
  auto* ctx = static_cast<WindowChromeContext*>(user_data);
  if (ctx != nullptr) {
    ctx->is_fullscreen =
        (event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
    emit_window_state(ctx);
  }
  return FALSE;
}

void on_window_active_changed(GObject* object, GParamSpec* pspec,
                              gpointer user_data) {
  auto* ctx = static_cast<WindowChromeContext*>(user_data);
  emit_window_state(ctx);
}

void on_window_chrome_destroy(gpointer user_data) {
  auto* ctx = static_cast<WindowChromeContext*>(user_data);
  if (ctx == nullptr) return;
  if (ctx->channel != nullptr) {
    fl_method_channel_set_method_call_handler(ctx->channel, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&ctx->channel);
  }
  ctx->window = nullptr;
  ctx->view = nullptr;
  delete ctx;
}

}  // namespace

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a frameless window so Flutter renders AlphaJournal's custom
  // theme-matched titlebar and three window control buttons cleanly on both
  // X11 and Wayland (no default grey GTK header bar).
  gtk_window_set_title(window, "AlphaJournal");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_default_size(window, 1280, 760);

  GdkGeometry hints;
  hints.min_width = 420;
  hints.min_height = 480;
  gtk_window_set_geometry_hints(window, nullptr, &hints, GDK_HINT_MIN_SIZE);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Match AlphaJournal's default dark surface (#0D0C0B) before Flutter pushes
  // the user's persisted theme preference.
  gdk_rgba_parse(&background_color, "#0D0C0B");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Register native custom window chrome bridge for drag, resize, minimize,
  // maximize/fullscreen, close, and theme syncing.
  FlEngine* engine = fl_view_get_engine(view);
  if (engine != nullptr) {
    FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    FlMethodChannel* chrome_channel = fl_method_channel_new(
        messenger, kWindowChromeChannel, FL_METHOD_CODEC(codec));

    auto* chrome_ctx = new WindowChromeContext{
        window, view, chrome_channel, false};
    fl_method_channel_set_method_call_handler(
        chrome_channel, window_chrome_method_call_cb, chrome_ctx, nullptr);

    g_signal_connect(window, "window-state-event",
                     G_CALLBACK(on_window_state_event), chrome_ctx);
    g_signal_connect(window, "notify::is-active",
                     G_CALLBACK(on_window_active_changed), chrome_ctx);
    g_object_set_data_full(G_OBJECT(window), "aj_window_chrome_ctx", chrome_ctx,
                           on_window_chrome_destroy);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
